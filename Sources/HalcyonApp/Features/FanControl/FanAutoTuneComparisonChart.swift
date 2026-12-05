import Charts
import HalcyonCore
import HalcyonPlatform
import HalcyonUI
import SwiftUI

struct FanAutoTuneComparisonChart: View {
    let proposal: [FanCurvePoint]
    let keyPoints: [FanAutoTuneKeyPoint]
    let comparison: FanAutoTuneComparison?
    let unit: TemperatureUnit

    @Environment(\.colorScheme) private var colorScheme
    @State private var plotWidth: CGFloat = 0

    private static let percentTicks: [Double] = [0, 25, 50, 75, 100]
    private static let labelFont = Font.system(size: 11, weight: .medium).monospacedDigit()

    init(
        proposal: [FanCurvePoint], keyPoints: [FanAutoTuneKeyPoint],
        comparison: FanAutoTuneComparison?, unit: TemperatureUnit
    ) {
        self.proposal = proposal
        self.keyPoints = keyPoints
        self.comparison = comparison
        self.unit = unit
    }

    var body: some View {
        VStack(spacing: 8) {
            chart
                .frame(height: 190)
            legend
            Text(String(localized: "0% 为风扇最低转速，100% 为最高转速。"))
                .font(Self.labelFont)
                .foregroundStyle(DesignTokens.Colors.textSecondary)
                .multilineTextAlignment(.center)
                .fixedSize(horizontal: false, vertical: true)
        }
    }

    private var chart: some View {
        let range = FanCurveEditing.temperatureRange
        let displayRange = unit.value(fromCelsius: range.lowerBound)...unit.value(
            fromCelsius: range.upperBound)
        let temperatureTicks = FanCurveTemperatureTicks.celsius(
            forPlotWidth: plotWidth, unit: unit
        ).map { unit.value(fromCelsius: $0) }

        return Chart {
            proposalLine
            keyPointMarks
            if let comparison {
                comparisonLine(comparison)
                if comparison.isMeasured {
                    measuredPoints(comparison)
                }
            }
        }
        .chartXScale(domain: displayRange)
        .chartYScale(domain: 0...100)
        .chartPlotStyle { plot in
            plot.background {
                LinearGradient(
                    stops: TemperatureRamp.stops(through: range.upperBound, in: range, scheme: colorScheme),
                    startPoint: .leading, endPoint: .trailing
                )
                .opacity(colorScheme == .dark ? 0.07 : 0.045)
            }
        }
        .chartXAxis {
            AxisMarks(values: temperatureTicks) { value in
                let last = value.index == temperatureTicks.count - 1
                AxisValueLabel(
                    anchor: last ? .topTrailing : .topLeading,
                    collisionResolution: .disabled,
                    horizontalSpacing: 0
                ) {
                    if let degrees = value.as(Double.self) {
                        let text = FanCurveTemperatureTicks.label(displayValue: degrees, unit: unit)
                        Text(verbatim: text)
                            .fixedSize()
                            .offset(
                                x: value.index == 0 || last
                                    ? 0 : -FanCurveTemperatureTicks.width(of: text) / 2)
                    }
                }
                .font(Self.labelFont)
                .foregroundStyle(DesignTokens.Colors.textTertiary)
            }
        }
        .chartYAxis {
            AxisMarks(position: .leading, values: Self.percentTicks) { value in
                if value.as(Double.self) != 0 {
                    AxisGridLine(stroke: StrokeStyle(lineWidth: 0.5))
                        .foregroundStyle(DesignTokens.Colors.hairline)
                }
                AxisValueLabel {
                    if let percent = value.as(Double.self) {
                        Text(verbatim: "\(Int(percent))%")
                    }
                }
                .font(Self.labelFont)
                .foregroundStyle(DesignTokens.Colors.textTertiary)
            }
        }
        .chartOverlay { proxy in
            GeometryReader { geometry in
                Color.clear
                    .onAppear { plotWidth = geometry[proxy.plotAreaFrame].width }
                    .onChange(of: geometry[proxy.plotAreaFrame].width) { plotWidth = $0 }
            }
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(Text(String(localized: "风扇曲线自动调优对比图")))
        .accessibilityValue(Text(accessibilitySummary))
    }

    @ChartContentBuilder
    private var proposalLine: some ChartContent {
        ForEach(Array(proposal.enumerated()), id: \.offset) { item in
            LineMark(
                x: .value(String(localized: "温度"), unit.value(fromCelsius: item.element.celsius)),
                y: .value(String(localized: "输出"), item.element.percent),
                series: .value("series", "proposal")
            )
            .interpolationMethod(.linear)
            .foregroundStyle(curveTint)
            .lineStyle(StrokeStyle(lineWidth: 2.5, lineCap: .round, lineJoin: .round))
        }
    }

    @ChartContentBuilder
    private var keyPointMarks: some ChartContent {
        ForEach(Array(keyPoints.enumerated()), id: \.offset) { item in
            PointMark(
                x: .value(String(localized: "温度"), unit.value(fromCelsius: item.element.celsius)),
                y: .value(String(localized: "输出"), item.element.percent)
            )
            .symbol {
                Circle()
                    .strokeBorder(DesignTokens.Colors.surface, lineWidth: 2)
                    .background(Circle().fill(curveTint))
                    .frame(width: 9, height: 9)
            }
            .foregroundStyle(curveTint)
            .annotation(position: annotationPosition(item.element.role), spacing: 4) {
                Text(keyPointTitle(item.element.role))
                    .font(.system(size: 10, weight: .semibold))
                    .foregroundStyle(curveTint)
                    .padding(.horizontal, 5)
                    .padding(.vertical, 2)
                    .background(DesignTokens.Colors.surface, in: Capsule())
                    .overlay {
                        Capsule().strokeBorder(curveTint.opacity(0.25), lineWidth: 0.5)
                    }
                    .fixedSize()
                    .accessibilityHidden(true)
            }
        }
    }
    /// Hot and full speed sit a few degrees apart, so their labels point away from each other.
    private func annotationPosition(_ role: FanAutoTuneKeyPointRole) -> AnnotationPosition {
        switch role {
        case .start: .top
        case .load: .bottomTrailing
        case .hot: .topLeading
        case .full: .trailing
        }
    }


    @ChartContentBuilder
    private func comparisonLine(_ comparison: FanAutoTuneComparison) -> some ChartContent {
        ForEach(Array(comparison.points.enumerated()), id: \.offset) { item in
            LineMark(
                x: .value(String(localized: "温度"), unit.value(fromCelsius: item.element.celsius)),
                y: .value(String(localized: "输出"), item.element.percent),
                series: .value("series", "comparison")
            )
            .interpolationMethod(.linear)
            .foregroundStyle(DesignTokens.Colors.textSecondary)
            .lineStyle(
                StrokeStyle(
                    lineWidth: comparison.isMeasured ? 1.25 : 1.75,
                    lineCap: .round,
                    lineJoin: .round,
                    dash: comparison.isMeasured ? [] : [5, 4]
                )
            )
        }
    }

    @ChartContentBuilder
    private func measuredPoints(_ comparison: FanAutoTuneComparison) -> some ChartContent {
        ForEach(Array(comparison.points.enumerated()), id: \.offset) { item in
            PointMark(
                x: .value(String(localized: "温度"), unit.value(fromCelsius: item.element.celsius)),
                y: .value(String(localized: "输出"), item.element.percent)
            )
            .symbolSize(22)
            .foregroundStyle(DesignTokens.Colors.textSecondary)
        }
    }

    private var legend: some View {
        HStack(spacing: 16) {
            legendItem(title: String(localized: "建议曲线"), color: curveTint, style: .solid)
            if let comparison {
                legendItem(
                    title: comparisonLabel(for: comparison),
                    color: DesignTokens.Colors.textSecondary,
                    style: comparison.isMeasured ? .measured : .dashed
                )
            }
        }
        .font(Self.labelFont)
        .frame(maxWidth: .infinity, alignment: .center)
    }

    private func legendItem(title: String, color: Color, style: LegendStyle) -> some View {
        HStack(spacing: 6) {
            Canvas { context, size in
                var line = Path()
                line.move(to: CGPoint(x: 0, y: size.height / 2))
                line.addLine(to: CGPoint(x: size.width, y: size.height / 2))
                context.stroke(
                    line,
                    with: .color(color),
                    style: StrokeStyle(lineWidth: 1.75, dash: style == .dashed ? [4, 3] : [])
                )
                if style == .measured {
                    let dotSize: CGFloat = 4
                    let dot = CGRect(
                        x: (size.width - dotSize) / 2,
                        y: (size.height - dotSize) / 2,
                        width: dotSize,
                        height: dotSize
                    )
                    context.fill(Path(ellipseIn: dot), with: .color(color))
                }
            }
            .frame(width: 22, height: 9)
            Text(title)
                .lineLimit(1)
                .truncationMode(.tail)
        }
        .accessibilityElement(children: .combine)

    }
    private func comparisonLabel(for comparison: FanAutoTuneComparison) -> String {
        comparison.isMeasured
            ? comparison.title
            : String(localized: "当前应用：\(comparison.title)")
    }


    private var accessibilitySummary: String {
        let details = keyPoints.map { point in
            let temperature = DisplayFormat.temperature(point.celsius, unit: unit, fractionDigits: 0)
            let percent = "\(Int(point.percent.rounded()))%"
            return String(localized: "\(keyPointTitle(point.role))：\(temperature)，\(percent)")
        }.joined(separator: String(localized: "；"))
        let summary = String(localized: "建议曲线关键点：\(details)")
        guard let comparison else { return summary }
        return summary + String(localized: "；") + comparisonLabel(for: comparison)
    }

    private func keyPointTitle(_ role: FanAutoTuneKeyPointRole) -> String {
        switch role {
        case .start: String(localized: "起转")
        case .load: String(localized: "负载")
        case .hot: String(localized: "高温")
        case .full: String(localized: "满速")
        }
    }

    private enum LegendStyle {
        case solid
        case dashed
        case measured
    }
}
