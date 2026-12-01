import AppKit
import SwiftUI
import Testing

@testable import HalcyonUI

/// Suites that type into an offscreen window take the app's key window in turn: nested here, they
/// run one at a time instead of interleaving through each other's run-loop waits.
@Suite(.serialized)
@MainActor
enum OffscreenKeyboardTests {}

/// Hosts a view in a borderless window far outside every display and types into it with
/// synthesized key events. SwiftUI moves focus only in a window that is ordered in; ordering this
/// one in never activates the app, so the user's keyboard and frontmost app are untouched.
@MainActor
final class OffscreenKeyboard {
    enum Key {
        case tab, left, right, up, down, delete, escape

        fileprivate var characters: String {
            let scalar: Int
            switch self {
            case .tab: return "\t"
            case .delete: return "\u{7F}"
            case .escape: return "\u{1B}"
            case .left: scalar = NSLeftArrowFunctionKey
            case .right: scalar = NSRightArrowFunctionKey
            case .up: scalar = NSUpArrowFunctionKey
            case .down: scalar = NSDownArrowFunctionKey
            }
            return String(Character(UnicodeScalar(scalar)!))
        }

        fileprivate var keyCode: UInt16 {
            switch self {
            case .tab: 48
            case .delete: 51
            case .escape: 53
            case .left: 123
            case .right: 124
            case .down: 125
            case .up: 126
            }
        }

        fileprivate var isArrow: Bool { [.left, .right, .up, .down].contains(self) }
    }

    let appearance: NSAppearance.Name
    private let window: NSWindow
    private let host: NSView

    init<Content: View>(_ content: Content, size: NSSize, appearance: NSAppearance.Name) {
        self.appearance = appearance
        _ = NSApplication.shared
        let host = NSHostingView(
            rootView: content
                .font(DesignTokens.TypeSize.bodyFont)
                .environment(\.colorScheme, appearance == .darkAqua ? .dark : .light)
                .frame(width: size.width, height: size.height, alignment: .topLeading)
                .background(DesignTokens.Colors.canvas))
        host.sizingOptions = []
        let window = OffscreenKeyWindow(
            contentRect: NSRect(origin: NSPoint(x: -40000, y: -40000), size: size),
            styleMask: [.borderless], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        window.appearance = NSAppearance(named: appearance)
        window.contentView = host
        host.frame = NSRect(origin: .zero, size: size)
        host.layoutSubtreeIfNeeded()
        window.orderFrontRegardless()
        window.makeKey()
        self.window = window
        self.host = host
        settle(0.3)
        #expect(window.makeFirstResponder(host))
    }

    func close() {
        window.close()
    }

    /// A modified key goes through key equivalents first, as AppKit routes it, then to the first
    /// responder.
    func press(_ key: Key, option: Bool = false, shift: Bool = false) {
        var flags: NSEvent.ModifierFlags = []
        if option { flags.insert(.option) }
        if shift { flags.insert(.shift) }
        if key.isArrow { flags.formUnion([.numericPad, .function]) }
        func event(_ type: NSEvent.EventType) -> NSEvent? {
            NSEvent.keyEvent(
                with: type, location: .zero, modifierFlags: flags,
                timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: window.windowNumber,
                context: nil, characters: key.characters,
                charactersIgnoringModifiers: key.characters, isARepeat: false, keyCode: key.keyCode)
        }
        guard let down = event(.keyDown), let up = event(.keyUp) else {
            Issue.record("could not synthesize \(key)")
            return
        }
        if !((option || shift) && window.performKeyEquivalent(with: down)) {
            window.sendEvent(down)
        }
        window.sendEvent(up)
        settle(0.08)
    }

    func settle(_ seconds: TimeInterval) {
        RunLoop.main.run(until: Date().addingTimeInterval(seconds))
    }

    /// Evidence for review, written only when `HALCYON_UI_SNAPSHOT_DIR` names a folder.
    func snapshot(_ name: String) throws {
        guard let folder = ProcessInfo.processInfo.environment["HALCYON_UI_SNAPSHOT_DIR"] else { return }
        let directory = URL(fileURLWithPath: folder, isDirectory: true)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        host.layoutSubtreeIfNeeded()
        let size = host.bounds.size
        let bitmap = try #require(
            NSBitmapImageRep(
                bitmapDataPlanes: nil, pixelsWide: Int(size.width * 2),
                pixelsHigh: Int(size.height * 2), bitsPerSample: 8, samplesPerPixel: 4,
                hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB, bytesPerRow: 0,
                bitsPerPixel: 0))
        bitmap.size = size
        host.cacheDisplay(in: host.bounds, to: bitmap)
        let data = try #require(bitmap.representation(using: .png, properties: [:]))
        let suffix = appearance == .darkAqua ? "dark" : "light"
        try data.write(to: directory.appendingPathComponent("\(name)-\(suffix).png"))
    }
}

/// Borderless windows refuse key status by default.
private final class OffscreenKeyWindow: NSWindow {
    override var canBecomeKey: Bool { true }
}
