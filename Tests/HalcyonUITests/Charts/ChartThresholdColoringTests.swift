import AppKit
import Testing
import HalcyonCore

@testable import HalcyonUI

private func colorsMatch(_ first: NSColor, _ second: NSColor) -> Bool {
    guard let first = first.usingColorSpace(.sRGB), let second = second.usingColorSpace(.sRGB)
    else { return false }
    return abs(first.redComponent - second.redComponent) < 0.002
        && abs(first.greenComponent - second.greenComponent) < 0.002
        && abs(first.blueComponent - second.blueComponent) < 0.002
}

@Test func temperatureThresholdColoringInterpolatesOnlyAcrossItsConfiguredBand() {
    let coloring = ChartThresholdColoring.temperature(threshold: 75)
    let appearance = NSAppearance(named: .aqua)!

    #expect(coloring.threshold == 75)
    #expect(coloring.transition == 1)
    #expect(coloring.ramp == nil)
    #expect(coloring.below == DesignTokens.Colors.accent)
    #expect(coloring.above == DesignTokens.Colors.statusAttention)

    let below = coloring.resolvedColor(at: 74, appearance: appearance)
    let within = coloring.resolvedColor(at: 75, appearance: appearance)
    let above = coloring.resolvedColor(at: 76, appearance: appearance)
    #expect(!below.isEqual(above))
    #expect(!within.isEqual(below))
    #expect(!within.isEqual(above))
}

@Test func temperatureThresholdColoringResolvesLightAndDarkPalettes() {
    let coloring = ChartThresholdColoring.temperature(threshold: 75)
    let light = coloring.resolvedColors(appearance: NSAppearance(named: .aqua)!)
    let dark = coloring.resolvedColors(appearance: NSAppearance(named: .darkAqua)!)

    #expect(!light.below.isEqual(dark.below))
    #expect(!light.above.isEqual(dark.above))
    // OKLab interpolation returns a new sRGB colour, so compare components rather than identity.
    func matches(_ first: NSColor, _ second: NSColor) -> Bool {
        guard let first = first.usingColorSpace(.sRGB), let second = second.usingColorSpace(.sRGB)
        else { return false }
        return abs(first.redComponent - second.redComponent) < 0.002
            && abs(first.greenComponent - second.greenComponent) < 0.002
            && abs(first.blueComponent - second.blueComponent) < 0.002
    }
    let darkAppearance = NSAppearance(named: .darkAqua)!
    #expect(matches(coloring.resolvedColor(at: 74, appearance: darkAppearance), dark.below))
    #expect(matches(coloring.resolvedColor(at: 76, appearance: darkAppearance), dark.above))
}

@Test func sensorsChartRampUsesAbsoluteCelsiusColorsBelowThreshold() {
    let appearance = NSAppearance(named: .aqua)!
    let coloring = SensorsPalette.chartColoring(threshold: 80, unit: .celsius)
    let expected = SensorsPalette.temperature.nsColor(at: 50, scheme: .light)!

    #expect(colorsMatch(coloring.resolvedColor(at: 50, appearance: appearance), expected))
}

@Test func sensorsChartRampConvertsFahrenheitBeforeChoosingItsColor() {
    let appearance = NSAppearance(named: .aqua)!
    let coloring = SensorsPalette.chartColoring(threshold: 176, unit: .fahrenheit)
    let expected = SensorsPalette.temperature.nsColor(at: 50, scheme: .light)!

    #expect(colorsMatch(coloring.resolvedColor(at: 122, appearance: appearance), expected))
}

@Test func sensorsChartRampTurnsAlertAfterCrossingItsThresholdBand() {
    let appearance = NSAppearance(named: .aqua)!
    let coloring = SensorsPalette.chartColoring(threshold: 75, unit: .celsius)
    var expected = NSColor(SensorsPalette.alert)
    appearance.performAsCurrentDrawingAppearance {
        expected = expected.usingColorSpace(.sRGB) ?? expected
    }

    #expect(colorsMatch(coloring.resolvedColor(at: 76, appearance: appearance), expected))
}

@Test func sensorsChartRampUsesTertiaryBelowColorForNonFiniteValues() {
    let appearance = NSAppearance(named: .aqua)!
    let coloring = SensorsPalette.chartColoring(threshold: 75, unit: .celsius)
    let expected = coloring.resolvedColors(appearance: appearance).below

    #expect(colorsMatch(coloring.resolvedColor(at: .nan, appearance: appearance), expected))
    #expect(colorsMatch(coloring.resolvedColor(at: .infinity, appearance: appearance), expected))
}

@Test func sensorsChartColoringIsEqualForRepeatedInputs() {
    let first = SensorsPalette.chartColoring(threshold: 75, unit: .fahrenheit)
    let second = SensorsPalette.chartColoring(threshold: 75, unit: .fahrenheit)

    #expect(first == second)
}

@Test func liveChartFitStartsAtFirstInWindowSampleWhenPrerollExists() {
    let end = Date(timeIntervalSince1970: 1_800_000_000)
    let start = end.addingTimeInterval(-60)
    let window = start...end
    let preroll = start.addingTimeInterval(-10)
    let firstInWindow = start.addingTimeInterval(20)
    let series = LiveChartSeries(
        id: "temperature", name: "主温度", color: DesignTokens.Colors.accent,
        points: [
            .init(date: preroll, value: 70, segment: 0),
            .init(date: firstInWindow, value: 72, segment: 0),
        ])
    let rendered = RenderedChartSeries.prepare([series], domain: window)[0]

    #expect(rendered.points.first?.date == preroll)
    let fittedStart = rendered.firstSample(in: window)
    #expect(fittedStart == firstInWindow)
    #expect(ChartTimeDomain.fitted(window, firstSample: fittedStart, enabled: true) == firstInWindow...end)
}
@Test func sensorsChartRampBlendsTheSameTemperatureIdenticallyInEitherUnit() {
    let appearance = NSAppearance(named: .darkAqua)!
    let celsius = SensorsPalette.chartColoring(threshold: 75, unit: .celsius)
    let fahrenheit = SensorsPalette.chartColoring(threshold: 167, unit: .fahrenheit)

    // 74.5 °C sits inside the 1 °C blend band; 166.1 °F is the same physical temperature.
    #expect(colorsMatch(
        celsius.resolvedColor(at: 74.5, appearance: appearance),
        fahrenheit.resolvedColor(at: 166.1, appearance: appearance)))
}
