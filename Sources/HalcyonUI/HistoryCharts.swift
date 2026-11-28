import Charts
import HalcyonCore
import SwiftUI

/// A compact time-series chart with a live/hovered readout. Missing samples break the line.
package struct MetricChart: View {
    package struct Line: Identifiable {
        package let id: String
        let label: String
        let color: Color
        let points: [SeriesPoint]
        var dash: [CGFloat] = []
        package init(
            id: String, label: String, color: Color, points: [SeriesPoint], dash: [CGFloat] = []
        ) {
            self.id = id
            self.label = label
            self.color = color
            self.points = points
            self.dash = dash
        }

    }

    let title: String
    let lines: [Line]
    let domain: ClosedRange<Date>
    let format: (Double) -> String
    /// Smallest visible y span, in display units.
    var minimumSpan: Double
    /// Lower bound that the y axis never goes below (for example 0 W).
    var floor: Double?
    /// Optional axis units when raw values need formatting distinct from their numeric form.
    var axisFormat: ((Double) -> String)?
    var height: CGFloat = 120

    @Environment(\.animatesReadings) private var animatesReadings
    @Environment(\.readingInterval) private var readingInterval
    @ObservedObject private var paletteStore = PaletteStore.shared
    @StateObject private var seriesController = LiveSeriesController()
    @State private var hoverDate: Date?

    package init(
        title: String, lines: [Line], domain: ClosedRange<Date>,
        format: @escaping (Double) -> String, minimumSpan: Double,
        floor: Double? = nil, axisFormat: ((Double) -> String)? = nil,
        height: CGFloat = 120
    ) {
        self.title = title
        self.lines = lines
        self.domain = domain
        self.format = format
        self.minimumSpan = minimumSpan
        self.floor = floor
        self.axisFormat = axisFormat
        self.height = height
        self._hoverDate = State(initialValue: nil)
    }

    package var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            header
            if !hasHistory {
                Text("暂无数据")
                    .font(.app(.callout))
                    .foregroundStyle(.secondary)
                    .frame(maxWidth: .infinity, minHeight: height)
            } else {
                chart.frame(height: height)
                    .transaction { $0.animation = nil }
            }
        }
        .accessibilityElement(children: .contain)
        .accessibilityLabel("\(title)历史")
    }

    private var header: some View {
        HStack(alignment: .firstTextBaseline, spacing: 12) {
            Text(title).font(.app(.subheadline).weight(.semibold))
            if let hoverDate {
                Text(hoverDate.formatted(date: .omitted, time: .standard))
                    .font(.app(.caption))
                    .foregroundStyle(.secondary)
                    .monospacedDigit()
            }
            Spacer(minLength: 8)
            ForEach(lines) { line in
                HStack(spacing: 5) {
                    if lines.count > 1 {
                        Circle()
                            .fill(line.color)
                            .frame(width: 6, height: 6)
                            .accessibilityHidden(true)
                        Text(line.label)
                            .font(.app(.caption))
                            .foregroundStyle(.secondary)
                    }
                    Text(readout(for: line))
                        .font(.app(.callout).weight(.medium))
                        .monospacedDigit()
                }
            }
        }
    }

    private var chart: some View {
        let axisDomain = displayDomain
        let chartYDomain = yDomain
        let series = liveSeriesLines(yRange: chartYDomain)
        let scrolling = shouldScroll
        return Chart {
            ForEach(lines) { line in
                if let point = line.points.first(where: { $0.value.isFinite }) {
                    PointMark(x: .value("时间", point.date), y: .value(title, point.value))
                        .foregroundStyle(.clear)
                        .symbolSize(1)
                }
            }
            if let hoverDate {
                RuleMark(x: .value("时间", hoverDate))
                    .foregroundStyle(Color.secondary.opacity(0.6))
                    .lineStyle(StrokeStyle(lineWidth: 1, dash: [3, 3]))
                ForEach(lines) { line in
                    if let point = Self.nearest(
                        in: Self.finitePoints(line.points), to: hoverDate)
                    {
                        PointMark(x: .value("时间", point.date), y: .value(title, point.value))
                            .foregroundStyle(line.color)
                            .symbolSize(36)
                    }
                }
            }
        }
        .chartXScale(domain: axisDomain)
        .chartYScale(domain: chartYDomain)
        .chartLegend(.hidden)
        .chartXAxis {
            AxisMarks(values: Self.timeTicks(in: axisDomain)) { _ in
                AxisGridLine(stroke: StrokeStyle(lineWidth: 0.5)).foregroundStyle(Theme.faint)
                AxisValueLabel(format: .dateTime.hour().minute(), anchor: .top)
                    .font(.system(size: 11 + Theme.fontIncrease, design: .monospaced))
                    .foregroundStyle(Color(nsColor: .secondaryLabelColor))
            }
        }
        .chartYAxis {
            AxisMarks(position: .trailing, values: .automatic(desiredCount: 3)) { value in
                AxisGridLine(stroke: StrokeStyle(lineWidth: 0.5)).foregroundStyle(Theme.faint)
                if let axisFormat, let number = value.as(Double.self) {
                    AxisValueLabel {
                        Text(verbatim: axisFormat(number))
                    }
                    .font(.system(size: 11 + Theme.fontIncrease, design: .monospaced))
                    .foregroundStyle(Color(nsColor: .secondaryLabelColor))
                } else {
                    AxisValueLabel()
                        .font(.system(size: 11 + Theme.fontIncrease, design: .monospaced))
                        .foregroundStyle(Color(nsColor: .secondaryLabelColor))
                }
            }
        }
        .chartOverlay { proxy in
            GeometryReader { geometry in
                ZStack(alignment: .topLeading) {
                    if let frame = Self.plotFrame(proxy, in: geometry) {
                        LiveSeriesCanvas(
                            lines: series, sourceDomain: domain,
                            readingInterval: scrolling ? readingInterval : 0,
                            animates: scrolling, paletteRevision: paletteStore.revision,
                            controller: seriesController
                        )
                        .frame(width: frame.width, height: frame.height)
                        .position(x: frame.midX, y: frame.midY)
                        .allowsHitTesting(false)
                        .accessibilityHidden(true)
                    }
                    Rectangle()
                        .fill(.clear)
                        .contentShape(Rectangle())
                        .onContinuousHover { phase in
                            switch phase {
                            case .active(let location):
                                guard let frame = Self.plotFrame(proxy, in: geometry),
                                    frame.contains(CGPoint(x: location.x, y: location.y))
                                else {
                                    hoverDate = nil
                                    return
                                }
                                let span = domain.upperBound.timeIntervalSince(domain.lowerBound)
                                let targetOffset =
                                    scrolling && span > 0
                                    ? frame.width * CGFloat(readingInterval / span) : 0
                                let offset = seriesController.horizontalOffset - targetOffset
                                hoverDate = proxy.value(
                                    atX: location.x - frame.minX - offset, as: Date.self)
                            case .ended:
                                hoverDate = nil
                            }
                        }
                }
            }
        }
    }

    private var yDomain: ClosedRange<Double> {
        var low = Double.infinity
        var high = -Double.infinity
        var hasFiniteValue = false
        for line in lines {
            for point in line.points {
                let value = point.value
                guard value.isFinite else { continue }
                low = min(low, value)
                high = max(high, value)
                hasFiniteValue = true
            }
        }
        guard hasFiniteValue else { return 0...1 }
        let padding = max((high - low) * 0.15, minimumSpan / 2)
        var lower = low - padding
        let upper = high + padding
        if let floor { lower = max(lower, floor) }
        return lower...max(upper, lower + minimumSpan)
    }

    private var hasHistory: Bool {
        lines.contains { $0.points.contains(where: { $0.value.isFinite }) }
    }

    private var shouldScroll: Bool {
        animatesReadings && hasHistory && readingInterval.isFinite && readingInterval > 0
            && domain.upperBound > domain.lowerBound
    }

    private var displayDomain: ClosedRange<Date> {
        guard shouldScroll else { return domain }
        let lower = Date(timeInterval: -readingInterval, since: domain.lowerBound)
        let upper = Date(timeInterval: -readingInterval, since: domain.upperBound)
        return lower...upper
    }

    private func liveSeriesLines(yRange: ClosedRange<Double>) -> [LiveSeriesLine] {
        let xSpan = domain.upperBound.timeIntervalSince(domain.lowerBound)
        let ySpan = yRange.upperBound - yRange.lowerBound
        return lines.map { line in
            LiveSeriesLine(
                id: line.id,
                points: Self.livePoints(
                    line.points, xLower: domain.lowerBound, xSpan: xSpan,
                    yLower: yRange.lowerBound, ySpan: ySpan),
                color: line.color, lineWidth: 1.5, dash: line.dash, fillsArea: false)
        }
    }

    private static func livePoints(
        _ points: [SeriesPoint], xLower: Date, xSpan: TimeInterval,
        yLower: Double, ySpan: Double
    ) -> [LiveSeriesPoint] {
        var result: [LiveSeriesPoint] = []
        var segment = 0
        var previousSourceSegment: Int?
        var afterInvalid = false
        for point in points {
            guard point.value.isFinite else {
                afterInvalid = true
                continue
            }
            if let previousSourceSegment,
                previousSourceSegment != point.segment || afterInvalid
            {
                segment += 1
            }
            let x =
                xSpan > 0
                ? CGFloat(point.date.timeIntervalSince(xLower) / xSpan) : 1
            let y = ySpan > 0 ? CGFloat((point.value - yLower) / ySpan) : 0.5
            result.append(LiveSeriesPoint(x: x, y: y, segment: segment))
            previousSourceSegment = point.segment
            afterInvalid = false
        }
        return result
    }

    private static func finitePoints(_ points: [SeriesPoint]) -> [SeriesPoint] {
        points.filter { $0.value.isFinite }
    }

    private func readout(for line: Line) -> String {
        let points = Self.finitePoints(line.points)
        let point = hoverDate.flatMap { Self.nearest(in: points, to: $0) } ?? points.last
        return point.map { format($0.value) } ?? DisplayFormat.unavailable
    }

    nonisolated static func nearest(in points: [SeriesPoint], to date: Date) -> SeriesPoint? {
        guard !points.isEmpty else { return nil }
        var low = 0
        var high = points.count - 1
        while low < high {
            let middle = (low + high) / 2
            if points[middle].date < date { low = middle + 1 } else { high = middle }
        }
        if low > 0,
            abs(points[low - 1].date.timeIntervalSince(date))
                < abs(points[low].date.timeIntervalSince(date))
        {
            return points[low - 1]
        }
        return points[low]
    }

    /// Whole-minute ticks spaced for the window. Labels are centered on their ticks, so ticks
    /// stay clear of both edges and no label is clipped.
    nonisolated static func timeTicks(in domain: ClosedRange<Date>) -> [Date] {
        let span = domain.upperBound.timeIntervalSince(domain.lowerBound)
        guard span > 0 else { return [] }
        let step: TimeInterval =
            switch span {
            case ...(6 * 60): 60
            case ...(16 * 60): 5 * 60
            case ...(31 * 60): 10 * 60
            default: 15 * 60
            }
        let earliest = domain.lowerBound.timeIntervalSinceReferenceDate + span * 0.06
        let first = (earliest / step).rounded(.up) * step
        let last = domain.upperBound.timeIntervalSinceReferenceDate - span * 0.08
        guard first <= last else { return [] }
        return stride(from: first, through: last, by: step).map {
            Date(timeIntervalSinceReferenceDate: $0)
        }
    }

    private static func plotFrame(_ proxy: ChartProxy, in geometry: GeometryProxy) -> CGRect? {
        if #available(macOS 14.0, *) {
            return proxy.plotFrame.map { geometry[$0] }
        }
        return geometry[proxy.plotAreaFrame]
    }
}
