import Foundation
import SwiftUI
import Testing

@testable import HalcyonCore
@testable import HalcyonUI

@Suite struct ChartPlaybackWindowTests {
    @Test func slidingWindowNeverRenumbersExistingGapSegments() {
        let start = Date(timeIntervalSinceReferenceDate: 1_000)
        let points = [
            SeriesPoint(date: start, value: 1, segment: 4),
            SeriesPoint(date: start.addingTimeInterval(2), value: .nan, segment: 4),
            SeriesPoint(date: start.addingTimeInterval(4), value: 2, segment: 4),
            SeriesPoint(date: start.addingTimeInterval(6), value: 3, segment: 4),
            SeriesPoint(date: start.addingTimeInterval(10), value: 5, segment: 8),
            SeriesPoint(date: start.addingTimeInterval(12), value: 4, segment: 8),
        ]
        let line = LiveChartSeries(id: "cpu", name: "CPU", color: .blue, points: points)
        let full = RenderedChartSeries.prepare(
            [line], domain: start...start.addingTimeInterval(12))[0].points
        let trimmed = RenderedChartSeries.prepare(
            [line], domain: start.addingTimeInterval(5)...start.addingTimeInterval(12))[0].points
        for point in trimmed {
            #expect(point.segmentKey == full.first { $0.date == point.date }?.segmentKey)
        }
        #expect(full[0].segmentKey != full[1].segmentKey)
    }

    @Test func finalReceivedSampleIsCompletelyRevealedWithoutAnotherSubmission() throws {
        var scheduler = ChartPlaybackScheduler()
        let submitted = scheduler.submit(now: 1_000, lastSample: 1_000, interval: 2)
        let plan = try #require(submitted)
        #expect(plan.revealedTime(at: 0) < 1_000)
        #expect(plan.revealedTime(at: plan.duration) == 1_000)
        #expect(plan.revealedTime(at: plan.duration + 60) == 1_000)
        #expect(plan.time(at: plan.duration + 60) == plan.end)
    }
}
