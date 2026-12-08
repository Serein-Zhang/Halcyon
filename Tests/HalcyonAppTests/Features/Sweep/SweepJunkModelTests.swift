import Foundation
import Testing

@testable import HalcyonCore
@testable import HalcyonPlatform
@testable import HalcyonApp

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
        var fullDiskAccessAllowed = false
        let (model, service, _) = await Self.readyModel(
            items: [restored, denied], fullDiskAccessProbe: { fullDiskAccessAllowed })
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

        fullDiskAccessAllowed = true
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
        var probeCalls = 0

        let allowedWithoutDenial = SweepTrashRecoveryPolicy.allowsAppUndo(
            afterDeniedLocations: [],
            fullDiskAccessProbe: { probeCalls += 1; return false })
        let allowedWithoutAccess = SweepTrashRecoveryPolicy.allowsAppUndo(
            afterDeniedLocations: [location], fullDiskAccessProbe: { false })
        let allowedWithAccess = SweepTrashRecoveryPolicy.allowsAppUndo(
            afterDeniedLocations: [location], fullDiskAccessProbe: { true })

        #expect(allowedWithoutDenial)
        #expect(probeCalls == 0)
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
