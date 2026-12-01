import HalcyonCore
import SwiftUI

private struct SparklineInput: Equatable {
    let points: [SeriesPoint]
    let domain: ClosedRange<Date>
    let minimumSpan: Double
    let fitsDataSpan: Bool
    let scale: LiveChartScale?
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
        scale: LiveChartScale? = nil
    ) {
        self.points = points
        self.domain = domain
        self.tint = tint
        self.minimumSpan = minimumSpan
        self.lineWidth = lineWidth
        self.fitsDataSpan = fitsDataSpan
        self.scale = scale
    }

    package var body: some View {
        let input = SparklineInput(
            points: points, domain: domain, minimumSpan: minimumSpan,
            fitsDataSpan: fitsDataSpan, scale: scale)
        let key = SparklineSnapshotKey(input: input, colorScheme: colorScheme, themeID: halcyonTheme.id)
        let displayed = snapshotCache.value(for: key, active: surfaceIsActive) { previous in
            makeSnapshot(previous: previous?.scale == scale ? previous?.axis : nil)
        }
        ChartPlaybackSurface(
            lines: [ChartPlaybackLine(
                id: "sparkline", samples: displayed.points.map {
                    .init(time: $0.date.timeIntervalSinceReferenceDate,
                          value: $0.value, segment: $0.segmentKey)
                }, color: resolvedTint, dashed: false)],
            domain: displayed.domain, range: displayed.range,
            interval: readingInterval, active: surfaceIsActive,
            reduceMotion: reduceMotion, finalSample: rendersFinalSample,
            fitsDataSpan: fitsDataSpan, lineWidth: lineWidth)
        .accessibilityHidden(true)
    }

    private func makeSnapshot(previous: YAxisDomainState?) -> SparklineSnapshot {
        let line = RenderedChartSeries.prepare(
            [.init(id: "sparkline", name: "", color: tint, points: points)],
            domain: domain)[0]
        var low = Double.infinity
        var high = -Double.infinity
        for point in line.points {
            low = min(low, point.value)
            high = max(high, point.value)
        }
        if !low.isFinite { low = 0; high = 1 } // Empty domain only; never emitted as a data value.
        let span = max(minimumSpan.isFinite ? minimumSpan : 0, high - low, 1e-9)
        let middle = low / 2 + high / 2
        let axis = scale.map {
            YAxisDomainCalculator.update(
                values: [low, high], now: domain.upperBound,
                previous: previous, scale: $0)
        }
        return SparklineSnapshot(
            points: line.points,
            domain: ChartTimeDomain.fitted(domain, firstSample: line.points.first?.date, enabled: fitsDataSpan),
            range: axis?.range ?? ((middle - span / 2)...(middle + span / 2)),
            scale: scale, axis: axis)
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
