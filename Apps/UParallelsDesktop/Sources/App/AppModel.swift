// SPDX-License-Identifier: Apache-2.0

import AppKit
import Foundation
import Observation
import UPCore

@MainActor
@Observable
final class AppModel {
    let library: VMLibrary
    private(set) var configurations: [VMConfiguration] = []
    private(set) var sessions: [UUID: VMSession] = [:]
    private(set) var loadError: String?
    var isWizardPresented = false
    private var vmWindows: [UUID: VMWindowController] = [:]

    init(libraryURL: URL = AppPaths.defaultLibraryURL) {
        self.library = VMLibrary(rootURL: libraryURL)
        reload()
        NotificationCenter.default.addObserver(
            forName: NSApplication.willTerminateNotification,
            object: nil,
            queue: .main
        ) { [weak self] _ in
            MainActor.assumeIsolated {
                self?.terminateRunningBackends()
            }
        }
    }

    func reload() {
        do {
            configurations = try library.configurations()
            loadError = nil
        } catch {
            configurations = []
            loadError = error.localizedDescription
        }
    }

    func openVMWindow(for configuration: VMConfiguration) {
        NSApp.activate(ignoringOtherApps: true)
        if let existing = vmWindows[configuration.id] {
            existing.showWindow(nil)
            existing.window?.makeKeyAndOrderFront(nil)
            return
        }
        let controller = VMWindowController(vmID: configuration.id, model: self)
        controller.onClose = { [weak self] in
            self?.closeVMWindow(configuration.id)
        }
        vmWindows[configuration.id] = controller
        controller.showWindow(nil)
        controller.window?.makeKeyAndOrderFront(nil)
    }

    private func closeVMWindow(_ id: UUID) {
        vmWindows.removeValue(forKey: id)
        guard let session = sessions[id] else { return }
        Task { await session.shutdown() }
    }

    /// Best-effort synchronous cleanup for app termination. Closing the last
    /// window does not necessarily unwind SwiftUI tasks before macOS exits.
    private func terminateRunningBackends() {
        var terminated = false
        for session in sessions.values {
            if let pid = session.qemuBackend?.runningProcessIdentifier {
                kill(pid, SIGTERM)
                terminated = true
            }
        }
        if terminated {
            usleep(400_000)
        }
    }

    /// Returns the session for a VM, creating it on first open. A session keeps
    /// its backend so reopening the window reuses the same virtual hardware.
    func session(for id: UUID) -> VMSession? {
        if let existing = sessions[id] {
            return existing
        }
        guard let configuration = configurations.first(where: { $0.id == id }) else {
            return nil
        }
        do {
            let bundle = try library.bundle(named: configuration.name)
            let session = try VMSession(bundle: bundle)
            sessions[id] = session
            return session
        } catch {
            loadError = error.localizedDescription
            return nil
        }
    }
}
