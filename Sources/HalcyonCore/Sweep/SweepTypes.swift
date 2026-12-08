import Foundation
import HalcyonPlatform

package typealias SweepScope = HalcyonPlatform.SweepScope
package typealias SweepNode = HalcyonPlatform.SweepNode
package typealias SweepUsage = HalcyonPlatform.SweepUsage
package typealias SweepOwner = HalcyonPlatform.SweepOwner
package typealias SweepCategory = HalcyonPlatform.SweepCategory
package typealias SweepSafety = HalcyonPlatform.SweepSafety
package typealias SweepProtectionReason = HalcyonPlatform.SweepProtectionReason
package typealias SweepScanProgress = HalcyonPlatform.SweepScanProgress
package typealias SweepScanCoverage = HalcyonPlatform.SweepScanCoverage
package typealias SweepFailure = HalcyonPlatform.SweepFailure
package typealias SweepInventory = HalcyonPlatform.SweepInventory
package typealias SweepCandidate = HalcyonPlatform.SweepCandidate

package struct SweepScanResult: Equatable, Sendable {
    package let id: UUID
    package let root: SweepNode
    package let coverage: SweepScanCoverage

    package init(id: UUID, root: SweepNode, coverage: SweepScanCoverage) {
        self.id = id
        self.root = root
        self.coverage = coverage
    }
}

package enum SweepScanEvent: Equatable, Sendable {
    case progress(SweepScanProgress)
    case finished(SweepScanResult)
}

package struct SweepSelection: Sendable {
    package let scanID: UUID
    package let paths: Set<URL>
    /// Scan-time estimate for the selected roots, not authorization or a live total.
    package let usage: SweepUsage
    /// Number of selected roots, for selection and batch progress.
    package let count: Int
    /// Refreshing a branch must not retarget a selection to a replacement object.
    let registryRevision: UInt64

    init(scanID: UUID, paths: Set<URL>, usage: SweepUsage, registryRevision: UInt64 = 0) {
        self.scanID = scanID
        self.paths = paths
        self.usage = usage
        count = paths.count
        self.registryRevision = registryRevision
    }
}

/// A single-use authorization for a live snapshot of the selected roots and their descendants.
package struct SweepConfirmation: Sendable {
    let id: UUID
    /// Counts directory entries, including each selected root and each hard-link name.
    package let itemCount: Int
    /// Allocated and logical bytes, with multiply linked files counted once across all roots.
    package let usage: SweepUsage

    init(id: UUID, itemCount: Int = 0, usage: SweepUsage = SweepUsage(allocated: 0, logical: 0)) {
        self.id = id
        self.itemCount = itemCount
        self.usage = usage
    }
}

package enum SweepCleanupMethod: Sendable {
    case trash
    case direct(SweepConfirmation)
}

package struct SweepUndoReceipt: Sendable, Equatable {
    let id: UUID

    init(id: UUID) {
        self.id = id
    }
}

package struct SweepBatchProgress: Equatable, Sendable {
    package let completed: Int
    package let total: Int

    init(completed: Int, total: Int) {
        self.completed = completed
        self.total = total
    }
}

package enum SweepItemOutcome: Equatable, Sendable {
    case trashed
    case deleted
    case restored
    case failed(SweepFailure)
    case notStarted
}

package struct SweepBatchItemResult: Equatable, Sendable {
    package let url: URL
    package let outcome: SweepItemOutcome
    /// Entries removed from a selected tree before direct deletion stopped; nil means none or unknown.
    package let partialDeletedCount: Int?
    /// A successful system Trash move with no safe in-app restore on this volume.
    package let canRestoreInFinderOnly: Bool

    init(
        url: URL, outcome: SweepItemOutcome, canRestoreInFinderOnly: Bool = false,
        partialDeletedCount: Int? = nil
    ) {
        self.url = url
        self.outcome = outcome
        self.canRestoreInFinderOnly = canRestoreInFinderOnly
        self.partialDeletedCount = partialDeletedCount
    }
}

package struct SweepBatchResult: Equatable, Sendable {
    package let items: [SweepBatchItemResult]
    package let undoReceipt: SweepUndoReceipt?
    package var trashAccessDeniedLocations: [URL] {
        items.compactMap { item in
            guard case .failed(.trashAccessDenied(let location)) = item.outcome else { return nil }
            return location
        }
    }

    init(items: [SweepBatchItemResult], undoReceipt: SweepUndoReceipt?) {
        self.items = items
        self.undoReceipt = undoReceipt
    }
}

extension SweepFailure {
    package var userMessage: String {
        switch self {
        case .invalidScope:
            String(localized: "所选位置无法扫描。")
        case .fileSystem(let code) where code == EROFS:
            String(localized: "此项目所在的卷为只读，无法完成此操作。")
        case .fileSystem(let code):
            String(localized: "文件操作失败（错误代码：\(code)）。")
        case .permissionDenied:
            String(localized: "没有权限访问此位置。")
        case .trashAccessDenied:
            String(localized: "macOS 阻止清晏读取废纸篓，项目未恢复。")
        case .notScanned:
            String(localized: "项目不在最近一次扫描结果中，请重新扫描。")
        case .changedSinceScan:
            String(localized: "项目自扫描后已发生变化，请重新扫描。")
        case .protectedLocation:
            String(localized: "不能清理受保护的位置。")
        case .emptySelection:
            String(localized: "请先选择要清理的项目。")
        case .overlappingSelection:
            String(localized: "不能同时选择彼此包含的项目。")
        case .selectionTooLarge:
            String(localized: "一次最多可选择 1024 个项目。")
        case .invalidConfirmation:
            String(localized: "直接删除确认已失效，请重新确认。")
        case .busy:
            String(localized: "另一项扫描、清理或恢复操作正在进行。")
        case .trashUnavailable:
            String(localized: "此磁盘没有可用的废纸篓，无法移入废纸篓。")
        case .destinationOccupied:
            String(localized: "原位置已被其他项目占用，无法恢复。")
        case .trashItemGone:
            String(localized: "这些项目已不在废纸篓中，可能已被清空，无法撤销。")
        case .undoUnavailable:
            String(localized: "恢复凭据已失效或已使用。")
        case .partialRemoval(let recoveryLocation):
            if let recoveryLocation {
                String(localized: "清理只完成了一部分，剩余项目位于：\(recoveryLocation.path)")
            } else {
                String(localized: "清理只完成了一部分，部分数据可能已无法恢复。")
            }
        case .recoveryRequired(let location):
            String(localized: "无法完成恢复，剩余项目保留在：\(location.path)")
        case .scanEndedWithoutResult:
            String(localized: "扫描结束但没有返回结果，请重新扫描。")
        }
    }
}

/// 一次垃圾扫描的结果。`id` 只用于这次结果的 `prepareSelection(scanID:paths:)`。
package struct SweepJunkScanResult: Equatable, Sendable {
    package let id: UUID
    package let report: SweepJunkReport

    package init(id: UUID, report: SweepJunkReport) {
        self.id = id
        self.report = report
    }
}

package enum SweepJunkScanEvent: Equatable, Sendable {
    case progress(SweepJunkProgress)
    case finished(SweepJunkScanResult)
}
