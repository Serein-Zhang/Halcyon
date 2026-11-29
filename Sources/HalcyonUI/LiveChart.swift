import HalcyonCore
import SwiftUI

package enum LiveChartScale: Equatable, Sendable {
    case percentage
    case automatic(minimumSpan: Double, floor: Double? = nil)
}

/// Serializable state for the pure y-domain updater. Pending shrink contains the envelope of
/// continuously eligible smaller ranges, so ordinary sample jitter does not restart its clock.
package struct YAxisDomainState: Equatable, Sendable {
    package let range: ClosedRange<Double>
    package let shrinkRange: ClosedRange<Double>?
    package let shrinkStartedAt: Date?

    package init(
        range: ClosedRange<Double>, shrinkRange: ClosedRange<Double>? = nil,
        shrinkStartedAt: Date? = nil
    ) {
        self.range = range
        self.shrinkRange = shrinkRange
        self.shrinkStartedAt = shrinkStartedAt
    }
}

/// Pure, deterministic axis range calculation. Percentages are fixed; other units expand as soon
/// as needed and shrink only after a >20% reduction has remained eligible for 30 seconds.
package enum YAxisDomainCalculator {
    package static let shrinkDelay: TimeInterval = 30
    package static let minimumShrinkFraction = 0.20
    package static let maximumTickCount = 4

    /// Only nearby warning thresholds belong in the local data domain. Do not flatten a cool,
    /// stable series merely to display a distant upper warning limit.
    package static func visibleThreshold(
        _ threshold: Double?, low: Double, high: Double, scale: LiveChartScale
    ) -> Double? {
        guard let threshold, threshold.isFinite, low.isFinite, high.isFinite, low <= high else { return nil }
        let minimumSpan: Double
        switch scale {
        case .percentage:
            guard (0...100).contains(threshold) else { return nil }
            minimumSpan = 0
        case .automatic(let requested, _):
            minimumSpan = requested.isFinite ? max(requested, 0) : 0
        }
        return threshold - high <= max((high - low) * 0.5, minimumSpan) ? threshold : nil
    }

    package static func update(
        values: [Double], now: Date, previous: YAxisDomainState? = nil,
        scale: LiveChartScale, threshold: Double? = nil
    ) -> YAxisDomainState {
        if case .percentage = scale {
            return YAxisDomainState(range: 0...100)
        }

        guard case .automatic(let requestedMinimumSpan, let floor) = scale else {
            return YAxisDomainState(range: previous?.range ?? 0...1)
        }
        let minimumSpan = requestedMinimumSpan.isFinite ? max(requestedMinimumSpan, 0) : 0
        var low = Double.infinity
        var high = -Double.infinity
        for value in values where value.isFinite {
            low = min(low, value)
            high = max(high, value)
        }
        if let threshold = visibleThreshold(threshold, low: low, high: high, scale: scale) {
            low = min(low, threshold)
            high = max(high, threshold)
        }
        guard low.isFinite, high.isFinite else {
            return previous ?? YAxisDomainState(range: 0...max(minimumSpan, 1))
        }
        let candidate = niceRange(low: low, high: high, minimumSpan: minimumSpan, floor: floor)
        guard let previous else { return YAxisDomainState(range: candidate) }

        let expandsLower = candidate.lowerBound < previous.range.lowerBound
        let expandsUpper = candidate.upperBound > previous.range.upperBound
        if expandsLower || expandsUpper {
            let expandedLower = min(candidate.lowerBound, previous.range.lowerBound)
            let expandedUpper = max(candidate.upperBound, previous.range.upperBound)
            return YAxisDomainState(range: expandedLower...expandedUpper)
        }

        let previousSpan = previous.range.upperBound - previous.range.lowerBound
        let candidateSpan = candidate.upperBound - candidate.lowerBound
        guard previousSpan.isFinite, previousSpan > 0,
            candidateSpan < previousSpan * (1 - minimumShrinkFraction)
        else {
            return YAxisDomainState(range: previous.range)
        }

        // Jitter between two eligible nice ranges must not restart the 30-second clock.
        // Retain the union so the eventual shrink still contains every intervening sample.
        let pending: ClosedRange<Double>
        let startedAt: Date
        if let existing = previous.shrinkRange, let start = previous.shrinkStartedAt,
            now >= start
        {
            pending = min(existing.lowerBound, candidate.lowerBound)...max(existing.upperBound, candidate.upperBound)
            startedAt = start
        } else {
            pending = candidate
            startedAt = now
        }
        guard pending.upperBound - pending.lowerBound < previousSpan * (1 - minimumShrinkFraction) else {
            return YAxisDomainState(range: previous.range, shrinkRange: candidate, shrinkStartedAt: now)
        }
        guard now.timeIntervalSince(startedAt) >= shrinkDelay else {
            return YAxisDomainState(
                range: previous.range, shrinkRange: pending, shrinkStartedAt: startedAt)
        }
        return YAxisDomainState(range: pending)
    }

    package static func ticks(
        for range: ClosedRange<Double>, maximumCount: Int = maximumTickCount
    ) -> [Double] {
        guard range.lowerBound.isFinite, range.upperBound.isFinite, maximumCount > 0 else { return [] }
        if maximumCount == 1 { return [range.lowerBound] }
        // A collapsed domain still needs a visible axis. At the representable limits only one
        // neighbouring value is finite; the chart expands its domain to include these ticks.
        guard range.lowerBound < range.upperBound else {
            let value = range.lowerBound
            return value.nextUp.isFinite ? [value, value.nextUp] : [value.nextDown, value]
        }
        let span = range.upperBound - range.lowerBound
        // Subtraction can overflow even when both bounds are finite. In that case (or when
        // decimal steps underflow), the two finite endpoints remain a valid axis.
        let power = pow(10, floor(log10(span / Double(maximumCount - 1))))
        var twoTicks: [Double]?
        // Intermediate nice steps cover shifted ranges where a decade step yields five ticks
        // but the next step yields only two. Prefer 3–4; never discard a usable pair.
        for factor in [0.1, 0.2, 0.25, 0.5, 1, 1.5, 2, 2.5, 3, 4, 5, 7.5, 10] {
            let step = factor * power
            guard step.isFinite, step > 0 else { continue }
            let first = ceil(range.lowerBound / step)
            let last = floor(range.upperBound / step)
            let count = last - first + 1
            guard count >= 2, count <= Double(maximumCount) else { continue }
            let ticks = (0..<Int(count)).map { (first + Double($0)) * step }
            guard ticks.allSatisfy({ $0.isFinite && range.contains($0) }),
                zip(ticks, ticks.dropFirst()).allSatisfy({ $0 < $1 })
            else { continue }
            if ticks.count >= min(3, maximumCount) { return ticks }
            twoTicks = ticks
        }
        return twoTicks ?? [range.lowerBound, range.upperBound]
    }

    private static func niceRange(
        low: Double, high: Double, minimumSpan: Double, floor minimumBound: Double?
    ) -> ClosedRange<Double> {
        let rawSpan = max(high - low, minimumSpan)
        let span = rawSpan > 0 ? rawSpan : max(minimumSpan, 1)
        let padding = max(span * 0.08, minimumSpan * 0.05)
        let finiteFloor = minimumBound.flatMap { $0.isFinite ? $0 : nil }
        let rawLower = max(low - padding, finiteFloor ?? -.infinity)
        let rawUpper = max(high + padding, rawLower + max(minimumSpan, 1e-9))
        let step = niceStep((rawUpper - rawLower) / Double(maximumTickCount - 1))
        let lower = max(finiteFloor ?? -.infinity, Foundation.floor(rawLower / step) * step)
        let upper = max(ceil(rawUpper / step) * step, lower + step)
        return lower...upper
    }

    private static func niceStep(_ raw: Double) -> Double {
        guard raw.isFinite, raw > 0 else { return 1 }
        let power = pow(10, floor(log10(raw)))
        let normalized = raw / power
        let step: Double
        if normalized <= 1 { step = 1 }
        else if normalized <= 2 { step = 2 }
        else if normalized <= 5 { step = 5 }
        else { step = 10 }
        return step * power
    }
}

/// Shared by full charts and sparklines; gaps and invalid samples never set the fitted origin.
enum ChartTimeDomain {
    static func fitted(
        _ window: ClosedRange<Date>, firstSample: Date?, enabled: Bool
    ) -> ClosedRange<Date> {
        guard enabled, let firstSample, firstSample > window.lowerBound,
            firstSample < window.upperBound else { return window }
        return firstSample...window.upperBound
    }

    static func startLabel(for domain: ClosedRange<Date>) -> String {
        let formatter = DateComponentsFormatter()
        let duration = domain.upperBound.timeIntervalSince(domain.lowerBound)
        formatter.allowedUnits = duration >= 3_600 ? [.hour, .minute] : duration >= 60 ? [.minute] : [.second]
        formatter.unitsStyle = .short
        formatter.maximumUnitCount = 1
        return "−" + (formatter.string(from: duration) ?? "")
    }
}

enum ChartAxisLabel {
    static func compact(_ formatted: String) -> String {
        // Keep caller-selected units and locale; strip only an all-zero decimal fraction.
        let separator = NSLocale.current.decimalSeparator ?? "."
        return formatted.replacingOccurrences(
            of: NSRegularExpression.escapedPattern(for: separator) + "0+(?![0-9])",
            with: "", options: .regularExpression)
    }
}

package struct LiveChartSeries: Identifiable, Equatable {
    package let id: String
    package let name: String
    package let color: Color
    package let points: [SeriesPoint]
    package let dashed: Bool

    package init(id: String, name: String, color: Color, points: [SeriesPoint], dashed: Bool = false) {
        self.id = id
        self.name = name
        self.color = color
        self.points = points
        self.dashed = dashed
    }
}

struct RenderedChartPoint: Identifiable {
    var id: Date { date }
    let date: Date
    let value: Double
    let segmentKey: String
}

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

/// Pure overlay placement: bounded to the plot, clear of endpoint halos whenever a corner fits.
enum ChartTooltipLayout {
    static func frame(plot: CGRect, scanX: CGFloat, size: CGSize, endpoints: [CGPoint]) -> CGRect {
        let width = min(size.width, plot.width)
        let height = min(size.height, plot.height)
        let left = plot.minX + min(8, max(0, (plot.width - width) / 2))
        let right = plot.maxX - width - min(16, max(0, (plot.width - width) / 2))
        let first = scanX > plot.midX ? left : right
        let second = scanX > plot.midX ? right : left
        var best = CGRect(x: first, y: plot.minY, width: width, height: height)
        var bestScore = Int.max
        for x in [first, second] {
            for y in [plot.minY, plot.maxY - height] {
                let candidate = CGRect(x: x, y: y, width: width, height: height)
                let score = endpoints.reduce(0) { count, point in
                    count + (candidate.insetBy(dx: -7, dy: -7).contains(point) ? 1 : 0)
                }
                if score < bestScore { best = candidate; bestScore = score }
                if score == 0 { return candidate }
            }
        }
        return best
    }
}

private struct ChartInput: Equatable {
    let series: [LiveChartSeries]
    let domain: ClosedRange<Date>
    let scale: LiveChartScale
    let threshold: Double?
    let interval: TimeInterval
    let fitsDataSpan: Bool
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
    @State private var snapshot: ChartSnapshot?

    package init(
        title: String, series: [LiveChartSeries], domain: ClosedRange<Date>,
        format: @escaping (Double) -> String, axisFormat: ((Double) -> String)? = nil,
        scale: LiveChartScale = .automatic(minimumSpan: 1), threshold: Double? = nil,
        height: CGFloat = 200, startLabel: String? = nil,
        fitsDataSpan: Bool = false, showsTitle: Bool = true
    ) {
        precondition(series.count <= 3, "LiveChart supports at most three data series")
        self.title = title
        self.series = series
        self.domain = domain
        self.format = format
        self.axisFormat = axisFormat
        self.scale = scale
        self.threshold = threshold.flatMap { $0.isFinite ? $0 : nil }
        self.height = height
        self.startLabel = startLabel
        self.fitsDataSpan = fitsDataSpan
        self.showsTitle = showsTitle
    }

    package var body: some View {
        let displayed = snapshot ?? makeSnapshot(previous: nil)
        let input = ChartInput(
            series: series, domain: domain, scale: scale, threshold: threshold,
            interval: readingInterval, fitsDataSpan: fitsDataSpan)
        VStack(alignment: .leading, spacing: DesignTokens.Spacing.x2) {
            header(displayed)
            if displayed.lines.allSatisfy({ $0.points.isEmpty }) {
                Text(String(localized: "暂无数据"))
                    .font(DesignTokens.TypeSize.bodyFont)
                    .foregroundStyle(DesignTokens.Colors.textSecondary)
                    .frame(maxWidth: .infinity, minHeight: height)
            } else {
                VStack(spacing: 4) {
                    chart(displayed)
                    HStack {
                        Text(displayed.domain.lowerBound != domain.lowerBound
                             ? ChartTimeDomain.startLabel(for: displayed.domain)
                             : startLabel ?? String(localized: "起点"))
                        Spacer(minLength: 8)
                        Text(String(localized: "现在"))
                    }
                    .font(.system(size: 10, weight: .medium))
                    .foregroundStyle(DesignTokens.Colors.textTertiary)
                }
                .frame(height: height)
            }
        }
        .accessibilityElement(children: .contain)
        .accessibilityLabel(title)
        .accessibilityValue(String(localized: "曲线比读数晚一个采样周期"))
        .help(String(localized: "曲线比读数晚一个采样周期"))
        .onAppear { if snapshot == nil { snapshot = displayed } }
        .onChange(of: input) { _ in refresh() }
        .onChange(of: colorScheme) { _ in snapshot = makeSnapshot(previous: snapshot?.axis) }
        .onChange(of: halcyonTheme.id) { _ in snapshot = makeSnapshot(previous: snapshot?.axis) }
        .onChange(of: surfaceIsActive) { active in
            hoverDate = nil
            hoverX = nil
            if active { refresh() }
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
                Text(line.points.last.map { format($0.value) } ?? String(localized: "—"))
                    .monospacedDigit().foregroundStyle(DesignTokens.Colors.textPrimary)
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
                .stroke(DesignTokens.Colors.statusAttention.opacity(0.5),
                        style: StrokeStyle(lineWidth: 1, dash: [4, 4]))
                .frame(width: 14, height: 2).accessibilityHidden(true)
                Text(String(localized: "阈值")).foregroundStyle(DesignTokens.Colors.textSecondary)
                Text(format(threshold)).monospacedDigit().foregroundStyle(DesignTokens.Colors.textPrimary)
            }
            .font(DesignTokens.TypeSize.metadataFont)
            .fixedSize(horizontal: true, vertical: false)
        }
    }

    private func chart(_ displayed: ChartSnapshot) -> some View {
        let ticks = YAxisDomainCalculator.ticks(for: displayed.axis.range)
        let yLower = min(displayed.axis.range.lowerBound, ticks.first ?? displayed.axis.range.lowerBound)
        let yUpper = max(displayed.axis.range.upperBound, ticks.last ?? displayed.axis.range.upperBound)
        let range = yLower...yUpper
        return HStack(spacing: 8) {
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
                        .stroke(DesignTokens.Colors.statusAttention.opacity(0.5),
                                style: StrokeStyle(lineWidth: 1, dash: [4, 4]))
                    }
                    ChartPlaybackSurface(
                        lines: displayed.lines.map { line in
                            ChartPlaybackLine(
                                id: line.id, samples: line.points.map {
                                    .init(time: $0.date.timeIntervalSinceReferenceDate,
                                          value: $0.value, segment: $0.segmentKey)
                                }, color: NSColor(seriesColor(for: line)), dashed: line.dashed)
                        }, domain: displayed.domain, range: range, interval: readingInterval,
                        active: surfaceIsActive, reduceMotion: reduceMotion,
                        finalSample: rendersFinalSample, fitsDataSpan: fitsDataSpan,
                        lineWidth: 1.75, scanX: hoverX,
                        scanColor: NSColor(DesignTokens.Colors.textTertiary.opacity(0.75)),
                        onHover: { x, date in hoverX = x; hoverDate = date })
                    if let hoverDate, let hoverX {
                        let width = min(220, max((plot.width - 32) * 0.48, 1))
                        let labelHeight = min(plot.height, CGFloat(displayed.lines.count + 1) * 18 + 16)
                        let endpoints = displayed.lines.compactMap { line -> CGPoint? in
                            guard let point = line.points.last else { return nil }
                            return CGPoint(x: plot.maxX - 6,
                                           y: plotY(point.value, range: range, height: plot.height))
                        }
                        let labelFrame = ChartTooltipLayout.frame(
                            plot: plot, scanX: hoverX,
                            size: CGSize(width: width, height: labelHeight), endpoints: endpoints)
                        hoverTooltip(at: hoverDate, displayed: displayed)
                            .frame(width: labelFrame.width, height: labelFrame.height, alignment: .topLeading)
                            .clipped()
                            .position(x: labelFrame.midX, y: labelFrame.midY)
                            .allowsHitTesting(false)
                    }
                }
            }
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
                    .animation(surfaceIsActive && !reduceMotion ? DesignTokens.Motion.standard : nil,
                               value: displayed.axis.range)
                }
            }
            .font(.system(size: 11, weight: .medium))
            .monospacedDigit()
            .foregroundStyle(DesignTokens.Colors.textTertiary)
        }
        .transaction { $0.animation = nil }
    }

    private func plotY(_ value: Double, range: ClosedRange<Double>, height: CGFloat) -> CGFloat {
        6 + (range.upperBound - value) / max(1e-12, range.upperBound - range.lowerBound) * max(0, height - 12)
    }

    private func hoverTooltip(at date: Date, displayed: ChartSnapshot) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            Text((displayed.lines.compactMap { ChartHoverSample.nearest(in: $0.points, to: date, interval: readingInterval) }
                .min { abs($0.date.timeIntervalSince(date)) < abs($1.date.timeIntervalSince(date)) }?.date ?? date)
                .formatted(.dateTime.hour().minute().second()))
                .foregroundStyle(DesignTokens.Colors.textSecondary)
            ForEach(displayed.lines) { line in
                HStack(alignment: .firstTextBaseline, spacing: 5) {
                    Circle().fill(seriesColor(for: line)).frame(width: 5, height: 5)
                    Text(line.name)
                    Spacer(minLength: 4)
                    Text(ChartHoverSample.nearest(in: line.points, to: date, interval: readingInterval)
                        .map { format($0.value) } ?? String(localized: "—"))
                        .monospacedDigit().fixedSize()
                }
                .foregroundStyle(DesignTokens.Colors.textPrimary)
            }
        }
        .font(DesignTokens.TypeSize.metadataFont)
        .padding(8)
        .background(DesignTokens.Colors.surfaceRaised,
                    in: RoundedRectangle(cornerRadius: DesignTokens.Corner.control))
    }

    private func seriesColor(for line: RenderedChartSeries) -> Color {
        // Sampling snapshots freeze geometry, never appearance. Even inactive charts must use
        // the current parent's scheme-specific temperature color rather than the cached palette.
        let current = series.first { $0.id == line.id }?.color ?? line.color
        let appearance = NSAppearance(named: colorScheme == .dark ? .darkAqua : .aqua)!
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
            for point in line.points {
                low = min(low, point.value)
                high = max(high, point.value)
            }
        }
        return ChartSnapshot(
            lines: lines,
            domain: ChartTimeDomain.fitted(
                domain, firstSample: fitsDataSpan ? lines.lazy.compactMap { $0.points.first?.date }.min() : nil,
                enabled: fitsDataSpan),
            scale: scale,
            axis: YAxisDomainCalculator.update(
                values: [low, high], now: domain.upperBound, previous: previous,
                scale: scale, threshold: threshold),
            threshold: YAxisDomainCalculator.visibleThreshold(threshold, low: low, high: high, scale: scale))
    }

    private func refresh() {
        guard surfaceIsActive else { return }
        snapshot = makeSnapshot(previous: snapshot?.scale == scale ? snapshot?.axis : nil)
    }

}
