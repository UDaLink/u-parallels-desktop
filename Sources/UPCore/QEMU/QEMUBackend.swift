// SPDX-License-Identifier: Apache-2.0

import Darwin
import Foundation

/// QEMU + Hypervisor.framework backend for Windows guests.
@MainActor
public final class QEMUBackend: VirtualizationBackend {
    public let kind: BackendKind = .qemu
    public private(set) var state: VMState = .stopped
    public private(set) var processIdentifier: Int32?
    public private(set) var qmpSocketURL: URL?
    public private(set) var vncSocketURL: URL?

    private weak var delegate: (any BackendDelegate)?
    private var process: Process?
    private var qmp: QMPClient?
    private var logURL: URL?
    private var bundle: VMBundle?

    public init() {}

    // MARK: - Validation

    public func validate(_ configuration: VMConfiguration) throws {
        try configuration.validate()
        _ = try QEMUEnvironment.detect()
        guard let isoPath = configuration.install.isoPath else {
            throw UPCoreError.invalidConfiguration("没有设置 Windows 安装镜像")
        }
        guard FileManager.default.fileExists(atPath: isoPath) else {
            throw UPCoreError.invalidConfiguration("Windows 安装镜像不存在：\(isoPath)")
        }
    }

    // MARK: - Lifecycle

    public func start(
        configuration: VMConfiguration,
        bundle: VMBundle,
        delegate: any BackendDelegate
    ) async throws {
        guard state == .stopped || state == .error else {
            throw UPCoreError.invalidConfiguration("虚拟机当前状态为“\(state.displayName)”，无法启动")
        }
        try configuration.validate()

        let environment = try QEMUEnvironment.detect()
        let runtimeDirectory = try prepareRuntimeDirectory(bundle)
        let diskURL = bundle.url.appendingPathComponent(configuration.storage.diskImage)
        guard FileManager.default.fileExists(atPath: diskURL.path) else {
            throw UPCoreError.invalidConfiguration("磁盘镜像不存在：\(configuration.storage.diskImage)")
        }
        let nvramURL = bundle.url.appendingPathComponent(configuration.boot.variableStore)
        guard FileManager.default.fileExists(atPath: nvramURL.path) else {
            throw UPCoreError.invalidConfiguration("NVRAM 不存在：\(configuration.boot.variableStore)")
        }

        self.delegate = delegate
        self.bundle = bundle
        transition(to: .starting)

        do {
            let vncURL = runtimeDirectory.appendingPathComponent("vnc.sock")
            try? FileManager.default.removeItem(at: vncURL)
            try? FileManager.default.removeItem(
                at: runtimeDirectory.appendingPathComponent("agent-ctl.sock"))
            try? FileManager.default.removeItem(
                at: runtimeDirectory.appendingPathComponent("agent-fs.sock"))
            self.vncSocketURL = vncURL
            let arguments = try QEMUCommand.arguments(
                configuration: configuration,
                bundle: bundle,
                environment: environment,
                runtimeDirectory: runtimeDirectory,
                vncSocketURL: vncURL
            )
            let logURL = bundle.logsURL.appendingPathComponent("qemu.log")
            self.logURL = logURL
            try prepareLogFile(logURL)

            let process = Process()
            process.executableURL = environment.binaryURL
            process.arguments = arguments
            let logHandle = try FileHandle(forWritingTo: logURL)
            process.standardOutput = logHandle
            process.standardError = logHandle
            try process.run()
            self.process = process
            self.processIdentifier = process.processIdentifier
            bundle.recordQEMUProcess(process.processIdentifier)

            let qmpURL = runtimeDirectory.appendingPathComponent("qmp.sock")
            self.qmpSocketURL = qmpURL

            await connectQMP(at: qmpURL)
            if state == .starting {
                transition(to: .running)
                sendBootKeys()
            }
            watchProcess()
        } catch {
            transition(to: .error)
            delegate.backend(self, didFail: error)
            throw error
        }
    }

    public func stop(force: Bool) async throws {
        guard state != .stopped else {
            releaseProcess()
            return
        }
        transition(to: .stopping)

        qmp?.quit()
        if let process {
            for _ in 0..<25 where process.isRunning {
                try? await Task.sleep(for: .milliseconds(200))
            }
            if process.isRunning {
                process.terminate()
                try? await Task.sleep(for: .milliseconds(500))
            }
            if process.isRunning, let pid = processIdentifier {
                kill(pid, SIGKILL)
            }
        }

        releaseProcess()
        transition(to: .stopped)
    }

    public func pause() async throws {
        guard state == .running else {
            throw UPCoreError.invalidConfiguration("只有运行中的虚拟机可以暂停")
        }
        guard let qmp else {
            throw UPCoreError.io("QMP 尚未连接")
        }
        try qmp.execute("stop")
        transition(to: .paused)
    }

    public func resume() async throws {
        guard state == .paused else {
            throw UPCoreError.invalidConfiguration("只有已暂停的虚拟机可以恢复")
        }
        guard let qmp else {
            throw UPCoreError.io("QMP 尚未连接")
        }
        try qmp.execute("cont")
        transition(to: .running)
    }

    /// Brings the QEMU window to the front. The app layer owns AppKit.
    public var runningProcessIdentifier: Int32? {
        guard state != .stopped else { return nil }
        return processIdentifier
    }

    // MARK: - Internals

    private func prepareRuntimeDirectory(_ bundle: VMBundle) throws -> URL {
        let runtime = bundle.url.appendingPathComponent("runtime", isDirectory: true)
        do {
            try FileManager.default.createDirectory(
                at: runtime,
                withIntermediateDirectories: true,
                attributes: [.posixPermissions: 0o700]
            )
            try? FileManager.default.removeItem(at: runtime.appendingPathComponent("qmp.sock"))
            return runtime
        } catch {
            throw UPCoreError.io("无法创建运行目录：\(error.localizedDescription)")
        }
    }

    private func prepareLogFile(_ url: URL) throws {
        do {
            try FileManager.default.createDirectory(
                at: url.deletingLastPathComponent(),
                withIntermediateDirectories: true
            )
            if !FileManager.default.fileExists(atPath: url.path) {
                FileManager.default.createFile(atPath: url.path, contents: nil)
            }
        } catch {
            throw UPCoreError.io("无法创建 QEMU 日志：\(error.localizedDescription)")
        }
    }

    private func connectQMP(at url: URL) async {
        for _ in 0..<100 {
            if let client = try? QMPClient(socketPath: url.path) {
                do {
                    try client.handshake()
                    qmp = client
                    return
                } catch {
                    // QEMU may still be starting; retry.
                }
            }
            if let pid = processIdentifier, kill(pid, 0) != 0 {
                failWithLog("QEMU 在启动过程中退出。")
                return
            }
            try? await Task.sleep(for: .milliseconds(100))
        }
        failWithLog("QMP 在 10 秒内没有就绪。")
    }

    private func sendBootKeys() {
        guard let qmp else { return }
        Task.detached {
            // Windows installation media waits for a key in its El Torito boot
            // loader. Send a few spaces so the first boot always enters Setup,
            // even on a slow firmware start.
            for _ in 0..<18 {
                try? qmp.sendKey("spc")
                try? await Task.sleep(for: .milliseconds(700))
            }
        }
    }

    private func watchProcess() {
        Task { @MainActor [weak self] in
            while let process = self?.process, process.isRunning {
                try? await Task.sleep(for: .milliseconds(500))
            }
            self?.processDidExit()
        }
    }

    private func processDidExit() {
        guard state != .stopped else { return }
        let status = process?.terminationStatus
        if state == .stopping {
            releaseProcess()
            transition(to: .stopped)
            return
        }
        // A guest-initiated ACPI shutdown exits QEMU with status 0. That is a
        // normal stop, not a crash, and must release the runtime lock.
        if status == 0 {
            releaseProcess()
            transition(to: .stopped)
            return
        }
        if let logURL {
            let tail = (try? String(contentsOf: logURL, encoding: .utf8))?.suffix(400) ?? ""
            delegate?.backend(self, didFail: UPCoreError.io("QEMU 意外退出。\n\(tail)"))
        }
        releaseProcess()
        transition(to: .error)
    }

    private func failWithLog(_ message: String) {
        var detail = message
        if let logURL,
            let tail = try? String(contentsOf: logURL, encoding: .utf8),
            !tail.isEmpty
        {
            detail += "\n" + tail.suffix(400)
        }
        transition(to: .error)
        delegate?.backend(self, didFail: UPCoreError.io(detail))
    }

    private func releaseProcess() {
        bundle?.clearQEMUProcess()
        bundle = nil
        qmp = nil
        process = nil
        processIdentifier = nil
        qmpSocketURL = nil
        vncSocketURL = nil
    }

    private func transition(to newState: VMState) {
        state = newState
        delegate?.backend(self, didChangeState: newState)
    }
}
