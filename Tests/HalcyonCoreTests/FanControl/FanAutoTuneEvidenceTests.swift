import Foundation
import HalcyonPlatform
import Testing

@testable import HalcyonCore

private let evidenceTestOrigin = Date(timeIntervalSinceReferenceDate: 20_000)

private let evidenceTestHardware = FanAutoTuneHardware(
    model: "Mac17,9",
    fans: [
        FanAutoTuneFan(id: 0, range: 1_000...5_000),
        FanAutoTuneFan(id: 1, range: 2_000...8_000),
        FanAutoTuneFan(id: 2, range: 100...1_100),
    ])

private func evidenceTestTelemetry(
    at seconds: TimeInterval, temperature: Double?, fanRPM: [Int: Double] = [:], watts: Double? = nil
) -> TelemetrySample {
    TelemetrySample(
        date: evidenceTestOrigin.addingTimeInterval(seconds), temperature: temperature,
        fanRPM: fanRPM, systemWatts: watts, adapterWatts: nil, cpuUsage: nil)
}

private func evidenceTestSample(
    at seconds: TimeInterval, duration: TimeInterval, celsius: Double?, fanFraction: Double? = nil,
    watts: Double? = nil
) -> FanAutoTuneSample {
    FanAutoTuneSample(
        date: evidenceTestOrigin.addingTimeInterval(seconds), duration: duration,
        celsius: celsius, fanFraction: fanFraction, watts: watts)
}

@Test func seriesCapsMemoryDurationsAndExcludesArchivesAtOrAfterMemoryStarts() {
    let recent = [
        evidenceTestTelemetry(at: 100, temperature: 30, fanRPM: [0: 3_000]),
        evidenceTestTelemetry(at: 105, temperature: 35, fanRPM: [0: 3_500]),
        evidenceTestTelemetry(at: 135, temperature: 40, fanRPM: [0: 4_000]),
    ]
    let archived = [
        TelemetryArchivePoint(
            sample: evidenceTestTelemetry(at: 120, temperature: 80), interval: 60),
        TelemetryArchivePoint(
            sample: evidenceTestTelemetry(at: 100, temperature: 70), interval: 60),
        TelemetryArchivePoint(
            sample: evidenceTestTelemetry(at: 90, temperature: 25), interval: 7),
    ]

    let series = FanAutoTuneSample.series(
        recent: recent, archived: archived, hardware: evidenceTestHardware)

    #expect(series.map(\.date) == [
        evidenceTestOrigin.addingTimeInterval(90), evidenceTestOrigin.addingTimeInterval(100),
        evidenceTestOrigin.addingTimeInterval(105), evidenceTestOrigin.addingTimeInterval(135),
    ])
    #expect(series.map(\.duration) == [7, 5, 10, 10])
    #expect(series.map(\.celsius) == [25, 30, 35, 40])

    let single = FanAutoTuneSample.series(
        recent: [evidenceTestTelemetry(at: 200, temperature: 50)], archived: [],
        hardware: evidenceTestHardware)
    #expect(single.map(\.duration) == [1])
}

@Test func telemetryConversionClampsPerFanAndAveragesOnlyReadableFans() {
    let converted = FanAutoTuneSample(
        evidenceTestTelemetry(
            at: 0, temperature: 55, fanRPM: [0: 0, 1: 9_000], watts: 42),
        duration: 6, hardware: evidenceTestHardware)

    #expect(converted.celsius == 55)
    #expect(converted.fanFraction == 0.5)
    #expect(converted.watts == 42)

    let unreadable = FanAutoTuneSample(
        evidenceTestTelemetry(at: 1, temperature: 0), duration: 1, hardware: evidenceTestHardware)
    #expect(unreadable.celsius == nil)
    #expect(unreadable.fanFraction == nil)
}

@Test func weightedEvidenceIgnoresMissingTemperaturesInsteadOfTreatingThemAsZero() {
    let samples = [
        evidenceTestSample(at: 0, duration: 1, celsius: 40, watts: 10),
        evidenceTestSample(at: 1, duration: 2, celsius: 55, watts: 20),
        evidenceTestSample(at: 3, duration: 5, celsius: 70, watts: 40),
        evidenceTestSample(at: 8, duration: 2, celsius: 90, watts: 80),
        evidenceTestSample(at: 10, duration: 1_000, celsius: nil, watts: 1_000),
    ]

    let evidence = FanAutoTuneEvidence.collect(from: samples)

    #expect(evidence.span == 10)
    #expect(evidence.sampleCount == 4)
    #expect(evidence.idleCelsius == 55)
    #expect(evidence.typicalCelsius == 70)
    #expect(evidence.loadCelsius == 90)
    #expect(evidence.peakCelsius == 90)
    #expect(evidence.loadWatts == 80)
}
