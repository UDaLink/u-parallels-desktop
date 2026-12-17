// SPDX-License-Identifier: Apache-2.0

import AppKit
import Foundation
import Observation
import UPCore
import Virtualization

/// Owns one running virtual machine. The session that opens the VM window holds
/// the runtime lock; closing the window releases both.
@MainActor
@Observable
final class VMSession {
    let bundle: VMBundle
    let backend: any VirtualizationBackend
    private(set) var configuration: VMConfiguration
    private(set) var state: VMState = .stopped
    private(set) var errorMessage: String?
    private(set) var displayClient: VNCClient?
    private(set) var displayError: String?

    /// U Tools state reported by the guest over the control channel.
    private(set) var toolsStatus = GuestToolsStatus()
    /// True once the U: volume is mounted inside the guest.
    private(set) var sharedFolderReady = false

    private let control = ControlLink()
    private let sharedFolder: SharedFolderService?
    private var ownsLock = false
    private var clipboardTimer: Timer?
    private var lastPasteboardChange = -1
    private var lastAppliedClipboard: String?

    var virtualMachine: VZVirtualMachine? {
        (backend as? VZBackend)?.virtualMachine
    }

    var qemuBackend: QEMUBackend? {
        backend as? QEMUBackend
    }

    var sharedFolderPath: String? {
        configuration.sharedFolders.first?.path
    }

    init(bundle: VMBundle) throws {
        self.bundle = bundle
        let configuration = try bundle.loadConfiguration()
        self.configuration = configuration
        self.backend = QEMUBackend()

        if let folder = configuration.sharedFolders.first {
            self.sharedFolder = SharedFolderService(
                rootURL: URL(fileURLWithPath: folder.path),
                readOnly: folder.readOnly
            )
        } else {
            self.sharedFolder = nil
        }
    }

    /// Brings the external QEMU window to the front while the embedded display
    /// is not yet available.
    func activateDisplay() {
        guard let pid = qemuBackend?.runningProcessIdentifier,
            let application = NSRunningApplication(processIdentifier: pid)
        else {
            return
        }
        application.activate(options: [.activateAllWindows])
    }

    func connectDisplay() async {
        guard displayClient == nil,
            let qemu = backend as? QEMUBackend,
            let socketURL = qemu.vncSocketURL
        else { return }

        displayError = nil
        for _ in 0..<80 {
            if let client = try? VNCClient(socketPath: socketURL.path) {
                client.onError = { [weak self] message in
                    Task { @MainActor in
                        self?.displayError = message
                    }
                }
                displayClient = client
                client.start()
                return
            }
            try? await Task.sleep(for: .milliseconds(100))
        }
        displayError = "无法连接虚拟机画面。"
    }

    func start() async {
        guard state == .stopped || state == .error else { return }
        errorMessage = nil

        if !ownsLock {
            do {
                try bundle.acquireLock()
                ownsLock = true
            } catch {
                errorMessage = error.localizedDescription
                return
            }
        }

        do {
            // 监听必须先于 QEMU 启动：virtio-serial 端口由客人打开，QEMU 届时拨入。
            startGuestChannels()
            try await backend.start(configuration: configuration, bundle: bundle, delegate: self)
            await connectDisplay()
        } catch {
            errorMessage = error.localizedDescription
            releaseLock()
        }
    }

    func stop(force: Bool = true) async {
        errorMessage = nil
        stopGuestChannels()
        displayClient?.stop()
        displayClient = nil
        displayError = nil
        do {
            try await backend.stop(force: force)
        } catch {
            errorMessage = error.localizedDescription
        }
        if backend.state == .stopped {
            releaseLock()
        }
    }

    func togglePause() async {
        errorMessage = nil
        do {
            if state == .paused {
                try await backend.resume()
            } else if state == .running {
                try await backend.pause()
            }
        } catch {
            errorMessage = error.localizedDescription
        }
    }

    /// Called when the VM window closes. M1 does not support headless
    /// continuation, so closing the window stops the guest.
    func shutdown() async {
        stopGuestChannels()
        displayClient?.stop()
        displayClient = nil
        if state == .stopped {
            releaseLock()
            return
        }
        await stop(force: true)
    }

    // MARK: - Guest channels

    private func startGuestChannels() {
        control.onStatus = { [weak self] status in
            Task { @MainActor in
                self?.applyToolsStatus(status)
            }
        }
        control.onClipboard = { [weak self] text in
            Task { @MainActor in
                self?.applyClipboardFromGuest(text)
            }
        }
        control.start()

        if let sharedFolder {
            sharedFolder.onStatus = { [weak self] ready in
                Task { @MainActor in
                    self?.sharedFolderReady = ready
                }
            }
            sharedFolder.start()
        }

        startClipboardWatch()
    }

    private func stopGuestChannels() {
        clipboardTimer?.invalidate()
        clipboardTimer = nil
        control.stop()
        sharedFolder?.stop()
        toolsStatus = GuestToolsStatus()
        sharedFolderReady = false
    }

    private func applyToolsStatus(_ status: GuestToolsStatus) {
        toolsStatus = status
        markInstallCompleted()

        // The installer stages the virtio-gpu driver but the device itself only
        // appears on the next boot, so arm the switch as soon as the driver is
        // staged and leave virtio-gpu to the following start.
        if status.staged, !FileManager.default.fileExists(atPath: bundle.gpuReadyURL.path) {
            FileManager.default.createFile(atPath: bundle.gpuReadyURL.path, contents: Data())
            Log.guest.info("virtio-gpu 驱动已暂存，下次启动切换到 virtio-gpu")
        }

        guard status.gpu, !FileManager.default.fileExists(atPath: bundle.gpuReadyURL.path) else {
            return
        }

        // The virtio-gpu driver is bound, so the next boot can drop ramfb.
        FileManager.default.createFile(atPath: bundle.gpuReadyURL.path, contents: Data())
        var updated = configuration
        updated.guestTools.installed = true
        updated.guestTools.version = status.version
        if (try? bundle.save(updated)) != nil {
            configuration = updated
        }
        Log.guest.info("客人已具备 virtio-gpu，下次启动切换到 virtio-gpu")
    }

    /// U Tools 只在 Windows 首次登录时装好并连回控制通道，收到它的状态即认为
    /// 安装完成：此后启动不再挂载安装源盘与应答光盘。
    private func markInstallCompleted() {
        guard !configuration.install.completed else { return }
        var updated = configuration
        updated.install.completed = true
        if (try? bundle.save(updated)) != nil {
            configuration = updated
            Log.guest.info("Windows 安装完成，后续启动不再挂载安装介质")
        }
    }

    // MARK: - Clipboard

    private func startClipboardWatch() {
        guard configuration.clipboard.text, clipboardTimer == nil else { return }
        lastPasteboardChange = NSPasteboard.general.changeCount
        let timer = Timer(timeInterval: 0.1, repeats: true) { [weak self] _ in
            Task { @MainActor in
                self?.pollPasteboard()
            }
        }
        RunLoop.main.add(timer, forMode: .common)
        clipboardTimer = timer
    }

    private func pollPasteboard() {
        let pasteboard = NSPasteboard.general
        guard pasteboard.changeCount != lastPasteboardChange else { return }
        lastPasteboardChange = pasteboard.changeCount

        guard let text = pasteboard.string(forType: .string), !text.isEmpty else { return }
        guard text != lastAppliedClipboard else { return }
        control.sendClipboard(text)
    }

    private func applyClipboardFromGuest(_ text: String) {
        guard configuration.clipboard.text, !text.isEmpty else { return }
        let pasteboard = NSPasteboard.general
        pasteboard.clearContents()
        pasteboard.setString(text, forType: .string)
        lastAppliedClipboard = text
        lastPasteboardChange = pasteboard.changeCount
    }

    private func releaseLock() {
        guard ownsLock else { return }
        bundle.releaseLock()
        ownsLock = false
    }
}

extension VMSession: BackendDelegate {
    func backend(_ backend: any VirtualizationBackend, didChangeState state: VMState) {
        self.state = state
        if state == .stopped {
            stopGuestChannels()
            displayClient?.stop()
            displayClient = nil
            displayError = nil
            releaseLock()
        }
    }

    func backend(_ backend: any VirtualizationBackend, didFail error: any Error) {
        errorMessage = error.localizedDescription
    }
}
