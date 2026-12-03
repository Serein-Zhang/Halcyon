import AppKit
import Testing
import HalcyonCore

@testable import HalcyonUI

@Test func temperatureThresholdColoringInterpolatesOnlyAcrossItsConfiguredBand() {
    let coloring = ChartThresholdColoring.temperature(threshold: 75)
    let appearance = NSAppearance(named: .aqua)!

    #expect(coloring.threshold == 75)
    #expect(coloring.transition == 1)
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
