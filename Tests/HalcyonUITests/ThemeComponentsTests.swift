import Foundation
import MistCore
import SwiftUI
import Testing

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
    let stops = TemperatureScale.stops
    let hot = stops.first { $0.location == CGFloat(TemperatureScale.gaugeFraction(80)) }
    let critical = stops.first { $0.location == CGFloat(TemperatureScale.gaugeFraction(95)) }
    #expect(hot?.color == Theme.warning)
    #expect(critical?.color == Theme.alarm)
    #expect(stops.map(\.location) == stops.map(\.location).sorted())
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
