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
    @FocusState private var isFocused: Bool
    @State private var focus = FanCurveFocus()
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

    private var hasKeyboardFocus: Bool { focus.showsRing(isFocused: isFocused) }

    var body: some View {
        keyboardCommands(chart.focusable().focused($isFocused))
            .onChange(of: isFocused) { focused in
                focus.didChange(isFocused: focused)
                if focused, selection == nil {
                    selection = points.indices.first
                }
            }
            .onChange(of: points.count) { _ in hovered = nil }
            .onDeleteCommand { handleKey(.delete) }
            .onExitCommand { handleKey(.escape) }
    }

    @ViewBuilder private var chart: some View {
        let range = FanCurveEditing.temperatureRange
        let domain =
            unit.value(fromCelsius: range.lowerBound)...unit.value(fromCelsius: range.upperBound)
        let rpmRange = sharedRange
        let temperatureTicks = FanCurveTemperatureTicks.celsius(forPlotWidth: plotWidth, unit: unit)
            .map { unit.value(fromCelsius: $0) }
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
                // A `.top` anchor still draws an x label from its tick instead of centering it, and
                // Charts drops a label that starts at the plot's right edge. So the last label is
                // anchored trailing, the first leading, and the ones between start at their tick
                // and are shifted back by half their width.
                let last = value.index == temperatureTicks.count - 1
                AxisValueLabel(
                    anchor: last ? .topTrailing : .topLeading, collisionResolution: .disabled,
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
                    if let frame {
                        plotGuides(proxy, frame: frame)
                    }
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
                    if let frame, let index = drag?.index ?? hovered ?? (hasKeyboardFocus ? selection : nil),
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
                    if let frame, let index = selection, points.indices.contains(index),
                        let position = position(of: points[index], proxy: proxy, frame: frame)
                    {
                        adjustablePoint(index, at: position)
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

    @ViewBuilder
    private func keyboardCommands<Content: View>(_ content: Content) -> some View {
        if #available(macOS 14.0, *) {
            content.focusEffectDisabled()
                .onKeyPress(keys: [.leftArrow, .rightArrow, .upArrow, .downArrow]) { press in
                    let modifiers = press.modifiers
                    guard modifiers.intersection([.command, .control]).isEmpty else { return .ignored }
                    let option = modifiers.contains(.option)
                    let key: FanCurveKeyboard.Key
                    switch press.key {
                    case .leftArrow: key = option ? .previous : .left
                    case .rightArrow: key = option ? .next : .right
                    case .upArrow where !option: key = .up
                    case .downArrow where !option: key = .down
                    default: return .ignored
                    }
                    return handleKey(key, shift: modifiers.contains(.shift)) ? .handled : .ignored
                }
        } else {
            content.onMoveCommand { direction in
                let modifiers = NSEvent.modifierFlags
                guard modifiers.intersection([.command, .control, .option]).isEmpty else { return }
                let key: FanCurveKeyboard.Key
                switch direction {
                case .left: key = .left
                case .right: key = .right
                case .up: key = .up
                case .down: key = .down
                @unknown default: return
                }
                handleKey(key, shift: modifiers.contains(.shift))
            }
        }
    }

    @discardableResult
    private func handleKey(_ key: FanCurveKeyboard.Key, shift: Bool = false) -> Bool {
        guard isFocused, drag == nil else { return false }
        let changed = editSelection(key, shift: shift)
        if changed, key != .delete, key != .escape {
            focus.keyboardDidEdit()
        }
        return true
    }

    @discardableResult
    private func editSelection(_ key: FanCurveKeyboard.Key, shift: Bool = false) -> Bool {
        let edit = FanCurveKeyboard.apply(key, shift: shift, points: points, selection: selection)
        let moved = points != edit.points
        let selected = selection != edit.selection
        if moved { points = edit.points }
        if selected { selection = edit.selection }
        return moved || selected
    }

    @ViewBuilder private func plotGuides(_ proxy: ChartProxy, frame: CGRect) -> some View {
        if let index = drag?.index ?? (hasKeyboardFocus ? selection : nil),
            points.indices.contains(index),
            let allowed = movementFrame(at: index, proxy: proxy, frame: frame)
        {
            Rectangle()
                .fill(DesignTokens.Colors.accent.opacity(0.06))
                .overlay {
                    Rectangle().stroke(
                        DesignTokens.Colors.accent.opacity(0.35),
                        style: StrokeStyle(lineWidth: 0.5, dash: [3, 3]))
                }
                .frame(width: allowed.width, height: allowed.height)
                .position(x: allowed.midX, y: allowed.midY)
                .allowsHitTesting(false)
                .accessibilityHidden(true)
        }
        if hasKeyboardFocus {
            let outset = DesignTokens.Focus.ringWidth * 2
            RoundedRectangle(cornerRadius: DesignTokens.Corner.control, style: .continuous)
                .strokeBorder(DesignTokens.Focus.ring, lineWidth: DesignTokens.Focus.ringWidth)
                .frame(width: frame.width + outset * 2, height: frame.height + outset * 2)
                .position(x: frame.midX, y: frame.midY)
                .allowsHitTesting(false)
                .accessibilityHidden(true)
        }
    }

    private func movementFrame(at index: Int, proxy: ChartProxy, frame: CGRect) -> CGRect? {
        let range = FanCurveEditing.temperatureRange
        let previous = index > 0 ? points[index - 1] : nil
        let next = index + 1 < points.count ? points[index + 1] : nil
        let left = previous.map { $0.celsius + 1 } ?? range.lowerBound
        let right = next.map { $0.celsius - 1 } ?? range.upperBound
        // As in the core, a point without room between its neighbors can still move vertically.
        let current = points[index].celsius
        let low = FanCurvePoint(celsius: left <= right ? left : current, percent: previous?.percent ?? 0)
        let high = FanCurvePoint(celsius: left <= right ? right : current, percent: next?.percent ?? 100)
        guard let bottomLeft = position(of: low, proxy: proxy, frame: frame),
            let topRight = position(of: high, proxy: proxy, frame: frame)
        else { return nil }
        let width = max(topRight.x - bottomLeft.x, 0.5)
        let height = max(bottomLeft.y - topRight.y, 0.5)
        return CGRect(
            x: (bottomLeft.x + topRight.x - width) / 2,
            y: (bottomLeft.y + topRight.y - height) / 2,
            width: width, height: height)
    }

    private func adjustablePoint(_ index: Int, at position: CGPoint) -> some View {
        // ChartContent has no adjustable action. Expose the selected mark at the same location
        // as a regular accessibility element instead of announcing it twice.
        Color.clear
            .frame(width: 30, height: 30)
            .accessibilityElement(children: .ignore)
            .accessibilityLabel("点 \(index + 1)")
            .accessibilityValue(pointAccessibilityValue(at: index))
            .accessibilityAddTraits(.isSelected)
            .accessibilityAdjustableAction { direction in
                guard drag == nil, selection == index else { return }
                switch direction {
                case .increment: editSelection(.up)
                case .decrement: editSelection(.down)
                @unknown default: break
                }
            }
            .position(position)
            .allowsHitTesting(false)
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
            .symbol { OutputMarker(quiet: drag != nil || hasKeyboardFocus) }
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
            let value = pointAccessibilityValue(at: point.id)
            PointMark(x: .value("温度", point.x), y: .value("输出", point.y))
                .symbol { PointHandle(emphasis: emphasis(of: point.id)) }
                .accessibilityLabel("点 \(point.id + 1)")
                .accessibilityValue(value)
                .accessibilityHidden(selection == point.id)
        }
    }

    private func pointAccessibilityValue(at index: Int) -> String {
        let point = points[index]
        let temperature = DisplayFormat.temperature(point.celsius, unit: unit, fractionDigits: 0)
        let percent = "\(Int(point.percent))%"
        return String(localized: "\(temperature)，\(percent)")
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
                    let index = nearestPoint(to: value.startLocation, proxy: proxy, frame: frame)
                    if index != nil || frame.contains(value.startLocation) {
                        focus.pointerDidFocus()
                        if !isFocused { isFocused = true }
                    }
                    guard let index,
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
