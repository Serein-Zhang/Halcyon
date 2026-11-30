import Foundation
import Testing

@testable import HalcyonUI

@Suite struct ChartPlaybackHoverTests {
    @Test func hoverReturnsOriginalValueAndExactTimestampInsteadOfCurveValue() throws {
        let start = Date(timeIntervalSinceReferenceDate: 1_000)
        let points = [
            RenderedChartPoint(date: start, value: 40.123, segmentKey: "a"),
            RenderedChartPoint(date: start.addingTimeInterval(2), value: 90.456, segmentKey: "a"),
        ]
        let value = try #require(ChartHoverSample.nearest(in: points, to: start.addingTimeInterval(1.5), interval: 2))
        #expect(value.date == start.addingTimeInterval(2))
        #expect(value.value == 90.456)
        #expect(ChartHoverSample.nearest(in: points, to: start.addingTimeInterval(5), interval: 2) == nil)
    }

    @Test func scanningAcrossMissingSegmentReportsUnavailableEvenNearItsEdges() {
        let start = Date(timeIntervalSinceReferenceDate: 1_000)
        let points = [
            RenderedChartPoint(date: start, value: 40, segmentKey: "a"),
            RenderedChartPoint(date: start.addingTimeInterval(2), value: 42, segmentKey: "a"),
            RenderedChartPoint(date: start.addingTimeInterval(10), value: 55, segmentKey: "b"),
        ]
        for offset in [2.01, 3, 5, 9.99] {
            #expect(ChartHoverSample.nearest(in: points, to: start.addingTimeInterval(offset), interval: 2) == nil)
        }
        #expect(ChartHoverSample.nearest(in: points, to: start.addingTimeInterval(10), interval: 2)?.value == 55)
    }
}
