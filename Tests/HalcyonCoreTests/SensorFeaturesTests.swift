import Foundation
import MistCore
import Testing
@testable import HalcyonCore

@Test func csvEscapesFieldsAndKeepsMissingValuesEmpty() {
    #expect(TelemetryCSV.encode([["a,b", "say \"hi\"", "line\nend", ""]]) == "\"a,b\",\"say \"\"hi\"\"\",\"line\nend\",\r\n")
    let sample = TelemetrySample(
        date: Date(timeIntervalSince1970: 0), temperature: nil, fanRPM: [0: 3000],
        systemWatts: 12.5, adapterWatts: nil, cpuUsage: 0.25,
        batteryWatts: -9.25, batteryPercent: 75, memoryUsedFraction: 0.625, gpuPercent: 32,
        networkDownloadBytesPerSecond: 1024, networkUploadBytesPerSecond: nil,
        diskReadBytesPerSecond: 4096, diskWriteBytesPerSecond: 0)
    let csv = TelemetryCSV.history([sample], fanIDs: [0, 1])
    #expect(csv.contains("内存已用 (%),GPU (%),下载 (B/s),上传 (B/s),磁盘读取 (B/s),磁盘写入 (B/s)")) // localization-ignore: stable CSV header
    #expect(csv.contains("1970-01-01T00:00:00.000Z,,3000.0,,12.5,,25.0,-9.25,75.0,62.5,32.0,1024.0,,4096.0,0.0\r\n"))
    let sensor = TemperatureSensor(id: "hid:x", name: "a,b", source: "x\"y", group: .other, celsius: 35.5)
    let table = TelemetryCSV.sensors([sensor], statistics: [:])
    #expect(table.contains("hid:x,\"a,b\",\(String(localized: "其他")),\"x\"\"y\",35.5,,,\r\n"))
}

@Test func sensorThresholdCooldownIsIndependentAndRequiresValidReadings() {
    var policy = SensorThresholdPolicy()
    let now = Date(timeIntervalSinceReferenceDate: 10_000)
    let limits = ["a": 50.0, "b": 70.0]
    #expect(policy.triggered(values: ["a": 50, "b": 69], thresholds: limits, now: now) == ["a"])
    #expect(policy.triggered(values: ["a": 51, "b": 70], thresholds: limits, now: now.addingTimeInterval(1)) == ["b"])
    #expect(policy.triggered(values: ["a": 51, "b": .nan], thresholds: limits, now: now.addingTimeInterval(599)).isEmpty)
    #expect(policy.triggered(values: ["a": 51, "b": 71], thresholds: limits, now: now.addingTimeInterval(600)) == ["a"])
    #expect(policy.triggered(values: ["a": 51, "b": 71], thresholds: limits, now: now.addingTimeInterval(601)) == ["b"])
}

private func fan(_ rpm: Double?, target: Double? = 2400) -> FanReadings {
    .available([FanReading(id: 0, rpm: rpm, minimumRPM: 2000, maximumRPM: 7000, targetRPM: target)])
}

@Test func fanAnomaliesRequireThirtyContinuousSeconds() {
    var policy = FanAnomalyPolicy()
    let start = Date(timeIntervalSinceReferenceDate: 0)
    for second in stride(from: 0, through: 25, by: 5) {
        #expect(policy.evaluate(fan(999), now: start.addingTimeInterval(Double(second)), interval: 5).isEmpty)
    }
    #expect(policy.evaluate(fan(999), now: start.addingTimeInterval(30), interval: 5) == [.slow(0)])
    #expect(policy.evaluate(fan(999), now: start.addingTimeInterval(35), interval: 5).isEmpty)
    #expect(policy.evaluate(fan(999, target: 1000), now: start.addingTimeInterval(40), interval: 5).isEmpty)
    for second in stride(from: 45, through: 70, by: 5) {
        #expect(policy.evaluate(fan(nil), now: start.addingTimeInterval(Double(second)), interval: 5).isEmpty)
    }
    #expect(policy.evaluate(fan(nil), now: start.addingTimeInterval(75), interval: 5) == [.unavailable(0)])
    #expect(policy.evaluate(.fanless, now: start.addingTimeInterval(80), interval: 5).isEmpty)
    #expect(policy.evaluate(.unavailable, now: start.addingTimeInterval(100), interval: 5).isEmpty)
    #expect(policy.evaluate(.unavailable, now: start.addingTimeInterval(130), interval: 5).isEmpty)
}

@MainActor
@Test func favoritesToggleInOrderAndPersist() throws {
    let suite = "halcyon.sensors.tests.\(UUID().uuidString)"
    let defaults = try #require(UserDefaults(suiteName: suite))
    defer { defaults.removePersistentDomain(forName: suite) }
    let preferences = SensorPreferences(defaults: defaults)
    preferences.toggleFavorite("a")
    preferences.toggleFavorite("b")
    preferences.toggleFavorite("a")
    preferences.toggleFavorite("a")
    #expect(preferences.favoriteSensorIDs == ["b", "a"])
    #expect(preferences.isFavorite("a"))
    #expect(defaults.stringArray(forKey: SettingsKey.favoriteSensorIDs) == ["b", "a"])
    #expect(SensorPreferences(defaults: defaults).favoriteSensorIDs == ["b", "a"])
}

@Test func selectedMenuSensorShowsUnavailableWithoutSubstitutingZero() {
    let sensor = TemperatureSensor(id: "smc:TB0T", name: "TB0T", source: "TB0T", group: .smcRaw, celsius: 42.1)
    let snapshot = HardwareSnapshot(model: "Mac", pressure: .nominal, temperature: nil, fans: .fanless, sensors: [sensor])
    let selected = StatusItemsConfiguration(items: [.init(kind: .sensor, sensorID: sensor.id)])
    let missing = StatusItemsConfiguration(items: [.init(kind: .sensor, sensorID: "missing")])
    #expect(StatusItemsText.make(snapshot, configuration: selected, unit: .celsius).text == "42°C")
    #expect(StatusItemsText.make(snapshot, configuration: missing, unit: .celsius).text == "—")
    #expect(StatusItemsText.make(nil, configuration: selected, unit: .celsius).text == "—")
}

@Test func aSkippedFanSampleResetsTheUnavailableAnomalyTimer() {
    var policy = FanAnomalyPolicy()
    let start = Date(timeIntervalSinceReferenceDate: 0)
    #expect(policy.evaluate(.unavailable, now: start, interval: 5).isEmpty)
    #expect(policy.evaluate(.notSampled, now: start.addingTimeInterval(5), interval: 5).isEmpty)
    for second in stride(from: 10, through: 35, by: 5) {
        #expect(policy.evaluate(.unavailable, now: start.addingTimeInterval(Double(second)), interval: 5).isEmpty)
    }
    #expect(policy.evaluate(.unavailable, now: start.addingTimeInterval(40), interval: 5) == [.unavailable(nil)])
}
