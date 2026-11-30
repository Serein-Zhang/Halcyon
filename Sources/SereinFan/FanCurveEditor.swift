import AppKit
import Charts
import HalcyonCore
import HalcyonUI
import MistCore
import SwiftUI

/// Fan output is a data series, not a page decoration.
private var curveTint: Color { DesignTokens.Colors.fan1 }

/// Edits one curve: drag a point, double-click empty space to add one or a point to remove it,
/// and pick the sensor. Nothing reaches the fans until 「应用」; 「保存」 only saves.
struct FanCurveEditor: View {
    @Binding var curve: FanCurve
    let fans: [FanReading]
    let locked: Bool
    @EnvironmentObject private var state: PanelState
    @EnvironmentObject private var draft: FanControlDraft
    @Environment(\.colorScheme) private var colorScheme
    @AppStorage(SettingsKey.temperatureUnit) private var unit = AppSettings.standard.temperatureUnit
    @State private var selection: Int?
    @State private var problem: String?
    @State private var confirmingDelete = false

    var body: some View {
        let saved = state.curves.first { $0.id == curve.id }
        let celsius = curve.reading(in: state.snapshot)
        // The output follows the smoothed reading while this curve is in control.
        let output = celsius == nil ? nil : state.outputCelsius(for: curve)
        VStack(alignment: .leading, spacing: DesignTokens.Spacing.cardGap) {
            CardHeaderRow(
                saved == nil ? String(localized: "新曲线") : String(localized: "曲线"),
                symbol: "chart.xyaxis.line", tint: curveTint
            ) {
                HStack(spacing: 12) {
                    if saved != nil, saved != curve {
                        StatusCapsule(
                            title: String(localized: "有未存储的修改"),
                            color: DesignTokens.Colors.statusAttention)
                    }
                    Button("收起") { draft.curveDraft = nil }
                        .buttonStyle(PressScaleButtonStyle())
                        .foregroundStyle(DesignTokens.Colors.accent)
                }
            }
            ViewThatFits(in: .horizontal) {
                HStack(spacing: 16) {
                    curveName
                    SensorPicker(sensorID: $curve.sensorID, snapshot: state.snapshot)
                    Spacer(minLength: 0)
                }
                VStack(alignment: .leading, spacing: 12) {
                    curveName
                    SensorPicker(sensorID: $curve.sensorID, snapshot: state.snapshot)
                }
            }
            VStack(alignment: .leading, spacing: 12) {
                reading(celsius, output: output)
                FanCurveChart(
                    points: $curve.points, selection: $selection, celsius: celsius,
                    outputCelsius: output, fans: fans, unit: unit
                )
                .frame(height: 230)
                HairlineDivider()
                PointControls(points: $curve.points, selection: $selection, unit: unit)
            }
            if let problem {
                Label(problem, systemImage: "exclamationmark.circle.fill")
                    .font(DesignTokens.TypeSize.metadataFont)
                    .foregroundStyle(DesignTokens.Colors.statusCritical)
            }
            HStack(spacing: 10) {
                if saved != nil {
                    Button("删除…", role: .destructive) { confirmingDelete = true }
                        .buttonStyle(SoftButtonStyle(tint: DesignTokens.Colors.statusCritical))
                        .disabled(state.isBusy)
                }
                Spacer(minLength: 12)
                Button("保存") { _ = save() }
                    .buttonStyle(SoftButtonStyle())
                    .disabled(saved == curve || state.curveReadFailed)
                Button("应用") {
                    guard save() else { return }
                    let mode = FanMode.curve(curve.id)
                    Task { await state.select(mode, presets: draft.presets) }
                }
                .buttonStyle(PrimaryButtonStyle())
                .disabled(locked || fans.isEmpty || state.curveReadFailed)
            }
        }
        .font(DesignTokens.TypeSize.bodyFont)
        .foregroundStyle(DesignTokens.Colors.textPrimary)
        .tint(DesignTokens.Colors.accent)
        .confirmationDialog("删除曲线「\(curve.name)」？", isPresented: $confirmingDelete) {
            Button("删除", role: .destructive) { delete() }
        } message: {
            if state.mode.curveID == curve.id {
                Text("这条曲线正在使用，删除前会先交回系统自动。")
            }
        }
    }

    private var curveName: some View {
        AccessibleDraftTextField(
            placeholder: String(localized: "曲线名称"), text: $curve.name,
            accessibilityLabel: String(localized: "曲线名称")
        )
        .frame(minWidth: 120, idealWidth: 180, maxWidth: 220)
    }

    /// Raw sensor temperature and draft-curve estimates, never actual fan readings.
    /// Fan IDs stay explicit even when their ranges (and therefore estimates) are unavailable.
    private func reading(_ celsius: Double?, output: Double?) -> some View {
        let text: String
        if let celsius, let output {
            let temperature = DisplayFormat.temperature(celsius, unit: unit, fractionDigits: 0)
            let percent = "\(DisplayFormat.number(curve.percent(at: output), fractionDigits: 0))%"
            let targets = curve.targets(at: output, for: fans)
            let fanTargets = fans.map { fan in
                let rpm = targets?[fan.id].map { DisplayFormat.rpm(Double($0)) }
                    ?? DisplayFormat.unavailable
                return String(localized: "风扇 \(fan.id + 1)：\(rpm)")
            }.joined(separator: " · ")
            let estimate = String(localized: "传感器 \(temperature) · 预估目标 \(percent)")
            text = fanTargets.isEmpty ? estimate : "\(estimate)\n\(fanTargets)"
        } else {
            text = String(
                localized:
                    "\(FanCurve.sensorName(curve.sensorID, in: state.snapshot)) 读不到，曲线暂时无法使用。")
        }
        return HStack(alignment: .firstTextBaseline, spacing: 8) {
            if let celsius, output != nil {
                HStack(spacing: 3) {
                    Capsule()
                        .fill(
                            TemperatureRamp.color(at: celsius, scheme: colorScheme)
                                ?? DesignTokens.Colors.textTertiary)
                        .frame(width: 2, height: 11)
                    Circle()
                        .fill(curveTint)
                        .frame(width: 7, height: 7)
                }
                .accessibilityHidden(true)
            } else {
                Image(systemName: "exclamationmark.circle")
                    .foregroundStyle(DesignTokens.Colors.textTertiary)
                    .accessibilityHidden(true)
            }
            Text(text)
                .font(DesignTokens.TypeSize.metadataFont.monospacedDigit())
                .foregroundStyle(DesignTokens.Colors.textSecondary)
                .fixedSize(horizontal: false, vertical: true)
        }
    }

    /// Saves the draft; on success the draft takes the saved form, e.g. its trimmed name.
    private func save() -> Bool {
        let name = FixedRPMPresetEditing.normalizedName(curve.name)
        guard !name.isEmpty else {
            problem = String(localized: "请输入名称。")
            return false
        }
        guard !FanCurveEditing.hasName(name, in: state.curves, excluding: curve.id) else {
            problem = String(localized: "已有同名曲线。")
            return false
        }
        guard state.saveCurve(curve) else {
            problem =
                state.curveReadFailed
                ? String(localized: "无法读取已保存的曲线，未覆盖原有数据。")
                : String(localized: "无法保存曲线。")
            return false
        }
        problem = nil
        if let saved = state.curves.first(where: { $0.id == curve.id }) { curve = saved }
        return true
    }

    private func delete() {
        let id = curve.id
        Task {
            guard await state.deleteCurve(id: id, presets: draft.presets) else {
                problem = String(localized: "未能删除曲线。")
                return
            }
            if draft.curveDraft?.id == id { draft.curveDraft = nil }
        }
    }
}

// MARK: - Sensor

private struct SensorPicker: View {
    @Binding var sensorID: String
    let snapshot: HardwareSnapshot?

    var body: some View {
        let sensors = snapshot?.sensors ?? []
        let listed = sensorID == FanCurve.primarySensorID || sensors.contains { $0.id == sensorID }
        Picker("选择传感器", selection: $sensorID) {
            Text("芯片最高温度").tag(FanCurve.primarySensorID)
            ForEach(TemperatureSensorGroup.allCases, id: \.self) { group in
                let members = sensors.filter { $0.group == group }
                if !members.isEmpty {
                    Section(group.title) {
                        ForEach(members) { sensor in
                            Text(sensor.name).tag(sensor.id)
                        }
                    }
                }
            }
            // A sensor missing from this sample stays selectable, marked as unread.
            if !listed {
                Text("\(FanCurve.sensorName(sensorID, in: snapshot))（读不到）").tag(sensorID)
            }
        }
        .frame(maxWidth: 360, alignment: .leading)
    }
}

// MARK: - Chart

/// Temperature is encoded on the X-axis wash and raw-reading rule. Mint denotes output.
/// Point geometry and editing constraints remain in the core's Celsius coordinate space.
private struct FanCurveChart: View {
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

/// Output-colored handles become accent-colored when selected or held.
private struct PointHandle: View {
    enum Emphasis {
        case normal, hovered, selected, dragging
    }

    let emphasis: Emphasis
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        let active = emphasis == .selected || emphasis == .dragging
        let diameter: CGFloat = emphasis == .normal ? 10 : 12
        let halo: CGFloat = emphasis == .dragging ? 28 : 22
        ZStack {
            if emphasis != .normal {
                Circle()
                    .fill(
                        (active ? DesignTokens.Colors.accent : curveTint).opacity(
                            emphasis == .dragging ? 0.26 : 0.16)
                    )
                    .frame(width: halo, height: halo)
            }
            Circle()
                .fill(active ? DesignTokens.Colors.accent : DesignTokens.Colors.surface)
                .frame(width: diameter, height: diameter)
            Circle()
                .strokeBorder(active ? DesignTokens.Colors.surface : curveTint, lineWidth: 2)
                .frame(width: diameter, height: diameter)
        }
        .frame(width: 30, height: 30)
        .animation(
            DesignTokens.Motion.animation(for: .quick, reduceMotion: reduceMotion),
            value: emphasis)
    }
}

/// The estimated curve target stays distinct from editable handles.
private struct OutputMarker: View {
    var body: some View {
        ZStack {
            Circle().fill(curveTint.opacity(0.3)).frame(width: 22, height: 22)
            Circle().fill(curveTint).frame(width: 9, height: 9)
            Circle().strokeBorder(DesignTokens.Colors.surface, lineWidth: 1.5).frame(
                width: 9, height: 9)
        }
        .frame(width: 20, height: 20)
    }
}

/// The exact values of the point under the pointer or in hand.
private struct ValueBubble: View {
    let text: String

    var body: some View {
        Text(verbatim: text)
            .font(.system(size: 11, weight: .semibold).monospacedDigit())
            .foregroundStyle(DesignTokens.Colors.textPrimary)
            .padding(.horizontal, 8)
            .padding(.vertical, 4)
            .background(
                DesignTokens.Colors.surfaceRaised,
                in: RoundedRectangle(cornerRadius: DesignTokens.Corner.capsule))
            .fixedSize()
    }
}

private enum Grab: Equatable {
    case none, idle, active
}

/// An open hand over a point the pointer can grab, a closed one while dragging it.
private struct GrabCursor: ViewModifier {
    let grab: Grab

    func body(content: Content) -> some View {
        if #available(macOS 15.0, *) {
            content.pointerStyle(
                grab == .active ? .grabActive : grab == .idle ? .grabIdle : nil)
        } else {
            content.modifier(PushedGrabCursor(grab: grab))
        }
    }
}

/// macOS 13–14: push the hand while it applies, and always pop what was pushed.
private struct PushedGrabCursor: ViewModifier {
    let grab: Grab
    @State private var pushed = Grab.none

    func body(content: Content) -> some View {
        content
            .onChange(of: grab) { sync($0) }
            .onDisappear { sync(.none) }
    }

    private func sync(_ wanted: Grab) {
        guard wanted != pushed else { return }
        if pushed != .none { NSCursor.pop() }
        switch wanted {
        case .none: break
        case .idle: NSCursor.openHand.push()
        case .active: NSCursor.closedHand.push()
        }
        pushed = wanted
    }
}

// MARK: - Point controls

/// Exact values for the selected point, and buttons for adding and removing points; the same edits
/// the chart makes, reachable from the keyboard.
private struct PointControls: View {
    @Binding var points: [FanCurvePoint]
    @Binding var selection: Int?
    let unit: TemperatureUnit

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(spacing: 14) {
                if let index = selection, points.indices.contains(index) {
                    let point = points[index]
                    Text("点 \(index + 1)")
                        .font(DesignTokens.TypeSize.metadataFont)
                        .foregroundStyle(DesignTokens.Colors.accent)
                        .padding(.horizontal, 8)
                        .padding(.vertical, 4)
                        .background(
                            DesignTokens.Colors.accent.opacity(0.12),
                            in: RoundedRectangle(cornerRadius: DesignTokens.Corner.capsule))
                    Stepper(value: celsius(at: index), in: FanCurveEditing.temperatureRange, step: 1) {
                        Text(DisplayFormat.temperature(point.celsius, unit: unit, fractionDigits: 0))
                            .monospacedDigit()
                    }
                    .accessibilityLabel("点 \(index + 1) 的温度")
                    Stepper(value: percent(at: index), in: 0...100, step: 1) {
                        Text("\(DisplayFormat.number(point.percent, fractionDigits: 0))%")
                            .monospacedDigit()
                    }
                    .accessibilityLabel("点 \(index + 1) 的转速")
                } else {
                    Label("拖动点调整。双击空白处添加点，双击点将其删除。", systemImage: "hand.draw")
                        .foregroundStyle(DesignTokens.Colors.textSecondary)
                }
            }
            HStack(spacing: 8) {
                Spacer(minLength: 8)
                Button {
                    addPoint()
                } label: {
                    Label("添加点", systemImage: "plus")
                }
                .disabled(FanCurveEditing.insertingInWidestGap(points) == nil)
                Button {
                    removeSelected()
                } label: {
                    Label("删除点", systemImage: "minus")
                }
                .disabled(selection == nil || points.count <= FanCurveEditing.pointCount.lowerBound)
            }
        }
        .font(DesignTokens.TypeSize.metadataFont)
        .buttonStyle(SoftButtonStyle())
        .controlSize(.small)
    }

    private func celsius(at index: Int) -> Binding<Double> {
        Binding(
            get: { points.indices.contains(index) ? points[index].celsius : 0 },
            set: { value in
                guard points.indices.contains(index) else { return }
                points = FanCurveEditing.moving(
                    points, index: index,
                    to: FanCurvePoint(celsius: value, percent: points[index].percent))
            })
    }

    private func percent(at index: Int) -> Binding<Double> {
        Binding(
            get: { points.indices.contains(index) ? points[index].percent : 0 },
            set: { value in
                guard points.indices.contains(index) else { return }
                points = FanCurveEditing.moving(
                    points, index: index,
                    to: FanCurvePoint(celsius: points[index].celsius, percent: value))
            })
    }

    private func addPoint() {
        guard let inserted = FanCurveEditing.insertingInWidestGap(points) else { return }
        let added = inserted.indices.first { !points.contains(inserted[$0]) }
        points = inserted
        selection = added
    }

    private func removeSelected() {
        guard let index = selection, let removed = FanCurveEditing.removing(points, at: index)
        else {
            return
        }
        points = removed
        selection = nil
    }
}
