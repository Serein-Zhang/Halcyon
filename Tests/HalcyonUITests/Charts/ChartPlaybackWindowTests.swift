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
        #expect(plan.revealedTime(at: 1_000) < 1_000)
        #expect(plan.revealedTime(at: plan.endsAt) == 1_000)
        #expect(plan.revealedTime(at: plan.endsAt + 60) == 1_000)
        #expect(plan.time(at: plan.endsAt + 60) == plan.stop)
    }
    @Test func preparationRetainsPreRollAcrossTheLeftViewportEdge() {
        let start = Date(timeIntervalSinceReferenceDate: 2_000)
        let points = (-10...2).map {
            SeriesPoint(date: start.addingTimeInterval(Double($0)), value: Double($0), segment: 0)
        }
        let line = LiveChartSeries(id: "cpu", name: "CPU", color: .blue, points: points)
        let prepared = RenderedChartSeries.prepare(
            [line], domain: start...start.addingTimeInterval(2))[0]

        let preroll = prepared.points.filter { $0.date < start }
        #expect(preroll.count == 8)
        #expect(preroll.first?.date == start.addingTimeInterval(-8))
        #expect(prepared.points.last?.date == start.addingTimeInterval(2))
    }

    @Test @MainActor func pixelBoundedSamplingPreservesPeaksPrerollAndGapSegments() {
        let start = Date(timeIntervalSinceReferenceDate: 3_000)
        let view = ChartPlaybackView(frame: NSRect(x: 0, y: 0, width: 4, height: 40))
        view.domain = start...start.addingTimeInterval(32)
        let preroll: [ChartPlaybackSample] = (-8..<0).map {
            ChartPlaybackSample(time: start.timeIntervalSinceReferenceDate + Double($0),
                                value: 50, segment: "first")
        }
        let samples: [ChartPlaybackSample] = (0..<32).map { (index: Int) -> ChartPlaybackSample in
            let value: Double
            switch index {
            case 9: value = 100
            case 20: value = -100
            default: value = 50
            }
            return ChartPlaybackSample(
                time: start.timeIntervalSinceReferenceDate + Double(index),
                value: value,
                segment: index < 16 ? "first" : "second")
        }

        let sampled = view.playbackSamples(preroll + samples)
        #expect(sampled.count <= 24)
        #expect(sampled.filter { $0.time < start.timeIntervalSinceReferenceDate }.count == 8)
        #expect(sampled.contains { $0.value == 100 })
        #expect(sampled.contains { $0.value == -100 })
        #expect(Set(sampled.map { $0.segment }).count == 2)
    }

}
