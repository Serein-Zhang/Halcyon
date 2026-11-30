import Foundation
import HalcyonCore
import SwiftUI

struct RenderedChartSeries: Identifiable {
    let id: String
    let name: String
    let color: Color
    let dashed: Bool
    let points: [RenderedChartPoint]

    static func prepare(
        _ series: [LiveChartSeries], domain: ClosedRange<Date>
    ) -> [Self] {
        return series.map { source in
            var points: [RenderedChartPoint] = []
            points.reserveCapacity(source.points.count)
            var key = ""
            var previousSourceSegment: Int?
            var previousDate: Date?
            var afterInvalid = false
            for point in source.points {
                guard point.value.isFinite else { afterInvalid = true; continue }
                // Ordered telemetry is the contract; duplicate/backdated points cannot form a curve.
                // SeriesPoint.segment is the gap authority, established before downsampling.
                // Bucket averages have wider date spacing without representing missing samples.
                if let previousDate, point.date <= previousDate { continue }
                if previousSourceSegment != point.segment {
                    key = "\(source.id)-\(point.segment)"
                }
                if afterInvalid {
                    key = "\(source.id)-\(point.segment)-\(point.date.timeIntervalSinceReferenceDate)"
                }
                if domain.contains(point.date) {
                    points.append(.init(date: point.date, value: point.value, segmentKey: key))
                }
                previousSourceSegment = point.segment
                previousDate = point.date
                afterInvalid = false
            }
            return Self(id: source.id, name: source.name, color: source.color, dashed: source.dashed, points: points)
        }
    }
}
