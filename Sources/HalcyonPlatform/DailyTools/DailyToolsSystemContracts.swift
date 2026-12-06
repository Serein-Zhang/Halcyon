import Foundation

package enum DailyToolsPermission: Equatable, Sendable {
    case accessibility, inputMonitoring
}

package enum KeepAwakeMode: Hashable, CaseIterable, Sendable {
    case system, display
}

/// Bounds for one keyboard-cleaning session. The event tap always expires on its own at the
/// deadline, and the keyboard tap never filters the mouse, so a click can stop it at any time.
package enum KeyboardCleaningDuration {
    package static let minimum: TimeInterval = 10
    package static let maximum: TimeInterval = 600
    package static let standard: TimeInterval = 30
    package static let presets: [TimeInterval] = [30, 60, 120, 300]

    /// Whole seconds within `minimum...maximum`; non-finite input falls back to `standard`.
    package static func clamped(_ seconds: TimeInterval) -> TimeInterval {
        guard seconds.isFinite else { return standard }
        return min(max(seconds.rounded(), minimum), maximum)
    }
}

@MainActor
package protocol KeepAwakeSystem: AnyObject {
    var hasResources: Bool { get }
    func readMode() throws -> KeepAwakeMode?
    func enable(_ mode: KeepAwakeMode, for seconds: TimeInterval?) throws
    func disable() throws
}

@MainActor
package protocol DailyTemporaryEffectSystem: AnyObject {
    var hasResources: Bool { get }
    /// Read availability and the actual owned effect, never changing system state.
    func readIsActive() throws -> Bool
    func enable(for seconds: TimeInterval?) throws
    func disable() throws
    /// Reconcile external changes while an effect is owned.
    func refresh() throws
}

/// One-off requests. None of them needs the fan helper; none changes state that outlives the
/// request except the pasteboard (undoable through `undoClipboardChange`) and the apps or disks
/// the user explicitly asked to quit or eject.
package enum DailyToolAction: String, CaseIterable, Hashable, Sendable {
    case sleepDisplay, lockScreen, startScreenSaver
    /// Sample one on-screen colour with the system loupe and copy it as `#RRGGBB` (sRGB).
    case pickColor
    /// Replace the pasteboard with its plain-text representation only.
    case plainTextClipboard
    /// Recognise text in a pasteboard image (or copied image file) and copy that text.
    case recognizeClipboardText
    case clearClipboard
    /// Put back what the last clipboard action replaced. Only `.ready` while that backup exists
    /// and nothing else has written the pasteboard since.
    case undoClipboardChange
    /// Ask only confirmed regular apps to quit normally. Apps may ask to save or refuse.
    /// Never force-quits.
    case quitApplications
    case ejectExternalDisks
}

/// Separates an action's UI/progress key from the actual scope the user confirmed.
package struct DailyToolActionRequest: Equatable, Sendable {
    package let action: DailyToolAction
    package let confirmedApplications: [DailyQuittableApplication]

    package init(_ action: DailyToolAction, confirmedApplications: [DailyQuittableApplication] = []) {
        self.action = action
        self.confirmedApplications = confirmedApplications
    }
}

package enum DailyToolActionAvailability: Equatable, Sendable {
    case ready
    case unavailable(reason: String, permission: DailyToolsPermission? = nil)
}

package struct DailyExternalDiskResult: Equatable, Identifiable, Sendable {
    package enum Outcome: Equatable, Sendable {
        case ejected
        case failed(String)
    }

    package let id: String
    package let name: String
    package let outcome: Outcome

    package init(id: String, name: String, outcome: Outcome) {
        self.id = id
        self.name = name
        self.outcome = outcome
    }
}

/// Result of a clipboard action. Whether it can be undone is reported separately by action availability.
package enum DailyClipboardChange: Equatable, Sendable {
    /// `hex` is `#RRGGBB` in sRGB, already on the pasteboard.
    case pickedColor(hex: String)
    case plainText(characters: Int)
    case recognizedText(characters: Int)
    case cleared
    /// Cleared content that carried Concealed or Transient metadata; it was not backed up.
    case clearedWithoutBackup
}

/// A regular app `quitApplications` would ask to quit, read without changing anything.
package struct DailyQuittableApplication: Equatable, Identifiable, Sendable {
    package let id: Int32
    package let name: String
    package let bundleIdentifier: String?
    package let launchDate: Date

    package init(id: Int32, name: String, bundleIdentifier: String?, launchDate: Date) {
        self.id = id
        self.name = name
        self.bundleIdentifier = bundleIdentifier
        self.launchDate = launchDate
    }
}

package struct DailyApplicationQuitResult: Equatable, Identifiable, Sendable {
    package enum Outcome: Equatable, Sendable {
        case quit
        /// The quit request was delivered but the app is still running (often a save prompt).
        case stillRunning
        /// The system did not deliver the quit request.
        case refused
    }

    package let id: Int32
    package let name: String
    package let outcome: Outcome

    package init(id: Int32, name: String, outcome: Outcome) {
        self.id = id
        self.name = name
        self.outcome = outcome
    }
}

package enum DailyToolActionResult: Equatable, Sendable {
    case completed
    /// The user dismissed an interactive request (for example the colour loupe); nothing changed.
    case cancelled
    case ejectedExternalDisks([DailyExternalDiskResult])
    case clipboard(DailyClipboardChange)
    case clipboardRestored
    case quitApplications([DailyApplicationQuitResult])
}

@MainActor
package protocol DailyToolsActionsSystem: AnyObject {
    func availability(for action: DailyToolAction) -> DailyToolActionAvailability
    func perform(_ request: DailyToolActionRequest) async throws -> DailyToolActionResult
}
