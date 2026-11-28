import Foundation
import MistCore
import SwiftUI
import Testing

@testable import HalcyonCore
@testable import HalcyonUI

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

@Test func temperatureValueColorsMeetTheStatusColorsAtTheThresholds() {
    #expect(TemperatureScale.valueColor(20) == Theme.normalTemperature)
    #expect(TemperatureScale.valueColor(TemperatureScale.hotFrom) != Theme.normalTemperature)
    #expect(TemperatureScale.valueColor(95) == Theme.alarm)
    #expect(TemperatureScale.valueColor(110) == Theme.alarm)
    #expect(TemperatureScale.valueColor(nil) == .secondary)
    #expect(TemperatureScale.valueColor(.nan) == .secondary)
    #expect(TemperatureScale.valueColor(.infinity) == .secondary)
}

@Test func temperatureStopsLandOnTheDisplayThresholds() {
    let stops = TemperatureScale.stops(for: .gradient)
    #expect(
        stops.contains {
            $0.location == CGFloat(TemperatureScale.gaugeFraction(80)) && $0.color == Theme.warning
        })
    #expect(
        stops.contains {
            $0.location == CGFloat(TemperatureScale.gaugeFraction(95)) && $0.color == Theme.alarm
        })
    #expect(stops.map(\.location) == stops.map(\.location).sorted())
}

@Test func temperatureBandStopsAndValuesSwitchAtTheSameThresholds() {
    let hot = CGFloat(TemperatureScale.gaugeFraction(80))
    let critical = CGFloat(TemperatureScale.gaugeFraction(95))
    let stops = TemperatureScale.stops(for: .bands)
    #expect(stops.map(\.location) == [0, hot, hot, critical, critical, 1])
    #expect(
        stops.map(\.color) == [
            Theme.normalTemperature, Theme.normalTemperature, Theme.warning,
            Theme.warning, Theme.alarm, Theme.alarm,
        ])

    let readings: [(Double, PaletteRole)] = [
        (78, .statusNormal), (79.999, .statusNormal), (80, .statusWarning),
        (93, .statusWarning), (94.999, .statusWarning), (95, .statusCritical),
    ]
    for (celsius, role) in readings {
        #expect(TemperatureScale.valueNSColor(celsius, style: .bands) == Palette.nsColor(role))
    }
}

@Test func temperatureStyleDefaultsWithoutOverwritingExplicitChoices() throws {
    let suite = "halcyon.tests.thermal-style.\(UUID().uuidString)"
    let defaults = try #require(UserDefaults(suiteName: suite))
    defer { defaults.removePersistentDomain(forName: suite) }
    let key = "halcyon.appearance.temperatureGauge"  // Previously shipped preference.
    let freshStyle = Palette.Snapshot(defaults: defaults).gaugeStyle
    #expect(freshStyle == .current)
    #expect(defaults.object(forKey: key) == nil)
    for style in TemperatureGaugeStyle.allCases {
        defaults.set(style.rawValue, forKey: key)
        #expect(Palette.Snapshot(defaults: defaults).gaugeStyle == style)
        #expect(defaults.string(forKey: key) == style.rawValue)
    }
    for (celsius, role) in [
        (79.9, PaletteRole.statusNormal), (80, .statusWarning),
        (91.1, .statusWarning), (94.9, .statusWarning), (95, .statusCritical),
    ] {
        #expect(TemperatureScale.valueNSColor(celsius, style: freshStyle) == Palette.nsColor(role))
    }
    #expect(TemperatureScale.valueNSColor(nil, style: freshStyle) == nil)
    #expect(TemperatureScale.readoutNSColor(91.1, style: .current) == NSColor.labelColor)
    #expect(TemperatureScale.readoutNSColor(nil, style: .current) == NSColor.secondaryLabelColor)
    #expect(TemperatureScale.valueNSColor(.nan, style: freshStyle) == nil)
}

@Test func paletteColorStorageRoundTrips() {
    for hue in PaletteColor.SystemHue.allCases {
        #expect(PaletteColor(storage: PaletteColor.system(hue).storage) == .system(hue))
    }
    let custom = PaletteColor.custom(red: 1, green: 0.5, blue: 0)
    #expect(custom.storage == "#FF8000")
    #expect(PaletteColor(storage: custom.storage)?.storage == "#FF8000")
    #expect(PaletteColor(storage: "#12345") == nil)
    #expect(PaletteColor(storage: "chartreuse") == nil)
}

@Test func loadStatusColorsOnlyPastThresholds() {
    guard Palette.loadColorsEnabled else { return }
    #expect(LoadScale.status(0.5) == nil)
    #expect(LoadScale.status(0.75) == Theme.warning)
    #expect(LoadScale.status(0.9) == Theme.alarm)
    #expect(LoadScale.status(nil) == nil)
    #expect(LoadScale.status(remaining: 0.5) == nil)
    #expect(LoadScale.status(remaining: 0.2) == Theme.warning)
    #expect(LoadScale.status(remaining: 0.05) == Theme.alarm)
}

@Test func sparklinePreparationDoesNotBridgeMissingSegments() {
    let start = Date(timeIntervalSince1970: 1_000)
    let points = [
        SeriesPoint(date: start, value: 50, segment: 0),
        SeriesPoint(date: start.addingTimeInterval(2), value: 50, segment: 0),
        SeriesPoint(date: start.addingTimeInterval(6), value: 50, segment: 1),
        SeriesPoint(date: start.addingTimeInterval(8), value: 50, segment: 1),
    ]
    let lines = RenderedChartSeries.prepare(
        [.init(id: "sparkline", name: "", color: .blue, points: points)],
        domain: start...start.addingTimeInterval(8), interval: 2)
    #expect(lines[0].points.count == 4)
    #expect(lines[0].points[0].segmentKey == lines[0].points[1].segmentKey)
    #expect(lines[0].points[1].segmentKey != lines[0].points[2].segmentKey)
    #expect(lines[0].points[2].segmentKey == lines[0].points[3].segmentKey)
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
    #expect(
        ScaleBar.fanRange(FanReading(id: 0, rpm: nil, minimumRPM: nil, maximumRPM: 8000)) == nil)
    #expect(
        ScaleBar.fanRange(FanReading(id: 0, rpm: nil, minimumRPM: 8000, maximumRPM: 8000)) == nil)
}
