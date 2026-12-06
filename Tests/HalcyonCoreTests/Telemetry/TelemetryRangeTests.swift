import Foundation
import HalcyonPlatform
import Testing

@testable import HalcyonCore

private func date(_ seconds: TimeInterval) -> Date {
    Date(timeIntervalSinceReferenceDate: seconds)
}

private func telemetrySample(
    at seconds: TimeInterval, temperature: Double?, source: PrimaryTemperatureSource = .chipMaximum
) -> TelemetrySample {
    TelemetrySample(
        date: date(seconds), temperature: temperature, fanRPM: [:], systemWatts: nil,
        adapterWatts: nil, cpuUsage: nil, temperatureSource: source)
}

private func sensor(_ celsius: Double, id: String = "cpu-0") -> TemperatureSensor {
    TemperatureSensor(
        id: id, name: "CPU sensor", source: id, group: .cpu, celsius: celsius)
}

private func snapshot(
    at seconds: TimeInterval, chip: Double?, source: PrimaryTemperatureSource = .chipMaximum,
    sensors: [TemperatureSensor] = []
) -> HardwareSnapshot {
    HardwareSnapshot(
        model: "Mac", pressure: .nominal,
        temperature: chip.map { TemperatureReading(label: "Chip", celsius: $0) },
        fans: .fanless, sensors: sensors, primaryTemperatureSource: source,
        sampledAt: date(seconds))
}

@Test func telemetryRangeClampsAndKeepsLabelsExact() {
    #expect(TelemetryRange(seconds: 29).seconds == 30)
    #expect(TelemetryRange(seconds: 30).seconds == 30)
    #expect(TelemetryRange(seconds: 31_536_000).seconds == 31_536_000)
    #expect(TelemetryRange(seconds: 31_536_001).seconds == 31_536_000)
    #expect(TelemetryRange.presets.map(\.seconds) == [30, 60, 300, 900, 1_800, 3_600, 86_400])
    #expect(TelemetryRange(seconds: 86_400).title.contains("24"))
    #expect(TelemetryRange(seconds: 172_800).title.contains("2"))

    #expect(TelemetryRange(seconds: 61).title.contains("61"))
    #expect(TelemetryRange(seconds: 31_536_000).title.contains("365"))
    #expect(TelemetryRange(seconds: 30).startLabel.hasPrefix("−"))
}

@Test func chartWindowUsesConfiguredMemorySpanAndArchiveBoundary() {
    var history = TelemetryHistory(historyMinutes: 2, intervalSeconds: 1)
    history.record(snapshot(at: 100, chip: 70))
    history.record(snapshot(at: 150, chip: 75))

    let memoryWindow = history.chartWindow(range: TelemetryRange(seconds: 86_400))
    #expect(memoryWindow.start == date(30))
    #expect(memoryWindow.end == date(150))
    #expect(memoryWindow.limitedByHistory)
    #expect(memoryWindow.archiveEnd == nil)
    #expect(memoryWindow.startLabel == TelemetryRange.startLabel(forSeconds: 120))

    let archiveRange = TelemetryRange(seconds: 86_400)
    let archiveWindow = history.chartWindow(range: archiveRange, includesArchive: true)
    #expect(archiveWindow.start == date(150 - 86_400))
    #expect(archiveWindow.end == date(150))
    #expect(!archiveWindow.limitedByHistory)
    #expect(archiveWindow.archiveEnd == date(100))
    #expect(archiveWindow.startLabel == archiveRange.startLabel)
}

@Test func emptyHistoryUsesNowAsEndAndArchiveEdge() {
    let history = TelemetryHistory(historyMinutes: 5, intervalSeconds: 1)
    let now = date(200_000)
    let window = history.chartWindow(
        range: TelemetryRange(seconds: 30), includesArchive: true, now: now)

    #expect(window.start == date(199_970))
    #expect(window.end == now)
    #expect(window.archiveEnd == now)
    #expect(!window.limitedByHistory)
}

@Test func chartSeriesUsesHalfOpenArchiveAndMemoryBoundsWithoutDuplicateCoordinates() {
    var history = TelemetryHistory(historyMinutes: 10, intervalSeconds: 5)
    history.record(snapshot(at: 100, chip: 70))
    history.record(snapshot(at: 110, chip: 72))
    let window = history.chartWindow(range: TelemetryRange(seconds: 30), includesArchive: true)
    let archived = [
        TelemetryArchivePoint(sample: telemetrySample(at: 70, temperature: 49), interval: 20),
        TelemetryArchivePoint(sample: telemetrySample(at: 80, temperature: 50), interval: 10),
        TelemetryArchivePoint(sample: telemetrySample(at: 90, temperature: 51), interval: 0),
        TelemetryArchivePoint(sample: telemetrySample(at: 90, temperature: 52), interval: 10),
        TelemetryArchivePoint(sample: telemetrySample(at: 95, temperature: 53), interval: 10),
        TelemetryArchivePoint(sample: telemetrySample(at: 100, temperature: 54), interval: 0),
    ]

    let points = history.chartSeries(in: window, archived: archived) { $0.temperature }
    #expect(points.map(\.date) == [date(85), date(90), date(95), date(100), date(110)])
    #expect(points.map(\.value) == [50, 51, 52, 70, 72])
    #expect(points.map(\.segment) == [0, 0, 0, 0, 0])
}

@Test func chartSeriesMarksMissingTailWithoutAddingANilPoint() {
    var history = TelemetryHistory(historyMinutes: 5, intervalSeconds: 1)
    history.record(snapshot(at: 100, chip: 70))
    history.record(snapshot(at: 101, chip: nil))
    let window = history.chartWindow(range: TelemetryRange(seconds: 30))

    let points = history.chartSeries(in: window) { $0.temperature }
    #expect(points.map(\.value) == [70])
    #expect(points.last?.latestSample == SeriesLatestSample(date: date(101), value: nil))
}

@Test func chartSeriesUsesLatestValidSampleAfterAMiddleGap() {
    var history = TelemetryHistory(historyMinutes: 5, intervalSeconds: 1)
    history.record(snapshot(at: 100, chip: 70))
    history.record(snapshot(at: 101, chip: nil))
    history.record(snapshot(at: 102, chip: 72))
    let window = history.chartWindow(range: TelemetryRange(seconds: 30))

    let points = history.chartSeries(in: window) { $0.temperature }
    #expect(points.map(\.value) == [70, 72])
    #expect(points.last?.latestSample == SeriesLatestSample(date: date(102), value: 72))
}

@Test func chartSeriesBreaksWhenAggregatedAndRawRangesHaveALongGap() {
    var history = TelemetryHistory(historyMinutes: 2, intervalSeconds: 1)
    history.record(snapshot(at: 10_000, chip: 80))
    let window = history.chartWindow(
        range: TelemetryRange(seconds: 31_536_000), includesArchive: true)
    let archived = [
        TelemetryArchivePoint(sample: telemetrySample(at: 0, temperature: 50), interval: 60)
    ]

    let points = history.chartSeries(in: window, archived: archived) { $0.temperature }
    #expect(points.map(\.date) == [date(30), date(10_000)])
    #expect(points.map(\.segment) == [0, 1])
}

@Test func primaryTemperatureSeriesSeparatesSourcesAndKeepsMissingValuesAbsent() {
    var history = TelemetryHistory(historyMinutes: 5, intervalSeconds: 1)
    history.record(snapshot(at: 100, chip: 80))
    history.record(snapshot(at: 101, chip: nil, source: .cpuMaximum, sensors: [sensor(50)]))
    history.record(snapshot(at: 102, chip: 81))
    #expect(history.samples[0].fixedTemperature == 80)
    #expect(history.samples[1].temperature == 50)
    #expect(history.samples[1].temperatureSource == .cpuMaximum)
    #expect(history.samples[1].fixedTemperature == nil)
    #expect(history.latest?.fixedTemperature == 81)
    let window = history.chartWindow(range: TelemetryRange(seconds: 30))

    let points = history.primaryTemperatureSeries(in: window, source: .chipMaximum)
    #expect(points.map(\.value) == [80, 81])
    #expect(points.map(\.segment) == [0, 1])
    #expect(history.temperatureStatistics?.minimum == 80)
    #expect(history.temperatureStatistics?.maximum == 81)
    #expect(history.temperatureStatistics?.average == 80.5)

    history.record(snapshot(at: 103, chip: nil, source: .cpuAverage))
    #expect(history.latest?.temperature == nil)
    #expect(history.temperatureStatistics == nil)
}

@Test func sensorSeriesDropsExpiredRawHistoriesButRetainsCatalogAndExtremes() {
    var history = TelemetryHistory(historyMinutes: 1, intervalSeconds: 1)
    let oldSensor = sensor(60)
    history.record(snapshot(at: 0, chip: 70, sensors: [oldSensor]))
    history.record(snapshot(at: 60, chip: 71))
    #expect(history.sensorSeries["cpu-0"]?.count == 1)
    history.record(snapshot(at: 120, chip: 72))

    #expect(history.sensorSeries["cpu-0"] == nil)
    #expect(history.sensorCatalog["cpu-0"]?.name == "CPU sensor")
    #expect(history.sensorStatistics["cpu-0"]?.maximum == 60)
}

@Test func longQueriesStayWithinTheRequestedPointLimitAcrossManyGaps() {
    var history = TelemetryHistory(historyMinutes: 10, intervalSeconds: 1)
    for index in 0..<40 {
        history.record(snapshot(at: Double(index * 10), chip: Double(index)))
    }
    let window = history.chartWindow(range: TelemetryRange(seconds: 600))

    let points = history.chartSeries(in: window, maximumCount: 12) { $0.temperature }
    #expect(points.count == 12)
}
