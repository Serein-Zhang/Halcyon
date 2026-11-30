import Foundation

package enum SweepScope: Equatable, Sendable {
    case startupVolume
    case folder(URL)
}

package struct SweepUsage: Equatable, Sendable {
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

package enum SweepCategory: String, CaseIterable, Sendable {
    case cache, log, application, applicationData, developerArtifact, download, largeFile, other
}

package enum SweepSafety: Sendable {
    case safe, resetsApplicationState, protectedReadOnly
}

package struct SweepOwner: Equatable, Sendable {
    package let identifier: String
    package let name: String
    package let applicationURL: URL?

    init(identifier: String, name: String, applicationURL: URL? = nil) {
        self.identifier = identifier
        self.name = name
        self.applicationURL = applicationURL
    }
}

package struct SweepNode: Identifiable, Equatable, Sendable {
    package enum ID: Hashable, Sendable {
        case item(URL)
        case aggregate(parent: URL)
    }

    package enum Kind: Sendable {
        case folder, file, symbolicLink, package, aggregate, unavailable
    }

    package let id: ID
    package let name: String
    package let kind: Kind
    /// nil means no size was readable; partial totals are lower bounds.
    package let usage: SweepUsage?
    package let isComplete: Bool
    package let itemCount: Int
    package let children: [SweepNode]
    package let owner: SweepOwner?
    package let category: SweepCategory
    package let safety: SweepSafety

    package var url: URL? {
        if case .item(let url) = id { return url }
        return nil
    }

    package var canClean: Bool { url != nil && isComplete && safety != .protectedReadOnly }

    package init(
        id: ID, name: String, kind: Kind = .file, usage: SweepUsage?, isComplete: Bool = true,
        itemCount: Int = 1, children: [SweepNode] = [], owner: SweepOwner? = nil,
        category: SweepCategory = .other, safety: SweepSafety = .protectedReadOnly
    ) {
        self.id = id
        self.name = name
        self.kind = kind
        self.usage = usage
        self.isComplete = isComplete
        self.itemCount = itemCount
        self.children = children
        self.owner = owner
        self.category = category
        self.safety = safety
    }
}

package struct SweepScanProgress: Equatable, Sendable {
    package let usage: SweepUsage
    package let items: Int

    package init(usage: SweepUsage, items: Int) {
        self.usage = usage
        self.items = items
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
    case undoUnavailable
    case partialRemoval(recoveryLocation: URL?)
    case recoveryRequired(location: URL)
    case scanEndedWithoutResult
}
