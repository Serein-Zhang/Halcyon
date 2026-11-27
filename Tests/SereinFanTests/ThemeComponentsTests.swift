import Foundation
import MistCore
import SwiftUI
import Testing

@testable import SereinFan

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
