import AppKit
import SwiftUI
import Testing

@testable import HalcyonCore
@testable import HalcyonUI

@Test func chartPreparationSplitsInvalidAndLongGapsWithoutZeroFill() {
    let start = Date(timeIntervalSince1970: 1_000)
    let samples: [(Double, Double)] = [(0, 40), (2, 42), (4, .nan), (6, 44), (14, 48), (16, 50)]
    let points = samples.map {
        SeriesPoint(date: start.addingTimeInterval($0.0), value: $0.1, segment: $0.0 >= 14 ? 1 : 0)
    }
    let prepared = RenderedChartSeries.prepare(
        [.init(id: "cpu", name: "CPU", color: DesignTokens.Colors.cpu, points: points, dashed: true)],
        domain: start...start.addingTimeInterval(20))[0]
    #expect(prepared.dashed)
    #expect(prepared.points.map(\.value) == [40, 42, 44, 48, 50])
    #expect(prepared.points[0].segmentKey == prepared.points[1].segmentKey)
    #expect(prepared.points[1].segmentKey != prepared.points[2].segmentKey)
    #expect(prepared.points[2].segmentKey != prepared.points[3].segmentKey)
    #expect(prepared.points[3].segmentKey == prepared.points[4].segmentKey)
}

@Test func chartPreparationPreservesDomainAndRejectsDuplicateDates() {
    let start = Date(timeIntervalSince1970: 1_000)
    let points = [
        SeriesPoint(date: start, value: 5, segment: 0),
        SeriesPoint(date: start, value: 100, segment: 0),
        SeriesPoint(date: start.addingTimeInterval(-1), value: 50, segment: 0),
        SeriesPoint(date: start.addingTimeInterval(2), value: 6, segment: 0),
    ]
    let prepared = RenderedChartSeries.prepare(
        [.init(id: "cpu", name: "CPU", color: .blue, points: points)],
        domain: start...start.addingTimeInterval(20))[0]
    #expect(prepared.points.map(\.value) == [5, 6])
}

@Test func axisIncludesOnlyNearbyFiniteThresholdsAndPercentageRemainsFixed() {
    let now = Date(timeIntervalSince1970: 1_000)
    let scale = LiveChartScale.automatic(minimumSpan: 10)
    let baseline = YAxisDomainCalculator.update(values: [50, 60], now: now, scale: scale)
    let near = YAxisDomainCalculator.update(values: [50, 60], now: now, scale: scale, threshold: 70)
    #expect(near.range.contains(70))
    for threshold in [70.01, 75, 95, Double.nan, .infinity] {
        let far = YAxisDomainCalculator.update(values: [50, 60], now: now, scale: scale, threshold: threshold)
        #expect(far == baseline)
    }
    #expect(YAxisDomainCalculator.visibleThreshold(70, low: 50, high: 60, scale: scale) == 70)
    #expect(YAxisDomainCalculator.visibleThreshold(70.01, low: 50, high: 60, scale: scale) == nil)
    #expect(YAxisDomainCalculator.visibleThreshold(90, low: 30, high: 70, scale: scale) == 90)
    #expect(YAxisDomainCalculator.visibleThreshold(90.01, low: 30, high: 70, scale: scale) == nil)
    #expect(YAxisDomainCalculator.visibleThreshold(60, low: 50, high: 50, scale: scale) == 60)
    #expect(YAxisDomainCalculator.visibleThreshold(50, low: .infinity, high: -.infinity, scale: scale) == nil)
    #expect(YAxisDomainCalculator.visibleThreshold(120, low: 50, high: 100, scale: .percentage) == nil)
    #expect(YAxisDomainCalculator.update(values: [50], now: now, scale: .percentage, threshold: 120).range == 0...100)
}

@Test func yAxisShrinkClockSurvivesEligibleRangeJitter() {
    let start = Date(timeIntervalSince1970: 2_000)
    let scale = LiveChartScale.automatic(minimumSpan: 1)
    let initial = YAxisDomainState(range: 0...200)
    let first = YAxisDomainCalculator.update(values: [30, 50], now: start, previous: initial, scale: scale)
    let changed = YAxisDomainCalculator.update(
        values: [30, 65], now: start.addingTimeInterval(15), previous: first, scale: scale)
    #expect(changed.shrinkStartedAt == start)
    let settled = YAxisDomainCalculator.update(
        values: [30, 50], now: start.addingTimeInterval(30), previous: changed, scale: scale)
    #expect(settled.range.upperBound < 200)
    #expect(settled.range.contains(65))
    #expect(settled.shrinkStartedAt == nil)
}

@Test func tooltipRemainsBoundedAndAvoidsEndpointHalos() {
    let plot = CGRect(x: 12, y: 20, width: 320, height: 120)
    let endpoints = [CGPoint(x: 326, y: 30), CGPoint(x: 326, y: 80)]
    for scanX in [plot.minX, plot.midX, plot.maxX] {
        let frame = ChartTooltipLayout.frame(
            plot: plot, scanX: scanX, size: CGSize(width: 140, height: 70), endpoints: endpoints)
        #expect(plot.contains(frame))
        #expect(endpoints.allSatisfy { !frame.insetBy(dx: -7, dy: -7).contains($0) })
    }
    let narrow = CGRect(x: 0, y: 0, width: 80, height: 32)
    #expect(ChartTooltipLayout.frame(
        plot: narrow, scanX: 80, size: CGSize(width: 200, height: 88), endpoints: []).size == narrow.size)
}

