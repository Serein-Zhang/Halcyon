import Foundation
import Testing
@testable import HalcyonApp
@testable import HalcyonCore

@Suite
struct HistoryExportOperationTests {
    @Test @MainActor
    func recentExportUsesArchiveBoundaryAndExcludesBucketOverlappingFirstMemorySample() async throws {
        let directory = try historyExportTemporaryDirectory()
        defer { try? FileManager.default.removeItem(at: directory) }

        let hourStart = floor(1_800_000_000.0 / 3_600) * 3_600
        let now = Date(timeIntervalSince1970: hourStart + 25 * 3_600)
        let cutoff = now.addingTimeInterval(-86_400)
        let cutoffSeconds = cutoff.timeIntervalSince1970
        let archive = TelemetryArchive(
            directory: directory.appendingPathComponent("archive", isDirectory: true))
        let archivedSamples = [
            historyExportSample(at: cutoffSeconds + 15, temperature: 40),
            historyExportSample(at: cutoffSeconds + 75, temperature: 50),
            historyExportSample(at: cutoffSeconds + 135, temperature: 60),
            historyExportSample(at: cutoffSeconds + 195, temperature: 70),
            historyExportSample(at: cutoffSeconds + 255, temperature: 80),
        ]
        for sample in archivedSamples {
            _ = await archive.record(sample)
        }

        let memorySamples = [
            historyExportSample(at: cutoffSeconds + 180, temperature: 70),
            historyExportSample(at: cutoffSeconds + 240, temperature: 80),
        ]
        var archiveRequest: (start: Date, end: Date)?
        var loadedPoints: [TelemetryArchivePoint]?
        let maybePrepared = try await HistoryExportOperation.prepare(
            range: .lastDay, now: now, memory: historyExportMemory(memorySamples), fanIDs: []
        ) { start, end in
            archiveRequest = (start, end)
            let points = try await archive.samples(since: start, before: end, now: now)
            loadedPoints = points
            return points
        }
        let prepared = try #require(maybePrepared)
        let request = try #require(archiveRequest)
        let points = try #require(loadedPoints)
        #expect(request.start == cutoff)
        #expect(request.end == memorySamples[0].date)
        #expect(points.map(\.sample.date) == [
            cutoff,
            cutoff.addingTimeInterval(60),
            cutoff.addingTimeInterval(120),
        ])
        #expect(prepared.rowCount == 5)

        // This real archive bucket crosses the first live sample, so the export query must exclude it.
        let pointsThroughOverlap = try await archive.samples(
            since: cutoff, before: cutoff.addingTimeInterval(240), now: now)
        let overlappingPoint = try #require(
            pointsThroughOverlap.first { $0.sample.date == cutoff.addingTimeInterval(180) })
        #expect(
            overlappingPoint.sample.date.addingTimeInterval(overlappingPoint.interval)
                > memorySamples[0].date)

        let expectedRows = [
            TelemetryHistoryExport.Row(
                sample: historyExportSample(at: cutoffSeconds, temperature: 40),
                aggregateInterval: 60),
            TelemetryHistoryExport.Row(
                sample: historyExportSample(at: cutoffSeconds + 60, temperature: 50),
                aggregateInterval: 60),
            TelemetryHistoryExport.Row(
                sample: historyExportSample(at: cutoffSeconds + 120, temperature: 60),
                aggregateInterval: 60),
            TelemetryHistoryExport.Row(sample: memorySamples[0], aggregateInterval: nil),
            TelemetryHistoryExport.Row(sample: memorySamples[1], aggregateInterval: nil),
        ]
        let expectedData = try TelemetryCSV.exportHistory(expectedRows, fanIDs: [])
        let outputURL = directory.appendingPathComponent("recent.csv")
        try await HistoryExportOperation.write(prepared, to: outputURL)
        #expect(try Data(contentsOf: outputURL) == expectedData)
    }

    @Test @MainActor
    func returnsNilWhenNoRecentSourceIsValid() async throws {
        let nowSeconds = 1_800_000_000.0
        let now = Date(timeIntervalSince1970: nowSeconds)
        let memory = historyExportMemory([
            historyExportSample(at: nowSeconds - 86_401, temperature: 40),
            historyExportSample(at: nowSeconds + 1, temperature: 80),
        ])

        let prepared = try await HistoryExportOperation.prepare(
            range: .lastDay, now: now, memory: memory, fanIDs: [], loadArchive: { _, _ in [] })

        #expect(prepared.map(\.rowCount) == nil)
    }

    @Test @MainActor
    func propagatesArchiveLoaderFailureInsteadOfTreatingItAsEmpty() async throws {
        let now = Date(timeIntervalSince1970: 1_800_000_000)
        var receivedError: HistoryExportArchiveFailure?

        do {
            _ = try await HistoryExportOperation.prepare(
                range: .lastDay, now: now, memory: historyExportMemory([]), fanIDs: [],
                loadArchive: { _, _ in throw HistoryExportArchiveFailure.unavailable })
            Issue.record("归档读取失败应继续抛出，不能被当成空历史。")
        } catch let error as HistoryExportArchiveFailure {
            receivedError = error
        } catch {
            Issue.record("收到意外错误：\(error)")
        }

        #expect(receivedError == .unavailable)
    }

    @Test @MainActor
    func atomicallyReplacesExistingDestinationWithCompleteExportOnRepeatedWrites() async throws {
        let directory = try historyExportTemporaryDirectory()
        defer { try? FileManager.default.removeItem(at: directory) }
        let now = Date(timeIntervalSince1970: 1_800_000_000)
        let firstSample = historyExportSample(at: now.timeIntervalSince1970 - 10, temperature: 40)
        let secondSample = historyExportSample(at: now.timeIntervalSince1970 - 5, temperature: 80)
        let firstPrepared = try await historyExportPrepared(samples: [firstSample], now: now)
        let secondPrepared = try await historyExportPrepared(samples: [secondSample], now: now)
        let destination = directory.appendingPathComponent("history.csv")
        try Data(repeating: 0xA5, count: 4_096).write(to: destination)

        let firstExpected = try TelemetryCSV.exportHistory(
            [TelemetryHistoryExport.Row(sample: firstSample, aggregateInterval: nil)], fanIDs: [])
        try await HistoryExportOperation.write(firstPrepared, to: destination)
        #expect(try Data(contentsOf: destination) == firstExpected)

        let secondExpected = try TelemetryCSV.exportHistory(
            [TelemetryHistoryExport.Row(sample: secondSample, aggregateInterval: nil)], fanIDs: [])
        try await HistoryExportOperation.write(secondPrepared, to: destination)
        #expect(try Data(contentsOf: destination) == secondExpected)
        #expect(secondExpected != firstExpected)
    }

    @Test @MainActor
    func missingDestinationParentThrowsWithoutCreatingAFile() async throws {
        let directory = try historyExportTemporaryDirectory()
        defer { try? FileManager.default.removeItem(at: directory) }
        let now = Date(timeIntervalSince1970: 1_800_000_000)
        let sample = historyExportSample(at: now.timeIntervalSince1970 - 5, temperature: 70)
        let prepared = try await historyExportPrepared(samples: [sample], now: now)
        let missingParent = directory.appendingPathComponent("missing", isDirectory: true)
        let destination = missingParent.appendingPathComponent("history.csv")
        var didThrow = false

        do {
            try await HistoryExportOperation.write(prepared, to: destination)
        } catch {
            didThrow = true
        }

        #expect(didThrow)
        #expect(!FileManager.default.fileExists(atPath: missingParent.path))
        #expect(!FileManager.default.fileExists(atPath: destination.path))
    }

    @Test @MainActor
    func cancellationLeavesMissingAndExistingTargetsUntouched() async throws {
        let directory = try historyExportTemporaryDirectory()
        defer { try? FileManager.default.removeItem(at: directory) }
        let now = Date(timeIntervalSince1970: 1_800_000_000)
        let sample = historyExportSample(at: now.timeIntervalSince1970 - 5, temperature: 70)
        let prepared = try await historyExportPrepared(samples: [sample], now: now)

        let missingTarget = directory.appendingPathComponent("not-written.csv")
        let missingWriteCancelled = await historyExportWriteAfterSelfCancellation(
            prepared, to: missingTarget)
        #expect(missingWriteCancelled)
        #expect(!FileManager.default.fileExists(atPath: missingTarget.path))

        let existingTarget = directory.appendingPathComponent("existing.csv")
        let oldContents = Data("previous export".utf8)
        try oldContents.write(to: existingTarget)
        let existingWriteCancelled = await historyExportWriteAfterSelfCancellation(
            prepared, to: existingTarget)
        #expect(existingWriteCancelled)
        #expect(try Data(contentsOf: existingTarget) == oldContents)
    }
}

private enum HistoryExportArchiveFailure: Error, Equatable {
    case unavailable
}

private func historyExportSample(
    at seconds: TimeInterval, temperature: Double
) -> TelemetrySample {
    TelemetrySample(
        date: Date(timeIntervalSince1970: seconds), temperature: temperature, fanRPM: [:],
        systemWatts: nil, adapterWatts: nil, cpuUsage: nil)
}

private func historyExportMemory(_ samples: [TelemetrySample]) -> RingBuffer<TelemetrySample> {
    var memory = RingBuffer<TelemetrySample>(capacity: max(samples.count, 1))
    for sample in samples {
        memory.append(sample)
    }
    return memory
}

private func historyExportTemporaryDirectory() throws -> URL {
    let directory = FileManager.default.temporaryDirectory.appendingPathComponent(
        "HistoryExportOperationTests-\(UUID().uuidString)", isDirectory: true)
    try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: false)
    return directory
}

@MainActor
private func historyExportPrepared(
    samples: [TelemetrySample], now: Date
) async throws -> HistoryExportOperation.Prepared {
    let maybePrepared = try await HistoryExportOperation.prepare(
        range: .allAvailable, now: now, memory: historyExportMemory(samples), fanIDs: [],
        loadArchive: { _, _ in [] })
    return try #require(maybePrepared)
}

private func historyExportWriteAfterSelfCancellation(
    _ prepared: HistoryExportOperation.Prepared, to url: URL
) async -> Bool {
    let writeTask = Task<Void, Error> {
        withUnsafeCurrentTask { currentTask in currentTask?.cancel() }
        try await HistoryExportOperation.write(prepared, to: url)
    }
    do {
        try await writeTask.value
        return false
    } catch is CancellationError {
        return true
    } catch {
        return false
    }
}
