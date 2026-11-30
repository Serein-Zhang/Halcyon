import AppKit
import SwiftUI
import Testing

@testable import HalcyonUI


@Test func temperatureRampPinsAbsoluteTemperatureAnchors() throws {
    let cases: [(ColorScheme, Double, [Int])] = [
        (.dark, 45, [56, 189, 248]),
        (.dark, 60, [45, 212, 191]),
        (.dark, 75, [251, 191, 36]),
        (.dark, 88, [251, 146, 60]),
        (.dark, 98, [246, 66, 97]),
        (.light, 45, [3, 105, 161]),
        (.light, 60, [15, 118, 110]),
        (.light, 75, [180, 83, 9]),
        (.light, 88, [194, 65, 12]),
        (.light, 98, [190, 18, 60]),
    ]
    for (scheme, temperature, expected) in cases {
        let color = try #require(TemperatureRamp.nsColor(at: temperature, scheme: scheme))
        let rgb = try #require(color.usingColorSpace(.sRGB))
        #expect([
            Int((rgb.redComponent * 255).rounded()),
            Int((rgb.greenComponent * 255).rounded()),
            Int((rgb.blueComponent * 255).rounded()),
        ] == expected)
    }

    let cool = try #require(TemperatureRamp.nsColor(at: 44, scheme: .dark))
    #expect(cool == TemperatureRamp.nsColor(at: 45, scheme: .dark))
    let hot = try #require(TemperatureRamp.nsColor(at: 110, scheme: .dark))
    #expect(hot == TemperatureRamp.nsColor(at: 98, scheme: .dark))
}

@Test func temperatureRampStopsEndAtTheCurrentAbsoluteReading() throws {
    let stops = TemperatureRamp.stops(through: 50, in: 20...110, scheme: .dark)
    #expect(stops.count == 31)
    #expect(stops.first?.location == 0)
    #expect(stops.last?.location == 1)
    let finalColor = try #require(TemperatureRamp.nsColor(at: 50, scheme: .dark))
    #expect(stops.last?.color == Color(nsColor: finalColor))
    #expect(TemperatureRamp.color(at: 50, scheme: .dark) != TemperatureRamp.color(at: 98, scheme: .dark))
}


@Test func hoverMotionHasAsymmetricInterruptibleDurations() {
    #expect(DesignTokens.Motion.hoverIn == .easeOut(duration: 0.14))
    #expect(DesignTokens.Motion.hoverOut == .easeOut(duration: 0.20))
    #expect(DesignTokens.Motion.animation(for: .hoverIn, reduceMotion: false) == DesignTokens.Motion.hoverIn)
    #expect(DesignTokens.Motion.animation(for: .hoverOut, reduceMotion: false) == DesignTokens.Motion.hoverOut)
    #expect(DesignTokens.Motion.animation(for: .hoverIn, reduceMotion: true) == .easeInOut(duration: 0.18))
    #expect(DesignTokens.Motion.animation(for: .hoverOut, reduceMotion: true) == .easeInOut(duration: 0.18))
}

