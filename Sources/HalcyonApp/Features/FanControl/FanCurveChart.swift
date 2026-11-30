import AppKit
import Charts
import HalcyonCore
import HalcyonPlatform
import HalcyonUI
import SwiftUI

// MARK: - Chart

/// Temperature is encoded on the X-axis wash and raw-reading rule. Mint denotes output.
/// Point geometry and editing constraints remain in the core's Celsius coordinate space.
struct FanCurveChart: View {
    @Binding var points: [FanCurvePoint]
    @Binding var selection: Int?
    let celsius: Double?
    let outputCelsius: Double?
    let fans: [FanReading]
    let unit: TemperatureUnit
    @Environment(\.colorScheme) private var colorScheme
    @State private var drag: PointDrag?
    /// The point a press would grab; nil while the pointer is away from every point.
    @State private var hovered: Int?
    @State private var plotWidth: CGFloat = 0

    private static let hitRadius: CGFloat = 10
    private static let percentTicks: [Double] = [0, 25, 50, 75, 100]
    private static let labelFont = Font.system(size: 11, weight: .medium).monospacedDigit()

    private struct PointDrag {
        let index: Int
        /// The point's position when the drag began; moving it by the drag's translation keeps a
        /// click without movement from snapping the point to the pointer.
        let origin: CGPoint
    }

    private struct Plotted: Identifiable {
        let id: Int
        let x: Double
        let y: Double
    }

    var body: some View {
        let range = FanCurveEditing.temperatureRange
        let domain =
            unit.value(fromCelsius: range.lowerBound)...unit.value(fromCelsius: range.upperBound)
        let rpmRange = sharedRange
        let temperatureTicks = temperatureTicks(in: domain)
        let curvePoints = line(in: domain)
        Chart {
            curveArea(curvePoints)
            curveLine(curvePoints)
            readingMarks
            pointMarks
        }
        .chartXScale(domain: domain)
        .chartYScale(domain: 0...100)
        .chartPlotStyle { plot in
            plot.background {
                LinearGradient(
                    stops: TemperatureRamp.stops(
                        through: range.upperBound, in: range, scheme: colorScheme),
                    startPoint: .leading, endPoint: .trailing
                )
                .opacity(colorScheme == .dark ? 0.07 : 0.045)
            }
        }
        .chartXAxis {
            AxisMarks(values: temperatureTicks) { value in
                AxisValueLabel(
                    anchor: value.index == 0 ? .topLeading
                        : value.index == temperatureTicks.count - 1 ? .topTrailing : .top,
                    collisionResolution: .disabled
                ) {
                    if let degrees = value.as(Double.self) {
                        Text("\(Int(degrees.rounded()))\(unit.symbol)")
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
                        Text("\(Int(percent))%")
                    }
                }
                .font(Self.labelFont)
                .foregroundStyle(DesignTokens.Colors.textTertiary)
            }
            // RPM only when every fan shares one range, so the labels hold for all of them.
            AxisMarks(position: .trailing, values: rpmRange == nil ? [] : [0.0, 50, 100]) { value in
                AxisValueLabel {
                    if let percent = value.as(Double.self), let rpmRange {
                        Text(
                            DisplayFormat.rpm(
                                FanTargetMath.target(fraction: percent / 100, in: rpmRange)))
                    }
                }
                .font(Self.labelFont)
                .foregroundStyle(DesignTokens.Colors.textTertiary)
            }
        }
        .chartOverlay { proxy in
            GeometryReader { geometry in
                let frame = Self.plotFrame(proxy, in: geometry)
                ZStack(alignment: .topLeading) {
                    Rectangle()
                        .fill(.clear)
                        .contentShape(Rectangle())
                        .gesture(dragGesture(proxy, geometry))
                        .simultaneousGesture(doubleClick(proxy, geometry))
                        .onContinuousHover { phase in
                            switch phase {
                            case .active(let location):
                                let index = Self.plotFrame(proxy, in: geometry).flatMap {
                                    nearestPoint(to: location, proxy: proxy, frame: $0)
                                }
                                if hovered != index { hovered = index }
                            case .ended:
                                if hovered != nil { hovered = nil }
                            }
                        }
                        .modifier(
                            GrabCursor(grab: drag != nil ? .active : hovered != nil ? .idle : .none)
                        )
                    if let frame, let index = drag?.index ?? hovered,
                        points.indices.contains(index),
                        let position = position(of: points[index], proxy: proxy, frame: frame)
                    {
                        // Above the point, or below it when the top of the plot is too close.
                        let above = position.y - frame.minY > 34
                        ValueBubble(text: valueText(points[index], range: rpmRange))
                            .position(
                                x: min(max(position.x, frame.minX + 56), frame.maxX - 56),
                                y: above ? position.y - 24 : position.y + 24
                            )
                            .allowsHitTesting(false)
                            .accessibilityHidden(true)
                    }
                }
                .onAppear { plotWidth = frame?.width ?? 0 }
                .onChange(of: frame?.width) { plotWidth = $0 ?? 0 }
            }
        }
        // Points follow the pointer; animating them would make them lag behind it.
        .transaction { $0.animation = nil }
        .accessibilityElement(children: .contain)
        .accessibilityLabel("风扇曲线")
    }

    /// End labels are anchored inward; admit an interior tick only when its measured label
    /// clears both the previous label and the reserved upper-end label in plot coordinates.
    private func temperatureTicks(in domain: ClosedRange<Double>) -> [Double] {
        let font = NSFont.monospacedDigitSystemFont(ofSize: 11, weight: .medium)
        let gap: CGFloat = 8
        let lower = domain.lowerBound
        let upper = domain.upperBound
        let lowerWidth = ("\(Int(lower.rounded()))\(unit.symbol)" as NSString)
            .size(withAttributes: [.font: font]).width
        let upperWidth = ("\(Int(upper.rounded()))\(unit.symbol)" as NSString)
            .size(withAttributes: [.font: font]).width
        let step = unit == .celsius ? 20.0 : 40.0
        var ticks = [lower]
        var previousRight = lowerWidth
        let upperLeft = plotWidth - upperWidth
        for degrees in stride(from: ceil(lower / step) * step, to: upper, by: step)
        where degrees > lower {
            let width = ("\(Int(degrees.rounded()))\(unit.symbol)" as NSString)
                .size(withAttributes: [.font: font]).width
            let center = CGFloat((degrees - lower) / (upper - lower)) * plotWidth
            let left = center - width / 2
            let right = center + width / 2
            guard left >= previousRight + gap, right + gap <= upperLeft else { continue }
            ticks.append(degrees)
            previousRight = right
        }
        ticks.append(upper)
        return ticks
    }

    /// The range every fan shares; nil when ranges differ or any is unknown.
    private var sharedRange: ClosedRange<Int>? {
        let ranges = fans.compactMap(FixedRPMPresetEditing.range(for:))
        guard let first = ranges.first, ranges.count == fans.count,
            ranges.allSatisfy({ $0 == first })
        else { return nil }
        return first
    }

    private var plotted: [Plotted] {
        points.enumerated().map { index, point in
            Plotted(id: index, x: unit.value(fromCelsius: point.celsius), y: point.percent)
        }
    }

    /// Densify the core's piecewise-linear output before monotone rendering. This keeps the
    /// working marker on the actual output rather than a visibly different smoothed estimate.
    private func line(in domain: ClosedRange<Double>) -> [Plotted] {
        let knots =
            [Plotted(id: -1, x: domain.lowerBound, y: points.first?.percent ?? 0)] + plotted
            + [Plotted(id: points.count, x: domain.upperBound, y: points.last?.percent ?? 100)]
        var result: [Plotted] = []
        result.reserveCapacity((knots.count - 1) * 8 + 1)
        for (left, right) in zip(knots, knots.dropFirst()) where right.x > left.x {
            for step in 0..<8 {
                let fraction = Double(step) / 8
                result.append(
                    Plotted(
                        id: result.count, x: left.x + (right.x - left.x) * fraction,
                        y: left.y + (right.y - left.y) * fraction))
            }
        }
        if let last = knots.last {
            result.append(Plotted(id: result.count, x: last.x, y: last.y))
        }
        return result
    }

    @ChartContentBuilder
    private func curveArea(_ curvePoints: [Plotted]) -> some ChartContent {
        ForEach(curvePoints) { point in
            AreaMark(x: .value("温度", point.x), y: .value("输出", point.y))
                .interpolationMethod(.monotone)
                .foregroundStyle(
                    LinearGradient(
                        colors: [curveTint.opacity(0.22), curveTint.opacity(0)],
                        startPoint: .top, endPoint: .bottom))
        }
    }

    @ChartContentBuilder
    private func curveLine(_ curvePoints: [Plotted]) -> some ChartContent {
        ForEach(curvePoints) { point in
            LineMark(x: .value("温度", point.x), y: .value("输出", point.y))
                .interpolationMethod(.monotone)
                .foregroundStyle(curveTint)
                .lineStyle(StrokeStyle(lineWidth: 1.75, lineCap: .round, lineJoin: .round))
        }
    }

    @ChartContentBuilder
    private var readingMarks: some ChartContent {
        if let celsius, let outputCelsius {
            RuleMark(x: .value("当前温度", plottedX(celsius)))
                .foregroundStyle(
                    TemperatureRamp.color(at: celsius, scheme: colorScheme)
                        ?? DesignTokens.Colors.textTertiary)
                .lineStyle(StrokeStyle(lineWidth: 1, dash: [3, 3]))
            PointMark(
                x: .value("跟随温度", plottedX(outputCelsius)),
                y: .value("预估目标", FanCurve.percent(at: outputCelsius, points: points))
            )
            .symbol { OutputMarker() }
        }
    }

    /// A reading in display units, held inside the plotted range so it stays visible.
    private func plottedX(_ celsius: Double) -> Double {
        let range = FanCurveEditing.temperatureRange
        return unit.value(fromCelsius: min(max(celsius, range.lowerBound), range.upperBound))
    }

    @ChartContentBuilder
    private var pointMarks: some ChartContent {
        ForEach(plotted) { point in
            let temperature = DisplayFormat.temperature(
                points[point.id].celsius, unit: unit, fractionDigits: 0)
            let percent = "\(Int(point.y))%"
            PointMark(x: .value("温度", point.x), y: .value("输出", point.y))
                .symbol { PointHandle(emphasis: emphasis(of: point.id)) }
                .accessibilityLabel("点 \(point.id + 1)")
                .accessibilityValue(String(localized: "\(temperature)，\(percent)"))
        }
    }

    private func emphasis(of index: Int) -> PointHandle.Emphasis {
        if drag?.index == index { return .dragging }
        if selection == index { return .selected }
        if hovered == index { return .hovered }
        return .normal
    }

    /// “60 °C · 30%”, with the RPM when every fan shares one range.
    private func valueText(_ point: FanCurvePoint, range: ClosedRange<Int>?) -> String {
        var parts = [
            DisplayFormat.temperature(point.celsius, unit: unit, fractionDigits: 0),
            DisplayFormat.number(point.percent, fractionDigits: 0) + "%",
        ]
        if let range {
            parts.append(
                DisplayFormat.rpm(FanTargetMath.target(fraction: point.percent / 100, in: range))
                    + " RPM")
        }
        return parts.joined(separator: " · ")
    }

    private func dragGesture(_ proxy: ChartProxy, _ geometry: GeometryProxy) -> some Gesture {
        DragGesture(minimumDistance: 0)
            .onChanged { value in
                guard let frame = Self.plotFrame(proxy, in: geometry) else { return }
                if drag == nil {
                    guard
                        let index = nearestPoint(
                            to: value.startLocation, proxy: proxy, frame: frame),
                        let origin = position(of: points[index], proxy: proxy, frame: frame)
                    else { return }
                    drag = PointDrag(index: index, origin: origin)
                    selection = index
                }
                guard let drag else { return }
                let location = CGPoint(
                    x: drag.origin.x + value.translation.width,
                    y: drag.origin.y + value.translation.height)
                guard let target = point(at: location, proxy: proxy, frame: frame) else { return }
                points = FanCurveEditing.moving(points, index: drag.index, to: target)
            }
            .onEnded { _ in drag = nil }
    }

    private func doubleClick(_ proxy: ChartProxy, _ geometry: GeometryProxy) -> some Gesture {
        SpatialTapGesture(count: 2)
            .onEnded { value in
                guard let frame = Self.plotFrame(proxy, in: geometry) else { return }
                if let index = nearestPoint(to: value.location, proxy: proxy, frame: frame) {
                    guard let removed = FanCurveEditing.removing(points, at: index) else { return }
                    points = removed
                    selection = nil
                } else if let target = point(at: value.location, proxy: proxy, frame: frame),
                    let inserted = FanCurveEditing.inserting(
                        points, celsius: target.celsius, percent: target.percent)
                {
                    points = inserted
                    selection = inserted.firstIndex { $0.celsius == target.celsius.rounded() }
                }
            }
    }

    private func nearestPoint(to location: CGPoint, proxy: ChartProxy, frame: CGRect) -> Int? {
        var nearest: (index: Int, distance: CGFloat)?
        for (index, point) in points.enumerated() {
            guard let position = position(of: point, proxy: proxy, frame: frame) else { continue }
            let distance = hypot(position.x - location.x, position.y - location.y)
            if distance <= Self.hitRadius, distance < (nearest?.distance ?? .infinity) {
                nearest = (index, distance)
            }
        }
        return nearest?.index
    }

    private func position(of point: FanCurvePoint, proxy: ChartProxy, frame: CGRect) -> CGPoint? {
        guard let x = proxy.position(forX: unit.value(fromCelsius: point.celsius)),
            let y = proxy.position(forY: point.percent)
        else { return nil }
        return CGPoint(x: frame.minX + x, y: frame.minY + y)
    }

    private func point(at location: CGPoint, proxy: ChartProxy, frame: CGRect) -> FanCurvePoint? {
        guard let x = proxy.value(atX: location.x - frame.minX, as: Double.self),
            let y = proxy.value(atY: location.y - frame.minY, as: Double.self)
        else { return nil }
        return FanCurvePoint(celsius: unit.celsius(fromValue: x), percent: y)
    }

    private static func plotFrame(_ proxy: ChartProxy, in geometry: GeometryProxy) -> CGRect? {
        if #available(macOS 14.0, *) {
            return proxy.plotFrame.map { geometry[$0] }
        }
        return geometry[proxy.plotAreaFrame]
    }
}
