import Foundation
import MistCore
import Testing

@testable import SereinFan

private let posix = Locale(identifier: "en_US_POSIX")
private let english = Locale(identifier: "en_US")

@Test func temperatureUnitsConvert() {
    #expect(TemperatureUnit.fahrenheit.value(fromCelsius: 95) == 203)
    #expect(TemperatureUnit.fahrenheit.value(fromCelsius: -40) == -40)
    #expect(TemperatureUnit.celsius.value(fromCelsius: 84.5) == 84.5)
    #expect(abs(TemperatureUnit.fahrenheit.celsius(fromValue: 212) - 100) < 1e-9)
    #expect(TemperatureUnit.celsius.celsius(fromValue: 51) == 51)
}

@Test func unknownValuesFormatAsADashNeverAsZero() {
    #expect(DisplayFormat.temperature(nil, unit: .celsius) == "—")
    #expect(DisplayFormat.temperature(Double.nan, unit: .fahrenheit) == "—")
    #expect(DisplayFormat.temperature(84.56, unit: .celsius, locale: posix) == "84.6 °C")
    #expect(DisplayFormat.temperature(100, unit: .fahrenheit, locale: posix) == "212.0 °F")
    #expect(DisplayFormat.temperatureValue(95, unit: .fahrenheit, fractionDigits: 0, locale: posix) == "203")
    #expect(DisplayFormat.rpm(nil) == "—")
    #expect(DisplayFormat.rpmValue(0) == "0")
    #expect(DisplayFormat.rpmValue(0.4) == "<1")
    #expect(DisplayFormat.rpmValue(-5) == "—")
    #expect(DisplayFormat.rpmValue(3612.4, locale: english) == "3,612")
    #expect(DisplayFormat.rpm(3612.6, locale: english) == "3,613 RPM")
    #expect(DisplayFormat.watts(nil) == "—")
    #expect(DisplayFormat.watts(62.44, locale: posix) == "62.4 W")
    #expect(DisplayFormat.percent(0.346, locale: posix) == "35%")
    #expect(DisplayFormat.percent(nil) == "—")
    #expect(DisplayFormat.targets([1: 4701, 0: 4100], locale: english) == "4,100 / 4,701 RPM")
    #expect(DisplayFormat.targets([:]) == "—")
}

private func reading(_ celsius: Double?) -> TemperatureReading? {
    celsius.map { TemperatureReading(label: "PMU tdie 最高读数", celsius: $0) } // localization-ignore: test fixture, not displayed
}

private func fans(_ rpms: [Double?]) -> FanReadings {
    .available(
        rpms.enumerated().map {
            FanReading(id: $0.offset, rpm: $0.element, minimumRPM: 2317, maximumRPM: 7826)
        })
}

@Test func statusItemTextFollowsTheDisplaySettingAndUnit() {
    let snapshot = HardwareSnapshot(
        model: "Mac17,9", pressure: .nominal, temperature: reading(84.56),
        fans: fans([3612.4, 3598]), power: PowerReadings(systemWatts: 61.6))
    let icon = StatusItemsConfiguration(items: [])
    let temperature = StatusItemsConfiguration(items: [.init(kind: .temperature)])
    let rpm = StatusItemsConfiguration(items: [.init(kind: .temperature), .init(kind: .fastestFan)])
    let power = StatusItemsConfiguration(items: [.init(kind: .temperature), .init(kind: .systemPower)])
    #expect(StatusItemsText.make(snapshot, configuration: icon, unit: .celsius).text == "")
    #expect(StatusItemsText.make(snapshot, configuration: temperature, unit: .celsius).text == "85°C")
    #expect(StatusItemsText.make(snapshot, configuration: temperature, unit: .fahrenheit).text == "184°F")
    #expect(StatusItemsText.make(snapshot, configuration: rpm, unit: .celsius, locale: english).text == "85°C  3,612 RPM")
    #expect(StatusItemsText.make(snapshot, configuration: power, unit: .celsius).text == "85°C  62 W")
    #expect(StatusItemsText.make(nil, configuration: temperature, unit: .celsius).text == "—")
}

@Test func statusItemTextNeverShowsUnknownReadingsAsZero() {
    let rpm = StatusItemsConfiguration(items: [.init(kind: .temperature), .init(kind: .fastestFan)])
    let power = StatusItemsConfiguration(items: [.init(kind: .temperature), .init(kind: .systemPower)])
    let unreadable = HardwareSnapshot(
        model: "Mac17,9", pressure: .nominal, temperature: nil, fans: fans([3000, nil]))
    #expect(StatusItemsText.make(unreadable, configuration: rpm, unit: .celsius).text == "—  —")
    #expect(StatusItemsText.make(unreadable, configuration: power, unit: .celsius).text == "—  —")

    let fanless = HardwareSnapshot(
        model: "Mac16,1", pressure: .nominal, temperature: reading(40), fans: .fanless)
    #expect(StatusItemsText.make(fanless, configuration: rpm, unit: .celsius).text == "40°C  \(String(localized: "无风扇"))")

    let stopped = HardwareSnapshot(
        model: "Mac17,9", pressure: .nominal, temperature: reading(40), fans: fans([0, 0]))
    #expect(StatusItemsText.make(stopped, configuration: rpm, unit: .celsius).text == "40°C  0 RPM")

    let unsupported = HardwareSnapshot(
        model: "Mac", pressure: .unknown, temperature: reading(40), fans: .unsupported)
    #expect(StatusItemsText.make(unsupported, configuration: rpm, unit: .celsius).text == "40°C  —")
}

@Test func temperatureBandsAreOrdered() {
    #expect(TemperatureScale.level(35) == .cool)
    #expect(TemperatureScale.level(50) == .warm)
    #expect(TemperatureScale.level(79.9) == .warm)
    #expect(TemperatureScale.level(80) == .hot)
    #expect(TemperatureScale.level(95) == .critical)
    #expect(TemperatureScale.gaugeFraction(20) == 0)
    #expect(TemperatureScale.gaugeFraction(65) == 0.5)
    #expect(TemperatureScale.gaugeFraction(200) == 1)
}

@Test func temperatureValueColorsFollowDisplayBands() {
    #expect(TemperatureScale.valueColor(79.9) == Theme.normalTemperature)
    #expect(TemperatureScale.valueColor(80) == Theme.heat)
    #expect(TemperatureScale.valueColor(94.9) == Theme.heat)
    #expect(TemperatureScale.valueColor(95) == Theme.alarm)
    #expect(TemperatureScale.valueColor(nil) == .secondary)
    #expect(TemperatureScale.valueColor(.nan) == .secondary)
    #expect(TemperatureScale.valueColor(.infinity) == .secondary)
}

@Test func temperatureRingStopsLandOnTheDisplayThresholds() {
    let stops = TemperatureScale.ringStops
    #expect(stops[2].location == CGFloat(TemperatureScale.gaugeFraction(80)))
    #expect(stops[2].color == TemperatureScale.valueColor(80))
    #expect(stops[4].location == CGFloat(TemperatureScale.gaugeFraction(95)))
    #expect(stops[4].color == TemperatureScale.valueColor(95))
}

@Test func sparklineFillDoesNotBridgeMissingSegments() {
    let points = [
        SparklinePoint(x: 0, y: 0.5, segment: 0),
        SparklinePoint(x: 0.25, y: 0.5, segment: 0),
        SparklinePoint(x: 0.75, y: 0.5, segment: 1),
        SparklinePoint(x: 1, y: 0.5, segment: 1),
    ]
    let filled = SparklineShape(points: points, filled: true)
        .path(in: CGRect(x: 0, y: 0, width: 100, height: 100))
    #expect(filled.contains(CGPoint(x: 12.5, y: 75)))
    #expect(!filled.contains(CGPoint(x: 50, y: 75)))
    #expect(filled.contains(CGPoint(x: 87.5, y: 75)))
    #expect(SparklineShape(points: [points[0]], filled: true).path(in: CGRect(x: 0, y: 0, width: 100, height: 100)).isEmpty)
}

@Test func fanScalePreservesUnknownAndClampsValidReadings() {
    let fan = FanReading(id: 0, rpm: 0, minimumRPM: 2000, maximumRPM: 8000)
    let range = ScaleBar.fanRange(fan)
    #expect(range == 2000...8000)
    #expect(ScaleBar.fraction(nil, in: range) == nil)
    #expect(ScaleBar.fraction(.nan, in: range) == nil)
    #expect(ScaleBar.fraction(0, in: range) == 0)
    #expect(ScaleBar.fraction(5000, in: range) == 0.5)
    #expect(ScaleBar.fraction(9000, in: range) == 1)
    #expect(ScaleBar.fanRange(FanReading(id: 0, rpm: nil, minimumRPM: nil, maximumRPM: 8000)) == nil)
    #expect(ScaleBar.fanRange(FanReading(id: 0, rpm: nil, minimumRPM: 8000, maximumRPM: 8000)) == nil)
}

@Test func settingsKeysUseFanfoldDomain() {
    #expect(SettingsKey.temperatureUnit == "fanfold.settings.temperatureUnit")
    #expect(SettingsKey.menuBarDisplay == "fanfold.settings.menuBarDisplay")
    #expect(SettingsKey.samplingInterval == "fanfold.settings.samplingIntervalSeconds")
    #expect(SettingsKey.historyLength == "fanfold.settings.historyMinutes")
    #expect(SettingsKey.chartRange == "fanfold.settings.chartRangeMinutes")
    #expect(SettingsKey.highTemperatureAlertEnabled == "fanfold.settings.highTemperatureAlert.enabled")
    #expect(SettingsKey.highTemperatureThreshold == "fanfold.settings.highTemperatureAlert.thresholdCelsius")
}

@Test func highTemperatureAlertsHonorTheThresholdAndCooldown() {
    let now = Date(timeIntervalSinceReferenceDate: 10_000)
    #expect(
        !TemperatureAlertPolicy.shouldNotify(celsius: 94.9, threshold: 95, lastNotified: nil, now: now))
    #expect(
        TemperatureAlertPolicy.shouldNotify(celsius: 95, threshold: 95, lastNotified: nil, now: now))
    #expect(
        !TemperatureAlertPolicy.shouldNotify(celsius: nil, threshold: 95, lastNotified: nil, now: now))
    #expect(
        !TemperatureAlertPolicy.shouldNotify(
            celsius: Double.nan, threshold: 95, lastNotified: nil, now: now))
    #expect(
        !TemperatureAlertPolicy.shouldNotify(
            celsius: 99, threshold: 95, lastNotified: now.addingTimeInterval(-599), now: now))
    #expect(
        TemperatureAlertPolicy.shouldNotify(
            celsius: 99, threshold: 95, lastNotified: now.addingTimeInterval(-600), now: now))
}

@Test func settingsFallBackToDefaultsForMissingOrInvalidValues() throws {
    let suite = "fanfold.tests.\(UUID().uuidString)"
    let defaults = try #require(UserDefaults(suiteName: suite))
    defer { defaults.removePersistentDomain(forName: suite) }
    #expect(AppSettings(defaults: defaults) == AppSettings.standard)
    #expect(AppSettings.standard.menuBarDisplay == .temperatureAndRPM)
    #expect(AppSettings.standard.samplingInterval == .twoSeconds)
    #expect(AppSettings.standard.highTemperatureThreshold == 95)

    defaults.set("fahrenheit", forKey: SettingsKey.temperatureUnit)
    defaults.set("bogus", forKey: SettingsKey.menuBarDisplay)
    defaults.set(5, forKey: SettingsKey.samplingInterval)
    defaults.set(7, forKey: SettingsKey.historyLength)
    defaults.set(500.0, forKey: SettingsKey.highTemperatureThreshold)
    defaults.set(true, forKey: SettingsKey.highTemperatureAlertEnabled)
    let settings = AppSettings(defaults: defaults)
    #expect(settings.temperatureUnit == .fahrenheit)
    #expect(settings.menuBarDisplay == .temperatureAndRPM)
    #expect(settings.samplingInterval == .fiveSeconds)
    #expect(settings.historyLength == .thirtyMinutes)
    #expect(settings.highTemperatureThreshold == 95)
    #expect(settings.highTemperatureAlertEnabled)
    #expect(ChartRange.thirtyMinutes.seconds(limitedBy: .fifteenMinutes) == 900)
    #expect(ChartRange.fiveMinutes.seconds(limitedBy: .sixtyMinutes) == 300)
}
