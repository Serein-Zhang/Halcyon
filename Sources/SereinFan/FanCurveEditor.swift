import Charts
import HalcyonCore
import HalcyonUI
import MistCore
import SwiftUI

/// Edits one curve: drag a point, double-click empty space to add one or a point to remove it,
/// and pick the sensor. Nothing reaches the fans until 「应用」; 「保存」 only saves.
struct FanCurveEditor: View {
    @Binding var curve: FanCurve
    let fans: [FanReading]
    let locked: Bool
    @EnvironmentObject private var state: PanelState
    @EnvironmentObject private var draft: FanControlDraft
    @AppStorage(SettingsKey.temperatureUnit) private var unit = AppSettings.standard.temperatureUnit
    @State private var selection: Int?
    @State private var problem: String?
    @State private var confirmingDelete = false

    var body: some View {
        let saved = state.curves.first { $0.id == curve.id }
        let celsius = curve.reading(in: state.snapshot)
        // The output follows the smoothed reading while this curve is in control.
        let output = celsius == nil ? nil : state.outputCelsius(for: curve)
        VStack(alignment: .leading, spacing: Theme.rowSpacing) {
            CardHeader(saved == nil ? String(localized: "新曲线") : String(localized: "曲线"), symbol: "chart.xyaxis.line") {
                HStack(spacing: 12) {
                    if saved != nil, saved != curve {
                        Text("有未存储的修改")
                    }
                    Button("收起") { draft.curveDraft = nil }
                        .buttonStyle(QuietButtonStyle(isLink: true))
                }
            }
            VStack(alignment: .leading, spacing: 14) {
                HStack(spacing: 12) {
                    AccessibleDraftTextField(
                        placeholder: String(localized: "曲线名称"), text: $curve.name, accessibilityLabel: String(localized: "曲线名称"))
                        .frame(width: 180)
                    SensorPicker(sensorID: $curve.sensorID, snapshot: state.snapshot)
                    Spacer(minLength: 0)
                }
                FanCurveChart(
                    points: $curve.points, selection: $selection, celsius: celsius,
                    outputCelsius: output, fans: fans, unit: unit
                )
                .frame(height: 220)
                PointControls(points: $curve.points, selection: $selection, unit: unit)
                reading(celsius, output: output)
            }
            .padding(14)
            .background(
                Theme.panel,
                in: RoundedRectangle(cornerRadius: Theme.panelRadius, style: .continuous))
            if let problem {
                Text(problem)
                    .font(.app(.caption))
                    .foregroundStyle(Theme.alarm)
            }
            HStack(spacing: 10) {
                if saved != nil {
                    Button("删除…", role: .destructive) { confirmingDelete = true }
                        .disabled(state.isBusy)
                }
                Spacer(minLength: 12)
                Button("保存") { _ = save() }
                    .disabled(saved == curve || state.curveReadFailed)
                Button("应用") {
                    guard save() else { return }
                    let mode = FanMode.curve(curve.id)
                    Task { await state.select(mode, presets: draft.presets) }
                }
                .buttonStyle(.borderedProminent)
                .disabled(locked || fans.isEmpty || state.curveReadFailed)
            }
        }
        .confirmationDialog("删除曲线「\(curve.name)」？", isPresented: $confirmingDelete) {
            Button("删除", role: .destructive) { delete() }
        } message: {
            if state.mode.curveID == curve.id {
                Text("这条曲线正在使用，删除前会先交回系统自动。")
            }
        }
    }

    /// The raw reading, and the output for `output`, the temperature the curve follows.
    private func reading(_ celsius: Double?, output: Double?) -> some View {
        let text: String
        if let celsius, let output {
            let temperature = DisplayFormat.temperature(celsius, unit: unit, fractionDigits: 0)
            let percent = DisplayFormat.number(curve.percent(at: output), fractionDigits: 0)
            let targets = curve.targets(at: output, for: fans).map { " · \(DisplayFormat.targets($0))" }
            let value = "\(percent)%\(targets ?? "")"
            text = String(localized: "当前 \(temperature) → \(value)")
        } else {
            text = String(localized: "\(FanCurve.sensorName(curve.sensorID, in: state.snapshot)) 读不到，曲线暂时无法使用。")
        }
        return Text(text)
            .font(.system(size: 11 + Theme.fontIncrease, design: .monospaced))
            .foregroundStyle(.secondary)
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
            problem = state.curveReadFailed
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
        .fixedSize()
    }
}

// MARK: - Chart

/// The curve on a 20…110 °C by 0…100 % plane. In the heat color: a rule at the sensor's raw
/// reading, and the current output on the curve at the reading it follows.
private struct FanCurveChart: View {
    @Binding var points: [FanCurvePoint]
    @Binding var selection: Int?
    let celsius: Double?
    let outputCelsius: Double?
    let fans: [FanReading]
    let unit: TemperatureUnit
    @State private var drag: PointDrag?

    private static let hitRadius: CGFloat = 10
    private static let percentTicks: [Double] = [0, 25, 50, 75, 100]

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
        let domain = unit.value(fromCelsius: range.lowerBound)...unit.value(fromCelsius: range.upperBound)
        let rpmRange = sharedRange
        Chart {
            curveLine(in: domain)
            readingMarks
            pointMarks
        }
        .chartXScale(domain: domain)
        .chartYScale(domain: 0...100)
        .chartXAxis {
            AxisMarks(values: .automatic(desiredCount: 6)) { value in
                AxisGridLine(stroke: StrokeStyle(lineWidth: 0.5)).foregroundStyle(Theme.faint)
                AxisValueLabel(anchor: .top) {
                    if let degrees = value.as(Double.self) {
                        Text("\(Int(degrees.rounded()))\(unit.symbol)")
                    }
                }
                .font(.system(size: 11 + Theme.fontIncrease, design: .monospaced))
                .foregroundStyle(Theme.faint)
            }
        }
        .chartYAxis {
            AxisMarks(position: .leading, values: Self.percentTicks) { value in
                AxisGridLine(stroke: StrokeStyle(lineWidth: 0.5)).foregroundStyle(Theme.faint)
                AxisValueLabel {
                    if let percent = value.as(Double.self) {
                        Text("\(Int(percent))%")
                    }
                }
                .font(.system(size: 11 + Theme.fontIncrease, design: .monospaced))
                .foregroundStyle(Theme.faint)
            }
            // RPM only when every fan shares one range, so the labels hold for all of them.
            AxisMarks(position: .trailing, values: rpmRange == nil ? [] : [0.0, 50, 100]) { value in
                AxisValueLabel {
                    if let percent = value.as(Double.self), let rpmRange {
                        Text(DisplayFormat.rpm(FanTargetMath.target(fraction: percent / 100, in: rpmRange)))
                    }
                }
                .font(.system(size: 11 + Theme.fontIncrease, design: .monospaced))
                .foregroundStyle(Theme.faint)
            }
        }
        .chartOverlay { proxy in
            GeometryReader { geometry in
                Rectangle()
                    .fill(.clear)
                    .contentShape(Rectangle())
                    .gesture(dragGesture(proxy, geometry))
                    .simultaneousGesture(doubleClick(proxy, geometry))
            }
        }
        // Points follow the pointer; animating them would make them lag behind it.
        .transaction { $0.animation = nil }
        .accessibilityElement(children: .contain)
        .accessibilityLabel("风扇曲线")
    }

    /// The range every fan shares; nil when ranges differ or any is unknown.
    private var sharedRange: ClosedRange<Int>? {
        let ranges = fans.compactMap(FixedRPMPresetEditing.range(for:))
        guard let first = ranges.first, ranges.count == fans.count, ranges.allSatisfy({ $0 == first })
        else { return nil }
        return first
    }

    private var plotted: [Plotted] {
        points.enumerated().map { index, point in
            Plotted(id: index, x: unit.value(fromCelsius: point.celsius), y: point.percent)
        }
    }

    /// The points joined, extended flat to both edges where the curve holds its end values.
    @ChartContentBuilder
    private func curveLine(in domain: ClosedRange<Double>) -> some ChartContent {
        let line =
            [Plotted(id: -1, x: domain.lowerBound, y: points.first?.percent ?? 0)] + plotted
            + [Plotted(id: points.count, x: domain.upperBound, y: points.last?.percent ?? 100)]
        ForEach(line) { point in
            LineMark(x: .value("温度", point.x), y: .value("输出", point.y))
                .foregroundStyle(Theme.fanColor(0))
                .lineStyle(StrokeStyle(lineWidth: 1.5, lineCap: .round, lineJoin: .round))
        }
    }

    @ChartContentBuilder
    private var readingMarks: some ChartContent {
        if let celsius, let outputCelsius {
            RuleMark(x: .value("当前温度", plottedX(celsius)))
                .foregroundStyle(TemperatureScale.valueColor(celsius))
                .lineStyle(StrokeStyle(lineWidth: 1))
            PointMark(
                x: .value("跟随温度", plottedX(outputCelsius)),
                y: .value("当前输出", FanCurve.percent(at: outputCelsius, points: points))
            )
            .foregroundStyle(Color.accentColor)
            .symbolSize(70)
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
            let temperature = DisplayFormat.temperature(points[point.id].celsius, unit: unit, fractionDigits: 0)
            let percent = "\(Int(point.y))%"
            PointMark(x: .value("温度", point.x), y: .value("输出", point.y))
                .foregroundStyle(point.id == selection ? Color.accentColor : Color.secondary)
                .symbolSize(point.id == selection ? 110 : 60)
                .accessibilityLabel("点 \(point.id + 1)")
                .accessibilityValue(String(localized: "\(temperature)，\(percent)"))
        }
    }

    private func dragGesture(_ proxy: ChartProxy, _ geometry: GeometryProxy) -> some Gesture {
        DragGesture(minimumDistance: 0)
            .onChanged { value in
                guard let frame = Self.plotFrame(proxy, in: geometry) else { return }
                if drag == nil {
                    guard let index = nearestPoint(to: value.startLocation, proxy: proxy, frame: frame),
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

// MARK: - Point controls

/// Exact values for the selected point, and buttons for adding and removing points; the same edits
/// the chart makes, reachable from the keyboard.
private struct PointControls: View {
    @Binding var points: [FanCurvePoint]
    @Binding var selection: Int?
    let unit: TemperatureUnit

    var body: some View {
        HStack(spacing: 14) {
            if let index = selection, points.indices.contains(index) {
                let point = points[index]
                Text("点 \(index + 1)")
                    .foregroundStyle(.secondary)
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
                Text("拖动点调整。双击空白处添加点，双击点将其删除。")
                    .foregroundStyle(.secondary)
            }
            Spacer(minLength: 8)
            Button("添加点") { addPoint() }
                .disabled(FanCurveEditing.insertingInWidestGap(points) == nil)
            Button("删除点") { removeSelected() }
                .disabled(selection == nil || points.count <= FanCurveEditing.pointCount.lowerBound)
        }
        .font(.app(.callout))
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
        guard let index = selection, let removed = FanCurveEditing.removing(points, at: index) else {
            return
        }
        points = removed
        selection = nil
    }
}
