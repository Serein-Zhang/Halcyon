import Foundation
import HalcyonCore
import SwiftUI

@MainActor
final class SweepViewModel: ObservableObject {
    enum Phase {
        case idle, scanning
        case finished(SweepScanResult)
        case cancelled
        case failed(String)
    }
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
        /// App data the scanner only allows to go to the Trash; it rules out direct deletion.
        let isTrashOnly: Bool
    }
    /// What the direct-deletion sheet states. Each figure it shows comes from exactly one property
    /// here, so its source can change without touching the sheet.
    struct DirectDeletionPrompt {
        static let listedItemLimit = 5

        let selection: SweepSelection
        let confirmation: SweepConfirmation
        let items: [SelectedItem]

        /// The service recounted the selected roots when it issued the confirmation. A count of
        /// zero means it did not: every real recount includes at least the roots themselves.
        private var hasLiveRecount: Bool { confirmation.itemCount > 0 }
        /// 数量：how many items the deletion removes, as counted when the confirmation was issued.
        var count: Int { hasLiveRecount ? confirmation.itemCount : selection.count }
        /// 总大小：the allocated size the deletion frees, as counted when the confirmation was issued.
        var allocatedBytes: Int64 {
            hasLiveRecount ? confirmation.usage.allocated : selection.usage.allocated
        }
        /// False when no selected item had a readable size, so 总大小 shows 「—」 instead of 0.
        var isSizeKnown: Bool { hasLiveRecount || items.contains { $0.usage != nil } }
        /// 另外 N 个所选根：selected roots not listed by name. Counts what the user picked, never
        /// the files inside those folders.
        var unlistedRootCount: Int { max(0, items.count - Self.listedItemLimit) }
        var listedItems: ArraySlice<SelectedItem> { items.prefix(Self.listedItemLimit) }
        /// The total is a lower bound when any selected item was only partly read.
        var isSizeLowerBound: Bool { items.contains { $0.usage == nil || !$0.isComplete } }
    }
    struct SelectionSummary: Equatable {
        let count: Int
        let allocated: Int64
        let isLowerBound: Bool
        let resetsStateCount: Int
        /// Selected items that may only be moved to the Trash.
        let trashOnlyCount: Int
    }
    /// What the page shows while a scan runs. It never grants selection: only a finished scan
    /// has cleanable candidates.
    struct ScanPreview {
        let root: SweepNode
        /// When an earlier scan measured these sizes; nil while they come from the scan in progress.
        let cachedAt: Date?
        /// Increases whenever `root` is replaced, so views can skip work for an unchanged preview.
        let generation: Int
    }
    enum NodeSelectionState: Equatable {
        case selectable, selected, coveredByAncestor, removed, limitReached
        case unavailable(Unavailability)
    }
    /// `preview`: the item belongs to a scan preview, which never grants selection.
    enum Unavailability: Equatable { case aggregate, incomplete, protected, preview }

    static let selectionLimit = 1024
    /// A live preview is redrawn at most this often; the counters above it update with every event.
    static let livePreviewInterval = Duration.seconds(1)

    @Published private(set) var phase: Phase = .idle
    @Published private(set) var scanProgress: SweepScanProgress?
    @Published private(set) var scanPreview: ScanPreview?
    @Published private(set) var scanScope: SweepScope?
    /// When the current or last scan started; drives the elapsed time while scanning.
    @Published private(set) var scanStartedAt: Date?
    /// When the shown result was produced.
    @Published private(set) var resultDate: Date?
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
    private var lastLivePreviewAt: ContinuousClock.Instant?
    private let now: () -> ContinuousClock.Instant

    init(now: @escaping () -> ContinuousClock.Instant = { ContinuousClock.now }) {
        self.now = now
    }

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
    /// Whether the scan preview shows sizes restored from an earlier scan.
    var isShowingCachedPreview: Bool { scanPreview?.cachedAt != nil }
    var selectionSummary: SelectionSummary {
        let allocated = selectedItems.reduce(Int64(0)) { total, item in
            let (sum, overflow) = total.addingReportingOverflow(item.usage?.allocated ?? 0)
            return overflow ? .max : sum
        }
        return SelectionSummary(
            count: selectedItems.count,
            allocated: allocated,
            isLowerBound: selectedItems.contains { !$0.isComplete || $0.usage == nil },
            resetsStateCount: selectedItems.filter { $0.safety == .resetsApplicationState }.count,
            trashOnlyCount: selectedItems.filter(\.isTrashOnly).count)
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
    /// Direct deletion is never offered for a selection that holds Trash-only app data.
    var canDeleteDirectly: Bool {
        canCleanSelection && !selectedItems.contains(where: \.isTrashOnly)
    }
    var canCancelBatch: Bool { activeBatch != nil }

    @discardableResult
    func start(_ scope: SweepScope, service: any SweepService) -> Task<Void, Never> {
        guard !isOperating, pendingDirectDeletion == nil else { return Task {} }
        cancelScan()
        let id = UUID()
        requestID = id
        scanProgress = nil
        scanPreview = nil
        lastLivePreviewAt = nil
        scanScope = scope
        scanStartedAt = Date()
        resultDate = nil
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
                        updatePreview(with: progress)
                    case .finished(let result):
                        scanPreview = nil
                        resultDate = Date()
                        phase = .finished(result)
                        return
                    }
                }
                try Task.checkCancellation()
                if requestID == id {
                    scanPreview = nil
                    phase = .failed(SweepFailure.scanEndedWithoutResult.userMessage)
                }
            } catch {
                guard requestID == id else { return }
                scanPreview = nil
                phase =
                    Task.isCancelled || error is CancellationError
                    ? .cancelled : .failed(userMessage(for: error))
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
        scanPreview = nil
        if wasScanning { phase = .cancelled }
    }

    /// A preview restored from an earlier scan stays until this scan finishes: it already shows the
    /// whole tree, which the scan in progress only reaches at its end. Live previews are throttled.
    private func updatePreview(with progress: SweepScanProgress) {
        guard let root = progress.partialRoot else { return }
        let generation = (scanPreview?.generation ?? 0) + 1
        if let cachedAt = progress.cachedAt {
            scanPreview = ScanPreview(root: root, cachedAt: cachedAt, generation: generation)
            return
        }
        guard scanPreview?.cachedAt == nil else { return }
        let instant = now()
        if let last = lastLivePreviewAt, last.duration(to: instant) < Self.livePreviewInterval {
            return
        }
        lastLivePreviewAt = instant
        scanPreview = ScanPreview(root: root, cachedAt: nil, generation: generation)
    }

    func drill(into node: SweepNode) {
        guard !isBusy, node.isDrillable, currentNode?.children.contains(node) == true else {
            return
        }
        path.append(node)
    }
    /// Returns the folder that was left, so the map can point back at it.
    @discardableResult
    func goBack() -> SweepNode.ID? {
        guard !isBusy, let left = path.popLast() else { return nil }
        return left.id
    }
    /// Jumps to a breadcrumb (-1 is the scan root) and returns the item on that level which leads
    /// to where the user was, so the map can point back at it.
    @discardableResult
    func go(toDepth depth: Int) -> SweepNode.ID? {
        guard !isBusy else { return nil }
        let target = max(-1, depth)
        guard target + 1 < path.count else { return nil }
        let left = path[target + 1].id
        path = Array(path.prefix(target + 1))
        return left
    }

    func selectionState(for node: SweepNode) -> NodeSelectionState {
        guard scanResult != nil else { return .unavailable(.preview) }
        guard let url = node.url else { return .unavailable(.aggregate) }
        if isRemoved(url) { return .removed }
        if node.safety == .protectedReadOnly { return .unavailable(.protected) }
        if !node.isComplete { return .unavailable(.incomplete) }
        if !node.canClean { return .unavailable(.protected) }
        if selectedPaths.contains(url) { return .selected }
        if selectedPaths.contains(where: { Self.isAncestor($0, of: url) }) {
            return .coveredByAncestor
        }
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
                !selectedPaths.contains(where: { Self.isAncestor($0, of: url) })
            else { return }
            let descendants = selectedPaths.filter { Self.isAncestor(url, of: $0) }
            selectedPaths.subtract(descendants)
            selectedItems.removeAll { descendants.contains($0.id) }
            if !selectedPaths.contains(url) {
                selectedPaths.insert(url)
                selectedItems.append(Self.selectedItem(node, url: url))
            }
        } else {
            deselect(url)
        }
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
        guard canDeleteDirectly, let result = scanResult else { return }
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
                await execute(
                    try service.clean(pending.selection, using: .direct(pending.confirmation)))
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
    private func userMessage(for error: Error) -> String {
        (error as? SweepFailure)?.userMessage ?? error.localizedDescription
    }
    private static func isAncestor(_ ancestor: URL, of descendant: URL) -> Bool {
        let a = ancestor.standardizedFileURL.path
        let d = descendant.standardizedFileURL.path
        return d.hasPrefix(a.hasSuffix("/") ? a : a + "/")
    }
    private static func selectedItem(_ node: SweepNode, url: URL) -> SelectedItem {
        SelectedItem(
            id: url, name: node.displayName, usage: node.usage, isComplete: node.isComplete,
            safety: node.safety, category: node.category, owner: node.owner,
            isTrashOnly: node.isTrashOnly)
    }
    deinit { scanTask?.cancel() }
}
