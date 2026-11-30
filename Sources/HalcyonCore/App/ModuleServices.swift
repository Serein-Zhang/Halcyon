import Foundation

/// Capability status, independent of an individual operation's progress or failure.
/// Reasons/details are user-facing localized text supplied by the backend.
package enum ModuleBackendAvailability: Equatable, Sendable {
    case unavailable(reason: String)
    case needsPermission(detail: String)
    case ready
}

package enum DailyTool: String, CaseIterable, Hashable, Sendable {
    case keepAwake, hideDesktopIcons, showHiddenFiles
}

package enum DailyToolState: Equatable, Sendable {
    case unavailable(reason: String)
    case inactive
    case active(until: Date?)
    case failed(String)
}

package protocol DailyToolsService: AnyObject, Sendable {
    var availability: ModuleBackendAvailability { get }
    /// Each access creates an independent subscription: immediately emit a complete snapshot
    /// containing all tools, then publish real readback changes. No mutation on subscription.
    /// Cancel subscriptions through continuation.onTermination. Finishing an available stream
    /// means the readback connection was lost; unavailable-only snapshots may finish normally.
    var states: AsyncStream<[DailyTool: DailyToolState]> { get }
    /// Return only after the operation/readback has completed and its state was published.
    /// A successful return is NOT itself a state update; the UI only trusts `states`.
    /// Cancellation must not leave an untracked side effect. Restore only this app's changes
    /// on application termination; these operations must never use the fan helper.
    func activate(_ tool: DailyTool, until: Date?) async throws
    func deactivate(_ tool: DailyTool) async throws
}

package enum ModuleServiceError: LocalizedError, Equatable, Sendable {
    case unavailable

    package var errorDescription: String? {
        switch self {
        case .unavailable: String(localized: "后端尚未接入")
        }
    }
}
