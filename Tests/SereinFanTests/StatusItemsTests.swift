import AppKit
import Foundation
import MistCore
import Testing

@testable import SereinFan

private let statusLocale = Locale(identifier: "en_US")

private func statusSnapshot(
    temperature: Double? = 62, fans: FanReadings = .fanless,
    sensors: [TemperatureSensor] = [], power: PowerReadings = PowerReadings(),
    cpu: Double? = nil, system: SystemMetrics? = nil
) -> HardwareSnapshot {
    HardwareSnapshot(
        model: "Mac", pressure: .nominal,
        temperature: temperature.map { TemperatureReading(label: "primary", celsius: $0) },
        fans: fans, sensors: sensors, power: power, cpuUsage: cpu, system: system)
}

private func statusFan(_ id: Int, _ rpm: Double?) -> FanReading {
    FanReading(id: id, rpm: rpm, minimumRPM: nil, maximumRPM: nil)
}

@Test func statusItemsMigrateEveryLegacyDisplayAndPreserveTheSensorID() throws {
    let cases: [(MenuBarDisplay, [StatusItemsConfiguration.Kind])] = [
        (.iconOnly, []),
        (.temperature, [.temperature]),
        (.temperatureAndRPM, [.temperature, .fastestFan]),
        (.temperatureAndPower, [.temperature, .systemPower]),
        (.selectedSensor, [.sensor]),
        (.selectedSensorAndRPM, [.sensor, .fastestFan]),
    ]
    for (display, expected) in cases {
        let suite = "fanfold.status.migration.\(UUID().uuidString)"
        let defaults = try #require(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        defaults.set(display.rawValue, forKey: SettingsKey.menuBarDisplay)
        defaults.set("smc:TB0T", forKey: SettingsKey.menuBarSensorID)
        let configuration = StatusItemsConfiguration.load(defaults: defaults)
        #expect(configuration.items.map(\.kind) == expected)
        #expect(configuration.items.filter { $0.kind == .sensor }.allSatisfy { $0.sensorID == "smc:TB0T" })
        #expect(configuration.layout == .singleLine)
        #expect(!configuration.showIcons && configuration.showUnits)
        #expect(defaults.string(forKey: SettingsKey.menuBarSensorID) == "smc:TB0T")
        #expect(defaults.string(forKey: StatusItemsConfiguration.defaultsKey) != nil)
        defaults.set(MenuBarDisplay.iconOnly.rawValue, forKey: SettingsKey.menuBarDisplay)
        #expect(StatusItemsConfiguration.load(defaults: defaults) == configuration)
    }
}

@Test func statusItemsDefaultMigrationAndStoredConfigurationRoundTrip() throws {
    let suite = "fanfold.status.store.\(UUID().uuidString)"
    let defaults = try #require(UserDefaults(suiteName: suite))
    defer { defaults.removePersistentDomain(forName: suite) }
    let migrated = StatusItemsConfiguration.load(defaults: defaults)
    #expect(migrated.items.map(\.kind) == [.temperature, .fastestFan])
    let saved = StatusItemsConfiguration(
        items: [.init(kind: .sensor, sensorID: "smc:TB0T"), .init(kind: .cpu),
                .init(kind: .sensor, sensorID: "smc:TC0P"), .init(kind: .fan, fanID: 2)],
        layout: .twoLines, showIcons: true, showUnits: false)
    saved.save(defaults: defaults)
    #expect(StatusItemsConfiguration.load(defaults: defaults) == saved)
    #expect(saved.referencedSMCKeys == Set(["TB0T", "TC0P"]))
    let iconOnly = StatusItemsConfiguration(items: [], layout: .twoLines, showIcons: true, showUnits: false)
    iconOnly.save(defaults: defaults)
    #expect(StatusItemsConfiguration.load(defaults: defaults) == iconOnly)
}

@Test func statusItemsDoNotOverwriteUnreadableStoredConfigurationOnLoad() throws {
    let suite = "fanfold.status.corrupt.\(UUID().uuidString)"
    let defaults = try #require(UserDefaults(suiteName: suite))
    defer { defaults.removePersistentDomain(forName: suite) }
    defaults.set(MenuBarDisplay.selectedSensor.rawValue, forKey: SettingsKey.menuBarDisplay)
    defaults.set("smc:TB0T", forKey: SettingsKey.menuBarSensorID)
    defaults.set("unreadable", forKey: StatusItemsConfiguration.defaultsKey)
    let fallback = StatusItemsConfiguration.load(defaults: defaults)
    #expect(fallback.items.first?.sensorID == "smc:TB0T")
    #expect(StatusItemsConfiguration.load(defaults: defaults) == fallback)
    #expect(defaults.string(forKey: StatusItemsConfiguration.defaultsKey) == "unreadable")
}

@Test func statusItemsRenderAllMetricsInConfiguredOrderAndLayout() throws {
    var system = SystemMetrics()
    system.memoryTotalBytes = 16_000
    system.memoryUsedBytes = 8_000
    system.gpuUsagePercent = 17
    system.networkDownloadBytesPerSecond = 1_400_000
    system.networkUploadBytesPerSecond = 2_500
    let battery = try #require(BatteryReadings.parse(["CurrentCapacity": 80, "MaxCapacity": 100]))
    let snapshot = statusSnapshot(
        fans: .available([statusFan(0, 3600), statusFan(1, 2100)]),
        sensors: [TemperatureSensor(id: "smc:TB0T", name: "TB0T", source: "TB0T", group: .smcRaw, celsius: 35)],
        power: PowerReadings(systemWatts: 61.6, battery: battery), cpu: 0.25, system: system)
    let configuration = StatusItemsConfiguration(items: [
        .init(kind: .temperature), .init(kind: .sensor, sensorID: "smc:TB0T"),
        .init(kind: .fastestFan), .init(kind: .fan, fanID: 1), .init(kind: .systemPower),
        .init(kind: .cpu), .init(kind: .memory), .init(kind: .gpu), .init(kind: .battery),
        .init(kind: .networkDownload), .init(kind: .networkUpload),
    ], layout: .twoLines, showIcons: true)
    let presentation = StatusItemsText.make(snapshot, configuration: configuration, unit: .celsius, locale: statusLocale)
    #expect(presentation.text == "62°C  35°C  3,600 RPM  F2 2,100 RPM  62 W  CPU 25%\nMEM 50%  GPU 17%  BAT 80%  ↓1.4 MB/s  ↑2.5 KB/s")
    #expect(presentation.lines.map(\.count) == [6, 5])
    #expect(presentation.showIcons)
    #expect(presentation.accessibilityText.contains("TB0T · TB0T 35°C"))
    #expect(presentation.accessibilityText.contains("\(String(localized: "风扇 \(2)")) 2,100 RPM"))
    #expect(presentation.accessibilityText.contains("\(String(localized: "网络下载")) 1.4 MB/s"))
}

@Test func statusItemsRespectUnitsAndKeepAccessibleUnitsWhenHidden() {
    var system = SystemMetrics()
    system.gpuUsagePercent = 10
    system.networkDownloadBytesPerSecond = 2_500
    let snapshot = statusSnapshot(
        fans: .available([statusFan(1, 0)]), power: PowerReadings(systemWatts: 42),
        cpu: 0.25, system: system)
    let configuration = StatusItemsConfiguration(
        items: [.init(kind: .temperature), .init(kind: .fan, fanID: 1),
                .init(kind: .systemPower), .init(kind: .cpu), .init(kind: .gpu),
                .init(kind: .networkDownload)], showUnits: false)
    let result = StatusItemsText.make(snapshot, configuration: configuration, unit: .fahrenheit, locale: statusLocale)
    #expect(result.text == "144  F2 0  42  CPU 25  GPU 10  ↓2.5")
    #expect(result.accessibilityText.contains("144°F"))
    #expect(result.accessibilityText.contains("\(String(localized: "风扇 \(2)")) 0 RPM"))
    #expect(result.accessibilityText.contains("42 W"))
    #expect(result.accessibilityText.contains("\(String(localized: "CPU 占用")) 25%"))
    #expect(result.accessibilityText.contains("2.5 KB/s"))
}

@Test func statusItemsDistinguishMissingAndFanlessFromRealZero() {
    let config = StatusItemsConfiguration(items: [
        .init(kind: .temperature), .init(kind: .sensor, sensorID: "smc:TB0T"),
        .init(kind: .fastestFan), .init(kind: .fan, fanID: 0), .init(kind: .systemPower),
        .init(kind: .cpu), .init(kind: .memory), .init(kind: .gpu), .init(kind: .battery),
        .init(kind: .networkDownload), .init(kind: .networkUpload),
    ])
    let missing = StatusItemsText.make(nil, configuration: config, unit: .celsius, locale: statusLocale)
    #expect(missing.text == "—  —  —  F1 —  —  CPU —  MEM —  GPU —  BAT —  ↓—  ↑—")
    let fanless = StatusItemsText.make(statusSnapshot(), configuration: config, unit: .celsius, locale: statusLocale)
    #expect(fanless.text.contains("\(String(localized: "无风扇"))  F1 \(String(localized: "无风扇"))"))
    let stopped = StatusItemsText.make(
        statusSnapshot(fans: .available([statusFan(0, 0)]), power: PowerReadings(systemWatts: 0), cpu: 0),
        configuration: config, unit: .celsius, locale: statusLocale)
    #expect(stopped.text.contains("0 RPM  F1 0 RPM  0 W  CPU 0%"))
    let partiallyUnreadable = StatusItemsText.make(
        statusSnapshot(fans: .available([statusFan(0, 3000), statusFan(1, nil)])),
        configuration: config, unit: .celsius, locale: statusLocale)
    #expect(partiallyUnreadable.text.contains("—  F1 3,000 RPM"))
    for fans in [FanReadings.unavailable, .unsupported, .available([])] {
        let result = StatusItemsText.make(
            statusSnapshot(fans: fans), configuration: config, unit: .celsius, locale: statusLocale)
        #expect(result.text.contains("—  F1 —"))
        #expect(!result.text.contains(String(localized: "无风扇")))
    }
}

@Test func statusItemsRejectInvalidReadingsWithoutInventingZeros() {
    var system = SystemMetrics()
    system.memoryTotalBytes = 100
    system.memoryUsedBytes = 101
    system.gpuUsagePercent = .infinity
    system.networkDownloadBytesPerSecond = -.infinity
    system.networkUploadBytesPerSecond = -1
    let snapshot = statusSnapshot(
        temperature: .nan, fans: .available([statusFan(0, .nan)]),
        power: PowerReadings(systemWatts: -1), cpu: 1.1, system: system)
    let config = StatusItemsConfiguration(items: [
        .init(kind: .temperature), .init(kind: .fastestFan), .init(kind: .systemPower),
        .init(kind: .cpu), .init(kind: .memory), .init(kind: .gpu),
        .init(kind: .networkDownload), .init(kind: .networkUpload),
    ])
    let result = StatusItemsText.make(snapshot, configuration: config, unit: .celsius, locale: statusLocale)
    #expect(result.text == "—  —  —  CPU —  MEM —  GPU —  ↓—  ↑—")
}

@Test func statusItemSensorReferencesOnlyIncludeSelectedRawTemperatureKeys() {
    let configuration = StatusItemsConfiguration(items: [
        .init(kind: .sensor, sensorID: "smc:TB0T"),
        .init(kind: .sensor, sensorID: "smc:TB0T"),
        .init(kind: .sensor, sensorID: "hid:PMU tdie1"),
        .init(kind: .sensor, sensorID: "smc:"),
        .init(kind: .temperature, sensorID: "smc:TC0P"),
    ])
    #expect(configuration.referencedSMCKeys == Set(["TB0T"]))
}

@Test func statusItemEmptyAndSingleEntryLayoutsHaveNoBlankLines() {
    let empty = StatusItemsText.make(
        nil, configuration: .init(items: [], layout: .twoLines),
        unit: .celsius, locale: statusLocale)
    #expect(empty.lines.isEmpty)
    #expect(empty.text.isEmpty && empty.accessibilityText.isEmpty)
    let single = StatusItemsText.make(
        statusSnapshot(), configuration: .init(items: [.init(kind: .temperature)], layout: .twoLines),
        unit: .celsius, locale: statusLocale)
    #expect(single.lines.count == 1 && single.text == "62°C")
}

@Test @MainActor func statusItemsRendererBuildsTemplateImagesForBothLayouts() {
    let single = StatusItemsText.make(
        statusSnapshot(fans: .available([statusFan(0, 3000)])),
        configuration: .init(items: [.init(kind: .temperature), .init(kind: .fastestFan)], showIcons: true),
        unit: .celsius, locale: statusLocale)
    let double = StatusItemsText.make(
        statusSnapshot(fans: .available([statusFan(0, 3000)])),
        configuration: .init(items: [.init(kind: .temperature), .init(kind: .fastestFan)], layout: .twoLines, showIcons: true),
        unit: .celsius, locale: statusLocale)
    let brand = NSImage(size: NSSize(width: 22, height: 14))
    let singleImage = StatusItemsRenderer.image(single, brandImage: brand)
    let doubleImage = StatusItemsRenderer.image(double, brandImage: brand)
    #expect(singleImage.isTemplate && doubleImage.isTemplate)
    #expect(singleImage.size.width > doubleImage.size.width)
    #expect(doubleImage.size.width > brand.size.width)
    #expect(doubleImage.size.height >= 22)
}
