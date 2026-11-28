import Charts
import HalcyonCore
import SwiftUI

package enum LiveChartScale: Equatable, Sendable {
    case percentage
    case automatic(minimumSpan: Double, floor: Double? = nil)
}

/// Serializable state for the pure y-domain updater. Pending shrink is retained only while the
/// same smaller range remains eligible.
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
/// as needed and shrink only after the same >20% reduction has remained eligible for 30 seconds.
package enum YAxisDomainCalculator {
    package static let shrinkDelay: TimeInterval = 30
    package static let minimumShrinkFraction = 0.20
    package static let maximumTickCount = 4

    package static func update(
        values: [Double], now: Date, previous: YAxisDomainState? = nil,
        scale: LiveChartScale
    ) -> YAxisDomainState {
        if case .percentage = scale {
            return YAxisDomainState(range: 0...100)
        }

        guard case .automatic(let requestedMinimumSpan, let floor) = scale else {
            return YAxisDomainState(range: previous?.range ?? 0...1)
        }
        let minimumSpan = requestedMinimumSpan.isFinite ? max(requestedMinimumSpan, 0) : 0
        let finite = values.filter(\.isFinite)
        guard let low = finite.min(), let high = finite.max() else {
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

        let startedAt: Date
        if previous.shrinkRange == candidate, let existingStart = previous.shrinkStartedAt,
            now >= existingStart
        {
            startedAt = existingStart
        } else {
            startedAt = now
        }
        guard now.timeIntervalSince(startedAt) >= shrinkDelay else {
            return YAxisDomainState(
                range: previous.range, shrinkRange: candidate, shrinkStartedAt: startedAt)
        }
        return YAxisDomainState(range: candidate)
    }

    package static func ticks(
        for range: ClosedRange<Double>, maximumCount: Int = maximumTickCount
    ) -> [Double] {
        guard range.lowerBound.isFinite, range.upperBound.isFinite,
            range.upperBound > range.lowerBound, maximumCount > 0
        else { return [] }
        let step = niceStep((range.upperBound - range.lowerBound) / Double(max(maximumCount - 1, 1)))
        guard step.isFinite, step > 0 else { return [] }
        var value = ceil(range.lowerBound / step) * step
        var result: [Double] = []
        while value <= range.upperBound, result.count < maximumCount {
            result.append(value)
            value += step
        }
        return result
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

package struct LiveChartSeries: Identifiable {
    package let id: String
    package let name: String
    package let color: Color
    package let points: [SeriesPoint]

    package init(id: String, name: String, color: Color, points: [SeriesPoint]) {
        self.id = id
        self.name = name
        self.color = color
        self.points = points
    }
}

private struct RenderedChartPoint: Identifiable {
    let id: String
    let date: Date
    let value: Double
    let segmentKey: String
}

private struct RenderedChartSeries: Identifiable {
    let id: String
    let name: String
    let color: Color
    let points: [RenderedChartPoint]
}

/// Live, gap-aware Swift Charts view. Paths are never implicitly animated on sample append; only
/// the endpoint overlay receives a position transition while the surface is visible.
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

    @Environment(\.readingInterval) private var readingInterval
    @Environment(\.surfaceIsActive) private var surfaceIsActive
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var hoverDate: Date?
    @State private var yAxisState: YAxisDomainState?

    package init(
        title: String, series: [LiveChartSeries], domain: ClosedRange<Date>,
        format: @escaping (Double) -> String, axisFormat: ((Double) -> String)? = nil,
        scale: LiveChartScale = .automatic(minimumSpan: 1), threshold: Double? = nil,
        height: CGFloat = 200, startLabel: String? = nil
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
    }

    package var body: some View {
        VStack(alignment: .leading, spacing: DesignTokens.Spacing.x2) {
            header
            if renderedSeries.allSatisfy({ $0.points.isEmpty }) {
                Text(String(localized: "暂无数据"))
                    .font(DesignTokens.TypeSize.bodyFont)
                    .foregroundStyle(DesignTokens.Colors.textSecondary)
                    .frame(maxWidth: .infinity, minHeight: height)
            } else {
                chart
                    .frame(height: height)
                    .transaction { $0.animation = nil }
            }
        }
        .accessibilityElement(children: .contain)
        .accessibilityLabel(title)
        .onAppear(perform: updateYAxis)
        .onChange(of: domainInput) { _ in updateYAxis() }
        .onChange(of: domain) { _ in updateYAxis() }
        .onChange(of: surfaceIsActive) { active in
            if !active { hoverDate = nil }
        }
    }

    private var header: some View {
        HStack(alignment: .firstTextBaseline, spacing: DesignTokens.Spacing.x3) {
            Text(title)
                .font(DesignTokens.TypeSize.cardTitleFont)
                .foregroundStyle(DesignTokens.Colors.textSecondary)
            Spacer(minLength: 4)
            ForEach(renderedSeries) { line in
                HStack(spacing: DesignTokens.Spacing.x1) {
                    Circle().fill(line.color).frame(width: 6, height: 6)
                        .accessibilityHidden(true)
                    Text(line.name)
                        .font(DesignTokens.TypeSize.metadataFont)
                        .foregroundStyle(DesignTokens.Colors.textSecondary)
                    Text(legendValue(for: line))
                        .font(.system(size: 12, weight: .medium))
                        .monospacedDigit()
                        .foregroundStyle(DesignTokens.Colors.textPrimary)
                }
                .fixedSize()
            }
        }
    }

    private var chart: some View {
        let yState = yAxisState ?? YAxisDomainCalculator.update(
            values: axisValues, now: domain.upperBound, scale: scale)
        let ticks = YAxisDomainCalculator.ticks(for: yState.range)
        let lowerLabel = startLabel ?? String(localized: "起点")
        return Chart {
            ForEach(renderedSeries) { line in
                ForEach(line.points) { point in
                    AreaMark(
                        x: .value(String(localized: "时间"), point.date),
                        yStart: .value(String(localized: "下界"), yState.range.lowerBound),
                        yEnd: .value(title, point.value),
                        series: .value(String(localized: "系列"), point.segmentKey))
                        .interpolationMethod(.monotone)
                        .foregroundStyle(
                            LinearGradient(
                                colors: [line.color.opacity(0.22), line.color.opacity(0)],
                                startPoint: .top, endPoint: .bottom))
                    LineMark(
                        x: .value(String(localized: "时间"), point.date), y: .value(title, point.value),
                        series: .value(String(localized: "系列"), point.segmentKey))
                        .interpolationMethod(.monotone)
                        .foregroundStyle(line.color)
                        .lineStyle(StrokeStyle(lineWidth: 1.75, lineCap: .round, lineJoin: .round))
                }
            }
            if let threshold {
                RuleMark(y: .value(String(localized: "阈值"), threshold))
                    .foregroundStyle(DesignTokens.Colors.statusAttention.opacity(0.5))
                    .lineStyle(StrokeStyle(lineWidth: 1, dash: [4, 4]))
            }
            if let hoverDate {
                RuleMark(x: .value(String(localized: "时间"), hoverDate))
                    .foregroundStyle(DesignTokens.Colors.textTertiary.opacity(0.75))
                    .lineStyle(StrokeStyle(lineWidth: 1, dash: [3, 3]))
                    .annotation(position: .top, alignment: .leading, spacing: 8) {
                        hoverTooltip(at: hoverDate)
                    }
            }
        }
        .chartXScale(domain: domain)
        .chartYScale(domain: yState.range)
        .chartLegend(.hidden)
        .chartXAxis {
            AxisMarks(values: [domain.lowerBound, domain.upperBound]) { value in
                AxisValueLabel {
                    if let date = value.as(Date.self) {
                        Text(date == domain.lowerBound ? lowerLabel : String(localized: "现在"))
                            .font(.system(size: 10, weight: .medium))
                            .foregroundStyle(DesignTokens.Colors.textTertiary)
                    }
                }
            }
        }
        .chartYAxis {
            AxisMarks(position: .trailing, values: ticks) { value in
                AxisGridLine(stroke: StrokeStyle(lineWidth: 0.5))
                    .foregroundStyle(DesignTokens.Colors.hairline)
                if let number = value.as(Double.self) {
                    AxisValueLabel {
                        Text(verbatim: axisFormat?(number) ?? format(number))
                            .font(.system(size: 10, weight: .regular, design: .monospaced))
                            .foregroundStyle(DesignTokens.Colors.textTertiary)
                    }
                }
            }
        }
        .chartOverlay { proxy in
            GeometryReader { geometry in
                ZStack(alignment: .topLeading) {
                    if let frame = Self.plotFrame(proxy, in: geometry) {
                        endpointOverlay(proxy: proxy, plotFrame: frame)
                    }
                    Rectangle()
                        .fill(.clear)
                        .contentShape(Rectangle())
                        .onContinuousHover { phase in
                            guard surfaceIsActive else { return }
                            switch phase {
                            case .active(let location):
                                guard let frame = Self.plotFrame(proxy, in: geometry),
                                    frame.contains(CGPoint(x: location.x, y: location.y))
                                else {
                                    hoverDate = nil
                                    return
                                }
                                hoverDate = proxy.value(
                                    atX: location.x - frame.minX, as: Date.self)
                            case .ended:
                                hoverDate = nil
                            }
                        }
                }
            }
        }
    }

    private func endpointOverlay(proxy: ChartProxy, plotFrame: CGRect) -> some View {
        ZStack {
            ForEach(renderedSeries) { line in
                if let point = line.points.last,
                    let x = proxy.position(forX: point.date, as: Date.self),
                    let y = proxy.position(forY: point.value, as: Double.self)
                {
                    ZStack {
                        Circle().fill(line.color.opacity(0.30)).frame(width: 10, height: 10)
                        Circle().fill(line.color).frame(width: 4, height: 4)
                    }
                    .position(x: plotFrame.minX + x, y: plotFrame.minY + y)
                    .accessibilityHidden(true)
                }
            }
        }
        .allowsHitTesting(false)
        .animation(
            surfaceIsActive && !reduceMotion
                ? DesignTokens.Motion.animation(for: .standard, reduceMotion: false) : nil,
            value: endpointKey)
    }

    private func hoverTooltip(at date: Date) -> some View {
        VStack(alignment: .leading, spacing: 3) {
            Text(date.formatted(date: .omitted, time: .shortened))
                .font(.system(size: 10, weight: .medium, design: .monospaced))
                .foregroundStyle(DesignTokens.Colors.textSecondary)
            ForEach(renderedSeries) { line in
                if let value = nearestValue(in: line.points, to: date) {
                    HStack(spacing: 5) {
                        Circle().fill(line.color).frame(width: 5, height: 5)
                        Text(line.name)
                        Text(format(value)).monospacedDigit()
                    }
                    .font(.system(size: 11, weight: .medium))
                    .foregroundStyle(DesignTokens.Colors.textPrimary)
                }
            }
        }
        .padding(8)
        .background(.regularMaterial, in: RoundedRectangle(cornerRadius: DesignTokens.Corner.control))
    }

    private var renderedSeries: [RenderedChartSeries] {
        let gapLimit = readingInterval.isFinite && readingInterval > 0 ? readingInterval * 2 : 4
        return series.map { source in
            var points: [RenderedChartPoint] = []
            var segment = 0
            var previousSourceSegment: Int?
            var previousDate: Date?
            var gapAfterInvalid = false
            for point in source.points where domain.contains(point.date) {
                guard point.value.isFinite else {
                    gapAfterInvalid = true
                    continue
                }
                if gapAfterInvalid
                    || (previousSourceSegment.map { $0 != point.segment } ?? false)
                    || (previousDate.map { point.date.timeIntervalSince($0) > gapLimit } ?? false)
                {
                    segment += 1
                }
                let key = "\(source.id)-\(segment)"
                points.append(
                    RenderedChartPoint(
                        id: "\(key)-\(point.date.timeIntervalSinceReferenceDate)",
                        date: point.date, value: point.value, segmentKey: key))
                previousSourceSegment = point.segment
                previousDate = point.date
                gapAfterInvalid = false
            }
            return RenderedChartSeries(id: source.id, name: source.name, color: source.color, points: points)
        }
    }

    private var axisValues: [Double] {
        renderedSeries.flatMap { $0.points.map(\.value) }
    }

    private var domainInput: [Double] {
        var result: [Double] = []
        for line in renderedSeries {
            let values = line.points.map(\.value)
            result.append(Double(values.count))
            result.append(values.min() ?? .infinity)
            result.append(values.max() ?? -.infinity)
            result.append(line.points.last?.date.timeIntervalSinceReferenceDate ?? .infinity)
        }
        return result
    }

    private var endpointKey: [Double] {
        renderedSeries.flatMap { line in
            guard let point = line.points.last else { return [.infinity, .infinity] }
            return [point.date.timeIntervalSinceReferenceDate, point.value]
        }
    }

    private func updateYAxis() {
        yAxisState = YAxisDomainCalculator.update(
            values: axisValues, now: domain.upperBound, previous: yAxisState, scale: scale)
    }

    private func legendValue(for line: RenderedChartSeries) -> String {
        guard let date = hoverDate,
            let value = nearestValue(in: line.points, to: date)
        else { return line.points.last.map { format($0.value) } ?? String(localized: "—") }
        return format(value)
    }

    private func nearestValue(in points: [RenderedChartPoint], to date: Date) -> Double? {
        points.min(by: {
            abs($0.date.timeIntervalSince(date)) < abs($1.date.timeIntervalSince(date))
        })?.value
    }

    private static func plotFrame(_ proxy: ChartProxy, in geometry: GeometryProxy) -> CGRect? {
        if #available(macOS 14.0, *) {
            return proxy.plotFrame.map { geometry[$0] }
        }
        return geometry[proxy.plotAreaFrame]
    }
}
