import Foundation

package enum DailyToolsPermission: Equatable, Sendable {
    case accessibility, inputMonitoring
}

package enum KeepAwakeMode: Hashable, CaseIterable, Sendable {
    case system, display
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

package enum DailyToolAction: String, CaseIterable, Hashable, Sendable {
    case sleepDisplay, lockScreen, startScreenSaver, ejectExternalDisks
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

package enum DailyToolActionResult: Equatable, Sendable {
    case completed
    case ejectedExternalDisks([DailyExternalDiskResult])
}

@MainActor
package protocol DailyToolsActionsSystem: AnyObject {
    func availability(for action: DailyToolAction) -> DailyToolActionAvailability
    func perform(_ action: DailyToolAction) async throws -> DailyToolActionResult
}
