import Foundation
import HalcyonPlatform

/// Capability status, independent of an individual operation's progress or failure.
/// Reasons/details are user-facing localized text supplied by the backend.
package enum ModuleBackendAvailability: Equatable, Sendable {
    case unavailable(reason: String)
    case needsPermission(detail: String)
    case ready
}

package enum DailyTool: String, CaseIterable, Hashable, Sendable {
    case keepAwake, hideDesktopIcons, cleanKeyboard
}

package typealias KeepAwakeMode = HalcyonPlatform.KeepAwakeMode
package typealias DailyToolsPermission = HalcyonPlatform.DailyToolsPermission
package typealias DailyToolAction = HalcyonPlatform.DailyToolAction
package typealias DailyToolActionAvailability = HalcyonPlatform.DailyToolActionAvailability
package typealias DailyToolActionResult = HalcyonPlatform.DailyToolActionResult
package typealias DailyExternalDiskResult = HalcyonPlatform.DailyExternalDiskResult

/// An explicit request and the kind of effect verified by system readback.
package enum DailyToolEffect: Equatable, Sendable {
    case keepAwake(KeepAwakeMode)
    case hideDesktopIcons
    case cleanKeyboard

    package var tool: DailyTool {
        switch self {
        case .keepAwake: .keepAwake
        case .hideDesktopIcons: .hideDesktopIcons
        case .cleanKeyboard: .cleanKeyboard
        }
    }
}

package enum DailyToolState: Equatable, Sendable {
    case unavailable(reason: String, permission: DailyToolsPermission? = nil)
    case inactive
    case active(effect: DailyToolEffect, until: Date?)
    case failed(String, canRestore: Bool = false)

    /// An unconfirmed effect can still have a process-owned resource to release.
    package var canRestore: Bool {
        switch self {
        case .active: true
        case .failed(_, let canRestore): canRestore
        case .inactive, .unavailable: false
        }
    }
}

package struct DailyToolActionProgress: Equatable, Sendable {
    package var pending: DailyToolAction?
    package var results: [DailyToolAction: DailyToolActionResult] = [:]
    package var errors: [DailyToolAction: String] = [:]

    package init() {}
}

package protocol DailyToolsService: AnyObject, Sendable {
    var availability: ModuleBackendAvailability { get }
    /// Each access creates an independent subscription: immediately emit a complete snapshot
    /// containing all tools, then publish real readback changes. No mutation on subscription.
    /// Cancel subscriptions through continuation.onTermination. Finishing an available stream
    /// means the readback connection was lost; unavailable-only snapshots may finish normally.
    @MainActor var states: AsyncStream<[DailyTool: DailyToolState]> { get }
    /// Return only after the operation/readback has completed and its state was published.
    /// A successful return is NOT itself a state update; the UI only trusts `states`.
    /// Cancellation must not leave an untracked side effect. Restore only this app's changes
    /// on application termination; these operations must never use the fan helper.
    func activate(_ effect: DailyToolEffect, until: Date?) async throws
    func deactivate(_ tool: DailyTool) async throws
    @MainActor func actionAvailability(_ action: DailyToolAction) -> DailyToolActionAvailability
    /// Each state notification also invalidates this readback, even if the tool states are unchanged.
    @MainActor var actionProgress: DailyToolActionProgress { get }
    func perform(_ request: DailyToolActionRequest) async throws -> DailyToolActionResult
}

package enum ModuleServiceError: LocalizedError, Equatable, Sendable {
    case unavailable

    package var errorDescription: String? {
        switch self {
        case .unavailable: String(localized: "后端尚未接入")
        }
    }
}
