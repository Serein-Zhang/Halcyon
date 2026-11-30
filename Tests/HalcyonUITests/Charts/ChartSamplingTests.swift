import Foundation
import SwiftUI
import Testing

@testable import HalcyonCore
@testable import HalcyonUI

@Test func downsampledContinuousHistoryRemainsOneRenderedSegment() {
    let start = Date(timeIntervalSince1970: 1_000)
    let raw = (0...450).map {
        SeriesPoint(date: start.addingTimeInterval(Double($0) * 2),
                    value: 56 + sin(Double($0) / 15), segment: 0)
    }
    let sampled = TelemetryHistory.downsample(raw, maximumCount: 160)
    #expect(sampled.count <= 160)
    #expect(sampled[1].date.timeIntervalSince(sampled[0].date) > 4)
    let rendered = RenderedChartSeries.prepare([
        .init(id: "temperature", name: "Temperature", color: .blue, points: sampled),
    ], domain: start...start.addingTimeInterval(900))[0]
    #expect(rendered.points.count == sampled.count)
    #expect(Set(rendered.points.map(\.segmentKey)).count == 1)
}

@Test func downsamplingPreservesRealAcquisitionGapsBeforeRendering() {
    let start = Date(timeIntervalSince1970: 1_000)
    let raw: [SensorPoint] = (0...450).compactMap { index in
        guard !(200...220).contains(index) else { return nil }
        return SensorPoint(date: start.addingTimeInterval(Double(index) * 2), celsius: 56)
    }
    let segmented = TelemetryHistory.series(raw, since: start, maximumGap: 4)
    let sampled = TelemetryHistory.downsample(segmented, maximumCount: 160)
    let rendered = RenderedChartSeries.prepare([
        .init(id: "temperature", name: "Temperature", color: .blue, points: sampled),
    ], domain: start...start.addingTimeInterval(900))[0]
    #expect(Set(rendered.points.map(\.segmentKey)).count == 2)
    #expect(rendered.points.allSatisfy { !(400...440).contains($0.date.timeIntervalSince(start)) })
}
