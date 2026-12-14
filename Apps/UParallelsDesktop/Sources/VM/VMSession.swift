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

    private var ownsLock = false

    var virtualMachine: VZVirtualMachine? {
        (backend as? VZBackend)?.virtualMachine
    }

    var qemuBackend: QEMUBackend? {
        backend as? QEMUBackend
    }

    init(bundle: VMBundle) throws {
        self.bundle = bundle
        self.configuration = try bundle.loadConfiguration()
        self.backend = QEMUBackend()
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
            try await backend.start(configuration: configuration, bundle: bundle, delegate: self)
            await connectDisplay()
        } catch {
            errorMessage = error.localizedDescription
            releaseLock()
        }
    }

    func stop(force: Bool = true) async {
        errorMessage = nil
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
        displayClient?.stop()
        displayClient = nil
        if state == .stopped {
            releaseLock()
            return
        }
        await stop(force: true)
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
