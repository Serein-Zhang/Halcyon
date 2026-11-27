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
        package init(id: String, label: String, color: Color, points: [SeriesPoint], dash: [CGFloat] = []) {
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
            if lines.allSatisfy({ $0.points.isEmpty }) {
                Text("暂无数据")
                    .font(.app(.callout))
                    .foregroundStyle(.secondary)
                    .frame(maxWidth: .infinity, minHeight: height)
            } else {
                // New samples redraw the series in place; animating them would replay the whole
                // line on every tick, and page or hover animations must not leak in either.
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
        let yDomain = yDomain
        return Chart {
            ForEach(lines) { line in
                ForEach(line.points) { point in
                    LineMark(
                        x: .value("时间", point.date),
                        y: .value(title, point.value),
                        series: .value("段", "\(line.id)#\(point.segment)")
                    )
                    .foregroundStyle(line.color)
                    .lineStyle(
                        StrokeStyle(
                            lineWidth: 1.5, lineCap: .round, lineJoin: .round, dash: line.dash)
                    )
                    .interpolationMethod(.monotone)
                }
            }
            if let hoverDate {
                RuleMark(x: .value("时间", hoverDate))
                    .foregroundStyle(Color.secondary.opacity(0.6))
                    .lineStyle(StrokeStyle(lineWidth: 1, dash: [3, 3]))
                ForEach(lines) { line in
                    if let point = Self.nearest(in: line.points, to: hoverDate) {
                        PointMark(x: .value("时间", point.date), y: .value(title, point.value))
                            .foregroundStyle(line.color)
                            .symbolSize(36)
                    }
                }
            }
        }
        .chartXScale(domain: domain)
        .chartYScale(domain: yDomain)
        .chartLegend(.hidden)
        .chartXAxis {
            AxisMarks(values: Self.timeTicks(in: domain)) { _ in
                AxisGridLine(stroke: StrokeStyle(lineWidth: 0.5)).foregroundStyle(Theme.faint)
                AxisValueLabel(format: .dateTime.hour().minute(), anchor: .top)
                    .font(.system(size: 11 + Theme.fontIncrease, design: .monospaced))
                    .foregroundStyle(Theme.faint)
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
                    .foregroundStyle(Theme.faint)
                } else {
                    AxisValueLabel()
                        .font(.system(size: 11 + Theme.fontIncrease, design: .monospaced))
                        .foregroundStyle(Theme.faint)
                }
            }
        }
        .chartOverlay { proxy in
            GeometryReader { geometry in
                Rectangle()
                    .fill(.clear)
                    .contentShape(Rectangle())
                    .onContinuousHover { phase in
                        switch phase {
                        case .active(let location):
                            guard let frame = Self.plotFrame(proxy, in: geometry) else { return }
                            hoverDate = proxy.value(atX: location.x - frame.minX, as: Date.self)
                        case .ended:
                            hoverDate = nil
                        }
                    }
            }
        }
    }

    private var yDomain: ClosedRange<Double> {
        let values = lines.flatMap { $0.points.map(\.value) }
        guard let low = values.min(), let high = values.max() else { return 0...1 }
        let padding = max((high - low) * 0.15, minimumSpan / 2)
        var lower = low - padding
        let upper = high + padding
        if let floor { lower = max(lower, floor) }
        return lower...max(upper, lower + minimumSpan)
    }

    private func readout(for line: Line) -> String {
        let point = hoverDate.flatMap { Self.nearest(in: line.points, to: $0) } ?? line.points.last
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
