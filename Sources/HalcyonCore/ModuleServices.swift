import Foundation

/// Capability status, independent of an individual operation's progress or failure.
/// Reasons/details are user-facing localized text supplied by the backend.
package enum ModuleBackendAvailability: Equatable, Sendable {
    case unavailable(reason: String)
    case needsPermission(detail: String)
    case ready
}

package enum SpaceLensScope: Equatable, Sendable {
    case startupVolume
    case folder(URL)
}

package struct SpaceLensNode: Identifiable, Equatable, Sendable {
    package let id: URL
    package let name: String
    /// Unknown/unreadable sizes stay nil. Zero means a genuinely empty item.
    package let size: Int64?
    package let children: [SpaceLensNode]
    package let isProtected: Bool

    package init(
        id: URL, name: String, size: Int64?, children: [SpaceLensNode] = [],
        isProtected: Bool = false
    ) {
        self.id = id
        self.name = name
        self.size = size
        self.children = children
        self.isProtected = isProtected
    }

    /// Stable, descending size order at every level, with unknown sizes last.
    package func sortedBySize() -> SpaceLensNode {
        SpaceLensNode(
            id: id, name: name, size: size,
            children: children.map { $0.sortedBySize() }.sorted {
                switch ($0.size, $1.size) {
                case let (lhs?, rhs?) where lhs != rhs: return lhs > rhs
                case (_?, nil): return true
                case (nil, _?): return false
                default: return $0.id.absoluteString < $1.id.absoluteString
                }
            },
            isProtected: isProtected)
    }
}

package enum SpaceLensEvent: Equatable, Sendable {
    case progress(scannedBytes: Int64, items: Int)
    case finished(root: SpaceLensNode, unreadable: [URL])
}

package protocol SpaceLensService: AnyObject, Sendable {
    var availability: ModuleBackendAvailability { get }
    /// One stream per scan. Emit exactly one finished event on success, then finish.
    /// Cancellation/stream termination MUST cancel the underlying traversal, not only delivery.
    /// No scans, permission prompts or filesystem changes occur before this explicit request.
    func scan(_ scope: SpaceLensScope) -> AsyncThrowingStream<SpaceLensEvent, Error>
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
    case permissionRequired
    case scanEndedWithoutResult

    package var errorDescription: String? {
        switch self {
        case .unavailable: String(localized: "后端尚未接入")
        case .permissionRequired: String(localized: "扫描需要权限，请先按后端说明完成授权。")
        case .scanEndedWithoutResult: String(localized: "扫描已结束，但后端未返回结果。")
        }
    }
}
