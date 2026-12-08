import Foundation
import HalcyonCore
import HalcyonPlatform
import SwiftUI

@MainActor
final class SweepJunkModel: ObservableObject {
    enum Phase: Equatable {
        case idle
        case scanning(SweepJunkProgress?)
        case ready
        case cleaning(completed: Int, total: Int)
        case undoing(completed: Int, total: Int)
    }

    @Published private(set) var phase: Phase = .idle
    @Published private(set) var result: SweepJunkScanResult?
    @Published private(set) var plan: SweepJunkPlan?
    @Published private(set) var outcome: SweepJunkOutcome?
    @Published private(set) var errorMessage: String?
    @Published var expandedCategories: Set<SweepJunkCategory> = []

    private var scanTask: Task<Void, Never>?
    private var activeScanID: UUID?
    private var activeBatchID: UUID?
    private let fullDiskAccessProbe: @MainActor () -> Bool

    init(fullDiskAccessProbe: @escaping @MainActor () -> Bool = { FullDiskAccessProbe.openError() == 0 }) {
        self.fullDiskAccessProbe = fullDiskAccessProbe
    }

    var isBusy: Bool {
        switch phase {
        case .scanning, .cleaning, .undoing:
            return true
        case .idle, .ready:
            return false
        }
    }

    var canUndo: Bool {
        guard !isBusy, let outcome, outcome.undoReceipt != nil,
            SweepTrashRecoveryPolicy.allowsAppUndo(
                afterDeniedLocations: outcome.trashAccessDeniedLocations,
                fullDiskAccessProbe: fullDiskAccessProbe)
        else { return false }
        return outcome.trashedCount == 0
            || outcome.finderOnlyLocations.count < outcome.trashedCount
    }

    func startScan(using service: any SweepService) {
        if case .cleaning = phase { return }
        if case .undoing = phase { return }

        scanTask?.cancel()
        let scanID = UUID()
        activeScanID = scanID
        let previousResult = result
        let previousPlan = plan
        phase = .scanning(nil)
        errorMessage = nil

        scanTask = Task { @MainActor [weak self] in
            do {
                for try await event in service.scanJunk() {
                    guard let self, self.activeScanID == scanID else { return }
                    guard !Task.isCancelled else {
                        self.activeScanID = nil
                        self.scanTask = nil
                        self.phase = previousResult == nil ? .idle : .ready
                        return
                    }

                    switch event {
                    case .progress(let progress):
                        self.phase = .scanning(progress)
                    case .finished(let result):
                        self.result = result
                        self.plan = SweepJunkPlan(report: result.report, preserving: previousPlan)
                        self.activeScanID = nil
                        self.scanTask = nil
                        self.phase = .ready
                        return
                    }
                }
                throw SweepFailure.scanEndedWithoutResult
            } catch {
                guard let self, self.activeScanID == scanID else { return }
                self.activeScanID = nil
                self.scanTask = nil
                if Task.isCancelled || error is CancellationError {
                    self.phase = previousResult == nil ? .idle : .ready
                } else {
                    self.errorMessage = Self.userMessage(for: error)
                    self.phase = previousResult == nil ? .idle : .ready
                }
            }
        }
    }

    func cancelScan() {
        guard activeScanID != nil else { return }
        scanTask?.cancel()
        scanTask = nil
        activeScanID = nil
        phase = result == nil ? .idle : .ready
    }

    func setSelected(_ selected: Bool, url: URL) {
        guard phase == .ready, var plan else { return }
        plan.setSelected(selected, url: url)
        self.plan = plan
    }

    func setSelected(_ selected: Bool, group: SweepJunkGroup) {
        guard phase == .ready, var plan else { return }
        plan.setSelected(selected, group: group)
        self.plan = plan
    }

    func setSelected(_ selected: Bool, category: SweepJunkCategory) {
        guard phase == .ready, var plan else { return }
        plan.setSelected(selected, category: category)
        self.plan = plan
    }

    func clean(using service: any SweepService) async {
        guard phase == .ready, let result, var workingPlan = plan else { return }
        let items = workingPlan.itemsToClean(limit: SweepFeaturesModel.batchLimit)
        guard !items.isEmpty else { return }

        let selectedCount = workingPlan.selectedTotals().count
        let operationID = UUID()
        activeBatchID = operationID
        phase = .cleaning(completed: 0, total: items.count)
        errorMessage = nil
        defer {
            if activeBatchID == operationID {
                activeBatchID = nil
                phase = .ready
            }
        }

        do {
            let selection = try await service.prepareSelection(
                scanID: result.id, paths: Set(items.map(\.url)))
            guard activeBatchID == operationID else { return }
            let batch = try service.clean(selection, using: .trash)
            let progressStream = batch.progress
            let progressTask = Task { @MainActor [weak self] in
                for await progress in progressStream {
                    guard let self, self.activeBatchID == operationID else { return }
                    self.phase = .cleaning(completed: progress.completed, total: progress.total)
                }
            }
            defer { progressTask.cancel() }

            let batchResult = try await batch.result()
            guard activeBatchID == operationID else { return }

            let itemsByURL = Dictionary(uniqueKeysWithValues: items.map { ($0.url, $0) })
            var trashedCount = 0
            var reclaimedBytes: Int64 = 0
            var failures: [SweepJunkOutcome.Failure] = []
            var removedURLs: [URL] = []
            var finderOnlyLocations: [URL] = []

            for itemResult in batchResult.items {
                switch itemResult.outcome {
                case .trashed, .deleted:
                    trashedCount += 1
                    let allocated = itemsByURL[itemResult.url]?.usage?.allocated ?? 0
                    let (sum, overflow) = reclaimedBytes.addingReportingOverflow(allocated)
                    reclaimedBytes = overflow ? .max : sum
                    removedURLs.append(itemResult.url)
                    if itemResult.canRestoreInFinderOnly {
                        finderOnlyLocations.append(itemResult.url)
                    }
                case .failed(let failure):
                    failures.append(SweepJunkOutcome.Failure(
                        url: itemResult.url,
                        name: itemsByURL[itemResult.url]?.name ?? itemResult.url.lastPathComponent,
                        message: failure.userMessage))
                case .restored, .notStarted:
                    break
                }
            }

            workingPlan.markRemoved(removedURLs)
            self.plan = workingPlan
            outcome = SweepJunkOutcome(
                trashedCount: trashedCount,
                reclaimedBytes: reclaimedBytes,
                failures: failures,
                deferredCount: max(0, selectedCount - items.count),
                undoReceipt: batchResult.undoReceipt,
                finderOnlyLocations: finderOnlyLocations,
                trashAccessDeniedLocations: [],
                restoredCount: 0)
        } catch {
            if activeBatchID == operationID {
                errorMessage = Self.userMessage(for: error)
            }
        }
    }

    func undo(using service: any SweepService) async {
        guard canUndo, var updatedOutcome = outcome, let receipt = updatedOutcome.undoReceipt else {
            return
        }

        let total = max(
            0,
            updatedOutcome.trashedCount - updatedOutcome.finderOnlyLocations.count
                - updatedOutcome.restoredCount)
        let operationID = UUID()
        activeBatchID = operationID
        phase = .undoing(completed: 0, total: total)
        errorMessage = nil
        defer {
            if activeBatchID == operationID {
                activeBatchID = nil
                phase = .ready
            }
        }

        do {
            let batch = try service.undo(receipt)
            let progressStream = batch.progress
            let progressTask = Task { @MainActor [weak self] in
                for await progress in progressStream {
                    guard let self, self.activeBatchID == operationID else { return }
                    self.phase = .undoing(completed: progress.completed, total: progress.total)
                }
            }
            defer { progressTask.cancel() }

            let batchResult = try await batch.result()
            guard activeBatchID == operationID else { return }

            let restoredURLs = batchResult.items.compactMap { item -> URL? in
                guard item.outcome == .restored else { return nil }
                return item.url
            }
            if var plan {
                plan.markRestored(restoredURLs)
                self.plan = plan
            }
            let (restoredCount, overflow) = updatedOutcome.restoredCount
                .addingReportingOverflow(restoredURLs.count)
            updatedOutcome.restoredCount = overflow
                ? updatedOutcome.trashedCount
                : min(restoredCount, updatedOutcome.trashedCount)
            updatedOutcome.undoReceipt = batchResult.undoReceipt
            updatedOutcome.trashAccessDeniedLocations = batchResult.trashAccessDeniedLocations
            outcome = updatedOutcome
        } catch {
            if activeBatchID == operationID {
                errorMessage = Self.userMessage(for: error)
            }
        }
    }

    func dismissOutcome() {
        guard !isBusy else { return }
        outcome = nil
    }

    private static func userMessage(for error: Error) -> String {
        (error as? SweepFailure)?.userMessage ?? error.localizedDescription
    }

    deinit {
        scanTask?.cancel()
    }
}

struct SweepJunkOutcome: Equatable {
    struct Failure: Equatable {
        let url: URL
        let name: String
        let message: String
    }

    let trashedCount: Int
    let reclaimedBytes: Int64
    let failures: [Failure]
    let deferredCount: Int
    var undoReceipt: SweepUndoReceipt?
    var finderOnlyLocations: [URL]
    var trashAccessDeniedLocations: [URL]
    var restoredCount: Int
}
