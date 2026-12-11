import HalcyonTestSupport
import Foundation
import HalcyonPlatform
import Testing

@testable import HalcyonCore

private let posix = Locale(identifier: "en_US_POSIX")
private let english = Locale(identifier: "en_US")

@Test func temperatureUnitsConvert() {
    #expect(TemperatureUnit.fahrenheit.value(fromCelsius: 95) == 203)
    #expect(TemperatureUnit.fahrenheit.value(fromCelsius: -40) == -40)
    #expect(TemperatureUnit.celsius.value(fromCelsius: 84.5) == 84.5)
    #expect(abs(TemperatureUnit.fahrenheit.celsius(fromValue: 212) - 100) < 1e-9)
    #expect(TemperatureUnit.celsius.celsius(fromValue: 51) == 51)
}

@Test func displayTextNormalizesPunctuationAndJoinsByLanguage() {
    #expect(DisplayText.sentences("  Reason. ", " Advice ") == "Reason. Advice.")
    #expect(DisplayText.sentences("原因。", "建议") == "原因。建议。")
    #expect(DisplayText.sentences("原因", "建议。") == "原因。建议。")
}

@Test func displayTextPreservesQuestionAndExclamationEndings() {
    #expect(DisplayText.sentences("Really?", "Stop!") == "Really? Stop!")
    #expect(DisplayText.sentences("继续？") == "继续？")
    #expect(DisplayText.sentences("注意！") == "注意！")
}

@Test func negativeNumbersUseTheChartMinusSign() {
    #expect(DisplayFormat.number(-19.8, fractionDigits: 1, locale: posix) == "−19.8")
    #expect(DisplayFormat.number(19.8, fractionDigits: 1, locale: posix) == "19.8")
}


@Test func unknownValuesFormatAsADashNeverAsZero() throws {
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
    let project = URL(fileURLWithPath: #filePath)
        .deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
        .deletingLastPathComponent()
    let englishBundle = try #require(
        Bundle(url: project.appendingPathComponent("Resources/App/Localization/en.lproj")))
    #expect(
        DisplayFormat.targets([1: 4701, 0: 4100], locale: english, bundle: englishBundle)
            == "Fan 1: 4,100 · Fan 2: 4,701 RPM")
    #expect(
        DisplayFormat.targets([3: 4701, 1: 4100], locale: english, bundle: englishBundle)
            == "Fan 2: 4,100 · Fan 4: 4,701 RPM")
    #expect(
        DisplayFormat.targets([1: 4701, 0: 4100], locale: english)
            == "风扇 1：4,100 · 风扇 2：4,701 RPM")
    #expect(DisplayFormat.targets([0: 4100], locale: english) == "4,100 RPM")
    #expect(DisplayFormat.targets([:]) == "—")
}

@Test func compactTargetsSummarizeThreeFansAndNameShorterLists() throws {
    let chinese = Locale(identifier: "zh_CN")
    let distinct: [Int: Int] = [2: 4650, 0: 4100, 1: 4350]
    let equal: [Int: Int] = [0: 4500, 1: 4500, 2: 4500]
    #expect(DisplayFormat.compactTargets(distinct, locale: chinese) == "4,100–4,650 RPM")
    #expect(DisplayFormat.compactTargets(equal, locale: chinese) == "4,500 RPM")

    let project = URL(fileURLWithPath: #filePath)
        .deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
        .deletingLastPathComponent()
    let englishBundle = try #require(
        Bundle(url: project.appendingPathComponent("Resources/App/Localization/en.lproj")))
    #expect(
        DisplayFormat.compactTargets(distinct, locale: english, bundle: englishBundle)
            == "4,100–4,650 RPM")
    #expect(
        DisplayFormat.compactTargets(equal, locale: english, bundle: englishBundle)
            == "4,500 RPM")
    #expect(
        DisplayFormat.compactTargets([1: 4700, 0: 4100], locale: english, bundle: englishBundle)
            == "Fan 1: 4,100 · Fan 2: 4,700 RPM")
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

@Test func settingsKeysUseFanfoldDomain() {
    #expect(SettingsKey.temperatureUnit == "halcyon.settings.temperatureUnit")
    #expect(SettingsKey.menuBarDisplay == "halcyon.settings.menuBarDisplay")
    #expect(SettingsKey.samplingInterval == "halcyon.settings.samplingIntervalSeconds")
    #expect(SettingsKey.historyLength == "halcyon.settings.historyMinutes")
    #expect(SettingsKey.chartRange == "halcyon.settings.chartRangeMinutes")
    #expect(SettingsKey.highTemperatureAlertEnabled == "halcyon.settings.highTemperatureAlert.enabled")
    #expect(SettingsKey.highTemperatureThreshold == "halcyon.settings.highTemperatureAlert.thresholdCelsius")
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
    let isolatedDefaults = IsolatedDefaults(prefix: "halcyon.tests")
    defer { isolatedDefaults.remove() }
    let defaults = isolatedDefaults.defaults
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
