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

@Test func yAxisPercentageRangeIsFixedAndTickCountIsBounded() {
    let now = Date(timeIntervalSince1970: 1_000)
    let percentage = YAxisDomainCalculator.update(
        values: [-20, 40, 125], now: now,
        previous: YAxisDomainState(range: 10...70), scale: .percentage)
    #expect(percentage.range == 0...100)
    #expect(YAxisDomainCalculator.ticks(for: percentage.range).count <= 4)
    #expect(YAxisDomainCalculator.ticks(for: 5...17, maximumCount: 3).count <= 3)
}

@Test func yAxisExpandsImmediatelyAndWaitsBeforeLargeShrink() {
    let start = Date(timeIntervalSince1970: 2_000)
    let scale = LiveChartScale.automatic(minimumSpan: 1, floor: 0)
    let initial = YAxisDomainState(range: 0...100)

    let expanded = YAxisDomainCalculator.update(
        values: [0, 150], now: start, previous: initial, scale: scale)
    #expect(expanded.range.upperBound > initial.range.upperBound)
    #expect(expanded.shrinkStartedAt == nil)

    let pending = YAxisDomainCalculator.update(
        values: [20, 40], now: start, previous: initial, scale: scale)
    #expect(pending.range == initial.range)
    #expect(pending.shrinkRange != nil)

    let beforeDelay = YAxisDomainCalculator.update(
        values: [20, 40], now: start.addingTimeInterval(29), previous: pending, scale: scale)
    #expect(beforeDelay.range == initial.range)

    let afterDelay = YAxisDomainCalculator.update(
        values: [20, 40], now: start.addingTimeInterval(30), previous: beforeDelay, scale: scale)
    #expect(afterDelay.range != initial.range)
    #expect(afterDelay.shrinkStartedAt == nil)
}

@Test func yAxisDoesNotShrinkForChangesOfTwentyPercentOrLess() {
    let now = Date(timeIntervalSince1970: 3_000)
    let scale = LiveChartScale.automatic(minimumSpan: 1, floor: 0)
    let initial = YAxisDomainState(range: 0...100)
    let afterThirtySeconds = YAxisDomainCalculator.update(
        values: [0, 90], now: now.addingTimeInterval(30), previous: initial, scale: scale)
    #expect(afterThirtySeconds.range == initial.range)
    #expect(afterThirtySeconds.shrinkStartedAt == nil)
}

@MainActor
@Test func temperatureGaugePreservesTheSelectedDisplayUnit() {
    let gauge = TemperatureGauge(celsius: 50, unit: .fahrenheit)
    #expect(gauge.celsius == 50)
    #expect(gauge.unit.value(fromCelsius: 50) == 122)
    #expect(gauge.unit.symbol == "°F")
    #expect(TemperatureGauge(celsius: nil).celsius == nil)
}

@Test func hoverMotionHasAsymmetricInterruptibleDurations() {
    #expect(DesignTokens.Motion.hoverIn == .easeOut(duration: 0.14))
    #expect(DesignTokens.Motion.hoverOut == .easeOut(duration: 0.20))
    #expect(DesignTokens.Motion.animation(for: .hoverIn, reduceMotion: false) == DesignTokens.Motion.hoverIn)
    #expect(DesignTokens.Motion.animation(for: .hoverOut, reduceMotion: false) == DesignTokens.Motion.hoverOut)
    #expect(DesignTokens.Motion.animation(for: .hoverIn, reduceMotion: true) == .easeInOut(duration: 0.18))
    #expect(DesignTokens.Motion.animation(for: .hoverOut, reduceMotion: true) == .easeInOut(duration: 0.18))
}

@Test func cardAndSidebarPressRespectReduceMotion() {
    #expect(DesignTokens.Motion.pressScale(pressed: true, reduceMotion: false) == 0.985)
    #expect(DesignTokens.Motion.pressScale(pressed: false, reduceMotion: false) == 1)
    #expect(DesignTokens.Motion.pressScale(pressed: true, reduceMotion: true) == 1)
    let reduced = InteractionState(isHovered: true, isPressed: true, allowsMotion: false)
    #expect(reduced.scale(pressed: 0.985) == 1)
    #expect(reduced.hovered && reduced.pressed)
}

@Test func pointerGlowIsLocalAndReduceMotionKeepsItCenteredAtHalfStrength() {
    let size = CGSize(width: 320, height: 180)
    let pointer = CGPoint(x: 21, y: 63)
    #expect(PointerGlowGeometry.radius == 160)
    #expect(PointerGlowGeometry.center(pointer: pointer, size: size, reduceMotion: false) == pointer)
    for location in [pointer, CGPoint(x: 319, y: 179)] {
        #expect(PointerGlowGeometry.center(pointer: location, size: size, reduceMotion: true)
                == CGPoint(x: 160, y: 90))
    }
    #expect(PointerGlowGeometry.center(pointer: nil, size: size, reduceMotion: false) == CGPoint(x: 160, y: 90))
    #expect(PointerGlowGeometry.opacity(scheme: .light, reduceMotion: false) == 0.07)
    #expect(PointerGlowGeometry.opacity(scheme: .dark, reduceMotion: false) == 0.14)
    #expect(PointerGlowGeometry.opacity(scheme: .light, reduceMotion: true) == 0.035)
    #expect(PointerGlowGeometry.opacity(scheme: .dark, reduceMotion: true) == 0.07)
}
