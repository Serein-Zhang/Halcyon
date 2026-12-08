import Foundation
import Testing
import HalcyonPlatform

@testable import HalcyonCore
@testable import HalcyonPlatform

@Test func junkScanPublishesProgressBeforeFinishedAndEnforcesReportEligibility() async throws {
    let selectedURL = URL(fileURLWithPath: "/fake-junk/application.cache")
    let unavailableURL = URL(fileURLWithPath: "/fake-junk/running.cache")
    let revealOnlyURL = URL(fileURLWithPath: "/fake-junk/trash")
    let selectedCandidate = makeJunkCandidate(url: selectedURL, inode: 11, logical: 11)
    let unavailableCandidate = makeJunkCandidate(url: unavailableURL, inode: 12, logical: 12)
    let revealOnlyCandidate = makeJunkCandidate(url: revealOnlyURL, inode: 13, logical: 13)
    let report = makeJunkOutput(
        items: [
            makeJunkItem(url: selectedURL),
            makeJunkItem(url: unavailableURL, availability: .applicationRunning(name: "测试应用")),
            makeJunkItem(
                url: revealOnlyURL, disposition: .revealOnly,
                category: .trash, group: .trash),
        ],
        candidates: [
            selectedURL: selectedCandidate,
            unavailableURL: unavailableCandidate,
            revealOnlyURL: revealOnlyCandidate,
        ])
    let gate = SweepJunkScanGate()
    let recorder = SweepJunkActionRecorder()
    let progress = SweepJunkProgress(completedLocations: 1, totalLocations: 3, foundBytes: 11)
    let service = makeJunkTestService(
        actions: makeJunkTestActions(recorder: recorder),
        junkScan: { reportProgress in
            reportProgress(progress)
            await gate.pause()
            return report
        })

    var iterator = service.scanJunk().makeAsyncIterator()
    await gate.waitUntilPaused()
    guard let firstEvent = try await iterator.next() else {
        Issue.record("垃圾扫描没有发出进度事件")
        return
    }
    guard case .progress(let receivedProgress) = firstEvent else {
        Issue.record("垃圾扫描应先发出进度事件")
        return
    }
    #expect(receivedProgress == progress)

    await gate.release()
    guard let secondEvent = try await iterator.next() else {
        Issue.record("垃圾扫描没有发出完成事件")
        return
    }
    guard case .finished(let result) = secondEvent else {
        Issue.record("垃圾扫描进度事件之后应发出完成事件")
        return
    }
    #expect(result.report == report.report)
    let end = try await iterator.next()
    #expect(end == nil)

    let selection = try await service.prepareSelection(scanID: result.id, paths: [selectedURL])
    #expect(selection.paths == [selectedURL])
    await expectSweepFailure(.notScanned) {
        _ = try await service.prepareSelection(scanID: result.id, paths: [unavailableURL])
    }
    await expectSweepFailure(.notScanned) {
        _ = try await service.prepareSelection(scanID: result.id, paths: [revealOnlyURL])
    }
    await expectSweepFailure(.protectedLocation) {
        _ = try await service.prepareDirectDeletion(selection)
    }

    let cleanup = try service.clean(selection, using: .trash)
    let cleanupResult = try await cleanup.result()
    #expect(cleanupResult.items.map(\.outcome) == [.trashed])
    guard let receipt = cleanupResult.undoReceipt else {
        Issue.record("移入废纸篓后应得到可撤销凭据")
        return
    }
    let passedInode = await recorder.trashedInode(for: selectedURL)
    #expect(passedInode == 11)

    let undo = try service.undo(receipt)
    let undoResult = try await undo.result()
    #expect(undoResult.items.map(\.outcome) == [.restored])
    let restoredURLs = await recorder.restoredURLs()
    #expect(restoredURLs == [selectedURL])
}

@Test func junkAndBrowseScansKeepIndependentInventories() async throws {
    let firstJunkURL = URL(fileURLWithPath: "/fake-junk/first.cache")
    let secondJunkURL = URL(fileURLWithPath: "/fake-junk/second.cache")
    let browserURL = URL(fileURLWithPath: "/fake-browse/document.dat")
    let firstOutput = makeJunkOutput(
        items: [makeJunkItem(url: firstJunkURL)],
        candidates: [firstJunkURL: makeJunkCandidate(url: firstJunkURL, inode: 21, logical: 21)])
    let secondOutput = makeJunkOutput(
        items: [makeJunkItem(url: secondJunkURL)],
        candidates: [secondJunkURL: makeJunkCandidate(url: secondJunkURL, inode: 22, logical: 22)])
    let browserCandidate = makeJunkCandidate(url: browserURL, inode: 23, logical: 23)
    let browserInventory = makeBrowserInventory(url: browserURL, candidate: browserCandidate)
    let outputSource = SweepJunkOutputSource(outputs: [firstOutput, secondOutput])
    let recorder = SweepJunkActionRecorder()
    let service = makeJunkTestService(
        actions: makeJunkTestActions(recorder: recorder),
        junkScan: { progress in
            progress(SweepJunkProgress(completedLocations: 1, totalLocations: 1, foundBytes: 21))
            return outputSource.next()
        },
        scan: { _, _ in browserInventory })

    let firstJunk = try await finishedJunkScan(service.scanJunk())
    let browser = try await finishedBrowserScan(
        service.scan(.folder(URL(fileURLWithPath: "/fake-browse", isDirectory: true))))

    let junkSelection = try await service.prepareSelection(scanID: firstJunk.id, paths: [firstJunkURL])
    let cleanedJunk = try await service.clean(junkSelection, using: .trash).result()
    #expect(cleanedJunk.items.map(\.outcome) == [.trashed])
    #expect(await recorder.trashedInode(for: firstJunkURL) == 21)

    let secondJunk = try await finishedJunkScan(service.scanJunk())
    await expectSweepFailure(.notScanned) {
        _ = try await service.prepareSelection(scanID: firstJunk.id, paths: [firstJunkURL])
    }
    let secondSelection = try await service.prepareSelection(scanID: secondJunk.id, paths: [secondJunkURL])
    #expect(secondSelection.paths == [secondJunkURL])

    let browserSelection = try await service.prepareSelection(scanID: browser.id, paths: [browserURL])
    #expect(browserSelection.paths == [browserURL])
}

@Test func cancellingJunkScanConsumerStopsWorkerAndLeavesOldIDInvalid() async throws {
    let firstURL = URL(fileURLWithPath: "/fake-junk/completed.cache")
    let secondURL = URL(fileURLWithPath: "/fake-junk/cancelled.cache")
    let firstOutput = makeJunkOutput(
        items: [makeJunkItem(url: firstURL)],
        candidates: [firstURL: makeJunkCandidate(url: firstURL, inode: 31, logical: 31)])
    let secondOutput = makeJunkOutput(
        items: [makeJunkItem(url: secondURL)],
        candidates: [secondURL: makeJunkCandidate(url: secondURL, inode: 32, logical: 32)])
    let counter = SweepJunkScanCounter()
    let gate = SweepJunkScanGate()
    let service = makeJunkTestService(
        actions: makeJunkTestActions(recorder: SweepJunkActionRecorder()),
        junkScan: { progress in
            let scanNumber = await counter.next()
            progress(SweepJunkProgress(completedLocations: 1, totalLocations: 1, foundBytes: 31))
            if scanNumber == 2 {
                try await withTaskCancellationHandler {
                    await gate.pause()
                    try Task<Never, Never>.checkCancellation()
                } onCancel: {
                    Task { await gate.cancel() }
                }
            }
            return scanNumber == 1 ? firstOutput : secondOutput
        })

    let previous = try await finishedJunkScan(service.scanJunk())
    let stream = service.scanJunk()
    let consumer = Task {
        var iterator = stream.makeAsyncIterator()
        do {
            while try await iterator.next() != nil {}
        } catch {
            // Cancellation is the expected end of this consumer.
        }
    }
    await gate.waitUntilPaused()
    await expectSweepFailure(.notScanned) {
        _ = try await service.prepareSelection(scanID: previous.id, paths: [firstURL])
    }

    consumer.cancel()
    await consumer.value
    await gate.waitUntilCancelled()
    await expectSweepFailure(.notScanned) {
        _ = try await service.prepareSelection(scanID: previous.id, paths: [firstURL])
    }
}

@Test func missingJunkScannerFinishesWithFeatureUnsupported() async {
    let service = makeJunkTestService(actions: makeJunkTestActions(recorder: SweepJunkActionRecorder()))
    await expectCocoaFailure(.featureUnsupported) {
        var iterator = service.scanJunk().makeAsyncIterator()
        _ = try await iterator.next()
    }
}

private func makeJunkTestService(
    actions: SweepActionOperations,
    junkScan: SweepJunkScanOperation? = nil,
    scan: @escaping SweepScanOperation = { _, _ in throw SweepFailure.scanEndedWithoutResult }
) -> LiveSweepService {
    LiveSweepService(scan: scan, actions: actions, now: { ContinuousClock().now }, junkScan: junkScan)
}

private func makeJunkTestActions(recorder: SweepJunkActionRecorder) -> SweepActionOperations {
    SweepActionOperations(
        trash: { candidate, checkCancellation in
            try checkCancellation()
            await recorder.recordTrashed(candidate)
            let trashURL = URL(fileURLWithPath: "/fake-trash", isDirectory: true)
                .appendingPathComponent(UUID().uuidString)
            return SweepTrashRecord(
                originalURL: candidate.url, trashURL: trashURL,
                identity: candidate.identity, digest: candidate.digest)
        },
        prepareDirectDeletion: { _, _ in throw SweepFailure.invalidScope },
        deleteImmediately: { _, _, _ in [] },
        undo: { record, checkCancellation in
            try checkCancellation()
            await recorder.recordRestored(record.originalURL)
        })
}

private func makeJunkOutput(
    items: [SweepJunkItem], candidates: [URL: SweepCandidate]
) -> SweepJunkScanOutput {
    let report = SweepJunkReport(
        items: items, locations: [], hasFullDiskAccess: true,
        finishedAt: Date(timeIntervalSince1970: 0), duration: .seconds(0))
    return SweepJunkScanOutput(report: report, candidates: candidates)
}

private func makeJunkItem(
    url: URL,
    disposition: SweepJunkDisposition = .trash,
    availability: SweepJunkItem.Availability = .ready,
    risk: SweepJunkRisk = .safe,
    category: SweepJunkCategory = .userCaches,
    group: SweepJunkGroup = .applicationCaches
) -> SweepJunkItem {
    SweepJunkItem(
        url: url, name: url.lastPathComponent, ruleID: "test",
        category: category, group: group, risk: risk, disposition: disposition,
        usage: SweepUsage(allocated: 1, logical: 1), itemCount: 1,
        modified: nil, owner: nil, detail: nil, availability: availability)
}

private func makeJunkCandidate(url: URL, inode: Int64, logical: Int64) -> SweepCandidate {
    let usage = SweepUsage(allocated: logical, logical: logical)
    let identity = SweepIdentity(
        device: 1, inode: inode, generation: 0, mode: 0, flags: 0,
        size: logical, blocks: 1, links: 1,
        modificationSeconds: 0, modificationNanos: 0,
        changeSeconds: 0, changeNanos: 0, birthSeconds: 0, birthNanos: 0)
    return SweepCandidate(url: url, usage: usage, identity: identity, digest: nil)
}

private func makeBrowserInventory(url: URL, candidate: SweepCandidate) -> SweepInventory {
    let node = SweepNode(
        id: .item(url), name: url.lastPathComponent, kind: .file,
        usage: candidate.usage, category: .cache, safety: .safe)
    return SweepInventory(root: node, coverage: SweepScanCoverage(), candidates: [url: candidate])
}

private func finishedJunkScan(
    _ stream: AsyncThrowingStream<SweepJunkScanEvent, Error>
) async throws -> SweepJunkScanResult {
    var result: SweepJunkScanResult?
    for try await event in stream {
        if case .finished(let finished) = event { result = finished }
    }
    guard let result else { throw SweepFailure.scanEndedWithoutResult }
    return result
}

private func finishedBrowserScan(
    _ stream: AsyncThrowingStream<SweepScanEvent, Error>
) async throws -> SweepScanResult {
    var result: SweepScanResult?
    for try await event in stream {
        if case .finished(let finished) = event { result = finished }
    }
    guard let result else { throw SweepFailure.scanEndedWithoutResult }
    return result
}

private func expectSweepFailure(
    _ expected: SweepFailure,
    operation: () async throws -> Void
) async {
    do {
        try await operation()
        Issue.record("预期失败：\(expected)")
    } catch let actual as SweepFailure {
        #expect(actual == expected)
    } catch {
        Issue.record("收到非预期错误：\(error)")
    }
}

private func expectCocoaFailure(
    _ expected: CocoaError.Code,
    operation: () async throws -> Void
) async {
    do {
        try await operation()
        Issue.record("预期 CocoaError：\(expected)")
    } catch let actual as CocoaError {
        #expect(actual.code == expected)
    } catch {
        Issue.record("收到非预期错误：\(error)")
    }
}

private actor SweepJunkActionRecorder {
    private var trashedInodes: [URL: Int64] = [:]
    private var restored: [URL] = []

    func recordTrashed(_ candidate: SweepCandidate) {
        trashedInodes[candidate.url] = candidate.identity.inode
    }

    func recordRestored(_ url: URL) {
        restored.append(url)
    }

    func trashedInode(for url: URL) -> Int64? { trashedInodes[url] }
    func restoredURLs() -> [URL] { restored }
}

private actor SweepJunkScanCounter {
    private var count = 0

    func next() -> Int {
        count += 1
        return count
    }
}

private final class SweepJunkOutputSource: @unchecked Sendable {
    private let lock = NSLock()
    private var outputs: [SweepJunkScanOutput]
    private var index = 0

    init(outputs: [SweepJunkScanOutput]) {
        self.outputs = outputs
    }

    func next() -> SweepJunkScanOutput {
        lock.lock()
        defer { lock.unlock() }
        precondition(index < outputs.count)
        defer { index += 1 }
        return outputs[index]
    }
}

private actor SweepJunkScanGate {
    private var isPaused = false
    private var releaseContinuation: CheckedContinuation<Void, Never>?
    private var pauseWaiters: [CheckedContinuation<Void, Never>] = []
    private var wasCancelled = false
    private var cancellationWaiters: [CheckedContinuation<Void, Never>] = []

    func pause() async {
        await withCheckedContinuation { continuation in
            isPaused = true
            releaseContinuation = continuation
            let waiters = pauseWaiters
            pauseWaiters.removeAll(keepingCapacity: false)
            waiters.forEach { $0.resume() }
            if wasCancelled {
                releaseContinuation = nil
                continuation.resume()
            }
        }
    }

    func waitUntilPaused() async {
        if isPaused { return }
        await withCheckedContinuation { pauseWaiters.append($0) }
    }

    func release() {
        let continuation = releaseContinuation
        releaseContinuation = nil
        continuation?.resume()
    }

    func cancel() {
        wasCancelled = true
        let continuation = releaseContinuation
        releaseContinuation = nil
        continuation?.resume()
        let waiters = cancellationWaiters
        cancellationWaiters.removeAll(keepingCapacity: false)
        waiters.forEach { $0.resume() }
    }

    func waitUntilCancelled() async {
        if wasCancelled { return }
        await withCheckedContinuation { cancellationWaiters.append($0) }
    }
}
