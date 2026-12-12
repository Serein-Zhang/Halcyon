import Foundation
import Darwin
import HalcyonPlatform
import os

package protocol SweepService: AnyObject, Sendable {
    var availability: ModuleBackendAvailability { get }
    var supportsScanIndex: Bool { get }
    func clearScanIndex() async throws
    func discardScan(_ scanID: UUID)
    func scan(_ scope: SweepScope) -> AsyncThrowingStream<SweepScanEvent, Error>
    func expandDirectory(scanID: UUID, node: SweepNode) async throws -> SweepScanResult
    /// Prioritizes the named subtree while a scan is running; `nil` restores the normal order.
    func focusScan(on directory: URL?)
    func prepareSelection(scanID: UUID, paths: Set<URL>) async throws -> SweepSelection
    func registerDuplicateCandidates(scanID: UUID, files: [SweepDuplicateFile]) async throws -> Set<URL>
    func prepareDirectDeletion(_ selection: SweepSelection) async throws -> SweepConfirmation
    func clean(_ selection: SweepSelection, using method: SweepCleanupMethod) throws -> SweepBatch
    func undo(_ receipt: SweepUndoReceipt) throws -> SweepBatch
    /// 按已知位置扫描垃圾。不依赖也不替换「磁盘图谱」的扫描结果；结果的 `id` 交给
    /// `prepareSelection(scanID:paths:)`，之后照常 `clean(_:using: .trash)` 与 `undo(_:)`。
    /// 缓存与残留只移入废纸篓：对它的选择调用直接删除会被拒绝。
    func scanJunk() -> AsyncThrowingStream<SweepJunkScanEvent, Error>
}

extension SweepService {
    package var supportsScanIndex: Bool { false }
    package func clearScanIndex() async throws { throw CocoaError(.featureUnsupported) }
    package func discardScan(_ scanID: UUID) {}
    package func expandDirectory(scanID: UUID, node: SweepNode) async throws -> SweepScanResult {
        throw CocoaError(.featureUnsupported)
    }
    package func registerDuplicateCandidates(scanID: UUID, files: [SweepDuplicateFile]) async throws -> Set<URL> {
        throw CocoaError(.featureUnsupported)
    }
    package func focusScan(on directory: URL?) {}
    package func scanJunk() -> AsyncThrowingStream<SweepJunkScanEvent, Error> {
        AsyncThrowingStream { $0.finish(throwing: CocoaError(.featureUnsupported)) }
    }
}

package struct SweepBatch: Sendable {
    package let progress: AsyncStream<SweepBatchProgress>
    private let task: Task<SweepBatchResult, Never>

    init(
        total: Int,
        operation: @escaping @Sendable (SweepBatchProgressReporter) async -> SweepBatchResult
    ) {
        let (stream, continuation) = AsyncStream.makeStream(
            of: SweepBatchProgress.self, bufferingPolicy: .bufferingNewest(1))
        progress = stream
        task = Task.detached(priority: .userInitiated) {
            _ = continuation.yield(SweepBatchProgress(completed: 0, total: total))
            let result = await operation { completed in
                _ = continuation.yield(SweepBatchProgress(completed: completed, total: total))
            }
            continuation.finish()
            return result
        }
    }

    package func cancel() {
        task.cancel()
    }

    package func result() async throws -> SweepBatchResult {
        await task.value
    }
}

typealias SweepBatchProgressReporter = @Sendable (Int) -> Void
typealias SweepCancellationCheck = @Sendable () throws -> Void
typealias SweepScanOperation = @Sendable (
    SweepScope, @escaping @Sendable (SweepScanProgress) -> Void
) async throws -> SweepInventory
typealias SweepExpansionOperation = @Sendable (SweepScope, SweepDirectoryTarget) async throws -> SweepInventory
typealias SweepJunkScanOperation = @Sendable (
    @escaping @Sendable (SweepJunkProgress) -> Void
) async throws -> SweepJunkScanOutput

struct SweepActionOperations: Sendable {
    let trash: @Sendable (SweepCandidate, SweepCancellationCheck) async throws -> SweepTrashRecord
    let prepareDirectDeletion: @Sendable ([SweepCandidate], SweepCancellationCheck) async throws -> SweepDirectDeletionPlan
    let deleteImmediately: @Sendable (
        SweepDirectDeletionPlan, SweepCancellationCheck, SweepBatchProgressReporter
    ) async throws -> [SweepDirectDeletionOutcome]
    let undo: @Sendable (SweepTrashRecord, @escaping SweepCancellationCheck) async throws -> Void

    static var live: Self {
        Self(
            trash: { candidate, checkCancellation in
                let actions = await SweepFileActions.live()
                return try actions.trash(candidate, checkCancellation: checkCancellation)
            },
            prepareDirectDeletion: { candidates, checkCancellation in
                let actions = await SweepFileActions.live()
                return try actions.prepareDirectDeletion(candidates, checkCancellation: checkCancellation)
            },
            deleteImmediately: { plan, checkCancellation, report in
                let actions = await SweepFileActions.live()
                return try actions.deleteImmediately(plan, checkCancellation: checkCancellation, report: report)
            },
            undo: { record, checkCancellation in
                let actions = await SweepFileActions.live()
                try actions.undo(record, checkCancellation: checkCancellation)
            })
    }
}

private struct SweepConfirmationRecord: Sendable {
    let id: UUID
    let selection: SweepSelection
    let plan: SweepDirectDeletionPlan
    let expiresAt: ContinuousClock.Instant
}

private enum SweepConfirmationState: Sendable {
    case preparing(UUID)
    case ready(SweepConfirmationRecord)
}

private struct SweepUndoRecordSet: Sendable {
    let scopedFolder: URL?
    var records: [URL: SweepTrashRecord]
}

/// A renderer callback may already be in flight when scanning returns. Shut
/// this gate before yielding the terminal event so progress cannot replace it.
private final class SweepScanEvents: Sendable {
    typealias Continuation = AsyncThrowingStream<SweepScanEvent, Error>.Continuation
    private let continuation: Continuation
    private let open = OSAllocatedUnfairLock(initialState: true)

    init(_ continuation: Continuation) { self.continuation = continuation }

    func report(_ progress: SweepScanProgress) -> Continuation.YieldResult? {
        open.withLock { $0 ? continuation.yield(.progress(progress)) : nil }
    }

    func stopProgress() { open.withLock { $0 = false } }
}

private struct SweepScanRegistry {
    var candidates: [URL: SweepCandidate]
    var directoryTargets: [URL: SweepDirectoryTarget]
    let rootURL: URL
    var revision: UInt64 = 0

    mutating func replaceBranch(_ root: URL, with inventory: SweepInventory) {
        let path = Array(root.path.utf8)
        let prefix = root.path == "/" ? path : path + [47]
        func outside(_ url: URL) -> Bool {
            let bytes = url.path.utf8
            return !bytes.elementsEqual(path) && !bytes.starts(with: prefix)
        }
        candidates = candidates.filter { outside($0.key) }
        directoryTargets = directoryTargets.filter { outside($0.key) }
        candidates.merge(inventory.candidates) { _, fresh in fresh }
        directoryTargets.merge(inventory.directoryTargets) { _, fresh in fresh }
        revision &+= 1
    }
}

private struct SweepServiceState {
    var scanID: UUID?
    var isScanning = false
    var scanHandle: SweepScanHandle?
    var registry: SweepScanRegistry?
    var scanControl: SweepScanControl?
    var scope: SweepScope?
    var operationID: UUID?
    var confirmation: SweepConfirmationState?
    var undoRecords: [UUID: SweepUndoRecordSet] = [:]
    /// 缓存与残留的扫描与「磁盘图谱」互相独立：它的清理凭据只放在这里，不进入 `registry`，
    /// 新的垃圾扫描只替换这里。
    var junkScanID: UUID?
    var isJunkScanning = false
    var junkHandle: SweepScanHandle?
    var junkCandidates: [URL: SweepCandidate]?
}

private final class SweepLockedState: @unchecked Sendable {
    private let lock = NSLock()
    private var value = SweepServiceState()

    func withLock<Result>(_ body: (inout SweepServiceState) throws -> Result) rethrows -> Result {
        lock.lock()
        defer { lock.unlock() }
        return try body(&value)
    }
}

private final class SweepScanHandle: @unchecked Sendable {
    private let lock = NSLock()
    private var task: Task<Void, Never>?
    private var isCancelled = false

    func install(_ task: Task<Void, Never>) {
        lock.lock()
        let cancelImmediately = isCancelled
        if !cancelImmediately { self.task = task }
        lock.unlock()
        if cancelImmediately { task.cancel() }
    }

    func cancel() {
        lock.lock()
        isCancelled = true
        let task = self.task
        self.task = nil
        lock.unlock()
        task?.cancel()
    }
}

package final class LiveSweepService: SweepService, @unchecked Sendable {
    private static let maximumSelectionCount = 1_024
    private static let confirmationLifetime = Duration.seconds(60)

    package var availability: ModuleBackendAvailability { .ready }
    package var supportsScanIndex: Bool { indexStore != nil }

    package func clearScanIndex() async throws {
        guard let indexStore else { throw CocoaError(.featureUnsupported) }
        try indexStore.clear()
    }
    package func focusScan(on directory: URL?) {
        state.withLock { $0.isScanning ? $0.scanControl : nil }?.focusScan(on: directory)
    }
    package func discardScan(_ scanID: UUID) {
        let handle = state.withLock { current -> SweepScanHandle? in
            guard current.scanID == scanID else { return nil }
            let handle = current.scanHandle
            current.scanID = nil
            current.isScanning = false
            current.scanHandle = nil
            current.registry = nil
            current.scope = nil
            current.confirmation = nil
            return handle
        }
        handle?.cancel()
    }

    private let state = SweepLockedState()
    private let indexStore: SweepScanIndexStore?
    private let scanOperation: SweepScanOperation
    private let expandOperation: SweepExpansionOperation?
    private let junkScanOperation: SweepJunkScanOperation?
    private let actions: SweepActionOperations
    private let now: @Sendable () -> ContinuousClock.Instant

    package convenience init() { self.init(indexStore: .live) }

    package convenience init(indexStore: SweepScanIndexStore?,
                             timings: (@Sendable (SweepScanTiming) -> Void)? = nil) {
        self.init(
            scan: { scope, progress in
                let scanner = await SweepScanner.live(indexStore: indexStore, timings: timings)
                return try await scanner.scanResolvingOwners(scope, deferIndexWrite: true, progress: progress)
            },
            actions: .live,
            now: { ContinuousClock().now }, indexStore: indexStore,
            expand: { scope, target in
                let scanner = await SweepScanner.live(indexStore: nil)
                return try await scanner.expand(target, in: scope)
            },
            junkScan: { progress in
                try await SweepJunkScanner.live().scan(progress: progress)
            })
    }

    init(
        scan: @escaping SweepScanOperation,
        actions: SweepActionOperations,
        now: @escaping @Sendable () -> ContinuousClock.Instant, indexStore: SweepScanIndexStore? = nil,
        expand: SweepExpansionOperation? = nil,
        junkScan: SweepJunkScanOperation? = nil
    ) {
        scanOperation = scan
        expandOperation = expand
        junkScanOperation = junkScan
        self.actions = actions
        self.now = now
        self.indexStore = indexStore
    }

    deinit {
        let handles = state.withLock { [$0.scanHandle, $0.junkHandle] }
        handles.forEach { $0?.cancel() }
    }

    package func scan(_ scope: SweepScope) -> AsyncThrowingStream<SweepScanEvent, Error> {
        AsyncThrowingStream(bufferingPolicy: .bufferingNewest(1)) { continuation in
            let id = UUID()
            let handle = SweepScanHandle()
            let control = SweepScanControl()
            let events = SweepScanEvents(continuation)
            let reservation = state.withLock { current -> (accepted: Bool, previous: SweepScanHandle?) in
                guard current.operationID == nil else { return (false, nil) }
                let previous = current.scanHandle
                current.scanID = id
                current.isScanning = true
                current.scanHandle = handle
                current.scanControl = control
                current.registry = nil
                current.scope = scope
                current.confirmation = nil
                return (true, previous)
            }
            reservation.previous?.cancel()
            guard reservation.accepted else {
                continuation.finish(throwing: SweepFailure.busy)
                return
            }
            continuation.onTermination = { [weak self] termination in
                if case .cancelled = termination { self?.cancelScan(id: id) }
            }

            let scan = scanOperation
            let isCurrent: @Sendable () -> Bool = { [weak self] in self?.isCurrentScan(id: id) ?? false }
            let cancel: @Sendable () -> Void = { [weak self] in self?.cancelScan(id: id) }
            let worker = Task.detached(priority: .userInitiated) { [weak self] in
                do {
                    try Task<Never, Never>.checkCancellation()
                    var inventory = try await SweepScanControl.$current.withValue(control) {
                        try await scan(scope) { progress in
                            guard !Task<Never, Never>.isCancelled, isCurrent() else { return }
                            if case .terminated? = events.report(progress) {
                                cancel()
                            }
                        }
                    }
                    events.stopProgress()
                    try Task<Never, Never>.checkCancellation()
                    let writeIndex = inventory.takeIndexWrite()
                    guard let self, let result = self.install(inventory, id: id) else {
                        throw CancellationError()
                    }
                    switch continuation.yield(.finished(result)) {
                    case .enqueued, .dropped:
                        self.finishScan(id: id)
                        writeIndex?()
                        continuation.finish()
                    case .terminated:
                        self.failScan(id: id)
                        continuation.finish(throwing: CancellationError())
                    @unknown default:
                        self.failScan(id: id)
                        continuation.finish(throwing: CancellationError())
                    }
                } catch {
                    events.stopProgress()
                    self?.failScan(id: id)
                    continuation.finish(throwing: error)
                }
            }
            handle.install(worker)
        }
    }

    package func scanJunk() -> AsyncThrowingStream<SweepJunkScanEvent, Error> {
        AsyncThrowingStream(bufferingPolicy: .bufferingNewest(1)) { continuation in
            guard let operation = junkScanOperation else {
                continuation.finish(throwing: CocoaError(.featureUnsupported))
                return
            }
            let id = UUID()
            let handle = SweepScanHandle()
            let reservation = state.withLock { current -> (accepted: Bool, previous: SweepScanHandle?) in
                guard current.operationID == nil else { return (false, nil) }
                let previous = current.junkHandle
                current.junkScanID = id
                current.isJunkScanning = true
                current.junkHandle = handle
                current.junkCandidates = nil
                return (true, previous)
            }
            reservation.previous?.cancel()
            guard reservation.accepted else {
                continuation.finish(throwing: SweepFailure.busy)
                return
            }
            continuation.onTermination = { [weak self] termination in
                if case .cancelled = termination { self?.cancelJunkScan(id: id) }
            }

            let worker = Task.detached(priority: .userInitiated) { [weak self] in
                do {
                    try Task<Never, Never>.checkCancellation()
                    let output = try await operation { progress in
                        guard !Task<Never, Never>.isCancelled else { return }
                        continuation.yield(.progress(progress))
                    }
                    try Task<Never, Never>.checkCancellation()
                    guard let self, let result = self.installJunk(output, id: id) else {
                        throw CancellationError()
                    }
                    if case .terminated = continuation.yield(.finished(result)) {
                        self.cancelJunkScan(id: id)
                        continuation.finish(throwing: CancellationError())
                    } else {
                        continuation.finish()
                    }
                } catch {
                    self?.cancelJunkScan(id: id)
                    continuation.finish(throwing: error)
                }
            }
            handle.install(worker)
        }
    }

    /// 只登记报告里可以勾选的项目的凭据；界面上只读的项目永远不能进入清理批次。
    private func installJunk(_ output: SweepJunkScanOutput, id: UUID) -> SweepJunkScanResult? {
        let selectable = Set(output.report.items.lazy.filter(\.isSelectable).map(\.url))
        let candidates = output.candidates.filter { selectable.contains($0.key) && $0.key == $0.value.url }
        return state.withLock { current in
            guard current.junkScanID == id, current.isJunkScanning else { return nil }
            current.junkCandidates = candidates
            current.isJunkScanning = false
            current.junkHandle = nil
            return SweepJunkScanResult(id: id, report: output.report)
        }
    }

    /// 只结束仍在进行的那次垃圾扫描；已经交出结果的扫描保留凭据，供随后的清理使用。
    private func cancelJunkScan(id: UUID) {
        let handle = state.withLock { current -> SweepScanHandle? in
            guard current.junkScanID == id, current.isJunkScanning else { return nil }
            let handle = current.junkHandle
            current.junkScanID = nil
            current.isJunkScanning = false
            current.junkHandle = nil
            current.junkCandidates = nil
            return handle
        }
        handle?.cancel()
    }

    /// Refreshes the named subtree without replacing the scan ID or other
    /// branches. The supplied node is a lookup, not filesystem authority.
    package func expandDirectory(scanID: UUID, node: SweepNode) async throws -> SweepScanResult {
        try Task.checkCancellation()
        let expansionID = UUID()
        let path = node.url
        let (scope, target, expandOperation) = try state.withLock {
            current -> (SweepScope, SweepDirectoryTarget, SweepExpansionOperation) in
            guard current.scanID == scanID else { throw SweepFailure.notScanned }
            guard let expandOperation = self.expandOperation else { throw CocoaError(.featureUnsupported) }
            guard current.operationID == nil, !current.isScanning else { throw SweepFailure.busy }
            guard let scope = current.scope,
                  node.kind == .folder, let path, path.isFileURL,
                  let target = current.registry?.directoryTargets[path],
                  target.url.absoluteString == path.absoluteString else { throw SweepFailure.notScanned }
            current.operationID = expansionID
            current.confirmation = nil
            return (scope, target, expandOperation)
        }
        defer { endOperation(expansionID) }
        let worker = Task.detached(priority: .userInitiated) { try await expandOperation(scope, target) }
        let subtree = try await withTaskCancellationHandler {
            try await worker.value
        } onCancel: {
            worker.cancel()
        }
        try Task.checkCancellation()
        return try state.withLock { current in
            guard current.scanID == scanID, current.operationID == expansionID,
                  subtree.root.url?.absoluteString == target.url.absoluteString else {
                throw SweepFailure.changedSinceScan
            }
            current.registry?.replaceBranch(target.url, with: subtree)
            return SweepScanResult(id: scanID, root: subtree.root, coverage: subtree.coverage)
        }
    }

    package func prepareSelection(scanID: UUID, paths: Set<URL>) async throws -> SweepSelection {
        try state.withLock { current in
            let candidates = try Self.validatedCandidates(scanID: scanID, paths: paths, state: current)
            return try Self.makeSelection(scanID: scanID, candidates: candidates,
                                          revision: Self.registryRevision(scanID: scanID, state: current))
        }
    }

    package func registerDuplicateCandidates(
        scanID: UUID, files: [SweepDuplicateFile]
    ) async throws -> Set<URL> {
        try state.withLock { current in
            guard current.scanID == scanID else { throw SweepFailure.notScanned }
            guard current.operationID == nil, !current.isScanning else { throw SweepFailure.busy }
            guard var registry = current.registry else { throw SweepFailure.notScanned }

            var accepted = Set<URL>()
            accepted.reserveCapacity(files.count)
            var didChange = false
            for file in files {
                if let existing = registry.candidates[file.url] {
                    accepted.insert(existing.url)
                    continue
                }
                guard let candidate = try? SweepCandidate.duplicate(file, scanRoot: registry.rootURL) else {
                    continue
                }
                if let existing = registry.candidates[candidate.url] {
                    accepted.insert(existing.url)
                    continue
                }
                registry.candidates[candidate.url] = candidate
                accepted.insert(candidate.url)
                didChange = true
            }
            if didChange {
                registry.revision &+= 1
                current.registry = registry
            }
            return accepted
        }
    }

    package func prepareDirectDeletion(_ selection: SweepSelection) async throws -> SweepConfirmation {
        try cancellationCheck()
        let id = UUID()
        let (candidates, scopedFolder) = try state.withLock { current -> ([SweepCandidate], URL?) in
            let candidates = try Self.validatedCandidates(scanID: selection.scanID, paths: selection.paths, state: current)
            guard !candidates.contains(where: \.isTrashOnly), current.junkScanID != selection.scanID
            else { throw SweepFailure.protectedLocation }
            let verified = try Self.makeSelection(scanID: selection.scanID, candidates: candidates,
                                                  revision: Self.registryRevision(scanID: selection.scanID, state: current))
            guard Self.matches(selection, verified) else { throw SweepFailure.notScanned }
            current.confirmation = .preparing(id)
            return (candidates, Self.folderURL(in: Self.scope(for: selection.scanID, state: current)))
        }
        defer {
            state.withLock { current in
                if case .preparing(let pending)? = current.confirmation, pending == id {
                    current.confirmation = nil
                }
            }
        }
        let startedScope = scopedFolder?.startAccessingSecurityScopedResource() ?? false
        defer { if startedScope { scopedFolder?.stopAccessingSecurityScopedResource() } }

        // The walk can block on filesystem I/O; do not keep the state lock or caller's executor.
        let prepare = actions.prepareDirectDeletion
        let worker = Task.detached(priority: .userInitiated) { try await prepare(candidates, cancellationCheck) }
        let plan = try await withTaskCancellationHandler {
            try await worker.value
        } onCancel: {
            worker.cancel()
        }
        let expiresAt = now().advanced(by: Self.confirmationLifetime)
        return try state.withLock { current in
            try cancellationCheck()
            guard case .preparing(let pending)? = current.confirmation, pending == id else {
                throw SweepFailure.invalidConfirmation
            }
            current.confirmation = .ready(SweepConfirmationRecord(
                id: id, selection: selection, plan: plan, expiresAt: expiresAt
            ))
            return SweepConfirmation(id: id, itemCount: plan.itemCount, usage: plan.usage)
        }
    }

    package func clean(
        _ selection: SweepSelection, using method: SweepCleanupMethod
    ) throws -> SweepBatch {
        let operationID = UUID()
        let begin = try state.withLock { current -> (candidates: [SweepCandidate], scope: SweepScope?, plan: SweepDirectDeletionPlan?) in
            // The batch is detached. Do not start it for a caller already cancelled.
            try cancellationCheck()
            let candidates = try Self.validatedCandidates(
                scanID: selection.scanID, paths: selection.paths, state: current)
            let verified = try Self.makeSelection(scanID: selection.scanID, candidates: candidates,
                                                  revision: Self.registryRevision(scanID: selection.scanID, state: current))
            guard Self.matches(selection, verified) else { throw SweepFailure.notScanned }

            let plan: SweepDirectDeletionPlan?
            switch method {
            case .trash:
                plan = nil
            case .direct(let confirmation):
                guard !candidates.contains(where: \.isTrashOnly), current.junkScanID != selection.scanID
                else { throw SweepFailure.protectedLocation }
                guard case .ready(let saved)? = current.confirmation,
                      saved.id == confirmation.id,
                      saved.plan.itemCount == confirmation.itemCount,
                      saved.plan.usage == confirmation.usage,
                      Self.currentTimeIsValid(saved, now: now()),
                      Self.matches(saved.selection, verified)
                else { throw SweepFailure.invalidConfirmation }
                plan = saved.plan
            }

            current.operationID = operationID
            current.confirmation = nil
            return (candidates, Self.scope(for: selection.scanID, state: current), plan)
        }
        return SweepBatch(total: begin.candidates.count) { [self] report in
            await runCleanup(
                operationID: operationID, candidates: begin.candidates,
                scope: begin.scope, directPlan: begin.plan, report: report)
        }
    }

    package func undo(_ receipt: SweepUndoReceipt) throws -> SweepBatch {
        let operationID = UUID()
        let (urls, undoSet) = try state.withLock { current -> ([URL], SweepUndoRecordSet) in
            try cancellationCheck()
            guard current.operationID == nil, !current.isScanning else { throw SweepFailure.busy }
            guard let saved = current.undoRecords[receipt.id], !saved.records.isEmpty else {
                throw SweepFailure.undoUnavailable
            }
            current.operationID = operationID
            current.confirmation = nil
            let urls = saved.records.keys.sorted(by: Self.urlOrder)
            return (urls, saved)
        }
        return SweepBatch(total: urls.count) { [self] report in
            await runUndo(operationID: operationID, receipt: receipt, urls: urls, undoSet: undoSet, report: report)
        }
    }

    private func runCleanup(
        operationID: UUID, candidates: [SweepCandidate],
        scope: SweepScope?, directPlan: SweepDirectDeletionPlan?, report: SweepBatchProgressReporter
    ) async -> SweepBatchResult {
        let scopedFolder = Self.folderURL(in: scope)
        let startedScope = scopedFolder?.startAccessingSecurityScopedResource() ?? false
        defer {
            if startedScope { scopedFolder?.stopAccessingSecurityScopedResource() }
            endOperation(operationID)
        }

        if let directPlan {
            let outcomes: [SweepDirectDeletionOutcome]
            do {
                outcomes = try await actions.deleteImmediately(directPlan, cancellationCheck, report)
            } catch {
                let outcome: SweepItemOutcome
                if error is CancellationError {
                    outcome = .notStarted
                } else {
                    outcome = .failed(error as? SweepFailure ?? Self.failure(for: error))
                }
                let items = candidates.map { SweepBatchItemResult(url: $0.url, outcome: outcome) }
                report(candidates.count)
                return SweepBatchResult(items: items, undoReceipt: nil)
            }
            let items = zip(candidates, outcomes).map {
                let mapped = Self.directOutcome($1)
                return SweepBatchItemResult(
                    url: $0.url, outcome: mapped.outcome, partialDeletedCount: mapped.partialDeletedCount)
            }
            return SweepBatchResult(items: items, undoReceipt: nil)
        }

        var outcomes: [SweepBatchItemResult] = []
        outcomes.reserveCapacity(candidates.count)
        var trashed: [URL: SweepTrashRecord] = [:]
        var cancellationReached = false
        for (index, candidate) in candidates.enumerated() {
            let outcome: SweepItemOutcome
            var canRestoreInFinderOnly = false
            if cancellationReached || Task<Never, Never>.isCancelled {
                cancellationReached = true
                outcome = .notStarted
            } else {
                do {
                    try Task<Never, Never>.checkCancellation()
                    let record = try await actions.trash(candidate, cancellationCheck)
                    if record.canUndoInApp {
                        trashed[record.originalURL] = record
                    } else {
                        canRestoreInFinderOnly = true
                    }
                    outcome = .trashed
                } catch is CancellationError {
                    cancellationReached = true
                    outcome = .notStarted
                } catch let failure as SweepFailure {
                    outcome = .failed(failure)
                } catch {
                    outcome = .failed(Self.failure(for: error))
                }
            }
            outcomes.append(SweepBatchItemResult(
                url: candidate.url, outcome: outcome, canRestoreInFinderOnly: canRestoreInFinderOnly
            ))
            report(index + 1)
        }

        let didTrashAnything = outcomes.contains { $0.outcome == .trashed }
        let receipt = didTrashAnything ? storeUndoRecords(trashed, scope: scope) : nil
        return SweepBatchResult(items: outcomes, undoReceipt: receipt)
    }

    private static func directOutcome(
        _ outcome: SweepDirectDeletionOutcome
    ) -> (outcome: SweepItemOutcome, partialDeletedCount: Int?) {
        switch outcome {
        case .deleted: (.deleted, nil)
        case .failed(let failure): (.failed(failure), nil)
        case .partialFailure(let deletedCount, let failure): (.failed(failure), deletedCount)
        case .notStarted: (.notStarted, nil)
        }
    }

    private func runUndo(
        operationID: UUID, receipt: SweepUndoReceipt, urls: [URL], undoSet: SweepUndoRecordSet,
        report: SweepBatchProgressReporter
    ) async -> SweepBatchResult {
        let startedScope = undoSet.scopedFolder?.startAccessingSecurityScopedResource() ?? false
        defer {
            if startedScope { undoSet.scopedFolder?.stopAccessingSecurityScopedResource() }
            endOperation(operationID)
        }

        var outcomes: [SweepBatchItemResult] = []
        outcomes.reserveCapacity(urls.count)
        var pending = undoSet.records
        var cancellationReached = false
        for (index, url) in urls.enumerated() {
            let outcome: SweepItemOutcome
            if cancellationReached || Task<Never, Never>.isCancelled {
                cancellationReached = true
                outcome = .notStarted
            } else if let record = pending[url] {
                do {
                    try Task<Never, Never>.checkCancellation()
                    try await actions.undo(record, cancellationCheck)
                    pending.removeValue(forKey: url)
                    outcome = .restored
                } catch is CancellationError {
                    cancellationReached = true
                    outcome = .notStarted
                } catch let failure as SweepFailure {
                    if failure == .trashItemGone { pending.removeValue(forKey: url) }
                    outcome = .failed(failure)
                } catch {
                    outcome = .failed(Self.failure(for: error))
                }
            } else {
                outcome = .notStarted
            }
            outcomes.append(SweepBatchItemResult(url: url, outcome: outcome))
            report(index + 1)
        }

        let remainingReceipt = updateUndoRecords(id: receipt.id, pending: pending)
        return SweepBatchResult(items: outcomes, undoReceipt: remainingReceipt)
    }

    private func storeUndoRecords(_ records: [URL: SweepTrashRecord], scope: SweepScope?) -> SweepUndoReceipt? {
        let id = UUID()
        let saved = SweepUndoRecordSet(scopedFolder: Self.folderURL(in: scope), records: records)
        state.withLock { current in
            current.undoRecords = records.isEmpty ? [:] : [id: saved]
        }
        return records.isEmpty ? nil : SweepUndoReceipt(id: id)
    }

    private func updateUndoRecords(id: UUID, pending: [URL: SweepTrashRecord]) -> SweepUndoReceipt? {
        state.withLock { current in
            guard !pending.isEmpty else {
                current.undoRecords.removeValue(forKey: id)
                return nil
            }
            guard let saved = current.undoRecords[id] else { return nil }
            current.undoRecords[id] = SweepUndoRecordSet(scopedFolder: saved.scopedFolder, records: pending)
            return SweepUndoReceipt(id: id)
        }
    }

    private func endOperation(_ id: UUID) {
        state.withLock { current in
            if current.operationID == id { current.operationID = nil }
        }
    }

    private func isCurrentScan(id: UUID) -> Bool {
        state.withLock { $0.scanID == id && $0.isScanning }
    }

    private func install(_ inventory: SweepInventory, id: UUID) -> SweepScanResult? {
        state.withLock { current in
            guard current.scanID == id, current.isScanning, current.operationID == nil else { return nil }
            guard let rootURL = inventory.root.url else { return nil }
            current.registry = SweepScanRegistry(
                candidates: inventory.candidates, directoryTargets: inventory.directoryTargets, rootURL: rootURL)
            current.isScanning = false
            return SweepScanResult(id: id, root: inventory.root, coverage: inventory.coverage)
        }
    }

    private func finishScan(id: UUID) {
        state.withLock { current in
            guard current.scanID == id else { return }
            current.isScanning = false
            current.scanHandle = nil
        }
    }

    private func failScan(id: UUID) {
        state.withLock { current in
            guard current.scanID == id else { return }
            current.scanID = nil
            current.isScanning = false
            current.scanHandle = nil
            current.registry = nil
            current.scope = nil
            current.confirmation = nil
        }
    }

    private func cancelScan(id: UUID) {
        let handle = state.withLock { current -> SweepScanHandle? in
            guard current.scanID == id, current.isScanning else { return nil }
            let handle = current.scanHandle
            current.scanID = nil
            current.isScanning = false
            current.scanHandle = nil
            current.registry = nil
            current.scope = nil
            current.confirmation = nil
            return handle
        }
        handle?.cancel()
    }

    private static func validatedCandidates(
        scanID: UUID, paths: Set<URL>, state current: SweepServiceState
    ) throws -> [SweepCandidate] {
        let registered: [URL: SweepCandidate]
        if current.scanID == scanID {
            guard current.operationID == nil, !current.isScanning else { throw SweepFailure.busy }
            guard let registry = current.registry else { throw SweepFailure.notScanned }
            registered = registry.candidates
        } else if current.junkScanID == scanID {
            guard current.operationID == nil, !current.isJunkScanning else { throw SweepFailure.busy }
            guard let junkCandidates = current.junkCandidates else { throw SweepFailure.notScanned }
            registered = junkCandidates
        } else {
            throw SweepFailure.notScanned
        }
        guard !paths.isEmpty else { throw SweepFailure.emptySelection }
        guard paths.count <= maximumSelectionCount else { throw SweepFailure.selectionTooLarge }

        var candidates: [SweepCandidate] = []
        candidates.reserveCapacity(paths.count)
        for path in paths {
            guard path.isFileURL, let candidate = registered[path],
                  path.absoluteString == candidate.url.absoluteString
            else { throw SweepFailure.notScanned }
            candidates.append(candidate)
        }
        candidates.sort { urlOrder($0.url, $1.url) }
        try rejectOverlaps(candidates.map(\.url))
        return candidates
    }

    /// 「磁盘图谱」的选择要核对分支刷新的版本；缓存与残留的凭据不会被刷新，版本恒为 0。
    private static func registryRevision(scanID: UUID, state current: SweepServiceState) -> UInt64 {
        current.scanID == scanID ? current.registry?.revision ?? 0 : 0
    }

    /// 只有「磁盘图谱」的文件夹扫描需要安全作用域；缓存与残留的位置都在用户主目录的已知位置里。
    private static func scope(for scanID: UUID, state current: SweepServiceState) -> SweepScope? {
        current.scanID == scanID ? current.scope : nil
    }

    private static func makeSelection(scanID: UUID, candidates: [SweepCandidate], revision: UInt64) throws -> SweepSelection {
        var allocated: Int64 = 0
        var logical: Int64 = 0
        for candidate in candidates {
            let nextAllocated = allocated.addingReportingOverflow(candidate.usage.allocated)
            let nextLogical = logical.addingReportingOverflow(candidate.usage.logical)
            guard !nextAllocated.overflow, !nextLogical.overflow else {
                throw SweepFailure.fileSystem(code: EOVERFLOW)
            }
            allocated = nextAllocated.partialValue
            logical = nextLogical.partialValue
        }
        let usage = SweepUsage(allocated: allocated, logical: logical)
        return SweepSelection(scanID: scanID, paths: Set(candidates.map(\.url)), usage: usage, registryRevision: revision)
    }

    private static func matches(_ left: SweepSelection, _ right: SweepSelection) -> Bool {
        left.scanID == right.scanID && left.paths == right.paths && left.usage == right.usage
            && left.count == right.count && left.registryRevision == right.registryRevision
    }

    private static func rejectOverlaps(_ urls: [URL]) throws {
        let paths = urls.map { $0.standardizedFileURL.pathComponents }.sorted {
            for (left, right) in zip($0, $1) where left != right { return left < right }
            return $0.count < $1.count
        }
        guard paths.count > 1 else { return }
        for index in 0..<(paths.count - 1) {
            let parent = paths[index]
            let child = paths[index + 1]
            if parent.count < child.count && child.starts(with: parent) {
                throw SweepFailure.overlappingSelection
            }
        }
    }

    private static func urlOrder(_ left: URL, _ right: URL) -> Bool {
        left.path == right.path ? left.absoluteString < right.absoluteString : left.path < right.path
    }

    private static func folderURL(in scope: SweepScope?) -> URL? {
        guard case .folder(let url) = scope else { return nil }
        return url
    }

    private static func currentTimeIsValid(_ confirmation: SweepConfirmationRecord, now: ContinuousClock.Instant) -> Bool {
        now < confirmation.expiresAt
    }

    private static func failure(for error: any Error) -> SweepFailure {
        let nsError = error as NSError
        return .fileSystem(code: Int32(clamping: nsError.code))
    }
}

private let cancellationCheck: SweepCancellationCheck = {
    try Task<Never, Never>.checkCancellation()
}
