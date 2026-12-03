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
@Test func missingArchiveDirectoryIsNoDataAndMakesTheActorInert() async throws {
    let root = try archiveTestDirectory()
    defer { try? FileManager.default.removeItem(at: root) }
    let directory = root.appendingPathComponent("missing", isDirectory: true)
    let archive = TelemetryArchive(directory: directory)

    let result = try await archive.moveToTrash()
    #expect(result == .noData)

    try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
    let minuteStart = floor(1_800_000_000 / 60) * 60
    await archive.record(telemetrySample(at: minuteStart + 10, temperature: 40))
    await archive.record(telemetrySample(at: minuteStart + 60))
    let files = try FileManager.default.contentsOfDirectory(at: directory, includingPropertiesForKeys: nil)
    #expect(files.isEmpty)
}

@Test func successfulTrashOperationIsReportedSeparatelyFromNoData() async throws {
    let directory = try archiveTestDirectory()
    defer { try? FileManager.default.removeItem(at: directory) }
    try Data([0x01]).write(to: directory.appendingPathComponent("fixture"))
    let probe = TrashCallProbe()
    let archive = TelemetryArchive(directory: directory) { _ in probe.markCalled() }

    let result = try await archive.moveToTrash()
    #expect(result == .movedToTrash)
    #expect(probe.wasCalled)
}

@Test func failedTrashOperationPropagatesAndKeepsRecordingEnabled() async throws {
    let directory = try archiveTestDirectory()
    defer { try? FileManager.default.removeItem(at: directory) }
    let archive = TelemetryArchive(directory: directory) { _ in
        throw CocoaError(.fileWriteNoPermission)
    }
    let minuteStart = floor((Date().timeIntervalSince1970 - 3_600) / 3_600) * 3_600
    await archive.record(telemetrySample(at: minuteStart + 10, temperature: 40))

    do {
        _ = try await archive.moveToTrash()
        #expect(Bool(false), "废纸篓失败必须向上传递")
    } catch let error as CocoaError {
        #expect(error.code == .fileWriteNoPermission)
    }

    await archive.record(telemetrySample(at: minuteStart + 60))
    let now = Date()
    let points = try await archive.samples(
        since: Date(timeIntervalSince1970: minuteStart),
        before: Date(timeIntervalSince1970: minuteStart + 60),
        now: now)
    #expect(points.count == 1)
    #expect(points[0].sample.temperature == 40)
}

@Test func shortSessionsIncrementallyBuildWeightedHourlyAggregates() async throws {
    let directory = try archiveTestDirectory()
    defer { try? FileManager.default.removeItem(at: directory) }
    let hourStart = floor(1_800_000_000 / 3_600) * 3_600

    let firstSession = TelemetryArchive(directory: directory)
    await firstSession.record(
        telemetrySample(at: hourStart + 10, temperature: 20, systemWatts: 10))
    await firstSession.record(
        telemetrySample(at: hourStart + 30, temperature: 40, systemWatts: 20))
    await firstSession.record(telemetrySample(at: hourStart + 60))

    let secondSession = TelemetryArchive(directory: directory)
    await secondSession.record(
        telemetrySample(at: hourStart + 70, temperature: 90, systemWatts: 60))
    await secondSession.record(telemetrySample(at: hourStart + 120))

    let now = Date(timeIntervalSince1970: hourStart + 25 * 3_600)
    let points = try await secondSession.samples(
        since: Date(timeIntervalSince1970: hourStart), before: now, now: now)
    #expect(points.map(\.interval) == [3_600])
    #expect(points[0].sample.temperature == 50)
    #expect(points[0].sample.systemWatts == 30)
}

@Test func archiveRejectsOversizedBucketBeforeDecoding() async throws {
    let directory = try archiveTestDirectory()
    defer { try? FileManager.default.removeItem(at: directory) }
    let oversizedBucket = directory.appendingPathComponent("minute-0000.plist")
    try Data(repeating: 0, count: TelemetryArchive.maximumBucketBytes + 1)
        .write(to: oversizedBucket)
    let archive = TelemetryArchive(directory: directory)

    do {
        _ = try await archive.samples(
            since: Date(timeIntervalSince1970: 0),
            before: Date(timeIntervalSince1970: 3_600),
            now: Date(timeIntervalSince1970: 3_600))
        #expect(Bool(false), "超过单桶上限的内容不能被解码")
    } catch {}
}

@Test func archiveRejectsAValidBucketStoredInTheWrongSlot() async throws {
    let directory = try archiveTestDirectory()
    defer { try? FileManager.default.removeItem(at: directory) }
    let hourStart = floor(1_800_000_000 / 3_600) * 3_600
    let writer = TelemetryArchive(directory: directory)
    await writer.record(telemetrySample(at: hourStart + 10, temperature: 40))
    await writer.record(telemetrySample(at: hourStart + 60))

    let files = try FileManager.default.contentsOfDirectory(at: directory, includingPropertiesForKeys: nil)
    let minuteFile = try #require(files.first { $0.lastPathComponent.hasPrefix("minute-") })
    let originalSlot = String(
        minuteFile.lastPathComponent.dropFirst("minute-".count).dropLast(".plist".count))
    let wrongSlot = originalSlot == "0000" ? "0001" : "0000"
    let misplacedFile = directory.appendingPathComponent("minute-\(wrongSlot).plist")
    try FileManager.default.moveItem(at: minuteFile, to: misplacedFile)

    let reader = TelemetryArchive(directory: directory)
    let now = Date(timeIntervalSince1970: hourStart + 25 * 3_600)
    do {
        _ = try await reader.samples(
            since: Date(timeIntervalSince1970: hourStart), before: now, now: now)
        #expect(Bool(false), "有效内容与文件名中的 slot 不一致时必须拒绝")
    } catch {}
}

private final class TrashCallProbe: @unchecked Sendable {
    private let lock = NSLock()
    private var called = false

    var wasCalled: Bool {
        lock.lock()
        defer { lock.unlock() }
        return called
    }

    func markCalled() {
        lock.lock()
        defer { lock.unlock() }
        called = true
    }
}
@Test func hourlyIncrementalMergeDisconnectsMixedTemperatureSources() async throws {
    let directory = try archiveTestDirectory()
    defer { try? FileManager.default.removeItem(at: directory) }
    let hourStart = floor(1_800_000_000 / 3_600) * 3_600
    let alternate = PrimaryTemperatureSource.allCases.first {
        $0.rawValue != PrimaryTemperatureSource.chipMaximum.rawValue
    }
    guard let alternate else {
        #expect(Bool(false), "温度来源至少需要两个可区分的 case")
        return
    }

    let firstSession = TelemetryArchive(directory: directory)
    await firstSession.record(
        telemetrySample(at: hourStart + 10, temperature: 50, systemWatts: 10))
    await firstSession.record(telemetrySample(at: hourStart + 60))
    let secondSession = TelemetryArchive(directory: directory)
    await secondSession.record(
        telemetrySample(at: hourStart + 70, temperature: 70, systemWatts: 30, source: alternate))
    await secondSession.record(telemetrySample(at: hourStart + 120))

    let now = Date(timeIntervalSince1970: hourStart + 25 * 3_600)
    let points = try await secondSession.samples(
        since: Date(timeIntervalSince1970: hourStart), before: now, now: now)
    #expect(points.map(\.interval) == [3_600])
    #expect(points[0].sample.temperature == nil)
    #expect(points[0].sample.systemWatts == 20)
}
