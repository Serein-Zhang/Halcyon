import Foundation
import HalcyonCore
import SwiftUI

@MainActor
final class SweepViewModel: ObservableObject {
    enum Phase { case idle, scanning, finished(SweepScanResult), cancelled, failed(String) }
    enum ExplorerMode: String, CaseIterable, Hashable { case space, owner, category }
    enum BatchKind: Equatable { case trash, direct, undo }
    struct TrashRecoverySummary: Equatable {
        let trashedItemCount: Int
        let finderOnlyRestoreCount: Int

        var allTrashedItemsRequireFinderRestore: Bool {
            trashedItemCount > 0 && finderOnlyRestoreCount == trashedItemCount
        }
    }

    struct SelectedItem: Identifiable, Equatable {
        let id: URL
        let name: String
        let usage: SweepUsage?
        let isComplete: Bool
        let safety: SweepSafety
        let category: SweepCategory
        let owner: SweepOwner?
    }
    struct DirectDeletionPrompt {
        let selection: SweepSelection
        let confirmation: SweepConfirmation
        let items: [SelectedItem]
        var count: Int { selection.count }
        var allocatedBytes: Int64 { selection.usage.allocated }
    }
    struct SelectionSummary: Equatable {
        let count: Int
        let allocated: Int64
        let isLowerBound: Bool
        let resetsStateCount: Int
    }
    enum NodeSelectionState: Equatable {
        case selectable, selected, coveredByAncestor, removed, limitReached
        case unavailable(Unavailability)
    }
    enum Unavailability: Equatable { case aggregate, incomplete, protected }

    static let selectionLimit = 1024

    @Published private(set) var phase: Phase = .idle
    @Published private(set) var scanProgress: SweepScanProgress?
    @Published private(set) var scanScope: SweepScope?
    @Published private(set) var selectedPaths: Set<URL> = []
    @Published private(set) var selectedItems: [SelectedItem] = []
    @Published private(set) var path: [SweepNode] = []
    @Published private(set) var removedPaths: Set<URL> = []
    @Published private(set) var lastBatchKind: BatchKind?
    @Published private(set) var lastBatchItems: [URL: SelectedItem] = [:]
    @Published var explorerMode: ExplorerMode = .space
    @Published private(set) var actionError: String?
    @Published private(set) var batchProgress: SweepBatchProgress?
    @Published private(set) var batchResult: SweepBatchResult?
    @Published private(set) var undoReceipt: SweepUndoReceipt?
    @Published private(set) var pendingDirectDeletion: DirectDeletionPrompt?
    @Published private(set) var isOperating = false

    private var scanTask: Task<Void, Never>?
    private var requestID: UUID?
    private var activeBatch: SweepBatch?

    var isScanning: Bool {
        if case .scanning = phase {
            return true
        }
        return false
    }
    var scanResult: SweepScanResult? {
        guard case .finished(let result) = phase else { return nil }
        return result
    }
    var currentNode: SweepNode? { path.last ?? scanResult?.root }
    var selectionSummary: SelectionSummary {
        let allocated = selectedItems.reduce(Int64(0)) { total, item in
            let (sum, overflow) = total.addingReportingOverflow(item.usage?.allocated ?? 0)
            return overflow ? .max : sum
        }
        return SelectionSummary(
            count: selectedItems.count,
            allocated: allocated,
            isLowerBound: selectedItems.contains { !$0.isComplete || $0.usage == nil },
            resetsStateCount: selectedItems.filter { $0.safety == .resetsApplicationState }.count)
    }
    var trashRecoverySummary: TrashRecoverySummary {
        let trashedItems = batchResult?.items.filter { $0.outcome == .trashed } ?? []
        return TrashRecoverySummary(
            trashedItemCount: trashedItems.count,
            finderOnlyRestoreCount: trashedItems.filter(\.canRestoreInFinderOnly).count)
    }
    var isBusy: Bool { isScanning || isOperating || pendingDirectDeletion != nil }
    var canStartScan: Bool { !isOperating && pendingDirectDeletion == nil }
    var canCleanSelection: Bool { !isBusy && scanResult != nil && !selectedPaths.isEmpty }
    var canCancelBatch: Bool { activeBatch != nil }

    @discardableResult
    func start(_ scope: SweepScope, service: any SweepService) -> Task<Void, Never> {
        guard !isOperating, pendingDirectDeletion == nil else { return Task {} }
        cancelScan()
        let id = UUID()
        requestID = id
        scanProgress = nil
        scanScope = scope
        selectedPaths = []
        selectedItems = []
        path = []
        removedPaths = []
        lastBatchKind = nil
        lastBatchItems = [:]
        actionError = nil
        batchProgress = nil
        batchResult = nil
        phase = .scanning

        let work = Task { [weak self] in
            guard let self else { return }
            defer {
                if requestID == id {
                    scanTask = nil
                    requestID = nil
                }
            }
            do {
                try Task.checkCancellation()
                guard service.availability == .ready else {
                    phase = .failed(service.availability.statusDetail)
                    return
                }
                for try await event in service.scan(scope) {
                    try Task.checkCancellation()
                    guard requestID == id else { return }
                    switch event {
                    case .progress(let progress):
                        scanProgress = progress
                    case .finished(let result):
                        phase = .finished(result)
                        return
                    }
                }
                try Task.checkCancellation()
                if requestID == id {
                    phase = .failed(SweepFailure.scanEndedWithoutResult.userMessage)
                }
            } catch {
                guard requestID == id else { return }
                phase = Task.isCancelled || error is CancellationError ? .cancelled : .failed(userMessage(for: error))
            }
        }
        scanTask = work
        return work
    }

    func cancelScan() {
        let wasScanning = isScanning
        requestID = nil
        scanTask?.cancel()
        scanTask = nil
        if wasScanning { phase = .cancelled }
    }

    func drill(into node: SweepNode) {
        guard !isBusy, node.isDrillable, currentNode?.children.contains(node) == true else { return }
        path.append(node)
    }
    func goBack() {
        guard !isBusy, !path.isEmpty else { return }
        path.removeLast()
    }
    func go(toDepth depth: Int) {
        guard !isBusy else { return }
        if depth < 0 {
            path = []
        } else if depth < path.count {
            path = Array(path.prefix(depth + 1))
        }
    }

    func selectionState(for node: SweepNode) -> NodeSelectionState {
        guard let url = node.url else { return .unavailable(.aggregate) }
        if isRemoved(url) { return .removed }
        if node.safety == .protectedReadOnly { return .unavailable(.protected) }
        if !node.isComplete { return .unavailable(.incomplete) }
        if !node.canClean { return .unavailable(.protected) }
        if selectedPaths.contains(url) { return .selected }
        if selectedPaths.contains(where: { Self.isAncestor($0, of: url) }) { return .coveredByAncestor }
        if selectedPaths.count >= Self.selectionLimit { return .limitReached }
        return .selectable
    }

    /// A trashed or deleted folder takes everything shown under it with it.
    func isRemoved(_ url: URL) -> Bool {
        removedPaths.contains(url) || removedPaths.contains { Self.isAncestor($0, of: url) }
    }

    func setSelected(_ selected: Bool, node: SweepNode) {
        guard !isBusy, let url = node.url, node.canClean, !isRemoved(url) else { return }
        if selected {
            guard selectedPaths.count < Self.selectionLimit,
                  !selectedPaths.contains(where: { Self.isAncestor($0, of: url) }) else { return }
            let descendants = selectedPaths.filter { Self.isAncestor(url, of: $0) }
            selectedPaths.subtract(descendants)
            selectedItems.removeAll { descendants.contains($0.id) }
            if !selectedPaths.contains(url) {
                selectedPaths.insert(url)
                selectedItems.append(Self.selectedItem(node, url: url))
            }
        } else { deselect(url) }
    }
    func setSelected(_ selected: Bool, nodes: [SweepNode]) {
        for node in nodes { setSelected(selected, node: node) }
    }
    func deselect(_ url: URL) {
        guard !isBusy else { return }
        selectedPaths.remove(url)
        selectedItems.removeAll { $0.id == url }
    }
    func clearSelection() {
        guard !isBusy else { return }
        selectedPaths = []
        selectedItems = []
    }
    func dismissBatchResult() {
        batchResult = nil
        lastBatchItems = [:]
    }

    func moveSelectionToTrash(using service: any SweepService) async {
        guard canCleanSelection, let result = scanResult else { return }
        let paths = selectedPaths
        isOperating = true
        actionError = nil
        batchResult = nil
        lastBatchKind = .trash
        lastBatchItems = Dictionary(uniqueKeysWithValues: selectedItems.map { ($0.id, $0) })
        defer { isOperating = false }
        do {
            let selection = try await service.prepareSelection(scanID: result.id, paths: paths)
            guard scanResult?.id == result.id else { return }
            await execute(try service.clean(selection, using: .trash))
        } catch {
            actionError = userMessage(for: error)
        }
    }
    func requestDirectDeletion(using service: any SweepService) async {
        guard canCleanSelection, let result = scanResult else { return }
        let paths = selectedPaths
        isOperating = true
        actionError = nil
        defer { isOperating = false }
        do {
            let selection = try await service.prepareSelection(scanID: result.id, paths: paths)
            guard scanResult?.id == result.id else { return }
            let confirmation = try await service.prepareDirectDeletion(selection)
            guard scanResult?.id == result.id else { return }
            pendingDirectDeletion = DirectDeletionPrompt(
                selection: selection, confirmation: confirmation, items: selectedItems)
        } catch {
            actionError = userMessage(for: error)
        }
    }
    func dismissDirectDeletion() { pendingDirectDeletion = nil }
    @discardableResult
    func confirmDirectDeletion(using service: any SweepService) -> Task<Void, Never>? {
        guard !isOperating, let pending = pendingDirectDeletion else { return nil }
        pendingDirectDeletion = nil
        guard scanResult?.id == pending.selection.scanID else {
            actionError = SweepFailure.notScanned.userMessage
            return nil
        }
        isOperating = true
        actionError = nil
        batchResult = nil
        lastBatchKind = .direct
        lastBatchItems = Dictionary(uniqueKeysWithValues: pending.items.map { ($0.id, $0) })
        return Task { [weak self] in
            guard let self else { return }
            defer { isOperating = false }
            do {
                await execute(try service.clean(pending.selection, using: .direct(pending.confirmation)))
            } catch {
                actionError = userMessage(for: error)
            }
        }
    }
    func undo(using service: any SweepService) async {
        guard !isBusy, let receipt = undoReceipt else { return }
        isOperating = true
        actionError = nil
        batchResult = nil
        lastBatchKind = .undo
        defer { isOperating = false }
        do {
            await execute(try service.undo(receipt), restoring: true)
        } catch {
            actionError = userMessage(for: error)
        }
    }
    func cancelBatch() { activeBatch?.cancel() }

    private func execute(_ batch: SweepBatch, restoring: Bool = false) async {
        activeBatch = batch
        batchProgress = nil
        let progressStream = batch.progress
        let progressTask = Task { [weak self] in
            for await progress in progressStream {
                guard let self else { return }
                batchProgress = progress
            }
        }
        defer {
            progressTask.cancel()
            activeBatch = nil
        }
        do {
            let result = try await batch.result()
            batchResult = result
            if let receipt = result.undoReceipt {
                undoReceipt = receipt
            } else if restoring {
                undoReceipt = nil
            }
            for item in result.items {
                switch item.outcome {
                case .trashed, .deleted:
                    removedPaths.insert(item.url)
                case .restored:
                    removedPaths.remove(item.url)
                case .failed, .notStarted:
                    break
                }
            }
            selectedPaths = []
            selectedItems = []
        } catch {
            actionError = userMessage(for: error)
        }
    }
    private func userMessage(for error: Error) -> String { (error as? SweepFailure)?.userMessage ?? error.localizedDescription }
    private static func isAncestor(_ ancestor: URL, of descendant: URL) -> Bool {
        let a = ancestor.standardizedFileURL.path
        let d = descendant.standardizedFileURL.path
        return d.hasPrefix(a.hasSuffix("/") ? a : a + "/")
    }
    private static func selectedItem(_ node: SweepNode, url: URL) -> SelectedItem {
        SelectedItem(id: url, name: node.displayName, usage: node.usage, isComplete: node.isComplete,
                     safety: node.safety, category: node.category, owner: node.owner)
    }
    deinit { scanTask?.cancel() }
}
