import Darwin
import Foundation
import HalcyonPlatform
import Testing

@testable import HalcyonCore
@testable import HalcyonPlatform

@Test func sweepSelectionRejectsAliasesOverlapsAndOversizedRequests() async throws {
    let fixture = try makeSweepFixture()
    defer { fixture.remove() }
    let service = makeSweepService(actions: fakeSweepActions())
    let scan = try await finishedScan(service, scope: .folder(fixture.scope))

    let first = try #require(findSweepNode(named: "a.txt", in: scan.root))
    let second = try #require(findSweepNode(named: "b.txt", in: scan.root))
    let selection = try await service.prepareSelection(
        scanID: scan.id, paths: [try #require(first.url), try #require(second.url)])
    #expect(selection.count == 2)
    #expect(selection.usage.logical == 7)

    var failure: SweepFailure?
    let changedTotal = SweepSelection(
        scanID: selection.scanID, paths: selection.paths,
        usage: SweepUsage(allocated: selection.usage.allocated, logical: selection.usage.logical + 1))
    do {
        _ = try service.clean(changedTotal, using: .trash)
    } catch {
        failure = error as? SweepFailure
    }
    #expect(failure == .notScanned)

    let canonicalURL = try #require(first.url)
    let alias = URL(fileURLWithPath: canonicalURL.path, isDirectory: true)
    #expect(alias.absoluteString != canonicalURL.absoluteString)
    do {
        _ = try await service.prepareSelection(scanID: scan.id, paths: [alias])
    } catch {
        failure = error as? SweepFailure
    }
    #expect(failure == .notScanned)

    let nested = try #require(findSweepNode(named: "nested", in: scan.root))
    let nestedItem = try #require(findSweepNode(named: "inside.txt", in: nested))
    failure = nil
    do {
        _ = try await service.prepareSelection(
            scanID: scan.id, paths: [try #require(nested.url), try #require(nestedItem.url)])
    } catch {
        failure = error as? SweepFailure
    }
    #expect(failure == .overlappingSelection)

    let excessive = Set((0..<1_025).map { URL(fileURLWithPath: "/unindexed-\($0)") })
    failure = nil
    do {
        _ = try await service.prepareSelection(scanID: scan.id, paths: excessive)
    } catch {
        failure = error as? SweepFailure
    }
    #expect(failure == .selectionTooLarge)
}

@Test func sweepMixedSelectionNeverIssuesDirectConfirmationForTrashOnlyData() async throws {
    let fixture = try makeSweepFixture()
    defer { fixture.remove() }
    let service = LiveSweepService(scan: { scope, progress in
        let inventory = try SweepScanner(runningBundlePaths: []).scan(scope, progress: progress)
        var candidates = inventory.candidates
        let path = fixture.scope.appendingPathComponent("b.txt")
        candidates[path]?.isTrashOnly = true
        return SweepInventory(root: inventory.root, coverage: inventory.coverage, candidates: candidates)
    }, actions: fakeSweepActions(), now: { .now })
    let scan = try await finishedScan(service, scope: .folder(fixture.scope))
    let selection = try await service.prepareSelection(scanID: scan.id, paths: [
        fixture.scope.appendingPathComponent("a.txt"), fixture.scope.appendingPathComponent("b.txt"),
    ])
    await #expect(throws: SweepFailure.protectedLocation) { try await service.prepareDirectDeletion(selection) }
    #expect(throws: SweepFailure.protectedLocation) {
        try service.clean(selection, using: .direct(SweepConfirmation(id: UUID())))
    }
    let result = try await service.clean(selection, using: .trash).result()
    #expect(result.items.map(\.outcome) == [.trashed, .trashed])
}

@Test func newerSweepScanKeepsItsInventoryWhenAnOlderWorkerFinishesLate() async throws {
    let olderFixture = try makeSweepFixture()
    let newerFixture = try makeSweepFixture()
    defer {
        olderFixture.remove()
        newerFixture.remove()
    }
    let scanner = SweepScanner(runningBundlePaths: [])
    let olderInventory = try scanner.scan(.folder(olderFixture.scope), progress: { _ in })
    let newerInventory = try scanner.scan(.folder(newerFixture.scope), progress: { _ in })
    let barrier = SweepTestBarrier()
    let service = LiveSweepService(
        scan: { scope, _ in
            if scope == .folder(olderFixture.scope) {
                await barrier.pause()
                return olderInventory
            }
            return newerInventory
        },
        actions: fakeSweepActions(),
        now: { ContinuousClock().now })

    let olderTask = Task {
        try await finishedScan(service.scan(.folder(olderFixture.scope)))
    }
    await barrier.waitUntilEntered()
    let current = try await finishedScan(service, scope: .folder(newerFixture.scope))
    await barrier.release()
    let olderResult = try? await olderTask.value
    #expect(olderResult == nil)

    let oldURL = try #require(findSweepNode(named: "a.txt", in: olderInventory.root)?.url)
    var failure: SweepFailure?
    do {
        _ = try await service.prepareSelection(scanID: current.id, paths: [oldURL])
    } catch {
        failure = error as? SweepFailure
    }
    #expect(failure == .notScanned)
    let currentURL = try #require(findSweepNode(named: "a.txt", in: newerInventory.root)?.url)
    let currentSelection = try await service.prepareSelection(scanID: current.id, paths: [currentURL])
    #expect(currentSelection.paths == [currentURL])
}

@Test func sweepSlowConsumerReceivesOnlyLatestProgressThenFinalResult() async throws {
    let fixture = try makeSweepFixture()
    defer { fixture.remove() }
    let scope = SweepScope.folder(fixture.scope)
    let inventory = try SweepScanner(runningBundlePaths: []).scan(scope, progress: { _ in })
    let gate = SweepTestBarrier()
    let service = LiveSweepService(scan: { _, progress in
        for items in 1...1_000 { progress(SweepScanProgress(usage: .init(allocated: 0, logical: 0), items: items)) }
        await gate.pause()
        return inventory
    }, actions: fakeSweepActions(), now: { .now })
    var iterator = service.scan(scope).makeAsyncIterator()
    await gate.waitUntilEntered()
    let latest = try await iterator.next()
    await gate.release()
    if case .progress(let point)? = latest { #expect(point.items == 1_000) }
    else { Issue.record("Latest progress was not delivered") }
    let finished = try await iterator.next()
    if case .finished(let result)? = finished { #expect(result.root == inventory.root) }
    else { Issue.record("The final inventory was not delivered") }
    #expect(try await iterator.next() == nil)
}

@Test func sweepConfirmationBindsSelectionExpiresAndCannotBeReplayed() async throws {
    let fixture = try makeSweepFixture()
    defer { fixture.remove() }
    let clock = SweepTestClock()
    let service = makeSweepService(actions: fakeSweepActions(), now: { clock.now() })
    let scan = try await finishedScan(service, scope: .folder(fixture.scope))
    let first = try #require(findSweepNode(named: "a.txt", in: scan.root))
    let second = try #require(findSweepNode(named: "b.txt", in: scan.root))
    let selectionA = try await service.prepareSelection(scanID: scan.id, paths: [try #require(first.url)])
    let selectionB = try await service.prepareSelection(scanID: scan.id, paths: [try #require(second.url)])

    let superseded = try await service.prepareDirectDeletion(selectionB)
    let confirmation = try await service.prepareDirectDeletion(selectionA)
    #expect(confirmation.itemCount == 1)
    #expect(confirmation.usage.logical == 3)
    let altered = SweepConfirmation(id: confirmation.id, itemCount: 2, usage: confirmation.usage)
    #expect(throws: SweepFailure.invalidConfirmation) {
        try service.clean(selectionA, using: .direct(altered))
    }
    var failure: SweepFailure?
    do {
        _ = try service.clean(selectionB, using: .direct(superseded))
    } catch {
        failure = error as? SweepFailure
    }
    #expect(failure == .invalidConfirmation)

    failure = nil
    do {
        _ = try service.clean(selectionB, using: .direct(confirmation))
    } catch {
        failure = error as? SweepFailure
    }
    #expect(failure == .invalidConfirmation)

    let batch = try service.clean(selectionA, using: .direct(confirmation))
    let result = try await batch.result()
    #expect(result.items == [SweepBatchItemResult(url: try #require(first.url), outcome: .deleted)])
    failure = nil
    do {
        _ = try service.clean(selectionA, using: .direct(confirmation))
    } catch {
        failure = error as? SweepFailure
    }
    #expect(failure == .invalidConfirmation)

    let expiring = try await service.prepareDirectDeletion(selectionB)
    clock.advance(.seconds(61))
    failure = nil
    do {
        _ = try service.clean(selectionB, using: .direct(expiring))
    } catch {
        failure = error as? SweepFailure
    }
    #expect(failure == .invalidConfirmation)
}

@Test func sweepDirectConfirmationRecountsEveryLiveEntryAndDeduplicatesCrossRootHardLinks() async throws {
    let fixture = try makeSweepFixture()
    defer { fixture.remove() }
    let first = fixture.scope.appendingPathComponent("a.txt")
    let folder = fixture.scope.appendingPathComponent("nested", isDirectory: true)
    let inside = folder.appendingPathComponent("inside.txt")
    let linked = folder.appendingPathComponent("linked.txt")
    let outside = fixture.container.appendingPathComponent("outside.txt")
    try #require(link(first.path, linked.path) == 0)
    try #require(link(first.path, outside.path) == 0)
    let service = makeSweepService(actions: fakeSweepActions())
    let scan = try await finishedScan(service, scope: .folder(fixture.scope))
    let selection = try await service.prepareSelection(scanID: scan.id, paths: [first, folder])

    let added = folder.appendingPathComponent("new.txt")
    try Data("new".utf8).write(to: added)
    try Data("longer now".utf8).write(to: inside)
    var allocated: Int64 = 0
    for url in [first, folder, inside, added] {
        var info = stat()
        try #require(lstat(url.path, &info) == 0)
        allocated += Int64(info.st_blocks) * 512
    }

    let confirmation = try await service.prepareDirectDeletion(selection)
    #expect(confirmation.itemCount == 5)
    #expect(confirmation.usage == SweepUsage(allocated: allocated, logical: 16))
    #expect(Set(try FileManager.default.contentsOfDirectory(atPath: fixture.scope.path)) == ["a.txt", "b.txt", "nested"])
    #expect(try String(contentsOf: linked, encoding: .utf8) == "abc")
    #expect(try String(contentsOf: inside, encoding: .utf8) == "longer now")

    let result = try await service.clean(selection, using: .direct(confirmation)).result()
    #expect(result.items.map(\.outcome) == [.deleted, .deleted])
    #expect(!FileManager.default.fileExists(atPath: first.path))
    #expect(!FileManager.default.fileExists(atPath: folder.path))
    #expect(try String(contentsOf: outside, encoding: .utf8) == "abc")
}

@Test func sweepDirectBatchRechecksAllSelectedTreesBeforeTheFirstDeletion() async throws {
    let fixture = try makeSweepFixture()
    defer { fixture.remove() }
    let service = makeSweepService(actions: fakeSweepActions())
    let scan = try await finishedScan(service, scope: .folder(fixture.scope))
    let first = fixture.scope.appendingPathComponent("a.txt")
    let folder = fixture.scope.appendingPathComponent("nested", isDirectory: true)
    let selection = try await service.prepareSelection(scanID: scan.id, paths: [first, folder])
    let confirmation = try await service.prepareDirectDeletion(selection)
    let changed = folder.appendingPathComponent("inside.txt")
    try Data("changed after confirmation".utf8).write(to: changed)

    let result = try await service.clean(selection, using: .direct(confirmation)).result()
    #expect(result.items.map(\.outcome) == [.failed(.invalidConfirmation), .failed(.invalidConfirmation)])
    #expect(try String(contentsOf: first, encoding: .utf8) == "abc")
    #expect(try String(contentsOf: changed, encoding: .utf8) == "changed after confirmation")
    #expect(throws: SweepFailure.invalidConfirmation) {
        try service.clean(selection, using: .direct(confirmation))
    }
}

@Test(arguments: [true, false])
func inFlightSweepConfirmationCannotSupersedeANewerRequest(replaceScan: Bool) async throws {
    let fixture = try makeSweepFixture()
    defer { fixture.remove() }
    let first = fixture.scope.appendingPathComponent("a.txt")
    let second = fixture.scope.appendingPathComponent("b.txt")
    let barrier = SweepTestBarrier()
    let service = makeSweepService(actions: fakeSweepActions(prepareDirectDeletion: { candidates, checkCancellation in
        if candidates.first?.url == first { await barrier.pause() }
        return try sweepFixtureFileActions.prepareDirectDeletion(candidates, checkCancellation: checkCancellation)
    }))
    let original = try await finishedScan(service, scope: .folder(fixture.scope))
    let selection = try await service.prepareSelection(scanID: original.id, paths: [first])
    let pending = Task { try await service.prepareDirectDeletion(selection) }
    await barrier.waitUntilEntered()

    let latest = replaceScan ? try await finishedScan(service, scope: .folder(fixture.scope)) : original
    let latestSelection = try await service.prepareSelection(scanID: latest.id, paths: [second])
    let latestConfirmation = try await service.prepareDirectDeletion(latestSelection)
    await barrier.release()
    await #expect(throws: SweepFailure.invalidConfirmation) { try await pending.value }

    let result = try await service.clean(latestSelection, using: .direct(latestConfirmation)).result()
    #expect(result.items.map(\.outcome) == [.deleted])
    #expect(try String(contentsOf: first, encoding: .utf8) == "abc")
}

@Test func cancellingSweepDirectPreflightCancelsTheWorkerAndInvalidatesThePreviousToken() async throws {
    let fixture = try makeSweepFixture()
    defer { fixture.remove() }
    let first = fixture.scope.appendingPathComponent("a.txt")
    let second = fixture.scope.appendingPathComponent("b.txt")
    let barrier = SweepTestBarrier()
    let workerCancelled = SweepTestBarrier()
    let service = makeSweepService(actions: fakeSweepActions(prepareDirectDeletion: { candidates, checkCancellation in
        if candidates.first?.url == second {
            await barrier.pause()
            do { try checkCancellation() }
            catch is CancellationError { await workerCancelled.markEntered() }
        }
        // Even if a worker doesn't propagate cancellation, its caller cannot publish a confirmation.
        return try sweepFixtureFileActions.prepareDirectDeletion(candidates, checkCancellation: {})
    }))
    let scan = try await finishedScan(service, scope: .folder(fixture.scope))
    let selectionA = try await service.prepareSelection(scanID: scan.id, paths: [first])
    let selectionB = try await service.prepareSelection(scanID: scan.id, paths: [second])
    let previous = try await service.prepareDirectDeletion(selectionA)
    let pending = Task { try await service.prepareDirectDeletion(selectionB) }
    await barrier.waitUntilEntered()
    pending.cancel()
    await barrier.release()
    await #expect(throws: CancellationError.self) { try await pending.value }
    let workerObservedCancellation = await workerCancelled.isEntered
    #expect(workerObservedCancellation)
    #expect(throws: SweepFailure.invalidConfirmation) {
        try service.clean(selectionA, using: .direct(previous))
    }
    #expect(try String(contentsOf: first, encoding: .utf8) == "abc")
    #expect(try String(contentsOf: second, encoding: .utf8) == "defg")
}

@Test func cancelledSweepCallerCannotStartADirectBatch() async throws {
    let fixture = try makeSweepFixture()
    defer { fixture.remove() }
    let service = makeSweepService(actions: fakeSweepActions())
    let scan = try await finishedScan(service, scope: .folder(fixture.scope))
    let file = fixture.scope.appendingPathComponent("a.txt")
    let selection = try await service.prepareSelection(scanID: scan.id, paths: [file])
    let confirmation = try await service.prepareDirectDeletion(selection)
    let barrier = SweepTestBarrier()
    let pending = Task {
        await barrier.pause()
        return try await service.clean(selection, using: .direct(confirmation)).result()
    }
    await barrier.waitUntilEntered()
    pending.cancel()
    await barrier.release()

    await #expect(throws: CancellationError.self) { try await pending.value }
    #expect(try String(contentsOf: file, encoding: .utf8) == "abc")
}

@Test func sweepPartialDirectDeletionPreservesDeletedCountInBatchResult() async throws {
    let fixture = try makeSweepFixture()
    defer { fixture.remove() }
    let failure = SweepFailure.partialRemoval(recoveryLocation: nil)
    let actions = fakeSweepActions(deleteImmediately: { plan, checkCancellation, report in
        try checkCancellation()
        report(plan.itemCount)
        return [.partialFailure(deletedCount: 2, failure: failure)]
    })
    let service = makeSweepService(actions: actions)
    let scan = try await finishedScan(service, scope: .folder(fixture.scope))
    let folder = try #require(findSweepNode(named: "nested", in: scan.root)?.url)
    let selection = try await service.prepareSelection(scanID: scan.id, paths: [folder])
    let confirmation = try await service.prepareDirectDeletion(selection)

    let result = try await service.clean(selection, using: .direct(confirmation)).result()

    #expect(result.items == [
        SweepBatchItemResult(url: folder, outcome: .failed(failure), partialDeletedCount: 2)
    ])
}

@Test func missingTrashItemHasSpecificUndoFailureAndIsNotRetried() async throws {
    let fixture = try makeSweepFixture()
    defer { fixture.remove() }
    let trashDirectory = fixture.container.appendingPathComponent(".fake-trash", isDirectory: true)
    try FileManager.default.createDirectory(at: trashDirectory, withIntermediateDirectories: false)
    let actions = fakeSweepActions(
        trash: { candidate, checkCancellation in
            try checkCancellation()
            let trashURL = trashDirectory.appendingPathComponent(candidate.url.lastPathComponent)
            try FileManager.default.moveItem(at: candidate.url, to: trashURL)
            return SweepTrashRecord(
                originalURL: candidate.url, trashURL: trashURL,
                identity: candidate.identity, digest: candidate.digest)
        },
        undo: { record, checkCancellation in
            try withoutActuallyEscaping(checkCancellation) { check in
                try sweepFixtureFileActions.undo(record, checkCancellation: check)
            }
        })
    let service = makeSweepService(actions: actions)
    let scan = try await finishedScan(service, scope: .folder(fixture.scope))
    let file = fixture.scope.appendingPathComponent("a.txt")
    let selection = try await service.prepareSelection(scanID: scan.id, paths: [file])
    let cleaned = try await service.clean(selection, using: .trash).result()
    let receipt = try #require(cleaned.undoReceipt)
    try FileManager.default.removeItem(at: trashDirectory.appendingPathComponent(file.lastPathComponent))

    let result = try await service.undo(receipt).result()

    #expect(result.items.map(\.outcome) == [.failed(.trashItemGone)])
    #expect(result.undoReceipt == nil)
    #expect(SweepFailure.trashItemGone.userMessage == "这些项目已不在废纸篓中，可能已被清空，无法撤销。")
    #expect(throws: SweepFailure.undoUnavailable) { try service.undo(receipt) }
}

@Test func finderOnlyTrashBatchInvalidatesPreviousUndoReceipt() async throws {
    let fixture = try makeSweepFixture()
    defer { fixture.remove() }
    let actions = fakeSweepActions(trash: { candidate, checkCancellation in
        try checkCancellation()
        return SweepTrashRecord(
            originalURL: candidate.url,
            trashURL: fixture.container.appendingPathComponent(".fake-trash", isDirectory: true)
                .appendingPathComponent(candidate.url.lastPathComponent),
            identity: candidate.identity,
            digest: candidate.digest,
            canUndoInApp: candidate.url.lastPathComponent == "a.txt")
    })
    let service = makeSweepService(actions: actions)
    let scan = try await finishedScan(service, scope: .folder(fixture.scope))
    let firstPath = fixture.scope.appendingPathComponent("a.txt")
    let secondPath = fixture.scope.appendingPathComponent("b.txt")
    let firstSelection = try await service.prepareSelection(scanID: scan.id, paths: [firstPath])
    let firstResult = try await service.clean(firstSelection, using: .trash).result()
    let previousReceipt = try #require(firstResult.undoReceipt)
    let secondSelection = try await service.prepareSelection(scanID: scan.id, paths: [secondPath])

    let secondResult = try await service.clean(secondSelection, using: .trash).result()

    #expect(secondResult.items.map(\.outcome) == [.trashed])
    #expect(secondResult.items.map(\.canRestoreInFinderOnly) == [true])
    #expect(secondResult.undoReceipt == nil)
    #expect(throws: SweepFailure.undoUnavailable) { try service.undo(previousReceipt) }
}

@Test func undoRetainsReceiptForUnverifiedNoEntryFailure() async throws {
    let fixture = try makeSweepFixture()
    defer { fixture.remove() }
    let actions = fakeSweepActions(undo: { _, checkCancellation in
        try checkCancellation()
        throw SweepFailure.fileSystem(code: ENOENT)
    })
    let service = makeSweepService(actions: actions)
    let scan = try await finishedScan(service, scope: .folder(fixture.scope))
    let path = fixture.scope.appendingPathComponent("a.txt")
    let selection = try await service.prepareSelection(scanID: scan.id, paths: [path])
    let cleaned = try await service.clean(selection, using: .trash).result()
    let receipt = try #require(cleaned.undoReceipt)

    let failedUndo = try await service.undo(receipt).result()

    #expect(failedUndo.items.map(\.outcome) == [.failed(.fileSystem(code: ENOENT))])
    #expect(failedUndo.undoReceipt == receipt)
    let retry = try await service.undo(receipt).result()
    #expect(retry.items.map(\.outcome) == [.failed(.fileSystem(code: ENOENT))])
    #expect(retry.undoReceipt == receipt)
}

@Test func consecutiveTrashBatchesKeepOnlyTheLatestUndoReceipt() async throws {
    let fixture = try makeSweepFixture()
    defer { fixture.remove() }
    let service = makeSweepService(actions: fakeSweepActions())
    let scan = try await finishedScan(service, scope: .folder(fixture.scope))
    let paths = [
        fixture.scope.appendingPathComponent("a.txt"),
        fixture.scope.appendingPathComponent("b.txt"),
        fixture.scope.appendingPathComponent("nested", isDirectory: true),
    ]
    var receipts: [SweepUndoReceipt] = []
    for path in paths {
        let selection = try await service.prepareSelection(scanID: scan.id, paths: [path])
        let result = try await service.clean(selection, using: .trash).result()
        receipts.append(try #require(result.undoReceipt))
    }

    #expect(throws: SweepFailure.undoUnavailable) { try service.undo(receipts[0]) }
    #expect(throws: SweepFailure.undoUnavailable) { try service.undo(receipts[1]) }

    let latestUndo = try await service.undo(receipts[2]).result()
    #expect(latestUndo.items.map(\.url) == [paths[2]])
    #expect(latestUndo.items.map(\.outcome) == [.restored])
    #expect(latestUndo.undoReceipt == nil)
}

@Test func sweepTrashBatchRetainsReceiptAndReportsDeniedTrashLocationForRetry() async throws {
    let fixture = try makeSweepFixture()
    defer { fixture.remove() }
    let trashDirectory = fixture.container.appendingPathComponent(".fake-trash", isDirectory: true)
    let deniedTrashURL = trashDirectory.appendingPathComponent("a.txt")
    let failurePlan = SweepUndoFailurePlan()
    let actions = fakeSweepActions(
        trash: { candidate, checkCancellation in
            try checkCancellation()
            let trashURL = trashDirectory.appendingPathComponent(candidate.url.lastPathComponent)
            return SweepTrashRecord(
                originalURL: candidate.url, trashURL: trashURL,
                identity: candidate.identity, digest: candidate.digest)
        },
        undo: { record, checkCancellation in
            try checkCancellation()
            try await failurePlan.attempt(
                failure: .trashAccessDenied(location: record.trashURL))
        })
    let service = makeSweepService(actions: actions)
    let scan = try await finishedScan(service, scope: .folder(fixture.scope))
    let urls = [
        try #require(findSweepNode(named: "a.txt", in: scan.root)?.url),
        try #require(findSweepNode(named: "b.txt", in: scan.root)?.url),
    ]
    let selection = try await service.prepareSelection(scanID: scan.id, paths: Set(urls))
    let cleaned = try await service.clean(selection, using: .trash).result()
    #expect(cleaned.items.map(\.outcome) == [.trashed, .trashed])
    #expect(cleaned.items.map(\.url) == urls.sorted { $0.path < $1.path })
    let receipt = try #require(cleaned.undoReceipt)

    let firstUndo = try await service.undo(receipt).result()
    #expect(firstUndo.items.map(\.outcome) == [
        .failed(.trashAccessDenied(location: deniedTrashURL)), .restored,
    ])
    #expect(firstUndo.items[0].outcome != .restored)
    #expect(firstUndo.trashAccessDeniedLocations == [deniedTrashURL])
    let pendingReceipt = try #require(firstUndo.undoReceipt)
    #expect(pendingReceipt == receipt)

    let retry = try await service.undo(pendingReceipt).result()
    #expect(retry.items.count == 1)
    #expect(retry.items[0].url == cleaned.items[0].url)
    #expect(retry.items[0].outcome == .restored)
    #expect(retry.trashAccessDeniedLocations.isEmpty)
    #expect(retry.undoReceipt == nil)

    var failure: SweepFailure?
    do {
        _ = try service.undo(receipt)
    } catch {
        failure = error as? SweepFailure
    }
    #expect(failure == .undoUnavailable)
}

@Test func cancellingSweepBatchRetainsCompletedItemsAndProgress() async throws {
    let fixture = try makeSweepFixture()
    defer { fixture.remove() }
    let barrier = SweepTestBarrier()
    let actions = SweepActionOperations(
        trash: { candidate, checkCancellation in
            try checkCancellation()
            if candidate.url.lastPathComponent == "b.txt" {
                await barrier.pause()
                try checkCancellation()
            }
            return SweepTrashRecord(
                originalURL: candidate.url,
                trashURL: fixture.container.appendingPathComponent("fake-trash", isDirectory: true)
                    .appendingPathComponent(candidate.url.lastPathComponent),
                identity: candidate.identity, digest: candidate.digest)
        },
        prepareDirectDeletion: { candidates, checkCancellation in
            try sweepFixtureFileActions.prepareDirectDeletion(candidates, checkCancellation: checkCancellation)
        },
        deleteImmediately: { plan, checkCancellation, report in
            try sweepFixtureFileActions.deleteImmediately(plan, checkCancellation: checkCancellation, report: report)
        },
        undo: { _, checkCancellation in try checkCancellation() })
    let service = makeSweepService(actions: actions)
    let scan = try await finishedScan(service, scope: .folder(fixture.scope))
    let urls = [
        try #require(findSweepNode(named: "a.txt", in: scan.root)?.url),
        try #require(findSweepNode(named: "b.txt", in: scan.root)?.url),
    ]
    let selection = try await service.prepareSelection(scanID: scan.id, paths: Set(urls))
    let batch = try service.clean(selection, using: .trash)
    await barrier.waitUntilEntered()
    batch.cancel()
    await barrier.release()

    let result = try await batch.result()
    #expect(result.items.map(\.url) == urls.sorted { $0.path < $1.path })
    #expect(result.items.map(\.outcome) == [.trashed, .notStarted])
    let receipt = try #require(result.undoReceipt)
    var progress: [SweepBatchProgress] = []
    for await update in batch.progress { progress.append(update) }
    #expect(progress.count <= 1)
    #expect(progress.last?.completed == selection.count)
    #expect(progress.last?.total == selection.count)

    let undo = try await service.undo(receipt).result()
    #expect(undo.items == [SweepBatchItemResult(url: result.items[0].url, outcome: .restored)])
    #expect(undo.undoReceipt == nil)
}

@Test func rescanningInvalidatesOldSelectionAndFailureMessageKeepsRecoveryLocation() async throws {
    let fixture = try makeSweepFixture()
    defer { fixture.remove() }
    let service = makeSweepService(actions: fakeSweepActions())
    let firstScan = try await finishedScan(service, scope: .folder(fixture.scope))
    let first = try #require(findSweepNode(named: "a.txt", in: firstScan.root))
    let selection = try await service.prepareSelection(scanID: firstScan.id, paths: [try #require(first.url)])
    let secondScan = try await finishedScan(service, scope: .folder(fixture.scope))
    #expect(firstScan.id != secondScan.id)

    var failure: SweepFailure?
    do {
        _ = try service.clean(selection, using: .trash)
    } catch {
        failure = error as? SweepFailure
    }
    #expect(failure == .notScanned)

    let recovery = fixture.container.appendingPathComponent("recovery", isDirectory: true)
    #expect(SweepFailure.recoveryRequired(location: recovery).userMessage.contains(recovery.path))
    #expect(SweepFailure.partialRemoval(recoveryLocation: recovery).userMessage.contains(recovery.path))
}

@Test func discardedSweepScanInvalidatesItsAccessOnly() async throws {
    let fixture = try makeSweepFixture()
    defer { fixture.remove() }
    let nested = fixture.scope.appendingPathComponent("nested", isDirectory: true)
    let scanBarrier = SweepTestBarrier()
    let expansionBarrier = SweepTestBarrier()
    let scanner = SweepScanner(runningBundlePaths: [])
    let baseActions = fakeSweepActions()
    let actions = SweepActionOperations(
        trash: baseActions.trash,
        prepareDirectDeletion: baseActions.prepareDirectDeletion,
        deleteImmediately: { plan, checkCancellation, report in
            try checkCancellation()
            report(plan.itemCount)
            return Array(repeating: .deleted, count: plan.itemCount)
        },
        undo: baseActions.undo)
    let service = LiveSweepService(
        scan: { scope, progress in
            if scope == .folder(nested) { await scanBarrier.pause() }
            return try scanner.scan(scope, progress: progress)
        },
        actions: actions,
        now: { ContinuousClock().now },
        expand: { scope, target in
            await expansionBarrier.pause()
            return try await scanner.expand(target, in: scope)
        })
    let firstScan = try await finishedScan(service, scope: .folder(fixture.scope))
    let firstFile = try #require(findSweepNode(named: "a.txt", in: firstScan.root)?.url)
    let firstDirectory = try #require(findSweepNode(named: "nested", in: firstScan.root))
    let selection = try await service.prepareSelection(scanID: firstScan.id, paths: [firstFile])
    let confirmation = try await service.prepareDirectDeletion(selection)
    let serviceAPI: any SweepService = service

    serviceAPI.discardScan(UUID())
    let unchanged = try await service.prepareSelection(scanID: firstScan.id, paths: [firstFile])
    #expect(unchanged.scanID == selection.scanID)
    #expect(unchanged.paths == selection.paths)
    #expect(unchanged.usage == selection.usage)
    serviceAPI.discardScan(firstScan.id)

    let scanningTask = Task {
        try await finishedScan(service, scope: .folder(nested))
    }
    await scanBarrier.waitUntilEntered()
    await #expect(throws: SweepFailure.notScanned) {
        _ = try await service.prepareSelection(scanID: firstScan.id, paths: [firstFile])
    }
    await #expect(throws: SweepFailure.notScanned) {
        _ = try await service.expandDirectory(scanID: firstScan.id, node: firstDirectory)
    }
    #expect(throws: SweepFailure.notScanned) {
        _ = try service.clean(selection, using: .direct(confirmation))
    }
    serviceAPI.discardScan(firstScan.id)
    await scanBarrier.release()
    let currentScan = try await scanningTask.value

    let expansionTask = Task {
        try await service.expandDirectory(scanID: currentScan.id, node: currentScan.root)
    }
    await expansionBarrier.waitUntilEntered()
    await #expect(throws: SweepFailure.notScanned) {
        _ = try await service.prepareSelection(scanID: firstScan.id, paths: [firstFile])
    }
    await #expect(throws: SweepFailure.notScanned) {
        _ = try await service.expandDirectory(scanID: firstScan.id, node: firstDirectory)
    }
    #expect(throws: SweepFailure.notScanned) {
        _ = try service.clean(selection, using: .direct(confirmation))
    }
    serviceAPI.discardScan(firstScan.id)
    await expansionBarrier.release()
    let expanded = try await expansionTask.value
    #expect(expanded.id == currentScan.id)
    let retainedFile = try #require(findSweepNode(named: "inside.txt", in: expanded.root)?.url)
    let retainedSelection = try await service.prepareSelection(
        scanID: currentScan.id, paths: [retainedFile])
    #expect(retainedSelection.paths == [retainedFile])
}

private struct SweepFixture: Sendable {
    let container: URL
    let scope: URL

    func remove() {
        try? FileManager.default.removeItem(at: container)
    }
}

private func makeSweepFixture() throws -> SweepFixture {
    let fileManager = FileManager.default
    let container = URL(fileURLWithPath: fileManager.currentDirectoryPath, isDirectory: true)
        .appendingPathComponent(".build", isDirectory: true)
        .appendingPathComponent("sweep-core-tests", isDirectory: true)
        .appendingPathComponent(UUID().uuidString, isDirectory: true)
    let scope = container.appendingPathComponent("scope", isDirectory: true)
    try fileManager.createDirectory(at: scope, withIntermediateDirectories: true)
    try Data("abc".utf8).write(to: scope.appendingPathComponent("a.txt"))
    try Data("defg".utf8).write(to: scope.appendingPathComponent("b.txt"))
    let nested = scope.appendingPathComponent("nested", isDirectory: true)
    try fileManager.createDirectory(at: nested, withIntermediateDirectories: false)
    try Data("nested".utf8).write(to: nested.appendingPathComponent("inside.txt"))
    return SweepFixture(container: container, scope: scope)
}

private func makeSweepService(
    actions: SweepActionOperations,
    now: @escaping @Sendable () -> ContinuousClock.Instant = { ContinuousClock().now }
) -> LiveSweepService {
    let scanner = SweepScanner(runningBundlePaths: [])
    return LiveSweepService(
        scan: { scope, progress in try scanner.scan(scope, progress: progress) },
        actions: actions,
        now: now)
}

private let sweepFixtureFileActions = SweepFileActions(
    runningBundlePaths: [], supportsTrash: { _ in false },
    trashItem: { _ in throw SweepFailure.trashUnavailable }
)

private func fakeSweepActions(
    trash: @escaping @Sendable (SweepCandidate, SweepCancellationCheck) async throws -> SweepTrashRecord = {
        candidate, checkCancellation in
        try checkCancellation()
        let trashURL = candidate.url.deletingLastPathComponent()
            .appendingPathComponent(".fake-trash", isDirectory: true)
            .appendingPathComponent(UUID().uuidString)
        return SweepTrashRecord(
            originalURL: candidate.url, trashURL: trashURL,
            identity: candidate.identity, digest: candidate.digest)
    },
    prepareDirectDeletion: @escaping @Sendable ([SweepCandidate], SweepCancellationCheck) async throws -> SweepDirectDeletionPlan = {
        candidates, checkCancellation in
        try sweepFixtureFileActions.prepareDirectDeletion(candidates, checkCancellation: checkCancellation)
    },
    deleteImmediately: @escaping @Sendable (
        SweepDirectDeletionPlan, SweepCancellationCheck, SweepBatchProgressReporter
    ) async throws -> [SweepDirectDeletionOutcome] = { plan, checkCancellation, report in
        try sweepFixtureFileActions.deleteImmediately(plan, checkCancellation: checkCancellation, report: report)
    },
    undo: @escaping @Sendable (SweepTrashRecord, SweepCancellationCheck) async throws -> Void = {
        _, checkCancellation in
        try checkCancellation()
    }
) -> SweepActionOperations {
    SweepActionOperations(
        trash: trash,
        prepareDirectDeletion: prepareDirectDeletion,
        deleteImmediately: deleteImmediately,
        undo: undo)
}

private func finishedScan(_ service: LiveSweepService, scope: SweepScope) async throws -> SweepScanResult {
    try await finishedScan(service.scan(scope))
}

private func finishedScan(
    _ stream: AsyncThrowingStream<SweepScanEvent, Error>
) async throws -> SweepScanResult {
    var result: SweepScanResult?
    for try await event in stream {
        if case .finished(let finished) = event { result = finished }
    }
    guard let result else { throw SweepFailure.scanEndedWithoutResult }
    return result
}

private func findSweepNode(named name: String, in node: SweepNode) -> SweepNode? {
    if node.name == name { return node }
    for child in node.children {
        if let match = findSweepNode(named: name, in: child) { return match }
    }
    return nil
}

private final class SweepTestClock: @unchecked Sendable {
    private let lock = NSLock()
    private var instant = ContinuousClock().now

    func now() -> ContinuousClock.Instant {
        lock.lock()
        defer { lock.unlock() }
        return instant
    }

    func advance(_ duration: Duration) {
        lock.lock()
        instant = instant.advanced(by: duration)
        lock.unlock()
    }
}

private actor SweepTestBarrier {
    private(set) var isEntered = false
    private var entryWaiters: [CheckedContinuation<Void, Never>] = []
    private var releaseContinuation: CheckedContinuation<Void, Never>?

    func pause() async {
        await withCheckedContinuation { continuation in
            releaseContinuation = continuation
            markEntered()
        }
    }

    func markEntered() {
        isEntered = true
        for waiter in entryWaiters { waiter.resume() }
        entryWaiters.removeAll(keepingCapacity: false)
    }

    func waitUntilEntered() async {
        if isEntered { return }
        await withCheckedContinuation { entryWaiters.append($0) }
    }

    func release() {
        releaseContinuation?.resume()
        releaseContinuation = nil
    }
}

private actor SweepUndoFailurePlan {
    private var failuresRemaining = 1

    func attempt(failure: SweepFailure) throws {
        if failuresRemaining > 0 {
            failuresRemaining -= 1
            throw failure
        }
    }
}
