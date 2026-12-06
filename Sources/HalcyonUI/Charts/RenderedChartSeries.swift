import Foundation
import HalcyonCore
import SwiftUI

struct RenderedChartSeries: Identifiable {
    let id: String
    let name: String
    let color: Color
    let dashed: Bool
    let coloring: ChartThresholdColoring?
    let points: [RenderedChartPoint]
    /// Keeps the source tail's validity even when invalid points are omitted from the rendered path.
    let latestValue: Double?
    func firstSample(in domain: ClosedRange<Date>) -> Date? {
        points.first(where: { domain.contains($0.date) })?.date
    }

    static func prepare(
        _ series: [LiveChartSeries], domain: ClosedRange<Date>
    ) -> [Self] {
        return series.map { source in
            let latestValue: Double?
            if let latestSample = source.latestSample {
                latestValue = latestSample.value
            } else if let lastPoint = source.points.last, lastPoint.value.isFinite {
                latestValue = lastPoint.value
            } else {
                latestValue = nil
            }
            var points: [RenderedChartPoint] = []
            var preroll: [RenderedChartPoint] = []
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
                let rendered = RenderedChartPoint(date: point.date, value: point.value, segmentKey: key)
                if point.date < domain.lowerBound {
                    preroll.append(rendered)
                    if preroll.count > 8 { preroll.removeFirst() }
                } else if domain.contains(point.date) {
                    points.append(rendered)
                }
                previousSourceSegment = point.segment
                previousDate = point.date
                afterInvalid = false
            }
            if !points.isEmpty { points.insert(contentsOf: preroll, at: 0) }
            return Self(
                id: source.id, name: source.name, color: source.color, dashed: source.dashed,
                coloring: source.coloring, points: points,
                latestValue: latestValue)
        }
    }

    func legendValueText(format: (Double) -> String) -> String {
        latestValue.map(format) ?? String(localized: "—")
    }
}
