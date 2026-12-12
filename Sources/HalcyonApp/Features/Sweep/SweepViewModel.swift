import Foundation
import HalcyonCore
import HalcyonPlatform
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
    @MainActor
    final class ExplorerSelection: ObservableObject {
        @Published var mode: ExplorerMode = .space
    }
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

    private struct Basket {
        var paths: Set<URL> = []
        var items: [SelectedItem] = []
        var keys: Set<String> = []
    }

    enum NodeSelectionState: Equatable {
        case selectable, selected, coveredByAncestor, removed, limitReached
        case unavailable(Unavailability)
    }
    /// `preview`: items in the in-progress tree are not selectable or cleanable.
    enum Unavailability: Equatable { case aggregate, incomplete, protected, preview }

    static let selectionLimit = 1024

    private static let workspaceDefaultsKey = "halcyon.sweep.workspace"
    private let fullDiskAccessProbe: @MainActor () -> Bool

    let groupingCache = SweepGroupingCache()
    /// 缓存与残留、副本比对的状态；类型与实现见 `SweepWorkspaces.swift`。
    private(set) var features = SweepFeaturesModel()
    /// 始终显示的工作区；切换工作区时各自状态保留在模型里。
    @Published var workspace: SweepWorkspace = .junk {
        didSet {
            UserDefaults.standard.set(workspace.rawValue, forKey: Self.workspaceDefaultsKey)
        }
    }

    init(
        fullDiskAccessProbe: @escaping @MainActor () -> Bool = { FullDiskAccessProbe.openError() == 0 }
    ) {
        self.fullDiskAccessProbe = fullDiskAccessProbe
        if let savedWorkspace = UserDefaults.standard.string(forKey: Self.workspaceDefaultsKey),
            let workspace = SweepWorkspace(rawValue: savedWorkspace)
        {
            self.workspace = workspace
        }
    }
    func allowsAppUndo(afterDeniedLocations locations: [URL]) -> Bool {
        SweepTrashRecoveryPolicy.allowsAppUndo(
            afterDeniedLocations: locations,
            fullDiskAccessProbe: fullDiskAccessProbe)
    }

    @Published private(set) var phase: Phase = .idle
    @Published private(set) var scanProgress: SweepScanProgress?
    @Published private(set) var scanRoot: SweepNode?
    @Published private(set) var scanRootCachedAt: Date?
    @Published private(set) var scanFocusURL: URL?
    @Published private(set) var scanScope: SweepScope?
    /// When the current or last scan started; drives the elapsed time while scanning.
    @Published private(set) var scanStartedAt: Date?
    /// When the shown result was produced.
    @Published private(set) var resultDate: Date?
    @Published private(set) var resultTreeRevision = 0
    @Published private var basket = Basket()
    var selectedPaths: Set<URL> { basket.paths }
    var selectedItems: [SelectedItem] { basket.items }
    @Published private(set) var path: [SweepNode] = []
    enum ExpansionErrorKind: Equatable {
        case unsupported
        case unknown
    }
    @Published private(set) var expansionErrorKind: ExpansionErrorKind?
    @Published private(set) var expansionFailure: SweepFailure?
    var expansionError: String? {
        if let expansionErrorKind {
            switch expansionErrorKind {
            case .unsupported:
                return String(localized: "当前扫描服务不支持展开此文件夹。")
            case .unknown:
                return String(localized: "未能读取这个文件夹。")
            }
        }
        return expansionFailure?.userMessage
    }
    @Published private var expansionTarget: SweepNode.ID?
    @Published private(set) var removedPaths: Set<URL> = []
    @Published private(set) var lastBatchKind: BatchKind?
    @Published private(set) var lastBatchItems: [URL: SelectedItem] = [:]
    let explorerSelection = ExplorerSelection()
    var explorerMode: ExplorerMode {
        get { explorerSelection.mode }
        set { explorerSelection.mode = newValue }
    }
    @Published private(set) var actionError: String?
    @Published private(set) var batchProgress: SweepBatchProgress?
    @Published private(set) var batchResult: SweepBatchResult?
    @Published private(set) var undoReceipt: SweepUndoReceipt?
    @Published private(set) var pendingDirectDeletion: DirectDeletionPrompt?
    @Published private(set) var isOperating = false {
        didSet {
            if !isOperating, discardsScanAfterBatch { discardSession() }
        }
    }

    private var scanTask: Task<Void, Never>?
    private var expansionTask: Task<Void, Never>?
    /// The service that issued the current scan's credentials, kept so the session can revoke them.
    private var sessionService: (any SweepService)?
    private var expandedDirectories: Set<SweepNode.ID> = []
    private var requestID: UUID?
    private var activeBatch: SweepBatch?
    private var duplicateCleanupTask: Task<Void, Never>?
    private var duplicateCleanupTaskID: UUID?
    private var workspaceOperationID: UUID?
    private var removedPathKeys: Set<String> = []
    private var discardsScanAfterBatch = false

    var hasBatchState: Bool {
        isOperating || batchResult != nil || undoReceipt != nil || actionError != nil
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
    var currentNode: SweepNode? { path.last ?? scanResult?.root ?? scanRoot }
    var canGoBack: Bool { !path.isEmpty }
    var isExpandingDirectory: Bool { expansionTarget != nil && currentNode?.id == expansionTarget }
    var canNavigate: Bool { !isOperating && pendingDirectDeletion == nil }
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
    var isBusy: Bool { !canNavigate || expansionTarget != nil }
    var canStartScan: Bool {
        !isScanning && !isOperating && pendingDirectDeletion == nil && expansionTarget == nil
    }
    var canCleanSelection: Bool { !isBusy && scanResult != nil && !selectedPaths.isEmpty }
    /// Direct deletion is never offered for a selection that holds Trash-only app data.
    var canDeleteDirectly: Bool {
        canCleanSelection && !selectedItems.contains(where: \.isTrashOnly)
    }
    var canCancelBatch: Bool { activeBatch != nil || duplicateCleanupTask != nil }
    @discardableResult
    func start(_ scope: SweepScope, service: any SweepService) -> Task<Void, Never> {
        guard canStartScan else { return Task {} }
        cancelScan()
        groupingCache.invalidate()
        let id = UUID()
        requestID = id
        scanProgress = nil
        scanRoot = nil
        scanRootCachedAt = nil
        scanFocusURL = nil
        scanScope = scope
        scanStartedAt = Date()
        resultDate = nil
        basket = Basket()
        path = []
        explorerMode = .space
        expandedDirectories.removeAll()
        expansionFailure = nil
        expansionErrorKind = nil
        removedPaths = []
        removedPathKeys.removeAll()
        lastBatchKind = nil
        lastBatchItems = [:]
        actionError = nil
        batchProgress = nil
        batchResult = nil
        phase = .scanning
        sessionService = service
        setScanFocus(nil)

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
                        if let root = progress.partialRoot {
                            scanRoot = root
                            scanRootCachedAt = progress.cachedAt
                            resultTreeRevision += 1
                            reconcilePath(with: root, retargetFocus: true)
                        } else if scanRoot == nil, let cachedAt = progress.cachedAt {
                            scanRootCachedAt = cachedAt
                        }
                    case .finished(let result):
                        reconcilePath(with: result.root, retargetFocus: false)
                        scanProgress = nil
                        scanRoot = nil
                        scanRootCachedAt = nil
                        setScanFocus(nil)
                        resultDate = Date()
                        resultTreeRevision += 1
                        phase = .finished(result)
                        if let last = path.last,
                            last.kind == .folder,
                            last.children.isEmpty,
                            last.itemCount > 1,
                            !expandedDirectories.contains(last.id)
                        {
                            expansionTask = expand(last, using: sessionService)
                        }
                        return
                    }
                }
                try Task.checkCancellation()
                if requestID == id {
                    scanProgress = nil
                    scanRoot = nil
                    scanRootCachedAt = nil
                    path = []
                    setScanFocus(nil)
                    phase = .failed(SweepFailure.scanEndedWithoutResult.userMessage)
                }
            } catch {
                guard requestID == id else { return }
                scanProgress = nil
                scanRoot = nil
                scanRootCachedAt = nil
                setScanFocus(nil)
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
        scanProgress = nil
        scanRoot = nil
        scanRootCachedAt = nil
        path = []
        setScanFocus(nil)
        if wasScanning { phase = .cancelled }
    }

    /// Release browsing state when its surface closes, but keep the result and undo of any batch.
    func discardSession() {
        if isOperating {
            discardsScanAfterBatch = true
            if activeBatch == nil { duplicateCleanupTask?.cancel() }
            return
        }
        discardsScanAfterBatch = false
        duplicateCleanupTask?.cancel()
        duplicateCleanupTask = nil
        duplicateCleanupTaskID = nil
        features.duplicateTask?.cancel()
        features = SweepFeaturesModel()
        explorerMode = .space
        // Credentials issued for this scan must not outlive the window that showed its result.
        if let scanID = scanResult?.id { sessionService?.discardScan(scanID) }
        setScanFocus(nil)
        sessionService = nil
        cancelScan()
        expansionTask?.cancel()
        groupingCache.invalidate()
        phase = .idle
        scanProgress = nil
        scanRoot = nil
        scanRootCachedAt = nil
        scanFocusURL = nil
        scanScope = nil
        scanStartedAt = nil
        resultDate = nil
        basket = Basket()
        path = []
        expandedDirectories.removeAll()
        expansionFailure = nil
        expansionErrorKind = nil
        removedPaths = []
        removedPathKeys.removeAll()
        pendingDirectDeletion = nil
        batchProgress = nil
    }
    private func setScanFocus(_ directory: URL?) {
        scanFocusURL = directory
        sessionService?.focusScan(on: directory)
    }

    private func reconcilePath(with root: SweepNode, retargetFocus: Bool) {
        var parent = root
        var updatedPath: [SweepNode] = []
        for (index, node) in path.enumerated() {
            guard let child = parent.children.first(where: { $0.id == node.id }) else {
                if retargetFocus, !parent.isComplete {
                    updatedPath.append(contentsOf: path[index...])
                }
                break
            }
            updatedPath.append(child)
            parent = child
        }
        let pathChanged = updatedPath.map(\.id) != path.map(\.id)
        path = updatedPath
        if retargetFocus, pathChanged {
            setScanFocus(path.last?.url)
        }
    }

    @discardableResult
    func drill(into node: SweepNode, using service: (any SweepService)? = nil) -> Task<Void, Never>?
    {
        guard canNavigate, expansionTarget == nil, let parent = currentNode,
            let child = parent.children.first(where: { $0.id == node.id }),
            child.kind == .folder, let url = child.url, !isRemoved(url)
        else { return nil }
        path.append(child)
        if expansionError != nil {
            expansionFailure = nil
            expansionErrorKind = nil
        }
        if isScanning {
            setScanFocus(url)
            return nil
        }
        guard child.children.isEmpty, !expandedDirectories.contains(child.id) else { return nil }
        return expand(child, using: service)
    }

    @discardableResult
    func retryDirectoryExpansion(using service: any SweepService) -> Task<Void, Never>? {
        guard !isBusy, expansionError != nil, let node = path.last else { return nil }
        return expand(node, using: service)
    }

    private func expand(_ node: SweepNode, using service: (any SweepService)?) -> Task<Void, Never>?
    {
        guard let resultID = scanResult?.id else { return nil }
        guard let service else {
            expansionFailure = nil
            expansionErrorKind = .unsupported
            return nil
        }
        expansionFailure = nil
        expansionErrorKind = nil
        expansionTarget = node.id
        let trail = path.map(\.id)
        let work = Task { [weak self] in
            defer {
                self?.expansionTask = nil
                self?.expansionTarget = nil
            }
            do {
                try Task.checkCancellation()
                let branch = try await service.expandDirectory(scanID: resultID, node: node)
                // A successful service call already refreshed the registry. Keep the same
                // branch in the UI even if the user went back before this continuation resumed.
                guard let self, let result = scanResult, result.id == resultID else { return }
                guard branch.id == resultID, branch.root.id == node.id, branch.root.kind == .folder
                else {
                    throw SweepFailure.changedSinceScan
                }
                installExpansion(branch.root, in: result, along: trail)
            } catch {
                guard let self, path.last?.id == node.id else { return }
                if Task.isCancelled || error is CancellationError {
                    path.removeLast()
                } else if (error as? CocoaError)?.code == .featureUnsupported {
                    expansionFailure = nil
                    expansionErrorKind = .unsupported
                } else {
                    if let failure = error as? SweepFailure {
                        expansionFailure = failure
                        expansionErrorKind = nil
                    } else {
                        expansionFailure = nil
                        expansionErrorKind = .unknown
                    }
                }
            }
        }
        expansionTask = work
        return work
    }

    private func installExpansion(
        _ branch: SweepNode, in result: SweepScanResult, along trail: [SweepNode.ID]
    ) {
        // Rebuild only arrays on the breadcrumb spine. Unrelated branches keep their storage.
        var ancestors: [(node: SweepNode, index: Int)] = []
        var parent = result.root
        for id in trail {
            guard let index = parent.children.firstIndex(where: { $0.id == id }) else { return }
            ancestors.append((parent, index))
            parent = parent.children[index]
        }
        var replacement = branch
        var reversedPath = [branch]
        for (node, index) in ancestors.reversed() {
            var children = node.children
            children[index] = replacement
            replacement = node.replacingChildren(with: children)
            reversedPath.append(replacement)
        }
        expandedDirectories.insert(branch.id)
        groupingCache.invalidate()
        if let url = branch.url, let index = basket.items.firstIndex(where: { $0.id == url }) {
            var updated = basket
            if branch.canClean {
                updated.items[index] = Self.selectedItem(branch, url: url)
            } else {
                updated.paths.remove(url)
                updated.keys.remove(Self.pathKey(url))
                updated.items.remove(at: index)
                actionError = SweepFailure.changedSinceScan.userMessage
            }
            basket = updated
        }
        path = Array(reversedPath.dropLast().reversed().prefix(path.count))
        resultTreeRevision += 1
        phase = .finished(
            SweepScanResult(id: result.id, root: replacement, coverage: result.coverage))
    }

    func cancelDirectoryExpansion() {
        guard isExpandingDirectory else { return }
        goBack()
    }
    /// Returns the folder that was left, so the map can point back at it.
    @discardableResult
    func goBack() -> SweepNode.ID? {
        guard canNavigate, !path.isEmpty else { return nil }
        cancelExpansionForNavigation()
        let left = path.removeLast()
        if isScanning { setScanFocus(path.last?.url) }
        return left.id
    }
    /// Jumps to a breadcrumb (-1 is the scan root) and returns the item on that level which leads
    /// to where the user was, so the map can point back at it.
    @discardableResult
    func go(toDepth depth: Int) -> SweepNode.ID? {
        guard canNavigate else { return nil }
        let target = max(-1, depth)
        guard target + 1 < path.count else { return nil }
        let left = path[target + 1].id
        cancelExpansionForNavigation()
        path = Array(path.prefix(target + 1))
        if isScanning { setScanFocus(path.last?.url) }
        return left
    }

    private func cancelExpansionForNavigation() {
        expansionTask?.cancel()
        if expansionError != nil {
            expansionFailure = nil
            expansionErrorKind = nil
        }
    }

    func selectionState(for node: SweepNode) -> NodeSelectionState {
        guard scanResult != nil else { return .unavailable(.preview) }
        guard let url = node.url else { return .unavailable(.aggregate) }
        if isRemoved(url) { return .removed }
        if node.safety == .protectedReadOnly { return .unavailable(.protected) }
        if !node.isComplete { return .unavailable(.incomplete) }
        if !node.canClean { return .unavailable(.protected) }
        if selectedPaths.contains(url) { return .selected }
        if Self.hasAncestor(in: basket.keys, of: url) {
            return .coveredByAncestor
        }
        if selectedPaths.count >= Self.selectionLimit { return .limitReached }
        return .selectable
    }

    /// A trashed or deleted folder takes everything shown under it with it.
    func isRemoved(_ url: URL) -> Bool {
        removedPaths.contains(url) || Self.hasAncestor(in: removedPathKeys, of: url)
    }

    func setSelected(_ selected: Bool, node: SweepNode) {
        setSelected(selected, nodes: CollectionOfOne(node))
    }

    func setSelected(_ selected: Bool, nodes: some Sequence<SweepNode>) {
        guard !isBusy, scanResult != nil else { return }
        var updated = basket
        var changed = false
        for node in nodes {
            guard let url = node.url, node.canClean, !isRemoved(url) else { continue }
            if selected {
                guard updated.paths.count < Self.selectionLimit, !updated.paths.contains(url),
                    !Self.hasAncestor(in: updated.keys, of: url)
                else { continue }
                let key = Self.pathKey(url)
                if node.kind == .folder {
                    let prefix = key.hasSuffix("/") ? key : key + "/"
                    let keys = updated.keys.filter { $0.hasPrefix(prefix) }
                    if !keys.isEmpty {
                        updated.items.removeAll { item in
                            guard keys.contains(Self.pathKey(item.id)) else { return false }
                            updated.paths.remove(item.id)
                            return true
                        }
                        updated.keys.subtract(keys)
                    }
                }
                updated.paths.insert(url)
                updated.keys.insert(key)
                updated.items.append(Self.selectedItem(node, url: url))
            } else {
                guard updated.paths.remove(url) != nil else { continue }
                updated.keys.remove(Self.pathKey(url))
                updated.items.removeAll { $0.id == url }
            }
            changed = true
        }
        guard changed else { return }
        basket = updated
    }
    func deselect(_ url: URL) {
        guard !isBusy, basket.paths.contains(url) else { return }
        var updated = basket
        updated.keys.remove(Self.pathKey(url))
        updated.paths.remove(url)
        updated.items.removeAll { $0.id == url }
        basket = updated
    }
    func clearSelection() {
        guard !isBusy else { return }
        basket = Basket()
    }
    func dismissBatchResult() {
        batchResult = nil
        lastBatchItems = [:]
    }

    func dismissActionError() { actionError = nil }
    func beginWorkspaceOperation() -> UUID? {
        guard !isBusy, !isScanning, workspaceOperationID == nil else { return nil }
        let operationID = UUID()
        workspaceOperationID = operationID
        actionError = nil
        isOperating = true
        return operationID
    }
    func endWorkspaceOperation(_ operationID: UUID) {
        guard workspaceOperationID == operationID else { return }
        workspaceOperationID = nil
        isOperating = false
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
        guard !isBusy, !isScanning, let receipt = undoReceipt,
            allowsAppUndo(afterDeniedLocations: batchResult?.trashAccessDeniedLocations ?? [])
        else { return }
        let previousBatch = batchResult
        let previousKind = lastBatchKind
        isOperating = true
        actionError = nil
        batchResult = nil
        lastBatchKind = .undo
        defer {
            if batchResult == nil {
                batchResult = previousBatch
                lastBatchKind = previousKind
            }
            isOperating = false
        }
        do {
            await execute(try service.undo(receipt), restoring: true)
        } catch {
            actionError = userMessage(for: error)
        }
    }
    @discardableResult
    func startDuplicateCleanup(using service: any SweepService) -> Task<Void, Never>? {
        guard duplicateCleanupTask == nil else { return nil }
        let taskID = UUID()
        duplicateCleanupTaskID = taskID
        let task = Task { @MainActor [weak self] in
            guard let self else { return }
            defer {
                if self.duplicateCleanupTaskID == taskID {
                    self.duplicateCleanupTask = nil
                    self.duplicateCleanupTaskID = nil
                }
            }
            guard !Task.isCancelled else { return }
            await self.features.runDuplicateCleanup(model: self, service: service)
        }
        duplicateCleanupTask = task
        return task
    }

    func cancelBatch() {
        if let activeBatch {
            activeBatch.cancel()
        } else {
            duplicateCleanupTask?.cancel()
        }
    }
    func cleanWorkspaceNodes(
        _ nodes: [SweepNode], using service: any SweepService, operationID: UUID
    ) async -> SweepBatchResult? {
        guard workspaceOperationID == operationID, let scanID = scanResult?.id else { return nil }
        let paths = Set(nodes.compactMap(\.url))
        guard !paths.isEmpty else { return nil }
        actionError = nil
        batchResult = nil
        lastBatchKind = .trash
        lastBatchItems = Dictionary(uniqueKeysWithValues: nodes.compactMap { node in
            guard let url = node.url else { return nil }
            return (url, Self.selectedItem(node, url: url))
        })
        do {
            let selection = try await service.prepareSelection(scanID: scanID, paths: paths)
            guard !Task.isCancelled, workspaceOperationID == operationID,
                  scanResult?.id == scanID else { return nil }
            await execute(try service.clean(selection, using: .trash), clearSelection: false)
            return batchResult
        } catch {
            actionError = userMessage(for: error)
            return nil
        }
    }


    private func execute(
        _ batch: SweepBatch, restoring: Bool = false, clearSelection: Bool = true
    ) async {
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
            } else if restoring || result.items.contains(where: { $0.outcome == .trashed }) {
                undoReceipt = nil
            }
            for item in result.items {
                switch item.outcome {
                case .trashed, .deleted:
                    removedPaths.insert(item.url)
                    removedPathKeys.insert(Self.pathKey(item.url))
                case .restored:
                    removedPaths.remove(item.url)
                    removedPathKeys.remove(Self.pathKey(item.url))
                case .failed, .notStarted:
                    break
                }
            }
            if clearSelection { basket = Basket() }
        } catch {
            actionError = userMessage(for: error)
        }
    }
    private func userMessage(for error: Error) -> String {
        (error as? SweepFailure)?.userMessage ?? error.localizedDescription
    }
    private static func pathKey(_ url: URL) -> String { url.standardizedFileURL.path }

    private static func hasAncestor(in paths: Set<String>, of url: URL) -> Bool {
        guard !paths.isEmpty else { return false }
        let path = pathKey(url)
        if path != "/", paths.contains("/") { return true }
        for boundary in path.indices.dropFirst() where path[boundary] == "/" {
            if paths.contains(String(path[..<boundary])) { return true }
        }
        return false
    }
    private static func selectedItem(_ node: SweepNode, url: URL) -> SelectedItem {
        SelectedItem(
            id: url, name: node.displayName, usage: node.usage, isComplete: node.isComplete,
            safety: node.safety, category: node.category, owner: node.owner,
            isTrashOnly: node.isTrashOnly)
    }
    deinit {
        scanTask?.cancel()
        expansionTask?.cancel()
    }
}

extension SweepNode {
    fileprivate func replacingChildren(with children: [Self]) -> Self {
        Self(
            id: id, name: name, kind: kind, usage: usage, isComplete: isComplete,
            itemCount: itemCount,
            children: children, owner: owner, category: category, safety: safety,
            isTrashOnly: isTrashOnly, protectionReason: protectionReason)
    }

}
