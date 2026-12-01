import AppKit

struct MainWindowFrameStore {
    static let minimumSize = NSSize(width: 900, height: 600)
    static let defaultSize = NSSize(width: 1180, height: 760)

    private static let key = "halcyon.window.main.frame"
    private let defaults: UserDefaults

    init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
    }

    var frame: NSRect? {
        guard let encoded = defaults.string(forKey: Self.key) else { return nil }
        let frame = NSRectFromString(encoded)
        return Self.isValid(frame) ? frame : nil
    }

    func save(_ frame: NSRect) {
        guard Self.isValid(frame) else { return }
        let encoded = NSStringFromRect(frame)
        if defaults.string(forKey: Self.key) != encoded {
            defaults.set(encoded, forKey: Self.key)
        }
    }

    /// Keep a saved window on the screen it overlaps most. If that screen is gone, center it on
    /// the current screen. A partially visible frame is constrained in both size and position.
    func restoredFrame(visibleFrames: [NSRect], current: NSRect?) -> NSRect? {
        let saved = frame
        var destination: NSRect?
        var largestOverlap: CGFloat = 0
        if let saved {
            for screen in visibleFrames {
                let overlap = screen.intersection(saved)
                guard !overlap.isNull, !overlap.isEmpty else { continue }
                let area = overlap.width * overlap.height
                if area > largestOverlap {
                    largestOverlap = area
                    destination = screen
                }
            }
        }
        guard let screen = destination ?? current ?? visibleFrames.first else { return nil }
        let preferred = saved?.size ?? Self.defaultSize
        let size = NSSize(
            width: min(max(preferred.width, Self.minimumSize.width), screen.width),
            height: min(max(preferred.height, Self.minimumSize.height), screen.height))
        let origin: NSPoint
        if let saved, destination != nil {
            origin = NSPoint(
                x: min(max(saved.minX, screen.minX), screen.maxX - size.width),
                y: min(max(saved.minY, screen.minY), screen.maxY - size.height))
        } else {
            origin = NSPoint(x: screen.midX - size.width / 2, y: screen.midY - size.height / 2)
        }
        return NSRect(origin: origin, size: size)
    }

    private static func isValid(_ frame: NSRect) -> Bool {
        frame.origin.x.isFinite && frame.origin.y.isFinite && frame.size.width > 0
            && frame.size.height > 0 && frame.maxX.isFinite && frame.maxY.isFinite
    }
}
