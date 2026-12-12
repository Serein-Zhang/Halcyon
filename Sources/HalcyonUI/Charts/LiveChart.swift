import HalcyonCore
import SwiftUI

private struct ChartInput: Equatable {
    let series: [LiveChartSeries]
    let domain: ClosedRange<Date>
    let scale: LiveChartScale
    let threshold: Double?
    let interval: TimeInterval
    let fitsDataSpan: Bool
}

private struct ChartSnapshotKey: Equatable {
    let input: ChartInput
    let colorScheme: ColorScheme
    let themeID: AppThemeID
}

private struct ChartSnapshot {
    let lines: [RenderedChartSeries]
    let domain: ClosedRange<Date>
    let scale: LiveChartScale
    let axis: YAxisDomainState
    let threshold: Double?
}

/// Sampling builds one linear-time snapshot. Hover never rebuilds or animates the paths, and a
/// hidden surface retains its last snapshot until it becomes visible again.
package struct LiveChart: View {
    let title: String
    let series: [LiveChartSeries]
    let domain: ClosedRange<Date>
    let format: (Double) -> String
    let axisFormat: ((Double) -> String)?
    let scale: LiveChartScale
    let threshold: Double?
    let thresholdLabel: String
    let thresholdColor: Color
    let height: CGFloat
    let startLabel: String?
    let fitsDataSpan: Bool
    let showsTitle: Bool

    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.halcyonTheme) private var halcyonTheme

    @Environment(\.readingInterval) private var readingInterval
    @Environment(\.surfaceIsActive) private var surfaceIsActive
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.chartRendersFinalSample) private var rendersFinalSample
    @State private var hoverX: CGFloat?
    @State private var hoverDate: Date?
    @State private var snapshotCache = LiveSnapshotCache<ChartSnapshotKey, ChartSnapshot>()

    package init(
        title: String, series: [LiveChartSeries], domain: ClosedRange<Date>,
        format: @escaping (Double) -> String, axisFormat: ((Double) -> String)? = nil,
        scale: LiveChartScale = .automatic(minimumSpan: 1), threshold: Double? = nil,
        height: CGFloat = 200, startLabel: String? = nil,
        fitsDataSpan: Bool = false, showsTitle: Bool = true,
        thresholdLabel: String = String(localized: "阈值"),
        thresholdColor: Color = DesignTokens.Colors.statusAttention
    ) {
        precondition(series.count <= 3, "LiveChart supports at most three data series")
        self.title = title
        self.series = series
        self.domain = domain
        self.format = format
        self.axisFormat = axisFormat
        self.scale = scale
        self.threshold = threshold.flatMap { $0.isFinite ? $0 : nil }
        self.thresholdLabel = thresholdLabel
        self.thresholdColor = thresholdColor
        self.height = height
        self.startLabel = startLabel
        self.fitsDataSpan = fitsDataSpan
        self.showsTitle = showsTitle
    }

    package var body: some View {
        let input = ChartInput(
            series: series, domain: domain, scale: scale, threshold: threshold,
            interval: readingInterval, fitsDataSpan: fitsDataSpan)
        let key = ChartSnapshotKey(input: input, colorScheme: colorScheme, themeID: halcyonTheme.id)
        let displayed = snapshotCache.value(for: key, active: surfaceIsActive) { previous in
            let previousAxis = previous.flatMap { snapshot in
                snapshot.scale == scale && snapshot.lines.contains(where: { !$0.points.isEmpty })
                    ? snapshot.axis : nil
            }
            return makeSnapshot(previous: previousAxis)
        }
        VStack(alignment: .leading, spacing: DesignTokens.Spacing.x2) {
            header(displayed)
            if displayed.lines.allSatisfy({ $0.points.isEmpty }) {
                Text(String(localized: "暂无数据"))
                    .font(DesignTokens.TypeSize.bodyFont)
                    .foregroundStyle(DesignTokens.Colors.textSecondary)
                    .frame(maxWidth: .infinity, minHeight: height)
            } else {
                chart(displayed)
                    .frame(height: height)
            }
        }
        .accessibilityElement(children: .contain)
        .accessibilityLabel(title)
        .accessibilityValue(String(localized: "曲线比读数晚一个采样周期"))
        .help(String(localized: "曲线比读数晚一个采样周期"))
        .onChange(of: surfaceIsActive) { _ in
            hoverDate = nil
            hoverX = nil
        }
    }

    @ViewBuilder private func header(_ displayed: ChartSnapshot) -> some View {
        if showsTitle {
            ViewThatFits(in: .horizontal) {
                HStack(alignment: .firstTextBaseline, spacing: 12) {
                    chartTitle
                    Spacer(minLength: 4)
                    legend(displayed)
                }
                VStack(alignment: .leading, spacing: 8) {
                    chartTitle
                    ViewThatFits(in: .horizontal) {
                        HStack(spacing: 12) { legend(displayed) }
                        VStack(alignment: .leading, spacing: 4) { legend(displayed) }
                    }
                }
            }
        } else {
            HStack(spacing: 12) { legend(displayed) }
        }
    }

    private var chartTitle: some View {
        Text(title).font(DesignTokens.TypeSize.cardTitleFont)
            .foregroundStyle(DesignTokens.Colors.textSecondary)
    }

    @ViewBuilder private func legend(_ displayed: ChartSnapshot) -> some View {
        ForEach(displayed.lines) { line in
            let color = seriesColor(for: line)
            HStack(spacing: 4) {
                if line.dashed {
                    Path { path in
                        path.move(to: .zero)
                        path.addLine(to: CGPoint(x: 14, y: 0))
                    }
                    .stroke(color, style: StrokeStyle(lineWidth: 1.75, dash: [3, 2]))
                    .frame(width: 14, height: 2).accessibilityHidden(true)
                } else {
                    Circle().fill(color).frame(width: 6, height: 6).accessibilityHidden(true)
                }
                Text(line.name).foregroundStyle(DesignTokens.Colors.textSecondary)
                let value = line.latestValue
                Text(line.legendValueText(format: format))
                    .monospacedDigit()
                    .foregroundStyle(value == nil ? DesignTokens.Colors.textTertiary : DesignTokens.Colors.textPrimary)
                    .accessibilityLabel(Text(verbatim: DesignReadout.spokenValue(value.map(format))))
            }
            .font(DesignTokens.TypeSize.metadataFont)
            .fixedSize(horizontal: true, vertical: false)
        }
        if let threshold = displayed.threshold {
            HStack(spacing: 4) {
                Path { path in
                    path.move(to: .zero)
                    path.addLine(to: CGPoint(x: 14, y: 0))
                }
                .stroke(thresholdColor.opacity(0.5),
                        style: StrokeStyle(lineWidth: 1, dash: [4, 4]))
                .frame(width: 14, height: 2).accessibilityHidden(true)
                Text(verbatim: thresholdLabel).foregroundStyle(DesignTokens.Colors.textSecondary)
                Text(format(threshold)).monospacedDigit().foregroundStyle(DesignTokens.Colors.textPrimary)
            }
            .font(DesignTokens.TypeSize.metadataFont)
            .fixedSize(horizontal: true, vertical: false)
        }
    }

    private func chart(_ displayed: ChartSnapshot) -> some View {
        let ticks = YAxisDomainCalculator.ticks(for: displayed.axis.range, scale: displayed.scale)
        let yLower = min(displayed.axis.range.lowerBound, ticks.first ?? displayed.axis.range.lowerBound)
        let yUpper = max(displayed.axis.range.upperBound, ticks.last ?? displayed.axis.range.upperBound)
        let range = yLower...yUpper
        return HStack(alignment: .top, spacing: 8) {
            VStack(spacing: 4) {
                GeometryReader { geometry in
                    let plot = CGRect(origin: .zero, size: geometry.size)
                    ZStack(alignment: .topLeading) {
                        Path { path in
                            for tick in ticks {
                                let y = plotY(tick, range: range, height: plot.height)
                                path.move(to: CGPoint(x: 0, y: y))
                                path.addLine(to: CGPoint(x: plot.width, y: y))
                            }
                        }
                        .stroke(DesignTokens.Colors.hairline, lineWidth: 0.5)
                        if let threshold = displayed.threshold {
                            Path { path in
                                let y = plotY(threshold, range: range, height: plot.height)
                                path.move(to: CGPoint(x: 0, y: y))
                                path.addLine(to: CGPoint(x: plot.width, y: y))
                            }
                            .stroke(thresholdColor.opacity(0.5),
                                    style: StrokeStyle(lineWidth: 1, dash: [4, 4]))
                        }
                        ChartPlaybackSurface(
                            lines: displayed.lines.map { line in
                                ChartPlaybackLine(
                                    id: line.id, samples: line.points.map {
                                        .init(time: $0.date.timeIntervalSinceReferenceDate,
                                              value: $0.value, segment: $0.segmentKey)
                                    }, color: NSColor(seriesColor(for: line)), dashed: line.dashed,
                                    coloring: line.coloring)
                            }, domain: displayed.domain, range: range, interval: readingInterval,
                            active: surfaceIsActive, reduceMotion: reduceMotion,
                            finalSample: rendersFinalSample, fitsDataSpan: fitsDataSpan,
                            lineWidth: 1.75, scanX: hoverX,
                            scanColor: NSColor(DesignTokens.Colors.textTertiary.opacity(0.75)),
                            onHover: { x, date in hoverX = x; hoverDate = date })
                        if let hoverDate, let hoverX {
                            let width = min(220, max((plot.width - 32) * 0.48, 1))
                            let labelHeight = min(plot.height, CGFloat(displayed.lines.count + 1) * 18
                                + DesignTokens.Spacing.x4)
                            let endpoints = displayed.lines.compactMap { line -> CGPoint? in
                                guard let point = line.points.last else { return nil }
                                return CGPoint(x: plot.maxX - 6,
                                               y: plotY(point.value, range: range, height: plot.height))
                            }
                            let labelFrame = ChartTooltipLayout.frame(
                                plot: plot, scanX: hoverX,
                                size: CGSize(width: width, height: labelHeight), endpoints: endpoints)
                            let shape = RoundedRectangle(
                                cornerRadius: DesignTokens.Corner.control, style: .continuous)
                            hoverTooltip(at: hoverDate, displayed: displayed)
                                .frame(
                                    width: labelFrame.width, height: labelFrame.height,
                                    alignment: .topLeading)
                                .clipShape(shape)
                                .background(DesignTokens.Colors.floatingSurface, in: shape)
                                .overlay { shape.strokeBorder(DesignTokens.Colors.hairline, lineWidth: 1) }
                                .shadow(color: DesignTokens.Colors.floatingShadow, radius: 12, y: 5)
                                .position(x: labelFrame.midX, y: labelFrame.midY)
                                .allowsHitTesting(false)
                        }
                    }
                }
                xAxisLabels(displayed)
            }
            VStack(spacing: 4) {
                // Hidden copies reserve the widest caller-formatted label without a guessed gutter.
                VStack {
                    ForEach(ticks, id: \.self) { number in
                        Text(verbatim: ChartAxisLabel.compact(axisFormat?(number) ?? format(number)))
                    }
                }
                .hidden()
                .frame(maxHeight: .infinity)
                .overlay {
                    GeometryReader { geometry in
                        ForEach(ticks, id: \.self) { number in
                            Text(verbatim: ChartAxisLabel.compact(axisFormat?(number) ?? format(number)))
                                .fixedSize()
                                .position(x: geometry.size.width / 2,
                                          y: plotY(number, range: range, height: geometry.size.height))
                        }
                        .animation(
                            surfaceIsActive && !reduceMotion ? DesignTokens.Motion.standard : nil,
                            value: displayed.axis.range)
                    }
                }
                // Match the time labels' single-line height before collapsing the gutter's width.
                xAxisLabels(displayed)
                    .fixedSize(horizontal: true, vertical: true)
                    .hidden()
                    .frame(width: 0)
            }
            .font(DesignTokens.TypeSize.metadataFont)
            .monospacedDigit()
            .foregroundStyle(DesignTokens.Colors.textTertiary)
        }
        .transaction { $0.animation = nil }
    }

    private func xAxisLabels(_ displayed: ChartSnapshot) -> some View {
        HStack {
            Text(
                displayed.domain.lowerBound != domain.lowerBound
                    ? ChartTimeDomain.startLabel(for: displayed.domain)
                    : startLabel ?? String(localized: "起点"))
            Spacer(minLength: 8)
            Text(String(localized: "现在"))
        }
        .font(DesignTokens.TypeSize.metadataFont)
        .foregroundStyle(DesignTokens.Colors.textTertiary)
        .fixedSize(horizontal: false, vertical: true)
    }
    private func plotY(_ value: Double, range: ClosedRange<Double>, height: CGFloat) -> CGFloat {
        6 + (range.upperBound - value) / max(1e-12, range.upperBound - range.lowerBound) * max(0, height - 12)
    }

    private func hoverTooltip(at date: Date, displayed: ChartSnapshot) -> some View {
        VStack(alignment: .leading, spacing: DesignTokens.Spacing.x1) {
            Text((displayed.lines.compactMap { ChartHoverSample.nearest(in: $0.points, to: date, interval: readingInterval) }
                .min { abs($0.date.timeIntervalSince(date)) < abs($1.date.timeIntervalSince(date)) }?.date ?? date)
                .formatted(.dateTime.hour().minute().second()))
                .foregroundStyle(DesignTokens.Colors.textSecondary)
            ForEach(displayed.lines) { line in
                let sample = ChartHoverSample.nearest(in: line.points, to: date, interval: readingInterval)
                HStack(alignment: .firstTextBaseline, spacing: DesignTokens.Spacing.x1) {
                    Circle().fill(seriesColor(for: line)).frame(width: 6, height: 6)
                    Text(line.name)
                    Spacer(minLength: DesignTokens.Spacing.x1)
                    Text(sample.map { format($0.value) } ?? String(localized: "—"))
                        .monospacedDigit().fixedSize()
                        .foregroundStyle(sample == nil ? DesignTokens.Colors.textTertiary : DesignTokens.Colors.textPrimary)
                }
                .foregroundStyle(DesignTokens.Colors.textPrimary)
            }
        }
        .font(DesignTokens.TypeSize.metadataFont)
        .padding(DesignTokens.Spacing.x2)
    }

    private func seriesColor(for line: RenderedChartSeries) -> Color {
        // Sampling snapshots freeze geometry, never appearance. Even inactive charts must use
        // the current parent's scheme-specific palette rather than the cached one.
        let appearance = NSAppearance(named: colorScheme == .dark ? .darkAqua : .aqua)!
        if let coloring = line.coloring, let value = line.points.last?.value {
            return Color(nsColor: coloring.resolvedColor(at: value, appearance: appearance))
        }
        let current = series.first { $0.id == line.id }?.color ?? line.color
        var resolved = NSColor(current)
        appearance.performAsCurrentDrawingAppearance {
            resolved = resolved.usingColorSpace(.sRGB) ?? resolved
        }
        return Color(nsColor: resolved)
    }

    private func makeSnapshot(previous: YAxisDomainState?) -> ChartSnapshot {
        let lines = RenderedChartSeries.prepare(series, domain: domain)
        var low = Double.infinity
        var high = -Double.infinity
        for line in lines {
            for point in line.points where domain.contains(point.date) {
                low = min(low, point.value)
                high = max(high, point.value)
            }
        }
        return ChartSnapshot(
            lines: lines,
            domain: ChartTimeDomain.fitted(
                domain,
                firstSample: fitsDataSpan
                    ? lines.lazy.compactMap { $0.firstSample(in: domain) }.min()
                    : nil,
                enabled: fitsDataSpan),
            scale: scale,
            axis: YAxisDomainCalculator.update(
                values: [low, high], now: domain.upperBound, previous: previous,
                scale: scale, threshold: threshold),
            threshold: YAxisDomainCalculator.visibleThreshold(threshold, low: low, high: high, scale: scale))
    }

}

