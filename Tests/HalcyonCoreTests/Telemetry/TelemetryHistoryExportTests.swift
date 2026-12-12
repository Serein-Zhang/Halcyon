import Foundation
import HalcyonPlatform
import Testing

@testable import HalcyonCore

private let historyExportSecondsPerDay: TimeInterval = 86_400

private func historyExportSample(
    at seconds: TimeInterval, temperature: Double? = nil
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

private func historyExportArchivePoint(
    at seconds: TimeInterval, interval: TimeInterval, temperature: Double? = nil
) -> TelemetryArchivePoint {
    TelemetryArchivePoint(
        sample: historyExportSample(at: seconds, temperature: temperature), interval: interval)
}

private func historyExportTemporaryDirectory() throws -> URL {
    let directory = FileManager.default.temporaryDirectory.appendingPathComponent(
        "TelemetryHistoryExportTests-\(UUID().uuidString)", isDirectory: true)
    try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
    return directory
}

@Test func recentScopesUseClickTimeBoundsAndKeepInclusiveMemoryEndpointsWithoutArchive() throws {
    let nowSeconds: TimeInterval = 1_800_000_000
    let dayStart = nowSeconds - historyExportSecondsPerDay
    let hourStart = nowSeconds - 3_600
    let memory = historyExportMemory([
        historyExportSample(at: dayStart - 1, temperature: 10),
        historyExportSample(at: dayStart, temperature: 20),
        historyExportSample(at: hourStart - 1, temperature: 30),
        historyExportSample(at: hourStart, temperature: 40),
        historyExportSample(at: nowSeconds, temperature: 50),
        historyExportSample(at: nowSeconds + 1, temperature: 60),
        historyExportSample(at: .nan, temperature: 70),
    ])
    let now = Date(timeIntervalSince1970: nowSeconds)

    let dayPlan = try TelemetryHistoryExport.plan(for: .lastDay, memory: memory, now: now)
    let dayRows = try TelemetryHistoryExport.rows(for: dayPlan, archived: [])
    #expect(dayRows.map(\.sample.date) == [
        Date(timeIntervalSince1970: dayStart), Date(timeIntervalSince1970: hourStart - 1),
        Date(timeIntervalSince1970: hourStart), now,
    ])
    #expect(dayRows.map(\.sample.temperature) == [20, 30, 40, 50])
    #expect(dayRows.allSatisfy { $0.aggregateInterval == nil })

    let hourPlan = try TelemetryHistoryExport.plan(for: .lastHour, memory: memory, now: now)
    let hourRows = try TelemetryHistoryExport.rows(for: hourPlan, archived: [])
    #expect(hourRows.map(\.sample.date) == [Date(timeIntervalSince1970: hourStart), now])
    #expect(hourRows.map(\.sample.temperature) == [40, 50])
    #expect(hourRows.allSatisfy { $0.aggregateInterval == nil })
}

@Test func historyExportSortsUnorderedRowsDeduplicatesAndDropsOverlappingArchives() throws {
    let firstMemorySeconds: TimeInterval = 1_800_000_000
    let nowSeconds = firstMemorySeconds + 3_720
    let memory = historyExportMemory([
        historyExportSample(at: nowSeconds, temperature: 40),
        historyExportSample(at: firstMemorySeconds + 60, temperature: 31),
        historyExportSample(at: firstMemorySeconds, temperature: 20),
        historyExportSample(at: firstMemorySeconds + 60, temperature: 32),
        historyExportSample(at: firstMemorySeconds + 60, temperature: 99),
        historyExportSample(at: nowSeconds + 1, temperature: 100),
        historyExportSample(at: .infinity, temperature: 101),
    ])
    let plan = try TelemetryHistoryExport.plan(
        for: .allAvailable, memory: memory, now: Date(timeIntervalSince1970: nowSeconds))
    let archived = [
        historyExportArchivePoint(at: firstMemorySeconds, interval: 60, temperature: 88),
        historyExportArchivePoint(
            at: firstMemorySeconds - 30, interval: 60, temperature: 77),
        historyExportArchivePoint(
            at: firstMemorySeconds - 3_600, interval: 3_600, temperature: 50),
        historyExportArchivePoint(
            at: firstMemorySeconds - 3_600, interval: 60, temperature: 60),
        historyExportArchivePoint(
            at: firstMemorySeconds + 30, interval: 60, temperature: 89),
        historyExportArchivePoint(
            at: firstMemorySeconds - 7_200, interval: 3_600, temperature: 40),
        historyExportArchivePoint(at: .nan, interval: 60, temperature: 102),
    ]

    let rows = try TelemetryHistoryExport.rows(for: plan, archived: archived)

    #expect(rows.map(\.sample.date) == [
        Date(timeIntervalSince1970: firstMemorySeconds - 7_200),
        Date(timeIntervalSince1970: firstMemorySeconds - 3_600),
        Date(timeIntervalSince1970: firstMemorySeconds),
        Date(timeIntervalSince1970: firstMemorySeconds + 60),
        Date(timeIntervalSince1970: nowSeconds),
    ])
    #expect(rows.map(\.sample.temperature) == [40, 60, 20, 99, 40])
    #expect(rows.map(\.aggregateInterval) == [3_600, 60, nil, nil, nil])
}

@Test func recentArchiveIncludesCutoffAndAllowsBucketEndingAtFirstMemorySample() throws {
    let cutoffSeconds: TimeInterval = 1_800_000_000
    let firstMemorySeconds = cutoffSeconds + 60
    let nowSeconds = cutoffSeconds + 3_600
    let memory = historyExportMemory([
        historyExportSample(at: firstMemorySeconds, temperature: 45),
        historyExportSample(at: nowSeconds, temperature: 55),
    ])
    let plan = try TelemetryHistoryExport.plan(
        for: .lastHour, memory: memory, now: Date(timeIntervalSince1970: nowSeconds))
    let archived = [
        historyExportArchivePoint(at: firstMemorySeconds, interval: 60, temperature: 90),
        historyExportArchivePoint(at: cutoffSeconds + 30, interval: 60, temperature: 80),
        historyExportArchivePoint(at: cutoffSeconds, interval: 60, temperature: 70),
        historyExportArchivePoint(at: cutoffSeconds - 60, interval: 60, temperature: 60),
    ]

    let rows = try TelemetryHistoryExport.rows(for: plan, archived: archived)

    #expect(plan.archiveWindow?.start == Date(timeIntervalSince1970: cutoffSeconds))
    #expect(plan.archiveWindow?.end == Date(timeIntervalSince1970: firstMemorySeconds))
    #expect(rows.map(\.sample.date) == [
        Date(timeIntervalSince1970: cutoffSeconds),
        Date(timeIntervalSince1970: firstMemorySeconds),
        Date(timeIntervalSince1970: nowSeconds),
    ])
    #expect(rows.map(\.sample.temperature) == [70, 45, 55])
    #expect(rows.map(\.aggregateInterval) == [60, nil, nil])
}

@Test func archiveOnlyIgnoresMemoryAndKeepsOnlyCompleteBucketsThroughNow() throws {
    let nowSeconds: TimeInterval = 1_800_000_000
    let now = Date(timeIntervalSince1970: nowSeconds)
    let memory = historyExportMemory([historyExportSample(at: nowSeconds, temperature: 999)])
    let plan = try TelemetryHistoryExport.plan(for: .archiveOnly, memory: memory, now: now)
    let archived = [
        historyExportArchivePoint(at: nowSeconds, interval: 60, temperature: 100),
        historyExportArchivePoint(at: nowSeconds - 60, interval: 60, temperature: 60),
        historyExportArchivePoint(at: nowSeconds - 3_600, interval: 3_600, temperature: 50),
        historyExportArchivePoint(at: nowSeconds - 30, interval: 60, temperature: 70),
        historyExportArchivePoint(at: nowSeconds + 60, interval: 60, temperature: 80),
    ]

    let rows = try TelemetryHistoryExport.rows(for: plan, archived: archived)

    #expect(plan.archiveWindow?.end == now)
    #expect(rows.map(\.sample.date) == [
        Date(timeIntervalSince1970: nowSeconds - 3_600),
        Date(timeIntervalSince1970: nowSeconds - 60),
    ])
    #expect(rows.map(\.sample.temperature) == [50, 60])
    #expect(rows.map(\.aggregateInterval) == [3_600, 60])
}

@Test func historyExportPreservesMoreThanChartPointLimitWithoutArchive() throws {
    let firstSeconds: TimeInterval = 1_800_000_000
    let samples = (0..<300).map { offset in
        historyExportSample(at: firstSeconds + Double(offset), temperature: Double(offset))
    }
    let now = Date(timeIntervalSince1970: firstSeconds + 299)
    let plan = try TelemetryHistoryExport.plan(
        for: .allAvailable, memory: historyExportMemory(samples), now: now)

    let rows = try TelemetryHistoryExport.rows(for: plan, archived: [])

    #expect(rows.count == 300)
    #expect(rows.first?.sample.date == Date(timeIntervalSince1970: firstSeconds))
    #expect(rows.last?.sample.date == now)
    #expect(rows.map { $0.sample.temperature ?? -1 } == (0..<300).map { Double($0) })
    #expect(rows.allSatisfy { $0.aggregateInterval == nil })
}

@Test func rowsFromNewArchiveActorIncludePersistedUTCAlignedHourAndMinuteBuckets() async throws {
    let directory = try historyExportTemporaryDirectory()
    defer { try? FileManager.default.removeItem(at: directory) }

    let hourStart: TimeInterval = floor(1_800_000_000 / 3_600) * 3_600
    let minuteStart = hourStart + 3 * historyExportSecondsPerDay + 2 * 3_600
    let now = Date(timeIntervalSince1970: minuteStart + 3_600)
    let writer = TelemetryArchive(directory: directory)

    await writer.record(historyExportSample(at: hourStart + 15, temperature: 40))
    await writer.record(historyExportSample(at: hourStart + 60))
    await writer.record(historyExportSample(at: minuteStart + 15, temperature: 70))
    await writer.record(historyExportSample(at: minuteStart + 60))

    let plan = try TelemetryHistoryExport.plan(
        for: .archiveOnly, memory: historyExportMemory([]), now: now)
    let window = try #require(plan.archiveWindow)
    let reader = TelemetryArchive(directory: directory)
    let archived = try await reader.samples(since: window.start, before: window.end, now: now)
    let rows = try TelemetryHistoryExport.rows(for: plan, archived: archived)

    #expect(archived.map(\.interval) == [3_600, 60])
    #expect(rows.map(\.aggregateInterval) == [3_600, 60])
    #expect(rows.map(\.sample.date) == [
        Date(timeIntervalSince1970: hourStart), Date(timeIntervalSince1970: minuteStart),
    ])
    #expect(rows.map(\.sample.temperature) == [40, 70])
}
