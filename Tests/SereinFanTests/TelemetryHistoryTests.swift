import Foundation
import MistCore
import Testing

@testable import SereinFan

@Test func ringBufferKeepsTheNewestElementsOldestFirst() {
    var buffer = RingBuffer<Int>(capacity: 3)
    #expect(buffer.isEmpty)
    buffer.append(1)
    buffer.append(2)
    #expect(Array(buffer) == [1, 2])
    for value in 3...5 { buffer.append(value) }
    #expect(Array(buffer) == [3, 4, 5])
    #expect(buffer.count == 3)
    #expect(buffer.first == 3)
    #expect(buffer.last == 5)
    #expect(buffer[1] == 4)
}

@Test func ringBufferResizeKeepsTheNewestElements() {
    var buffer = RingBuffer<Int>(capacity: 4)
    for value in 1...6 { buffer.append(value) }
    buffer.resize(to: 2)
    #expect(Array(buffer) == [5, 6])
    buffer.append(7)
    #expect(Array(buffer) == [6, 7])
    buffer.resize(to: 4)
    #expect(Array(buffer) == [6, 7])
    for value in 8...10 { buffer.append(value) }
    #expect(Array(buffer) == [7, 8, 9, 10])
    #expect(buffer.capacity == 4)
}

@Test func historyCapacitySpansTheWholeWindow() {
    #expect(TelemetryHistory.capacity(historyMinutes: 30, intervalSeconds: 2) == 901)
    #expect(TelemetryHistory.capacity(historyMinutes: 15, intervalSeconds: 1) == 901)
    #expect(TelemetryHistory.capacity(historyMinutes: 60, intervalSeconds: 5) == 721)
    #expect(TelemetryHistory.capacity(historyMinutes: 0, intervalSeconds: 2) == 1)
    #expect(TelemetryHistory.capacity(historyMinutes: 10, intervalSeconds: 0) == 1)
    #expect(TelemetryHistory.sparklineCapacity(intervalSeconds: 2) == 151)
    #expect(TelemetryHistory.sparklineCapacity(intervalSeconds: 5) == 61)
}

private func die(_ celsius: Double) -> TemperatureSensor {
    TemperatureSensor(
        id: "hid:PMU tdie1", name: "芯片 die 1", source: "PMU tdie1", group: .soc, celsius: celsius) // localization-ignore: test fixture, not displayed
}

private func snapshot(
    at seconds: TimeInterval, temperature: Double?, fans: [Double?] = [3000, 3100],
    watts: Double? = 60, cpu: Double? = 0.25, sensors: [TemperatureSensor] = []
) -> HardwareSnapshot {
    HardwareSnapshot(
        model: "Mac17,9", pressure: .nominal,
        temperature: temperature.map { TemperatureReading(label: "PMU tdie 最高读数", celsius: $0) }, // localization-ignore: test fixture, not displayed
        fans: .available(
            fans.enumerated().map {
                FanReading(
                    id: $0.offset, rpm: $0.element, minimumRPM: 2317, maximumRPM: 7826,
                    targetRPM: 3000)
            }),
        sensors: sensors,
        power: PowerReadings(systemWatts: watts),
        cpuUsage: cpu,
        sampledAt: Date(timeIntervalSinceReferenceDate: seconds))
}

@Test func recordingKeepsUnreadableValuesAbsentAndTracksSessionExtremes() {
    var history = TelemetryHistory(historyMinutes: 15, intervalSeconds: 1)
    history.record(snapshot(at: 0, temperature: 70, fans: [3000, nil], sensors: [die(70)]))
    history.record(
        snapshot(at: 1, temperature: nil, fans: [3200, 3300], watts: nil, cpu: nil, sensors: [die(82)]))
    history.record(snapshot(at: 2, temperature: 64, cpu: 7, sensors: [die(66)]))

    let samples = Array(history.samples)
    #expect(samples.count == 3)
    #expect(samples[0].fanRPM == [0: 3000])
    #expect(samples[1].temperature == nil)
    #expect(samples[1].systemWatts == nil)
    #expect(samples[1].cpuUsage == nil)
    #expect(samples[2].cpuUsage == nil)
    #expect(history.latest?.temperature == 64)
    #expect(history.temperatureStatistics?.minimum == 64)
    #expect(history.temperatureStatistics?.maximum == 70)
    let statistics = history.sensorStatistics["hid:PMU tdie1"]
    #expect(statistics?.minimum == 66)
    #expect(statistics?.maximum == 82)
    #expect(statistics?.latest == 66)
    #expect(history.sensorSeries["hid:PMU tdie1"]?.map(\.celsius) == [70, 82, 66])
}

@Test func sensorHistoryRetainsConfiguredWindowAndSessionAverage() {
    var history = TelemetryHistory(historyMinutes: 15, intervalSeconds: 60)
    for step in 0...7 {
        history.record(snapshot(
            at: Double(step * 60), temperature: nil, sensors: [die(40 + Double(step))]))
    }
    let id = "hid:PMU tdie1"
    #expect(history.sensorStatistics[id]?.average == 43.5)
    #expect(history.sensorSeries[id]?.count == 8)
    #expect(history.sensorSeries(for: id, minutes: 5).map(\.celsius) == [42, 43, 44, 45, 46, 47])
    #expect(history.sensorSeries(for: id, minutes: 15).count == 8)
    history.configure(historyMinutes: 1, intervalSeconds: 60)
    #expect(history.sensorSeries[id]?.map(\.celsius) == [46, 47])
    #expect(history.sensorSeries(for: id, minutes: 15).map(\.celsius) == [46, 47])
    #expect(history.sensorStatistics[id]?.average == 43.5)
    history.record(snapshot(at: 600, temperature: nil))
    #expect(history.sensorSeries(for: id, minutes: 1).isEmpty)
}

@Test func historyDropsTheOldestSamplesAndSearchesByDate() {
    var history = TelemetryHistory(historyMinutes: 1, intervalSeconds: 30)
    #expect(history.samples.capacity == 3)
    for step in 0...4 {
        history.record(snapshot(at: Double(step) * 30, temperature: 60 + Double(step)))
    }
    #expect(history.samples.map(\.temperature) == [62, 63, 64])
    #expect(
        history.samples(since: Date(timeIntervalSinceReferenceDate: 61)).map(\.temperature)
            == [63, 64])
    #expect(history.samples(since: Date(timeIntervalSinceReferenceDate: 0)).count == 3)
    #expect(history.samples(since: Date(timeIntervalSinceReferenceDate: 500)).isEmpty)

    history.configure(historyMinutes: 1, intervalSeconds: 60)
    #expect(history.samples.capacity == 2)
    #expect(history.samples.map(\.temperature) == [63, 64])
}

@Test func seriesBreakAtMissingValuesAndLongPauses() {
    let values: [(TimeInterval, Double?)] = [(0, 50), (1, nil), (2, 52), (3, 53), (20, 54)]
    let samples = values.map {
        TelemetrySample(
            date: Date(timeIntervalSinceReferenceDate: $0.0), temperature: $0.1, fanRPM: [:],
            systemWatts: nil, adapterWatts: nil, cpuUsage: nil)
    }
    let points = TelemetryHistory.series(samples, maximumGap: 5) { $0.temperature }
    #expect(points.map(\.value) == [50, 52, 53, 54])
    #expect(points.map(\.segment) == [0, 1, 1, 2])

    let sensorPoints = [0.0, 1, 2, 30].map {
        SensorPoint(date: Date(timeIntervalSinceReferenceDate: $0), celsius: 40 + $0)
    }
    let recent = TelemetryHistory.series(
        sensorPoints, since: Date(timeIntervalSinceReferenceDate: 1), maximumGap: 5)
    #expect(recent.map(\.value) == [41, 42, 70])
    #expect(recent.map(\.segment) == [0, 0, 1])
}

@Test func downsamplingAveragesWithinSegmentsOnly() {
    let points = (0..<10).map {
        SeriesPoint(
            date: Date(timeIntervalSinceReferenceDate: Double($0)), value: Double($0),
            segment: $0 < 5 ? 0 : 1)
    }
    let reduced = TelemetryHistory.downsample(points, maximumCount: 5)
    #expect(reduced.map(\.value) == [0.5, 2.5, 4, 5.5, 7.5, 9])
    #expect(reduced.map(\.segment) == [0, 0, 0, 1, 1, 1])
    #expect(reduced[0].date == Date(timeIntervalSinceReferenceDate: 0.5))
    #expect(TelemetryHistory.downsample(points, maximumCount: 20) == points)
}

@Test func chartTicksFallOnWholeStepsAwayFromTheEdges() {
    func date(_ seconds: TimeInterval) -> Date { Date(timeIntervalSinceReferenceDate: seconds) }
    #expect(
        MetricChart.timeTicks(in: date(3030)...date(3930)).map(\.timeIntervalSinceReferenceDate)
            == [3300, 3600])
    #expect(
        MetricChart.timeTicks(in: date(0)...date(300)).map(\.timeIntervalSinceReferenceDate)
            == [60, 120, 180, 240])
    #expect(MetricChart.timeTicks(in: date(10)...date(10)).isEmpty)
}

@Test func historyRecordsNewMetricsAndRejectsUnavailableOrInvalidValues() {
    var metrics = SystemMetrics()
    metrics.memoryUsedBytes = 3_000
    metrics.memoryTotalBytes = 4_000
    metrics.gpuUsagePercent = 37.5
    metrics.networkDownloadBytesPerSecond = 120
    metrics.networkUploadBytesPerSecond = 0
    metrics.diskReadBytesPerSecond = 240
    metrics.diskWriteBytesPerSecond = 480
    metrics.cpuCoreUsage = [0.2, 0.7]
    let snapshot = HardwareSnapshot(
        model: "Mac", pressure: .nominal, temperature: nil, fans: .fanless, system: metrics)
    var history = TelemetryHistory(historyMinutes: 5, intervalSeconds: 1)
    history.record(snapshot)
    #expect(history.latest?.memoryUsedFraction == 0.75)
    #expect(history.latest?.gpuPercent == 37.5)
    #expect(history.latest?.networkDownloadBytesPerSecond == 120)
    #expect(history.latest?.networkUploadBytesPerSecond == 0)
    #expect(history.latest?.diskReadBytesPerSecond == 240)
    #expect(history.latest?.diskWriteBytesPerSecond == 480)

    metrics.memoryTotalBytes = 0
    metrics.gpuUsagePercent = 101
    metrics.networkDownloadBytesPerSecond = .nan
    metrics.networkUploadBytesPerSecond = -1
    metrics.diskReadBytesPerSecond = .infinity
    metrics.diskWriteBytesPerSecond = nil
    history.record(HardwareSnapshot(
        model: "Mac", pressure: .nominal, temperature: nil, fans: .fanless, system: metrics))
    #expect(history.latest?.memoryUsedFraction == nil)
    #expect(history.latest?.gpuPercent == nil)
    #expect(history.latest?.networkDownloadBytesPerSecond == nil)
    #expect(history.latest?.networkUploadBytesPerSecond == nil)
    #expect(history.latest?.diskReadBytesPerSecond == nil)
    #expect(history.latest?.diskWriteBytesPerSecond == nil)
}
