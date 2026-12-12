import Foundation
import Testing

@testable import HalcyonCore
@testable import HalcyonPlatform
@testable import HalcyonApp

@MainActor
private final class ProbeState {
    var allowed = false
    var calls = 0
}

@Suite
struct SweepJunkModelTests {

    @Test
    func displayNamesKeepDistinctDeveloperEntriesAndSimulatorDetails() {
        let xcode = SweepOwner(identifier: "com.apple.dt.Xcode", name: "Xcode")
        let derivedData = SweepJunkFixtures.item(
            "Halcyon-abcdefghijklmnopqrstuvwxyz", group: .xcodeDerivedData, owner: xcode)
        let moduleCache = SweepJunkFixtures.item(
            "ModuleCache.noindex", group: .xcodeDerivedData, owner: xcode)
        let shortSuffix = SweepJunkFixtures.item(
            "Halcyon-build", group: .xcodeDerivedData, owner: xcode)
        let archive = SweepJunkFixtures.item(
            "Halcyon-2026-12-07.xcarchive", group: .xcodeArchives, owner: xcode)
        let deviceSupport = SweepJunkFixtures.item("18.0", group: .deviceSupport, owner: xcode)
        let simulatorCache = SweepJunkFixtures.item(
            "com.apple.WebKit", group: .simulatorCaches, owner: xcode)
        let simulator = SweepJunkFixtures.item(
            "A1B2C3", group: .unavailableSimulators,
            owner: SweepOwner(identifier: "com.apple.iphonesimulator", name: "Simulator"),
            detail: "iPhone 16 Pro · iOS 18.0")

        #expect(derivedData.displayName == "Halcyon")
        #expect(moduleCache.displayName == "ModuleCache.noindex")
        #expect(shortSuffix.displayName == "Halcyon-build")
        #expect(archive.displayName == "Halcyon-2026-12-07.xcarchive")
        #expect(deviceSupport.displayName == "18.0")
        #expect(simulatorCache.displayName == "com.apple.WebKit")
        #expect(simulator.displayName == "iPhone 16 Pro · iOS 18.0")
    }
    @Test
    @MainActor
    func scanProgressTransitionsToReadyAndSelectsOnlySafeItems() async {
        let safe = SweepJunkFixtures.item("Safe cache", allocated: 120)
        let review = SweepJunkFixtures.item("Review cache", risk: .review, allocated: 240)
        let confirm = SweepJunkFixtures.item("Confirm cache", risk: .confirm, allocated: 360)
        let result = SweepJunkFixtures.result([safe, review, confirm])
        let (stream, continuation) = AsyncThrowingStream<SweepJunkScanEvent, Error>.makeStream()
        let service = FakeSweepService()
        service.junkScanStream = stream
        let model = SweepJunkModel()

        model.startScan(using: service)
        #expect(model.phase == .scanning(nil))
        await service.waitForJunkScanCall()

        let progress = SweepJunkProgress(completedLocations: 1, totalLocations: 3, foundBytes: 480)
        continuation.yield(.progress(progress))
        await waitForJunkPhase(model, .scanning(progress))

        continuation.yield(.finished(result))
        continuation.finish()
        await waitForJunkPhase(model, .ready)

        #expect(model.result == result)
        #expect(model.plan?.isSelected(safe.url) == true)
        #expect(model.plan?.isSelected(review.url) == false)
        #expect(model.plan?.isSelected(confirm.url) == false)
    }

    @Test
    @MainActor
    func cancellingRescanRestoresThePreviousReadyState() async {
        let safe = SweepJunkFixtures.item("Preserved cache", allocated: 512)
        let firstResult = SweepJunkFixtures.result([safe])
        let service = FakeSweepService()
        service.junkScanStream = SweepJunkFixtures.scanStream(for: firstResult)
        let model = SweepJunkModel()
        model.startScan(using: service)
        await waitForJunkPhase(model, .ready)

        let previousResult = model.result
        let previousPlan = model.plan
        let (stream, continuation) = AsyncThrowingStream<SweepJunkScanEvent, Error>.makeStream()
        service.junkScanStream = stream
        let previousCallCount = service.junkScanCalls
        model.startScan(using: service)
        await service.waitForJunkScanCall(after: previousCallCount)
        #expect(model.phase == .scanning(nil))

        model.cancelScan()
        continuation.finish()
        await waitForJunkPhase(model, .ready)

        #expect(model.result == previousResult)
        #expect(model.plan == previousPlan)
    }

    @Test
    @MainActor
    func cleanRemovesSuccessfulItemsAndKeepsFailuresSelectedWithTheirMessage() async throws {
        let trashed = SweepJunkFixtures.item("Trashed cache", allocated: 100)
        let failed = SweepJunkFixtures.item("Failed cache", allocated: 250)
        let (model, service, _) = await Self.readyModel(items: [trashed, failed])
        let receipt = SweepUndoReceipt(id: UUID())
        service.cleanBatchResult = SweepBatchResult(
            items: [
                SweepBatchItemResult(url: trashed.url, outcome: .trashed),
                SweepBatchItemResult(url: failed.url, outcome: .failed(.permissionDenied)),
            ],
            undoReceipt: receipt)

        await model.clean(using: service)

        let outcome = try #require(model.outcome)
        #expect(model.plan?.isRemoved(trashed.url) == true)
        #expect(model.plan?.isRemoved(failed.url) == false)
        #expect(model.plan?.isSelected(failed.url) == true)
        #expect(outcome.trashedCount == 1)
        #expect(outcome.reclaimedBytes == 100)
        #expect(outcome.failures == [
            SweepJunkOutcome.Failure(
                url: failed.url, name: failed.name, message: SweepFailure.permissionDenied.userMessage),
        ])
        #expect(outcome.undoReceipt == receipt)
    }

    @Test
    @MainActor
    func cleanDefersSelectedItemsBeyondTheBatchLimit() async throws {
        let items = (0..<1_025).map { index in
            SweepJunkFixtures.item("Deferred-\(index)", allocated: 1)
        }
        let (model, service, _) = await Self.readyModel(items: items)
        #expect(model.expandedCategories.isEmpty)
        #expect(model.browse.visibleURLs.count == items.count)
        #expect(model.browse.sections.first?.items.count == items.count)
        let receipt = SweepUndoReceipt(id: UUID())
        service.cleanBatchResult = SweepBatchResult(
            items: items.prefix(1_024).map { SweepBatchItemResult(url: $0.url, outcome: .trashed) },
            undoReceipt: receipt)

        await model.clean(using: service)

        let outcome = try #require(model.outcome)
        #expect(outcome.trashedCount == 1_024)
        #expect(outcome.deferredCount == 1)
        #expect(service.cleanCalls.first?.0.paths.count == 1_024)
    }

    @Test
    @MainActor
    func undoingAllItemsClearsTheReceipt() async throws {
        let item = SweepJunkFixtures.item("Restored cache", allocated: 64)
        let (model, service, _) = await Self.readyModel(items: [item])
        let receipt = SweepUndoReceipt(id: UUID())
        service.cleanBatchResult = SweepBatchResult(
            items: [SweepBatchItemResult(url: item.url, outcome: .trashed)], undoReceipt: receipt)
        await model.clean(using: service)

        service.undoBatchResult = SweepBatchResult(
            items: [SweepBatchItemResult(url: item.url, outcome: .restored)], undoReceipt: nil)
        await model.undo(using: service)

        let outcome = try #require(model.outcome)
        #expect(outcome.restoredCount == 1)
        #expect(outcome.undoReceipt == nil)
        #expect(!model.canUndo)
    }

    @Test
    @MainActor
    func partialUndoKeepsTheReceiptUntilAccessIsGrantedForRetry() async throws {
        let restored = SweepJunkFixtures.item("Restored item", allocated: 80)
        let denied = SweepJunkFixtures.item("Denied item", allocated: 96)
        let probeState = ProbeState()
        let (model, service, _) = await Self.readyModel(
            items: [restored, denied], fullDiskAccessProbe: { probeState.allowed })
        let receipt = SweepUndoReceipt(id: UUID())
        service.cleanBatchResult = SweepBatchResult(
            items: [
                SweepBatchItemResult(url: restored.url, outcome: .trashed),
                SweepBatchItemResult(url: denied.url, outcome: .trashed),
            ],
            undoReceipt: receipt)
        await model.clean(using: service)

        let protectedLocation = URL(fileURLWithPath: "/Users/test/.Trash")
        service.undoBatchResult = SweepBatchResult(
            items: [
                SweepBatchItemResult(url: restored.url, outcome: .restored),
                SweepBatchItemResult(
                    url: denied.url, outcome: .failed(.trashAccessDenied(location: protectedLocation))),
            ],
            undoReceipt: receipt)
        await model.undo(using: service)

        let outcome = try #require(model.outcome)
        #expect(outcome.restoredCount == 1)
        #expect(outcome.undoReceipt == receipt)
        #expect(outcome.trashAccessDeniedLocations == [protectedLocation])
        #expect(!model.canUndo)

        probeState.allowed = true
        #expect(model.canUndo)
        service.undoBatchResult = SweepBatchResult(
            items: [SweepBatchItemResult(url: denied.url, outcome: .restored)],
            undoReceipt: nil)
        await model.undo(using: service)

        let retriedOutcome = try #require(model.outcome)
        #expect(retriedOutcome.restoredCount == 2)
        #expect(retriedOutcome.undoReceipt == nil)
        #expect(!model.canUndo)
    }

    @Test
    @MainActor
    func deniedRecoveryOnlyChecksFullDiskAccessWhenAPathWasDenied() {
        let location = URL(fileURLWithPath: "/Users/test/.Trash")
        let probeState = ProbeState()

        let allowedWithoutDenial = SweepTrashRecoveryPolicy.allowsAppUndo(
            afterDeniedLocations: [],
            fullDiskAccessProbe: { probeState.calls += 1; return false })
        let allowedWithoutAccess = SweepTrashRecoveryPolicy.allowsAppUndo(
            afterDeniedLocations: [location], fullDiskAccessProbe: { false })
        let allowedWithAccess = SweepTrashRecoveryPolicy.allowsAppUndo(
            afterDeniedLocations: [location], fullDiskAccessProbe: { true })

        #expect(allowedWithoutDenial)
        #expect(probeState.calls == 0)
        #expect(!allowedWithoutAccess)
        #expect(allowedWithAccess)
    }

    @Test
    @MainActor
    func busyServiceFailureIsShownToTheUser() async throws {
        let item = SweepJunkFixtures.item("Busy cache")
        let (model, service, _) = await Self.readyModel(items: [item])
        service.prepareSelectionFailure = SweepFailure.busy

        await model.clean(using: service)

        #expect(model.errorMessage == SweepFailure.busy.userMessage)
    }

    @Test
    @MainActor
    func selectingVisibleItemsLeavesHiddenAndUnsafeItemsUnchanged() async {
        let visibleSafe = SweepJunkFixtures.item("visible needle safe", allocated: 10)
        let visibleReview = SweepJunkFixtures.item(
            "visible needle review", risk: .review, allocated: 20)
        let hiddenSafe = SweepJunkFixtures.item("hidden safe", allocated: 30)
        let hiddenReview = SweepJunkFixtures.item("hidden review", risk: .review, allocated: 35)
        let confirm = SweepJunkFixtures.item(
            "visible needle confirm", risk: .confirm, allocated: 40)
        let running = SweepJunkFixtures.item(
            "visible needle running", allocated: 50, availability: .applicationRunning(name: "Safari"))
        let revealOnly = SweepJunkFixtures.item(
            "visible needle reveal", disposition: .revealOnly, allocated: 60)
        let (model, _, _) = await Self.readyModel(
            items: [visibleSafe, visibleReview, hiddenSafe, hiddenReview, confirm, running, revealOnly])

        model.query = SweepJunkQuery(searchText: "needle")
        #expect(model.browse.visibleURLs == Set([
            visibleSafe.url, visibleReview.url, confirm.url, running.url, revealOnly.url,
        ]))

        model.setSelectedVisible(true)

        #expect(model.plan?.isSelected(visibleSafe.url) == true)
        #expect(model.plan?.isSelected(visibleReview.url) == true)
        #expect(model.plan?.isSelected(hiddenSafe.url) == true)
        #expect(model.plan?.isSelected(hiddenReview.url) == false)
        #expect(model.plan?.isSelected(confirm.url) == false)
        #expect(model.plan?.isSelected(running.url) == false)
        #expect(model.plan?.isSelected(revealOnly.url) == false)

        #expect(model.selectionSummary.visible.count == 2)
        #expect(model.selectionSummary.visible.allocated == 30)
        #expect(model.selectionSummary.hidden.count == 1)
        #expect(model.selectionSummary.hidden.allocated == 30)
        #expect(model.selectionSummary.total.count == 3)
        #expect(model.selectionSummary.total.allocated == 60)
        #expect(
            model.selectionSummary.total.count
                == model.selectionSummary.visible.count + model.selectionSummary.hidden.count)
        #expect(
            model.selectionSummary.total.allocated
                == model.selectionSummary.visible.allocated + model.selectionSummary.hidden.allocated)
    }

    @Test
    @MainActor
    func reviewSelectionIncludesSelectedItemsAndSelectionChangesDoNotRebuildBrowse() async {
        let focusedOut = SweepJunkFixtures.item("Focused out", category: .userCaches, allocated: 10)
        let focusedIn = SweepJunkFixtures.item(
            "Focused in", category: .developer, group: .xcodeCaches, allocated: 20)
        let (model, _, _) = await Self.readyModel(items: [focusedOut, focusedIn])

        model.focus(.developer)
        #expect(model.browse.visibleURLs == Set([focusedIn.url]))
        #expect(model.selectionSummary.hidden.count == 1)
        #expect(model.selectionSummary.hidden.allocated == 10)

        model.reviewSelection()

        #expect(model.query.scope == .selected)
        #expect(model.browse.visibleURLs == Set([focusedOut.url, focusedIn.url]))
        #expect(model.browse.visibleURLs == Set([focusedOut.url, focusedIn.url].filter {
            model.plan?.isSelected($0) == true
        }))

        model.setSelected(false, url: focusedIn.url)

        #expect(model.browse.visibleURLs == Set([focusedOut.url, focusedIn.url]))
        #expect(model.browse.visibleItems.contains { $0.url == focusedIn.url })
        #expect(model.plan?.isSelected(focusedIn.url) == false)
        #expect(model.selectionSummary.total.count == 1)
        #expect(model.selectionSummary.total.allocated == 10)
    }

    @Test
    @MainActor
    func deselectingVisibleItemsPreservesHiddenSelectionUntilClearSelection() async {
        let visible = SweepJunkFixtures.item(
            "Visible selected", category: .developer, group: .xcodeCaches, allocated: 12)
        let hidden = SweepJunkFixtures.item("Hidden selected", category: .userCaches, allocated: 34)
        let (model, _, _) = await Self.readyModel(items: [visible, hidden])

        model.focus(.developer)
        model.setSelectedVisible(false)

        #expect(model.plan?.isSelected(visible.url) == false)
        #expect(model.plan?.isSelected(hidden.url) == true)
        #expect(model.selectionSummary.total.count == 1)
        #expect(model.selectionSummary.total.allocated == 34)
        #expect(model.selectionSummary.hidden.count == 1)

        model.clearSelection()

        #expect(model.plan?.isSelected(visible.url) == false)
        #expect(model.plan?.isSelected(hidden.url) == false)
        #expect(model.selectionSummary.total.count == 0)
        #expect(model.selectionSummary.total.allocated == 0)
        #expect(model.selectionSummary.hidden.count == 0)
    }

    @Test
    @MainActor
    func needsReviewScopeKeepsConfirmItemsOutOfBulkSelection() async {
        let safe = SweepJunkFixtures.item("Safe")
        let review = SweepJunkFixtures.item("Review", risk: .review, allocated: 200)
        let confirm = SweepJunkFixtures.item("Confirm", risk: .confirm, allocated: 300)
        let (model, _, _) = await Self.readyModel(items: [safe, review, confirm])

        model.query = SweepJunkQuery(scope: .needsReview)
        #expect(model.browse.visibleURLs == Set([review.url, confirm.url]))
        #expect(model.selectionSummary.visibleSelectableCount == 2)
        #expect(model.selectionSummary.visibleBulkSelectableCount == 1)
        #expect(model.selectionSummary.visibleConfirmCount == 1)

        model.setSelectedVisible(true)

        #expect(model.plan?.isSelected(review.url) == true)
        #expect(model.plan?.isSelected(confirm.url) == false)
        #expect(model.selectionSummary.visibleMark == .all)

        let confirmA = SweepJunkFixtures.item("Confirm A", risk: .confirm, allocated: 1)
        let confirmB = SweepJunkFixtures.item("Confirm B", risk: .confirm, allocated: 2)
        let (allConfirmModel, _, _) = await Self.readyModel(items: [confirmA, confirmB])
        allConfirmModel.query = SweepJunkQuery(scope: .needsReview)
        allConfirmModel.setSelectedVisible(true)

        #expect(allConfirmModel.browse.visibleURLs == Set([confirmA.url, confirmB.url]))
        #expect(allConfirmModel.selectionSummary.visibleConfirmCount == 2)
        #expect(allConfirmModel.selectionSummary.visibleBulkSelectableCount == 0)
        #expect(allConfirmModel.selectionSummary.visibleMark == .none)
        #expect(allConfirmModel.selectionSummary.total.count == 0)
        #expect(allConfirmModel.plan?.isSelected(confirmA.url) == false)
        #expect(allConfirmModel.plan?.isSelected(confirmB.url) == false)
    }

    @Test
    @MainActor
    func visibleTotalsAndSkipSummaryRetainUnknownSizesAndCountEachReasonOnce() async {
        let known = SweepJunkFixtures.item("Known", allocated: 80)
        let unknown = SweepJunkFixtures.item("Unknown", allocated: nil)
        let runningZoo = SweepJunkFixtures.item(
            "Running Zoo", category: .developer, group: .xcodeCaches,
            allocated: 10, availability: .applicationRunning(name: "Zoo"))
        let runningAlfred = SweepJunkFixtures.item(
            "Running Alfred", allocated: 20, availability: .applicationRunning(name: "Alfred"))
        let runningRevealOnly = SweepJunkFixtures.item(
            "Running reveal only", disposition: .revealOnly, allocated: 30,
            availability: .applicationRunning(name: "Zoo"))
        let protectedRevealOnly = SweepJunkFixtures.item(
            "Protected reveal only", disposition: .revealOnly, allocated: 40,
            availability: .protected)
        let incompleteRevealOnly = SweepJunkFixtures.item(
            "Incomplete reveal only", disposition: .revealOnly, allocated: 50,
            availability: .incomplete)
        let revealOnly = SweepJunkFixtures.item(
            "Reveal only", disposition: .revealOnly, allocated: 60)
        let (model, _, _) = await Self.readyModel(items: [
            known, unknown, runningZoo, runningAlfred, runningRevealOnly,
            protectedRevealOnly, incompleteRevealOnly, revealOnly,
        ])

        #expect(model.browse.visibleTotals.count == 8)
        #expect(model.browse.visibleTotals.allocated == 290)
        #expect(model.browse.visibleTotals.isLowerBound)

        #expect(model.browse.skipped.runningCount == 3)
        #expect(model.browse.skipped.runningApplications == ["Alfred", "Zoo"])
        #expect(model.browse.skipped.protectedCount == 1)
        #expect(model.browse.skipped.incompleteCount == 1)
        #expect(model.browse.skipped.revealOnlyCount == 1)
        #expect(!model.browse.skipped.isEmpty)
        #expect(model.selectionSummary.visibleUnavailableCount == 6)

        let skipped = model.browse.skipped
        model.query = SweepJunkQuery(searchText: "running")
        #expect(model.selectionSummary.visibleUnavailableCount == 3)
        #expect(model.browse.skipped == skipped)

        model.query = SweepJunkQuery(category: .developer)
        #expect(model.selectionSummary.visibleUnavailableCount == 1)
        #expect(model.browse.skipped == skipped)

        model.query = SweepJunkQuery(scope: .skipped)
        #expect(model.selectionSummary.visibleUnavailableCount == 6)
        #expect(model.browse.skipped == skipped)
    }

    @Test
    func browseTotalsKeepIncompleteKnownSizeAsLowerBound() {
        let partial = SweepJunkFixtures.item("Partial size", allocated: 50, availability: .incomplete)
        let plan = SweepJunkPlan(report: SweepJunkFixtures.result([partial]).report)
        let browse = SweepJunkBrowse(plan: plan, query: SweepJunkQuery())

        #expect(browse.visibleTotals.allocated == 50)
        #expect(browse.visibleTotals.isLowerBound)
        #expect(browse.categories.first?.totals.allocated == 50)
        #expect(browse.categories.first?.totals.isLowerBound == true)
    }

    @Test
    func batchSelectionSummaryOnlyCountsCurrentResults() {
        let hiddenFirst = SweepJunkFixtures.item("Hidden first", allocated: 10)
        let visibleFirst = SweepJunkFixtures.item(
            "Visible first", category: .developer, group: .xcodeCaches, allocated: 20)
        let hiddenSecond = SweepJunkFixtures.item("Hidden second", allocated: 30)
        let visibleSecond = SweepJunkFixtures.item(
            "Visible second", category: .developer, group: .xcodeCaches, allocated: 40)
        let hiddenThird = SweepJunkFixtures.item("Hidden third", allocated: 50)
        let plan = SweepJunkPlan(
            report: SweepJunkFixtures.result([
                hiddenFirst, visibleFirst, hiddenSecond, visibleSecond, hiddenThird,
            ]).report)
        let browse = SweepJunkBrowse(plan: plan, query: SweepJunkQuery(category: .developer))

        let filtered = SweepJunkSelectionSummary(plan: plan, browse: browse, batchLimit: 3)
        #expect(filtered.visible.count == 2)
        #expect(filtered.visible.allocated == 60)
        #expect(filtered.hidden.count == 3)
        #expect(filtered.hidden.allocated == 90)
        #expect(filtered.batch.count == 2)
        #expect(filtered.batch.allocated == 60)
        #expect(!filtered.isBatchLimited)
        #expect(filtered.deferredCount == 0)

        let allItems = SweepJunkBrowse(plan: plan, query: SweepJunkQuery())
        let unfiltered = SweepJunkSelectionSummary(plan: plan, browse: allItems, batchLimit: 5)
        #expect(unfiltered.hidden.count == 0)
        #expect(unfiltered.visible == unfiltered.total)
        #expect(unfiltered.batch == unfiltered.total)
        #expect(!unfiltered.isBatchLimited)
        #expect(unfiltered.deferredCount == 0)

        let limitedUnfiltered = SweepJunkSelectionSummary(plan: plan, browse: allItems, batchLimit: 3)
        #expect(limitedUnfiltered.batch.count == 3)
        #expect(limitedUnfiltered.batch.allocated == 60)
        #expect(limitedUnfiltered.isBatchLimited)
        #expect(limitedUnfiltered.deferredCount == 2)
    }

    @Test
    func filteredBatchLimitUsesTheFirstCurrentResultsInReportOrder() {
        let hiddenFirst = SweepJunkFixtures.item("Hidden first", allocated: 7)
        let visibleFirst = SweepJunkFixtures.item(
            "Visible first", category: .developer, group: .xcodeCaches, allocated: 11)
        let hiddenSecond = SweepJunkFixtures.item("Hidden second", allocated: 13)
        let visibleSecond = SweepJunkFixtures.item(
            "Visible second", category: .developer, group: .xcodeCaches, allocated: 31)
        let visibleThird = SweepJunkFixtures.item(
            "Visible third", category: .developer, group: .xcodeCaches, allocated: 101)
        let plan = SweepJunkPlan(
            report: SweepJunkFixtures.result([
                hiddenFirst, visibleFirst, hiddenSecond, visibleSecond, visibleThird,
            ]).report)
        let browse = SweepJunkBrowse(plan: plan, query: SweepJunkQuery(category: .developer))

        let summary = SweepJunkSelectionSummary(plan: plan, browse: browse, batchLimit: 2)

        #expect(summary.visible.count == 3)
        #expect(summary.hidden.count == 2)
        #expect(summary.batch.count == 2)
        #expect(summary.batch.allocated == 42)
        #expect(summary.isBatchLimited)
        #expect(summary.deferredCount == 1)
    }

    @Test
    @MainActor
    func flatLargestAndOldestArrangementsUseTheirSpecifiedOrdering() async {
        let noDate = Self.datedItem(
            "No date", allocated: 1_000, modified: nil)
        let later = Self.datedItem(
            "Later", allocated: 100, modified: Date(timeIntervalSince1970: 20))
        let oldSmall = Self.datedItem(
            "Old small", allocated: 10, modified: Date(timeIntervalSince1970: 10))
        let oldLarge = Self.datedItem(
            "Old large", allocated: 20, modified: Date(timeIntervalSince1970: 10))
        let unknownSize = Self.datedItem(
            "Unknown size", allocated: nil, modified: Date(timeIntervalSince1970: 1))
        let (model, _, _) = await Self.readyModel(
            items: [noDate, later, oldSmall, oldLarge, unknownSize])

        model.query = SweepJunkQuery(arrangement: .largest)

        #expect(model.browse.sections.count == 1)
        #expect(model.browse.sections.first?.category == nil)
        #expect(model.browse.sections.first?.group == nil)
        #expect(model.browse.visibleItems.map(\.url) == [
            noDate.url, later.url, oldLarge.url, oldSmall.url, unknownSize.url,
        ])

        model.query = SweepJunkQuery(arrangement: .oldest)

        #expect(model.browse.visibleItems.map(\.url) == [
            unknownSize.url, oldLarge.url, oldSmall.url, later.url, noDate.url,
        ])
    }

    @Test
    @MainActor
    func cleaningOnlyProcessesCurrentResultsAndUndoRestoresBatchUnselected() async throws {
        let visible = SweepJunkFixtures.item(
            "Visible selected", category: .developer, group: .xcodeCaches, allocated: 100)
        let hidden = SweepJunkFixtures.item("Hidden selected", category: .userCaches, allocated: 250)
        let (model, service, _) = await Self.readyModel(items: [visible, hidden])

        model.focus(.developer)
        #expect(model.selectionSummary.hidden.count == 1)
        #expect(model.selectionSummary.hidden.allocated == 250)

        let receipt = SweepUndoReceipt(id: UUID())
        service.cleanBatchResult = SweepBatchResult(
            items: [SweepBatchItemResult(url: visible.url, outcome: .trashed)],
            undoReceipt: receipt)

        await model.clean(using: service)

        #expect(service.prepareCalls == [Set([visible.url])])
        #expect(service.cleanCalls.first?.0.paths == Set([visible.url]))
        let outcome = try #require(model.outcome)
        #expect(outcome.trashedCount == 1)
        #expect(outcome.reclaimedBytes == 100)
        #expect(outcome.outsideResultsCount == 1)
        #expect(model.plan?.isSelected(hidden.url) == true)
        #expect(model.plan?.isRemoved(hidden.url) == false)

        model.resetFilters()
        #expect(model.browse.visibleURLs == Set([hidden.url]))

        service.undoBatchResult = SweepBatchResult(
            items: [SweepBatchItemResult(url: visible.url, outcome: .restored)],
            undoReceipt: nil)
        await model.undo(using: service)

        #expect(model.browse.visibleURLs == Set([visible.url, hidden.url]))
        #expect(model.plan?.isSelected(visible.url) == false)
        #expect(model.plan?.isSelected(hidden.url) == true)
        #expect(model.plan?.isRemoved(visible.url) == false)
        #expect(model.plan?.isRemoved(hidden.url) == false)
    }

    @Test
    @MainActor
    func cleaningCountsOnlySuccessfulCurrentResults() async throws {
        let visibleTrashed = SweepJunkFixtures.item(
            "Visible trashed", category: .developer, group: .xcodeCaches, allocated: 10)
        let visibleDeleted = SweepJunkFixtures.item(
            "Visible deleted", category: .developer, group: .xcodeCaches, allocated: 20)
        let visibleFailed = SweepJunkFixtures.item(
            "Visible failed", category: .developer, group: .xcodeCaches, allocated: 30)
        let visibleNotStarted = SweepJunkFixtures.item(
            "Visible not started", category: .developer, group: .xcodeCaches, allocated: 40)
        let hiddenTrashed = SweepJunkFixtures.item("Hidden trashed", allocated: 50)
        let hiddenFailed = SweepJunkFixtures.item("Hidden failed", allocated: 60)
        let (model, service, _) = await Self.readyModel(
            items: [
                visibleTrashed, visibleDeleted, visibleFailed, visibleNotStarted,
                hiddenTrashed, hiddenFailed,
            ])
        model.focus(.developer)

        service.cleanBatchResult = SweepBatchResult(
            items: [
                SweepBatchItemResult(url: visibleTrashed.url, outcome: .trashed),
                SweepBatchItemResult(url: visibleDeleted.url, outcome: .deleted),
                SweepBatchItemResult(url: visibleFailed.url, outcome: .failed(.permissionDenied)),
                SweepBatchItemResult(url: visibleNotStarted.url, outcome: .notStarted),
            ],
            undoReceipt: nil)

        await model.clean(using: service)

        let visibleURLs: Set<URL> = [
            visibleTrashed.url, visibleDeleted.url, visibleFailed.url, visibleNotStarted.url,
        ]
        #expect(service.prepareCalls == [visibleURLs])
        #expect(service.cleanCalls.first?.0.paths == visibleURLs)
        let outcome = try #require(model.outcome)
        #expect(outcome.trashedCount == 2)
        #expect(outcome.reclaimedBytes == 30)
        #expect(outcome.outsideResultsCount == 2)
        #expect(model.plan?.isSelected(hiddenTrashed.url) == true)
        #expect(model.plan?.isRemoved(hiddenTrashed.url) == false)
        #expect(model.plan?.isSelected(hiddenFailed.url) == true)
        #expect(model.plan?.isRemoved(hiddenFailed.url) == false)
        #expect(model.plan?.isSelected(visibleFailed.url) == true)
        #expect(model.plan?.isRemoved(visibleFailed.url) == false)
        #expect(model.plan?.isSelected(visibleNotStarted.url) == true)
        #expect(model.plan?.isRemoved(visibleNotStarted.url) == false)
    }

    @Test
    @MainActor
    func reviewSelectionMakesAllSelectedItemsTheCleaningScope() async throws {
        let focusedOut = SweepJunkFixtures.item("Focused out", allocated: 10)
        let focusedIn = SweepJunkFixtures.item(
            "Focused in", category: .developer, group: .xcodeCaches, allocated: 20)
        let (model, service, _) = await Self.readyModel(items: [focusedOut, focusedIn])

        model.focus(.developer)
        #expect(model.selectionSummary.hidden.count == 1)

        model.reviewSelection()

        #expect(model.query.scope == .selected)
        #expect(model.query.category == nil)
        #expect(model.query.searchTerms.isEmpty)
        #expect(model.browse.visibleURLs == Set([focusedOut.url, focusedIn.url]))
        #expect(model.selectionSummary.hidden.count == 0)
        #expect(model.selectionSummary.visible.count == model.selectionSummary.total.count)

        await model.clean(using: service)

        #expect(service.prepareCalls == [Set([focusedOut.url, focusedIn.url])])
        let outcome = try #require(model.outcome)
        #expect(outcome.trashedCount == 2)
        #expect(outcome.outsideResultsCount == 0)
        #expect(model.plan?.isRemoved(focusedOut.url) == true)
        #expect(model.plan?.isRemoved(focusedIn.url) == true)
    }

    @Test
    @MainActor
    func cleanDoesNothingWhenOnlyHiddenItemsAreSelected() async throws {
        let visible = SweepJunkFixtures.item(
            "Visible", category: .developer, group: .xcodeCaches, allocated: 10)
        let hidden = SweepJunkFixtures.item("Hidden", allocated: 20)
        let (model, service, _) = await Self.readyModel(items: [visible, hidden])

        model.focus(.developer)
        model.setSelected(false, url: visible.url)

        #expect(model.selectionSummary.visible.count == 0)
        #expect(model.selectionSummary.hidden.count == 1)
        #expect(model.selectionSummary.batch == .zero)

        await model.clean(using: service)

        #expect(service.prepareCalls.isEmpty)
        #expect(service.cleanCalls.isEmpty)
        #expect(model.phase == .ready)
        #expect(model.outcome == nil)
    }


    @Test
    @MainActor
    func searchMatchesCaseInsensitiveTermsAcrossPathAndOwnerName() async {
        let owner = SweepOwner(identifier: "com.example.browser", name: "Northwind Browser")
        let pathAndOwner = SweepJunkFixtures.item(
            "Artifact.bin",
            url: URL(fileURLWithPath: "/Users/test/Library/Caches/Artifact.bin"),
            allocated: 10, owner: owner)
        let pathOnly = SweepJunkFixtures.item(
            "Path only",
            url: URL(fileURLWithPath: "/Users/test/Library/Caches/Path-only"),
            allocated: 20)
        let ownerOnly = SweepJunkFixtures.item(
            "Owner only",
            url: URL(fileURLWithPath: "/Users/test/Library/Logs/Owner-only"),
            allocated: 30, owner: owner)
        let (model, _, _) = await Self.readyModel(items: [pathAndOwner, pathOnly, ownerOnly])

        model.query = SweepJunkQuery(searchText: "cAcHeS nOrThWiNd")

        #expect(model.query.searchTerms == ["cAcHeS", "nOrThWiNd"])
        #expect(model.browse.visibleURLs == Set([pathAndOwner.url]))
        #expect(model.browse.visibleItems.map(\.url) == [pathAndOwner.url])
    }

    @Test
    @MainActor
    func emptyResultsHaveZeroTotalsAndDoNotChangeHiddenSelection() async {
        let safe = SweepJunkFixtures.item("Present safe", allocated: 75)
        let (model, _, _) = await Self.readyModel(items: [safe])

        model.query = SweepJunkQuery(searchText: "no matching item")

        #expect(model.browse.sections.isEmpty)
        #expect(model.browse.visibleCount == 0)
        #expect(model.browse.visibleTotals.count == 0)
        #expect(model.browse.visibleTotals.allocated == 0)
        #expect(!model.browse.visibleTotals.isLowerBound)
        model.setSelectedVisible(true)
        #expect(model.selectionSummary.total.count == 1)
        #expect(model.selectionSummary.hidden.count == 1)

        let (emptyModel, _, _) = await Self.readyModel(items: [])
        #expect(emptyModel.browse.sections.isEmpty)
        #expect(emptyModel.browse.visibleCount == 0)
        #expect(emptyModel.browse.visibleTotals.count == 0)
        #expect(emptyModel.browse.visibleTotals.allocated == 0)
        #expect(!emptyModel.browse.visibleTotals.isLowerBound)
        emptyModel.setSelectedVisible(true)
        #expect(emptyModel.selectionSummary.total.count == 0)
        #expect(emptyModel.selectionSummary.visibleMark == .none)
    }

    private static func datedItem(
        _ name: String, allocated: Int64?, modified: Date?,
        category: SweepJunkCategory = .userCaches,
        group: SweepJunkGroup = .applicationCaches
    ) -> SweepJunkItem {
        let url = URL(fileURLWithPath: "/Users/test/Library/Caches/Arrangement/\(name)", isDirectory: true)
        return SweepJunkItem(
            url: url, name: name, ruleID: "test.\(category.rawValue).\(group.rawValue)",
            category: category, group: group, risk: .safe, disposition: .trash,
            usage: allocated.map { SweepUsage(allocated: $0, logical: $0) },
            itemCount: 1, modified: modified, owner: nil, detail: nil, availability: .ready)
    }

    @MainActor
    private static func readyModel(
        items: [SweepJunkItem],
        fullDiskAccessProbe: @escaping @MainActor () -> Bool = { FullDiskAccessProbe.openError() == 0 }
    ) async -> (model: SweepJunkModel, service: FakeSweepService, result: SweepJunkScanResult) {
        let result = SweepJunkFixtures.result(items)
        let service = FakeSweepService()
        service.prepareSelectionResult = { scanID, paths in
            SweepSelection(scanID: scanID, paths: paths, usage: SweepUsage(allocated: 0, logical: 0))
        }
        service.junkScanStream = SweepJunkFixtures.scanStream(for: result)
        let model = SweepJunkModel(fullDiskAccessProbe: fullDiskAccessProbe)
        model.startScan(using: service)
        await waitForJunkPhase(model, .ready)
        return (model, service, result)
    }
}
