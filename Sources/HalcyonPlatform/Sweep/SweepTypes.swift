import Foundation

package enum SweepScope: Equatable, Sendable {
    case startupVolume
    case folder(URL)
}

package struct SweepUsage: Equatable, Sendable, Codable {
    package var allocated: Int64
    package var logical: Int64

    package init(allocated: Int64, logical: Int64) {
        self.allocated = max(0, allocated)
        self.logical = max(0, logical)
    }

    static let zero = Self(allocated: 0, logical: 0)

    mutating func add(_ other: Self) {
        let allocatedSum = allocated.addingReportingOverflow(max(0, other.allocated))
        let logicalSum = logical.addingReportingOverflow(max(0, other.logical))
        allocated = allocatedSum.overflow ? .max : max(0, allocatedSum.partialValue)
        logical = logicalSum.overflow ? .max : max(0, logicalSum.partialValue)
    }
}

package enum SweepCategory: String, CaseIterable, Sendable, Codable {
    case cache, log, application, applicationData, developerArtifact, download, largeFile, other
}

package enum SweepSafety: Sendable, Codable {
    case safe, resetsApplicationState, protectedReadOnly
}

package enum SweepProtectionReason: String, Sendable, Codable {
    case runningApplication
}

package struct SweepOwner: Equatable, Sendable, Codable {
    package let identifier: String
    package let name: String
    package let applicationURL: URL?

    init(identifier: String, name: String, applicationURL: URL? = nil) {
        self.identifier = identifier
        self.name = name
        self.applicationURL = applicationURL
    }
}

package struct SweepNode: Identifiable, Equatable, Sendable, Codable {
    package enum ID: Hashable, Sendable, Codable {
        case item(URL)
        case aggregate(parent: URL)
    }

    package enum Kind: Sendable, Codable {
        case folder, file, symbolicLink, package, aggregate, unavailable
    }

    package let id: ID
    package let name: String
    package let kind: Kind
    /// nil means no size was readable; partial totals are lower bounds.
    package let usage: SweepUsage?
    package let isComplete: Bool
    package let itemCount: Int
    /// 只对 `.aggregate` 节点有意义：被合并进来的直接条目（同级项）个数；`nil` 表示未知（例如旧缓存）。
    package let directItemCount: Int?
    package let children: [SweepNode]
    package let owner: SweepOwner?
    package let category: SweepCategory
    package let safety: SweepSafety
    /// A selectable item with this flag can only be moved to the system Trash.
    package let isTrashOnly: Bool
    package let protectionReason: SweepProtectionReason?

    package var url: URL? {
        if case .item(let url) = id { return url }
        return nil
    }

    package var canClean: Bool { url != nil && isComplete && safety != .protectedReadOnly }

    package init(
        id: ID, name: String, kind: Kind = .file, usage: SweepUsage?, isComplete: Bool = true,
        itemCount: Int = 1, directItemCount: Int? = nil, children: [SweepNode] = [], owner: SweepOwner? = nil,
        category: SweepCategory = .other, safety: SweepSafety = .protectedReadOnly,
        isTrashOnly: Bool = false, protectionReason: SweepProtectionReason? = nil
    ) {
        self.id = id
        self.name = name
        self.kind = kind
        self.usage = usage
        self.isComplete = isComplete
        self.itemCount = itemCount
        self.directItemCount = directItemCount
        self.children = children
        self.owner = owner
        self.category = category
        self.safety = safety
        self.isTrashOnly = isTrashOnly
        self.protectionReason = protectionReason
    }
}

package enum SweepScanStage: Equatable, Sendable {
    case shallow
    case deep
}

package struct SweepScanProgress: Equatable, Sendable {
    package let usage: SweepUsage
    package let items: Int
    /// Presentation only. Neither a provisional tree nor one restored from disk grants selection.
    package let partialRoot: SweepNode?
    package let cachedAt: Date?
    package let currentPath: String?
    package let stage: SweepScanStage

    package init(usage: SweepUsage, items: Int, partialRoot: SweepNode? = nil,
                 cachedAt: Date? = nil, currentPath: String? = nil, stage: SweepScanStage = .deep) {
        self.usage = usage
        self.items = items
        self.partialRoot = partialRoot
        self.cachedAt = cachedAt
        self.currentPath = currentPath
        self.stage = stage
    }
}

package struct SweepScanCoverage: Equatable, Sendable {
    package let permissionDenied: Int
    package let otherUnreadable: Int
    package let skippedMounts: Int
    /// At most 64 examples. Counts above are not capped.
    package let unreadableExamples: [URL]
    /// No public API reports whether the process has Full Disk Access. This is observed coverage.
    package var isPermissionLimited: Bool { permissionDenied > 0 }

    package init(
        permissionDenied: Int = 0, otherUnreadable: Int = 0, skippedMounts: Int = 0,
        unreadableExamples: [URL] = []
    ) {
        self.permissionDenied = permissionDenied
        self.otherUnreadable = otherUnreadable
        self.skippedMounts = skippedMounts
        self.unreadableExamples = unreadableExamples
    }
}

package enum SweepFailure: Error, Equatable, Sendable {
    case invalidScope
    case fileSystem(code: Int32)
    case permissionDenied
    case notScanned
    case changedSinceScan
    case protectedLocation
    case emptySelection
    case overlappingSelection
    case selectionTooLarge
    case invalidConfirmation
    case busy
    case trashUnavailable
    case destinationOccupied
    case trashItemGone
    case trashAccessDenied(location: URL)
    case undoUnavailable
    case partialRemoval(recoveryLocation: URL?)
    case recoveryRequired(location: URL)
    case scanEndedWithoutResult
}
