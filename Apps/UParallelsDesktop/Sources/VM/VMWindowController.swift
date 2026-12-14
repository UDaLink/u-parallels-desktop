// SPDX-License-Identifier: Apache-2.0

import AppKit
import SwiftUI

/// Owns one native window per running virtual machine. Using an AppKit window
/// keeps display focus and window restoration under our control instead of
/// depending on the scene lifecycle.
@MainActor
final class VMWindowController: NSWindowController, NSWindowDelegate {
    var onClose: (() -> Void)?

    init(vmID: UUID, model: AppModel) {
        let window = NSWindow(
            contentRect: NSRect(x: 0, y: 0, width: 1080, height: 675),
            styleMask: [.titled, .closable, .miniaturizable, .resizable],
            backing: .buffered,
            defer: false
        )
        window.title = "虚拟机"
        window.isReleasedWhenClosed = false
        window.contentView = NSHostingView(
            rootView: VMWindowView(vmID: vmID).environment(model)
        )
        window.contentAspectRatio = NSSize(width: 16, height: 10)
        window.setFrameAutosaveName("VMWindow-v2")
        window.center()
        super.init(window: window)
        window.delegate = self
    }

    func windowWillClose(_ notification: Notification) {
        onClose?()
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("init(coder:) is not supported")
    }
}
