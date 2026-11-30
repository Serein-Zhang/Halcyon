import Foundation

/// Hover reports original telemetry, never an interpolated curve value or a value across a gap.
enum ChartHoverSample {
    static func nearest(in points: [RenderedChartPoint], to date: Date, interval: Double) -> RenderedChartPoint? {
        var lower = 0
        var upper = points.count
        while lower < upper {
            let middle = (lower + upper) / 2
            if points[middle].date < date { lower = middle + 1 } else { upper = middle }
        }
        if lower < points.count, points[lower].date == date { return points[lower] }
        if lower > 0, lower < points.count, points[lower - 1].segmentKey != points[lower].segmentKey {
            return nil
        }
        var nearest = lower < points.count ? points[lower] : nil
        if lower > 0 {
            let before = points[lower - 1]
            if nearest.map({ abs(before.date.timeIntervalSince(date)) < abs($0.date.timeIntervalSince(date)) }) ?? true {
                nearest = before
            }
        }
        let tolerance = interval.isFinite && interval > 0 ? interval : 2
        guard let nearest, abs(nearest.date.timeIntervalSince(date)) <= tolerance else { return nil }
        return nearest
    }
}
