import HalcyonCore
import SwiftUI

private struct SparklineInput: Equatable {
    let points: [SeriesPoint]
    let domain: ClosedRange<Date>
    let minimumSpan: Double
    let fitsDataSpan: Bool
    let scale: LiveChartScale?
    let coloring: ChartThresholdColoring?
}

private struct SparklineSnapshotKey: Equatable {
    let input: SparklineInput
    let colorScheme: ColorScheme
    let themeID: AppThemeID
}
private struct SparklineSnapshot {
    let points: [RenderedChartPoint]
    let domain: ClosedRange<Date>
    let range: ClosedRange<Double>
    let scale: LiveChartScale?
    let minimumSpan: Double
    let coloring: ChartThresholdColoring?
    let axis: YAxisDomainState?
}

/// A gap-aware monotone mini chart. Hidden surfaces retain their last rendered sample.
package struct Sparkline: View {
    let points: [SeriesPoint]
    let domain: ClosedRange<Date>
    var tint: Color
    var minimumSpan: Double = 0
    var lineWidth: CGFloat = 1.5
    var fitsDataSpan: Bool = false
    var scale: LiveChartScale?
    var coloring: ChartThresholdColoring?

    @Environment(\.surfaceIsActive) private var surfaceIsActive
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.readingInterval) private var readingInterval
    @Environment(\.chartRendersFinalSample) private var rendersFinalSample
    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.halcyonTheme) private var halcyonTheme
    @State private var snapshotCache = LiveSnapshotCache<SparklineSnapshotKey, SparklineSnapshot>()

    package init(
        points: [SeriesPoint], domain: ClosedRange<Date>, tint: Color,
        minimumSpan: Double = 0, lineWidth: CGFloat = 1.5, fitsDataSpan: Bool = false,
        scale: LiveChartScale? = nil, coloring: ChartThresholdColoring? = nil
    ) {
        self.points = points
        self.domain = domain
        self.tint = tint
        self.minimumSpan = minimumSpan
        self.lineWidth = lineWidth
        self.fitsDataSpan = fitsDataSpan
        self.scale = scale
        self.coloring = coloring
    }

    package var body: some View {
        let input = SparklineInput(
            points: points, domain: domain, minimumSpan: minimumSpan,
            fitsDataSpan: fitsDataSpan, scale: scale, coloring: coloring)
        let key = SparklineSnapshotKey(input: input, colorScheme: colorScheme, themeID: halcyonTheme.id)
        let displayed = snapshotCache.value(for: key, active: surfaceIsActive) { previous in
            makeSnapshot(previous: previous)
        }
        ChartPlaybackSurface(
            lines: [ChartPlaybackLine(
                id: "sparkline", samples: displayed.points.map {
                    .init(time: $0.date.timeIntervalSinceReferenceDate,
                          value: $0.value, segment: $0.segmentKey)
                }, color: resolvedTint, dashed: false, coloring: coloring)],
            domain: displayed.domain, range: displayed.range,
            interval: readingInterval, active: surfaceIsActive,
            reduceMotion: reduceMotion, finalSample: rendersFinalSample,
            fitsDataSpan: fitsDataSpan, lineWidth: lineWidth)
        .accessibilityHidden(true)
    }

    private func makeSnapshot(previous: SparklineSnapshot?) -> SparklineSnapshot {
        let line = RenderedChartSeries.prepare(
            [.init(id: "sparkline", name: "", color: tint, points: points, coloring: coloring)],
            domain: domain)[0]
        let inWindow = line.points.filter { domain.contains($0.date) }
        let compatiblePrevious: SparklineSnapshot? = previous.flatMap {
            (previous: SparklineSnapshot) -> SparklineSnapshot? in
            guard previous.scale == scale, previous.minimumSpan == minimumSpan,
                  previous.coloring == coloring,
                  sharesProjection(with: previous.points, current: line.points)
            else { return nil }
            return previous
        }
        var preroll = line.points.filter { $0.date < domain.lowerBound }
        if let compatiblePrevious {
            preroll.append(contentsOf: compatiblePrevious.points.filter { $0.date < domain.lowerBound })
        }
        preroll.sort { $0.date < $1.date }
        var uniquePreroll: [RenderedChartPoint] = []
        uniquePreroll.reserveCapacity(8)
        for point in preroll {
            if uniquePreroll.last?.date == point.date {
                uniquePreroll[uniquePreroll.count - 1] = point
            } else {
                uniquePreroll.append(point)
            }
            if uniquePreroll.count > 8 { uniquePreroll.removeFirst() }
        }
        let renderedPoints = inWindow.isEmpty ? [] : uniquePreroll + inWindow

        var low = Double.infinity
        var high = -Double.infinity
        for point in inWindow {
            low = min(low, point.value)
            high = max(high, point.value)
        }
        if !low.isFinite { low = 0; high = 1 } // Empty domain only; never emitted as a data value.
        let span = max(minimumSpan.isFinite ? minimumSpan : 0, high - low, 1e-9)
        let middle = low / 2 + high / 2
        let previousAxis = compatiblePrevious?.axis
        let axis = scale.map {
            YAxisDomainCalculator.update(
                values: [low, high], now: domain.upperBound,
                previous: previousAxis, scale: $0)
        }
        return SparklineSnapshot(
            points: renderedPoints,
            domain: ChartTimeDomain.fitted(domain, firstSample: inWindow.first?.date, enabled: fitsDataSpan),
            range: axis?.range ?? ((middle - span / 2)...(middle + span / 2)),
            scale: scale, minimumSpan: minimumSpan, coloring: coloring, axis: axis)
    }

    private func sharesProjection(
        with previous: [RenderedChartPoint], current: [RenderedChartPoint]
    ) -> Bool {
        var previousIndex = 0
        var currentIndex = 0
        var sharesSample = false
        while previousIndex < previous.count, currentIndex < current.count {
            let old = previous[previousIndex]
            let new = current[currentIndex]
            if old.date < new.date {
                previousIndex += 1
            } else if new.date < old.date {
                currentIndex += 1
            } else {
                guard old.value == new.value, old.segmentKey == new.segmentKey else { return false }
                sharesSample = true
                previousIndex += 1
                currentIndex += 1
            }
        }
        return sharesSample
    }

    private var resolvedTint: NSColor {
        let appearance = NSAppearance(named: colorScheme == .dark ? .darkAqua : .aqua)!
        var resolved = NSColor(tint)
        appearance.performAsCurrentDrawingAppearance {
            resolved = resolved.usingColorSpace(.sRGB) ?? resolved
        }
        return resolved
    }
}
