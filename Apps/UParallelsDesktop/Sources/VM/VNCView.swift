// SPDX-License-Identifier: Apache-2.0

import AppKit
import CoreGraphics
import SwiftUI

struct VNCViewRepresentable: NSViewRepresentable {
    let client: VNCClient

    func makeNSView(context: Context) -> VNCView {
        VNCView(client: client)
    }

    func updateNSView(_ view: VNCView, context: Context) {}
}

/// Renders a VNC framebuffer and forwards Mac input to the guest. It is a
/// plain NSView so it can be embedded directly in the SwiftUI window.
final class VNCView: NSView {
    private let client: VNCClient
    private var image: CGImage?
    private var imageSize = CGSize.zero
    private var trackingAreaRef: NSTrackingArea?
    private var pressedButtons = 0
    private var pressedModifiers = Set<Modifier>()
    private var pressedKeysyms: [UInt16: UInt32] = [:]
    private var shiftedSpecialKeys = Set<UInt16>()
    private var keyMonitor: Any?

    init(client: VNCClient) {
        self.client = client
        super.init(frame: .zero)
        wantsLayer = true
        layer?.backgroundColor = NSColor.black.cgColor

        client.onFrame = { [weak self] image in
            guard let self else { return }
            self.image = image
            self.imageSize = CGSize(width: image.width, height: image.height)
            self.needsDisplay = true
        }
        client.onConnected = { [weak self] width, height in
            guard let self else { return }
            self.imageSize = CGSize(width: width, height: height)
            self.needsDisplay = true
        }

        if let existing = client.currentImage() {
            image = existing
            imageSize = CGSize(width: existing.width, height: existing.height)
        }
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    override var isFlipped: Bool { true }
    override var acceptsFirstResponder: Bool { true }

    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        installKeyMonitor()
        window?.makeFirstResponder(self)
    }

    override func viewWillMove(toWindow newWindow: NSWindow?) {
        if newWindow == nil, let keyMonitor {
            NSEvent.removeMonitor(keyMonitor)
            self.keyMonitor = nil
        }
        super.viewWillMove(toWindow: newWindow)
    }

    /// SwiftUI's hosting view can reclaim first responder after layout, which
    /// silently drops physical key events. A window-scoped local monitor keeps
    /// guest input reliable; Command shortcuts still belong to the host.
    private func installKeyMonitor() {
        if let keyMonitor {
            NSEvent.removeMonitor(keyMonitor)
            self.keyMonitor = nil
        }
        guard window != nil else { return }
        keyMonitor = NSEvent.addLocalMonitorForEvents(
            matching: [.keyDown, .keyUp, .flagsChanged]
        ) { [weak self] event in
            guard let self, event.window === self.window else { return event }
            if event.modifierFlags.contains(.command) {
                return event
            }
            switch event.type {
            case .keyDown:
                self.keyDown(with: event)
            case .keyUp:
                self.keyUp(with: event)
            case .flagsChanged:
                self.flagsChanged(with: event)
            default:
                return event
            }
            return nil
        }
    }

    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        if let trackingAreaRef {
            removeTrackingArea(trackingAreaRef)
        }
        let tracking = NSTrackingArea(
            rect: bounds,
            options: [.activeInKeyWindow, .mouseMoved, .inVisibleRect],
            owner: self,
            userInfo: nil
        )
        addTrackingArea(tracking)
        trackingAreaRef = tracking
    }

    override func draw(_ dirtyRect: NSRect) {
        guard let context = NSGraphicsContext.current?.cgContext else { return }
        context.setFillColor(NSColor.black.cgColor)
        context.fill(bounds)

        guard let image else { return }
        let target = imageRect()
        context.saveGState()
        context.interpolationQuality = .none
        context.translateBy(x: target.minX, y: target.minY + target.height)
        context.scaleBy(x: 1, y: -1)
        context.draw(
            image,
            in: CGRect(x: 0, y: 0, width: target.width, height: target.height)
        )
        context.restoreGState()
    }

    private func imageRect() -> CGRect {
        guard imageSize.width > 0, imageSize.height > 0 else { return .zero }
        let scale = min(bounds.width / imageSize.width, bounds.height / imageSize.height)
        let size = CGSize(width: imageSize.width * scale, height: imageSize.height * scale)
        return CGRect(
            x: (bounds.width - size.width) / 2,
            y: (bounds.height - size.height) / 2,
            width: size.width,
            height: size.height
        )
    }

    private func guestPoint(for event: NSEvent) -> (Int, Int)? {
        let point = convert(event.locationInWindow, from: nil)
        let target = imageRect()
        guard target.contains(point), imageSize.width > 0, imageSize.height > 0 else {
            return nil
        }
        let x = (point.x - target.minX) / target.width * imageSize.width
        let y = (point.y - target.minY) / target.height * imageSize.height
        return (Int(x), Int(y))
    }

    // MARK: - Mouse

    override func mouseDown(with event: NSEvent) {
        window?.makeFirstResponder(self)
        pressedButtons |= 1
        sendPointer(event)
    }

    override func mouseUp(with event: NSEvent) {
        pressedButtons &= ~1
        sendPointer(event)
    }

    override func rightMouseDown(with event: NSEvent) {
        window?.makeFirstResponder(self)
        pressedButtons |= 4
        sendPointer(event)
    }

    override func rightMouseUp(with event: NSEvent) {
        pressedButtons &= ~4
        sendPointer(event)
    }

    override func otherMouseDown(with event: NSEvent) {
        pressedButtons |= 2
        sendPointer(event)
    }

    override func otherMouseUp(with event: NSEvent) {
        pressedButtons &= ~2
        sendPointer(event)
    }

    override func mouseMoved(with event: NSEvent) {
        sendPointer(event)
    }

    override func mouseDragged(with event: NSEvent) {
        sendPointer(event)
    }

    override func rightMouseDragged(with event: NSEvent) {
        sendPointer(event)
    }

    override func otherMouseDragged(with event: NSEvent) {
        sendPointer(event)
    }

    override func scrollWheel(with event: NSEvent) {
        guard event.scrollingDeltaY != 0 else { return }
        let button = event.scrollingDeltaY > 0 ? 8 : 16
        pressedButtons |= button
        sendPointer(event)
        pressedButtons &= ~button
        sendPointer(event)
    }

    private func sendPointer(_ event: NSEvent) {
        guard let point = guestPoint(for: event) else { return }
        client.sendPointer(x: point.0, y: point.1, buttonMask: pressedButtons)
    }

    // MARK: - Keyboard

    override func keyDown(with event: NSEvent) {
        guard !event.isARepeat, let keysym = Keymap.keysym(for: event) else { return }
        if Keymap.isSpecial(event.keyCode), event.modifierFlags.contains(.shift) {
            client.sendKey(keysym: Modifier.shift.keysym, down: true)
            shiftedSpecialKeys.insert(event.keyCode)
        }
        pressedKeysyms[event.keyCode] = keysym
        client.sendKey(keysym: keysym, down: true)
    }

    override func keyUp(with event: NSEvent) {
        let keysym =
            pressedKeysyms.removeValue(forKey: event.keyCode)
            ?? Keymap.keysym(for: event)
        guard let keysym else { return }
        client.sendKey(keysym: keysym, down: false)
        if shiftedSpecialKeys.remove(event.keyCode) != nil {
            client.sendKey(keysym: Modifier.shift.keysym, down: false)
        }
    }

    override func resignFirstResponder() -> Bool {
        releaseAllInput()
        return super.resignFirstResponder()
    }

    private func releaseAllInput() {
        for keysym in pressedKeysyms.values {
            client.sendKey(keysym: keysym, down: false)
        }
        pressedKeysyms.removeAll()
        for modifier in pressedModifiers {
            client.sendKey(keysym: modifier.keysym, down: false)
        }
        pressedModifiers.removeAll()
        if !shiftedSpecialKeys.isEmpty {
            client.sendKey(keysym: Modifier.shift.keysym, down: false)
            shiftedSpecialKeys.removeAll()
        }
    }

    override func flagsChanged(with event: NSEvent) {
        let modifiers = Modifier.set(from: event.modifierFlags)
        for modifier in pressedModifiers.subtracting(modifiers) {
            client.sendKey(keysym: modifier.keysym, down: false)
        }
        for modifier in modifiers.subtracting(pressedModifiers) {
            client.sendKey(keysym: modifier.keysym, down: true)
        }
        pressedModifiers = modifiers
    }
}

private enum Modifier: Hashable {
    case shift
    case control
    case option

    var keysym: UInt32 {
        switch self {
        case .shift: return 0xFFE1
        case .control: return 0xFFE3
        case .option: return 0xFFE9
        }
    }

    static func set(from flags: NSEvent.ModifierFlags) -> Set<Modifier> {
        var result = Set<Modifier>()
        if flags.contains(.shift) { result.insert(.shift) }
        if flags.contains(.control) { result.insert(.control) }
        if flags.contains(.option) { result.insert(.option) }
        return result
    }
}

private enum Keymap {
    static func keysym(for event: NSEvent) -> UInt32? {
        if let special = specialKeys[event.keyCode] {
            return special
        }
        guard let base = baseKeys[event.keyCode] else { return nil }
        let flags = event.modifierFlags.intersection(.deviceIndependentFlagsMask)
        if flags.contains(.control) || flags.contains(.option) || flags.contains(.command) {
            return UInt32(base.unicodeScalars.first!.value)
        }
        let character: Character
        if flags.contains(.shift), let shifted = shiftedKeys[event.keyCode] {
            character = shifted
        } else if flags.contains(.shift) || flags.contains(.capsLock) {
            character = Character(String(base).uppercased())
        } else {
            character = base
        }
        guard let scalar = character.unicodeScalars.first else { return nil }
        return UInt32(scalar.value)
    }

    static func isSpecial(_ keyCode: UInt16) -> Bool {
        specialKeys[keyCode] != nil
    }

    /// Physical ANSI key codes keep guest input independent of the host IME,
    /// dead keys and synthetic accessibility events.
    private static let baseKeys: [UInt16: Character] = [
        0: "a", 1: "s", 2: "d", 3: "f", 4: "h", 5: "g", 6: "z", 7: "x",
        8: "c", 9: "v", 11: "b", 12: "q", 13: "w", 14: "e", 15: "r",
        16: "y", 17: "t", 18: "1", 19: "2", 20: "3", 21: "4", 22: "6",
        23: "5", 24: "=", 25: "9", 26: "7", 27: "-", 28: "8", 29: "0",
        30: "]", 31: "o", 32: "u", 33: "[", 34: "i", 35: "p", 37: "l",
        38: "j", 39: "'", 40: "k", 41: ";", 42: "\\", 43: ",", 44: "/",
        45: "n", 46: "m", 47: ".", 50: "`",
    ]

    private static let shiftedKeys: [UInt16: Character] = [
        18: "!", 19: "@", 20: "#", 21: "$", 22: "^", 23: "%", 24: "+",
        25: "(", 26: "&", 27: "_", 28: "*", 29: ")", 30: "}", 33: "{",
        39: "\"", 41: ":", 42: "|", 43: "<", 44: "?", 47: ">", 50: "~",
    ]

    private static let specialKeys: [UInt16: UInt32] = [
        36: 0xFF0D,  // Return
        48: 0xFF09,  // Tab
        49: 0x20,  // Space
        51: 0xFF08,  // Backspace
        53: 0xFF1B,  // Escape
        57: 0xFFE5,  // Caps Lock
        115: 0xFF50,  // Home
        116: 0xFF55,  // PageUp
        117: 0xFFFF,  // Forward delete
        119: 0xFF57,  // End
        121: 0xFF56,  // PageDown
        123: 0xFF51,  // Left
        124: 0xFF53,  // Right
        125: 0xFF54,  // Down
        126: 0xFF52,  // Up
        122: 0xFFBE,  // F1
        120: 0xFFBF,  // F2
        99: 0xFFC0,  // F3
        118: 0xFFC1,  // F4
        96: 0xFFC2,  // F5
        97: 0xFFC3,  // F6
        98: 0xFFC4,  // F7
        100: 0xFFC5,  // F8
        101: 0xFFC6,  // F9
        109: 0xFFC7,  // F10
        103: 0xFFC8,  // F11
        111: 0xFFC9,  // F12
    ]
}
