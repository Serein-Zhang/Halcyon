import Foundation
import HalcyonCore
import HalcyonPlatform
import SwiftUI

/// 拂尘工作区。切换控件的样式与位置由 `SweepView` 决定；
/// 「缓存与残留」由 `SweepJunkWorkspace` 负责，「磁盘图谱」由 `SweepExplorer` 负责，
/// 「副本比对」由 `SweepDuplicatesWorkspace` 负责，「应用负载」由 `SweepBoostWorkspace` 负责。
/// 原始值写入偏好设置，`browse` 沿用旧名以保留用户上次停留的工作区。
enum SweepWorkspace: String, CaseIterable, Hashable {
    case junk, browse, duplicates, boost

    /// 需要先有扫描结果的工作区；其余工作区不依赖磁盘扫描。
    var usesScanResult: Bool {
        switch self {
        case .browse, .duplicates: true
        case .junk, .boost: false
        }
    }
}

/// 工作区发起的一次移入废纸篓的结果。
struct SweepWorkspaceOutcome: Equatable {
    let trashedCount: Int
    let failedCount: Int
    /// 未能进入本次批次的项目（已移除、不可清理或超出单次上限）。
    let skippedCount: Int
    /// 成功移入废纸篓的项目的分配大小合计。
    let reclaimedBytes: Int64
    let errorMessage: String?
    /// 本次批次的撤销凭据；只有它仍是拂尘最近一次批次时才能撤销。
    let undoReceipt: SweepUndoReceipt?
    /// 撤销时因废纸篓访问权限而未能恢复的来源位置。
    var trashAccessDeniedLocations: [URL] = []
}

/// 缓存与残留、副本比对与应用负载的状态，挂在 `SweepViewModel.features` 上，切换工作区时不丢失。
@MainActor
final class SweepFeaturesModel: ObservableObject {
    // MARK: 缓存与残留

    let junk = SweepJunkModel()

    // MARK: 应用负载

    /// 只在用户打开或刷新「应用负载」时测量，离开时停止，不在后台持续采样。
    let boost = SweepBoostModel()

    // MARK: 副本比对

    enum DuplicatePhase: Equatable {
        case idle
        case scanning(SweepDuplicateProgress)
        case finished
        case cancelled
        case failed(String)
        case cleaning
    }

    @Published var duplicatePhase: DuplicatePhase = .idle
    @Published var duplicateOptions = SweepDuplicateOptions()
    @Published var duplicateReport: SweepDuplicateReport?
    @Published var duplicateSelection: SweepDuplicateSelection?
    /// `duplicateReport` 所属的扫描结果；新的扫描结果会清空副本比对状态。
    @Published var duplicateResultID: UUID?
    @Published var duplicateOutcome: SweepWorkspaceOutcome?
    var duplicateTask: Task<Void, Never>?
    /// 每次开始或取消重复扫描都加一；后台任务回写前核对，旧扫描不会覆盖新扫描的状态。
    var duplicateGeneration = 0

    init() {}

    deinit {
        duplicateTask?.cancel()
    }
}

extension SweepFeaturesModel {
    /// 拂尘一次批次最多处理的项目数，与清理服务的上限一致。
    static var batchLimit: Int { SweepViewModel.selectionLimit }

    /// 把 `nodes` 作为一次独立批次移入废纸篓，走拂尘已有的清理流程（同样的安全复核、
    /// 撤销记录与已移除标记）。用户在「磁盘图谱」里已放进清理篮的项目先暂存、批次结束后放回，
    /// 不会被一起清理。超出 `batchLimit` 的部分不进入本次批次，计入 `skippedCount`。
    func moveToTrash(
        _ nodes: [SweepNode], model: SweepViewModel, service: any SweepService
    ) async -> SweepWorkspaceOutcome? {
        guard !model.isBusy, model.scanResult != nil else { return nil }
        let eligible = nodes.filter { model.selectionState(for: $0) != .removed && $0.canClean }
        let batch = Array(eligible.prefix(Self.batchLimit))
        let stashed = model.selectedItems
        model.clearSelection()
        model.setSelected(true, nodes: batch)
        let selected = model.selectedPaths
        let skipped = nodes.count - selected.count
        guard !selected.isEmpty else {
            restore(stashed, into: model)
            return SweepWorkspaceOutcome(
                trashedCount: 0, failedCount: 0, skippedCount: skipped, reclaimedBytes: 0,
                errorMessage: nil, undoReceipt: nil)
        }
        let sizes = Dictionary(
            batch.compactMap { node in node.url.map { ($0, node.usage?.allocated ?? 0) } },
            uniquingKeysWith: { first, _ in first })

        await model.moveSelectionToTrash(using: service)

        var trashed = 0
        var failed = 0
        var reclaimed: Int64 = 0
        var receipt: SweepUndoReceipt?
        if let result = model.batchResult, model.lastBatchKind == .trash {
            receipt = result.undoReceipt
            for item in result.items where selected.contains(item.url) {
                switch item.outcome {
                case .trashed, .deleted:
                    trashed += 1
                    let (sum, overflow) = reclaimed.addingReportingOverflow(sizes[item.url] ?? 0)
                    reclaimed = overflow ? .max : sum
                case .failed, .notStarted:
                    failed += 1
                case .restored:
                    break
                }
            }
        }
        // 批次开始前出错时清理篮里仍是本次的项目，先清掉再放回用户原来的选择。
        model.clearSelection()
        restore(stashed, into: model)
        return SweepWorkspaceOutcome(
            trashedCount: trashed, failedCount: failed, skippedCount: skipped,
            reclaimedBytes: reclaimed, errorMessage: model.actionError, undoReceipt: receipt)
    }

    /// 本工作区的批次仍是拂尘最近一次可撤销的批次时为真。
    func canUndo(_ outcome: SweepWorkspaceOutcome?, model: SweepViewModel) -> Bool {
        guard let outcome, let receipt = outcome.undoReceipt else { return false }
        return model.undoReceipt == receipt && !model.isBusy
            && model.allowsAppUndo(afterDeniedLocations: outcome.trashAccessDeniedLocations)
            && !model.trashRecoverySummary.allTrashedItemsRequireFinderRestore
    }

    /// 撤销本工作区最近一次批次。全部恢复时返回 nil；有项目没能恢复时返回保留了失败信息
    /// 与剩余撤销凭据的结果，供界面继续显示并重试。未能开始撤销时原样返回 `outcome`。
    func undo(
        _ outcome: SweepWorkspaceOutcome?, model: SweepViewModel, service: any SweepService
    ) async -> SweepWorkspaceOutcome? {
        guard let outcome, canUndo(outcome, model: model) else { return outcome }
        let stashed = model.selectedItems
        await model.undo(using: service)
        if model.selectedItems.isEmpty { restore(stashed, into: model) }
        guard model.lastBatchKind == .undo else { return outcome }
        let items = model.batchResult?.items ?? []
        let unrestored = items.filter { $0.outcome != .restored }.count
        if model.actionError == nil, unrestored == 0, model.batchResult != nil { return nil }
        let trashAccessDeniedLocations =
            model.batchResult?.trashAccessDeniedLocations ?? []
        let allUnrestoredItemsAreTrashAccessDenied =
            unrestored > 0 && trashAccessDeniedLocations.count == unrestored
        return SweepWorkspaceOutcome(
            trashedCount: unrestored, failedCount: unrestored, skippedCount: 0,
            reclaimedBytes: outcome.reclaimedBytes,
            errorMessage: model.actionError
                ?? (allUnrestoredItemsAreTrashAccessDenied
                    ? nil
                    : String(localized: "部分项目没能恢复，可以再试一次撤销，或在废纸篓中手动放回。")),
            undoReceipt: model.undoReceipt,
            trashAccessDeniedLocations: trashAccessDeniedLocations)
    }

    private func restore(_ items: [SweepViewModel.SelectedItem], into model: SweepViewModel) {
        guard model.scanResult != nil, !items.isEmpty else { return }
        model.setSelected(
            true,
            nodes: items.map { item in
                SweepNode(
                    id: .item(item.id), name: item.name, kind: .file, usage: item.usage,
                    isComplete: item.isComplete, owner: item.owner, category: item.category,
                    safety: item.safety, isTrashOnly: item.isTrashOnly)
            })
    }
}
