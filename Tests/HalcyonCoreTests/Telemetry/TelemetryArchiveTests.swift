import Foundation
import HalcyonPlatform
import Testing

@testable import HalcyonCore

private let secondsPerDay: TimeInterval = 24 * 60 * 60

private func archiveTestDirectory() throws -> URL {
    let directory = FileManager.default.temporaryDirectory.appendingPathComponent(
        "TelemetryArchiveTests-\(UUID().uuidString)", isDirectory: true)
    try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
    return directory
}

private func telemetrySample(
    at seconds: TimeInterval,
    temperature: Double? = nil,
    fanRPM: [Int: Double] = [:],
    systemWatts: Double? = nil,
    cpuUsage: Double? = nil,
    source: PrimaryTemperatureSource = .chipMaximum
) -> TelemetrySample {
    TelemetrySample(
        date: Date(timeIntervalSince1970: seconds), temperature: temperature, fanRPM: fanRPM,
        systemWatts: systemWatts, adapterWatts: nil, cpuUsage: cpuUsage,
        temperatureSource: source)
}

@Test func archiveSeparatesMinuteAndHourBucketsWithoutOverlap() async throws {
    let directory = try archiveTestDirectory()
    defer { try? FileManager.default.removeItem(at: directory) }
    let archive = TelemetryArchive(directory: directory)
    let hourStart = floor(1_800_000_000 / 3_600) * 3_600

    await archive.record(telemetrySample(
        at: hourStart + 15, temperature: 50, fanRPM: [0: 1_000], systemWatts: 10, cpuUsage: 0.5))
    await archive.record(telemetrySample(at: hourStart + 30))
    await archive.record(telemetrySample(
        at: hourStart + secondsPerDay + 15, temperature: 70, fanRPM: [0: 2_000], cpuUsage: 0.4))
    await archive.record(telemetrySample(at: hourStart + secondsPerDay + 30, systemWatts: 30))
    await archive.record(telemetrySample(at: hourStart + secondsPerDay + 60))

    let now = Date(timeIntervalSince1970: hourStart + 25 * 3_600)
    let points = try await archive.samples(
        since: Date(timeIntervalSince1970: hourStart), before: now, now: now)

    #expect(points.map(\.interval) == [3_600, 60])
    #expect(points.map(\.sample.date) == [
        Date(timeIntervalSince1970: hourStart),
        Date(timeIntervalSince1970: hourStart + secondsPerDay),
    ])
    #expect(points[0].sample.temperature == 50)
    #expect(points[0].sample.systemWatts == 10)
    #expect(points[0].sample.cpuUsage == 0.5)
    #expect(points[0].sample.fanRPM == [0: 1_000])
    #expect(points[1].sample.temperature == 70)
    #expect(points[1].sample.systemWatts == 30)
    #expect(points[1].sample.cpuUsage == 0.4)
    #expect(points[1].sample.fanRPM == [0: 2_000])

    // While the 24-hour cutoff is partway through the hour, that whole hour still uses minutes.
    let betweenHours = now.addingTimeInterval(-10 * 60)
    let unaligned = try await archive.samples(
        since: Date(timeIntervalSince1970: hourStart), before: betweenHours, now: betweenHours)
    #expect(unaligned.map(\.interval) == [60, 60])
    #expect(unaligned.map(\.sample.temperature) == [50, 70])
}

@Test func archiveDropsTemperatureWhenSourcesDifferButKeepsOtherMetrics() async throws {
    let directory = try archiveTestDirectory()
    defer { try? FileManager.default.removeItem(at: directory) }
    let archive = TelemetryArchive(directory: directory)
    let alternate = PrimaryTemperatureSource.allCases.first {
        $0.rawValue != PrimaryTemperatureSource.chipMaximum.rawValue
    }
    guard let alternate else {
        #expect(Bool(false), "温度来源至少需要两个可区分的 case")
        return
    }
    let minuteStart = floor(1_800_000_000 / 60) * 60

    await archive.record(telemetrySample(
        at: minuteStart + 10, temperature: 60, systemWatts: 20, cpuUsage: 0.25))
    await archive.record(telemetrySample(
        at: minuteStart + 20, temperature: 80, systemWatts: 40, source: alternate))
    await archive.record(telemetrySample(at: minuteStart + 60))

    let now = Date(timeIntervalSince1970: minuteStart + secondsPerDay)
    let points = try await archive.samples(
        since: Date(timeIntervalSince1970: minuteStart), before: now, now: now)

    #expect(points.count == 1)
    #expect(points[0].sample.temperature == nil)
    #expect(points[0].sample.systemWatts == 30)
    #expect(points[0].sample.cpuUsage == 0.25)

    let crossingBoundary = try await archive.samples(
        since: Date(timeIntervalSince1970: minuteStart + 30), before: now, now: now)
    #expect(crossingBoundary.isEmpty)
}

@Test func closedBucketsSurviveStoppingAndReopeningTheArchive() async throws {
    let directory = try archiveTestDirectory()
    defer { try? FileManager.default.removeItem(at: directory) }
    let minuteStart = floor(1_800_000_000 / 60) * 60
    let firstRun = TelemetryArchive(directory: directory)

    await firstRun.record(telemetrySample(at: minuteStart + 10, temperature: 40, systemWatts: 12))
    await firstRun.record(telemetrySample(at: minuteStart + 30, systemWatts: nil))
    await firstRun.record(telemetrySample(at: minuteStart + 60))

    let reopened = TelemetryArchive(directory: directory)
    let now = Date(timeIntervalSince1970: minuteStart + secondsPerDay)
    let points = try await reopened.samples(
        since: Date(timeIntervalSince1970: minuteStart), before: now, now: now)

    #expect(points.count == 1)
    #expect(points[0].interval == 60)
    #expect(points[0].sample.temperature == 40)
    #expect(points[0].sample.systemWatts == 12)
}

@Test func archiveReusesExpiredSlotsAndNeverWritesPastTheDirectoryLimit() async throws {
    let directory = try archiveTestDirectory()
    defer { try? FileManager.default.removeItem(at: directory) }
    let archive = TelemetryArchive(directory: directory)
    let base = floor(1_800_000_000 / 3_600) * 3_600
    let expired = base - (365 * secondsPerDay + 2 * 3_600)
    let reused = expired + 365 * secondsPerDay

    await archive.record(telemetrySample(at: expired + 10, temperature: 20))
    await archive.record(telemetrySample(at: expired + 60))
    await archive.record(telemetrySample(at: expired + 3_600))
    await archive.record(telemetrySample(at: reused + 10, temperature: 80))
    await archive.record(telemetrySample(at: reused + 60))
    await archive.record(telemetrySample(at: reused + 3_600))

    let now = Date(timeIntervalSince1970: reused + 25 * 3_600)
    let points = try await archive.samples(
        since: Date(timeIntervalSince1970: expired), before: now, now: now)
    #expect(points.map(\.interval) == [3_600])
    #expect(points[0].sample.date == Date(timeIntervalSince1970: reused))
    #expect(points[0].sample.temperature == 80)

    let fullDirectory = try archiveTestDirectory()
    defer { try? FileManager.default.removeItem(at: fullDirectory) }
    let maximumBytes = 16 * 1024 * 1024
    try Data(repeating: 0, count: maximumBytes).write(
        to: fullDirectory.appendingPathComponent("capacity-fixture"))
    let fullArchive = TelemetryArchive(directory: fullDirectory)
    await fullArchive.record(telemetrySample(at: base + 10, temperature: 50))
    await fullArchive.record(telemetrySample(at: base + 60))

    let files = try FileManager.default.contentsOfDirectory(
        at: fullDirectory, includingPropertiesForKeys: [.fileSizeKey])
    let totalBytes = try files.reduce(0) { total, file in
        total + (try file.resourceValues(forKeys: [.fileSizeKey]).fileSize ?? 0)
    }
    #expect(totalBytes == maximumBytes)
    do {
        _ = try await fullArchive.samples(
            since: Date(timeIntervalSince1970: base),
            before: Date(timeIntervalSince1970: base + 3_600),
            now: Date(timeIntervalSince1970: base + 3_600))
        #expect(Bool(false), "写入超出容量后不能返回不完整历史")
    } catch {
        #expect(totalBytes <= maximumBytes)
    }
}
