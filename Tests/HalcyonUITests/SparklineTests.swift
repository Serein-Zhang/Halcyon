import Foundation
@testable import HalcyonCore
import SwiftUI
import Testing

@testable import HalcyonUI

@Test func sparklinePreparationDoesNotBridgeMissingSegments() {
    let start = Date(timeIntervalSince1970: 1_000)
    let points = [
        SeriesPoint(date: start, value: 50, segment: 0),
        SeriesPoint(date: start.addingTimeInterval(2), value: 50, segment: 0),
        SeriesPoint(date: start.addingTimeInterval(6), value: 50, segment: 1),
        SeriesPoint(date: start.addingTimeInterval(8), value: 50, segment: 1),
    ]
    let lines = RenderedChartSeries.prepare(
        [.init(id: "sparkline", name: "", color: .blue, points: points)],
        domain: start...start.addingTimeInterval(8), interval: 2)
    #expect(lines[0].points.count == 4)
    #expect(lines[0].points[0].segmentKey == lines[0].points[1].segmentKey)
    #expect(lines[0].points[1].segmentKey != lines[0].points[2].segmentKey)
    #expect(lines[0].points[2].segmentKey == lines[0].points[3].segmentKey)
}

