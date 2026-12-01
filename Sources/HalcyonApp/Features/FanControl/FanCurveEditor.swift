import HalcyonCore
import HalcyonPlatform
import HalcyonUI
import SwiftUI

/// Fan output is a data series, not a page decoration.
var curveTint: Color { DesignTokens.Colors.fan1 }

/// Edits one curve: drag a point, double-click empty space to add one or a point to remove it,
/// and pick the sensor. Nothing reaches the fans until 「应用」; 「保存」 only saves.
struct FanCurveEditor: View {
    @Binding var curve: FanCurve
    let fans: [FanReading]
    let locked: Bool
    let snapshotUpdates: SampledValue<HardwareSnapshot?>
    @EnvironmentObject private var state: PanelState
    @EnvironmentObject private var draft: FanControlDraft
    @AppStorage(SettingsKey.temperatureUnit) private var unit = AppSettings.standard.temperatureUnit
    @State private var selection: Int?
    @State private var problem: String?
    @State private var confirmingDelete = false

    var body: some View {
        let saved = state.curves.first { $0.id == curve.id }
        VStack(alignment: .leading, spacing: DesignTokens.Spacing.cardGap) {
            CardHeaderRow(
                saved == nil ? String(localized: "新曲线") : String(localized: "编辑曲线"),
                symbol: "chart.xyaxis.line", tint: curveTint
            ) {
                HStack(spacing: 12) {
                    if saved != nil, saved != curve {
                        StatusCapsule(
                            title: String(localized: "有未存储的修改"),
                            color: DesignTokens.Colors.statusAttention)
                    }
                    Button("收起") { draft.curveDraft = nil }
                        .buttonStyle(QuietButtonStyle())
                }
            }
            ViewThatFits(in: .horizontal) {
                HStack(spacing: 16) {
                    curveName
                    SensorPicker(sensorID: $curve.sensorID, snapshotUpdates: snapshotUpdates)
                }
                .fixedSize(horizontal: true, vertical: false)
                VStack(alignment: .leading, spacing: 12) {
                    curveName
                    SensorPicker(sensorID: $curve.sensorID, snapshotUpdates: snapshotUpdates)
                }
                .frame(maxWidth: .infinity, alignment: .leading)
            }
            VStack(alignment: .leading, spacing: 12) {
                FanCurveLiveContent(
                    curve: $curve, fans: fans, selection: $selection, unit: unit,
                    snapshotUpdates: snapshotUpdates)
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
        .frame(minWidth: 140, idealWidth: 240, maxWidth: 300)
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
private struct FanCurveLiveContent: View {
    @Binding var curve: FanCurve
    let fans: [FanReading]
    @Binding var selection: Int?
    let unit: TemperatureUnit
    @ObservedObject var snapshotUpdates: SampledValue<HardwareSnapshot?>
    @EnvironmentObject private var state: PanelState
    @Environment(\.colorScheme) private var colorScheme

    var body: some View {
        let snapshot = snapshotUpdates.value
        let celsius = curve.reading(in: snapshot)
        let output = celsius == nil ? nil : state.outputCelsius(for: curve)
        VStack(alignment: .leading, spacing: 12) {
            reading(celsius, output: output, snapshot: snapshot)
            FanCurveChart(
                points: $curve.points, selection: $selection, celsius: celsius,
                outputCelsius: output, fans: fans, unit: unit
            )
            .frame(height: 230)
        }
    }

    /// Raw sensor temperature and draft-curve estimates, never actual fan readings.
    @ViewBuilder private func reading(
        _ celsius: Double?, output: Double?, snapshot: HardwareSnapshot?
    ) -> some View {
        if let celsius, let output {
            let temperature = DisplayFormat.temperature(celsius, unit: unit, fractionDigits: 0)
            let temperatureColor =
                TemperatureRamp.color(at: celsius, scheme: colorScheme) ?? DesignTokens.Colors.textTertiary
            let percent = "\(DisplayFormat.number(curve.percent(at: output), fractionDigits: 0))%"
            let targets = curve.targets(at: output, for: fans)
            let estimate = fans.reduce(into: String(localized: "预估输出 \(percent)")) { estimate, fan in
                let rpm = targets?[fan.id].map { DisplayFormat.rpm(Double($0)) }
                    ?? DisplayFormat.unavailable
                estimate += " · "
                estimate += String(localized: "风扇 \(fan.id + 1) \(rpm)")
            }
            let currentReading = HStack(alignment: .firstTextBaseline, spacing: 6) {
                Path { path in
                    path.move(to: CGPoint(x: 0, y: 0.5))
                    path.addLine(to: CGPoint(x: 15, y: 0.5))
                }
                .stroke(temperatureColor, style: StrokeStyle(lineWidth: 1, dash: [3, 3]))
                .frame(width: 15, height: 1)
                .alignmentGuide(.firstTextBaseline) { $0[VerticalAlignment.center] + 3 }
                .accessibilityHidden(true)
                Text("当前 \(temperature)")
                    .foregroundStyle(temperatureColor)
            }
            let estimatedOutput = HStack(alignment: .firstTextBaseline, spacing: 6) {
                Circle()
                    .fill(curveTint)
                    .frame(width: 7, height: 7)
                    .alignmentGuide(.firstTextBaseline) { $0[VerticalAlignment.center] + 3 }
                    .accessibilityHidden(true)
                Text(verbatim: estimate)
                    .fixedSize(horizontal: false, vertical: true)
            }
            ViewThatFits(in: .horizontal) {
                HStack(alignment: .firstTextBaseline, spacing: 16) {
                    currentReading.fixedSize(horizontal: true, vertical: false)
                    estimatedOutput.fixedSize(horizontal: true, vertical: false)
                }
                VStack(alignment: .leading, spacing: 4) {
                    currentReading
                    estimatedOutput
                }
            }
            .font(DesignTokens.TypeSize.metadataFont.monospacedDigit())
            .foregroundStyle(DesignTokens.Colors.textSecondary)
        } else {
            let sensor = FanCurve.sensorName(curve.sensorID, in: snapshot)
            HStack(alignment: .firstTextBaseline, spacing: 6) {
                Image(systemName: "exclamationmark.circle")
                    .foregroundStyle(DesignTokens.Colors.textTertiary)
                    .accessibilityHidden(true)
                Text("\(sensor) 读不到，曲线暂时无法使用。")
                    .fixedSize(horizontal: false, vertical: true)
            }
            .font(DesignTokens.TypeSize.metadataFont)
            .foregroundStyle(DesignTokens.Colors.textSecondary)
        }
    }
}

// MARK: - Sensor

private struct SensorPicker: View {
    @Binding var sensorID: String
    @ObservedObject var snapshotUpdates: SampledValue<HardwareSnapshot?>

    private var sensorSections: [SelectMenu<String>.Section] {
        let snapshot = snapshotUpdates.value
        let sensors = snapshot?.sensors ?? []
        let listed = sensorID == FanCurve.primarySensorID || sensors.contains { $0.id == sensorID }
        var sections: [SelectMenu<String>.Section] = [
            .init(
                id: 0,
                options: [.init(String(localized: "芯片最高温度"), value: FanCurve.primarySensorID)])
        ]
        for (index, group) in TemperatureSensorGroup.allCases.enumerated() {
            let members = sensors.filter { $0.group == group }
            guard !members.isEmpty else { continue }
            sections.append(
                .init(
                    group.title, id: index + 1,
                    options: members.map { .init($0.name, value: $0.id) }))
        }
        // A sensor missing from this sample stays selectable, marked as unread.
        if !listed {
            sections.append(
                .init(
                    id: TemperatureSensorGroup.allCases.count + 1,
                    options: [
                        .init(
                            String(
                                localized:
                                    "\(FanCurve.sensorName(sensorID, in: snapshot))（读不到）"),
                            value: sensorID)
                    ]))
        }
        return sections
    }

    var body: some View {
        let sections = sensorSections
        let selectedTitle = SelectMenuLogic.selectedTitle(
            selection: sensorID, sections: sections, placeholder: nil)
        ViewThatFits(in: .horizontal) {
            HStack(spacing: 10) {
                label
                picker(sections, selectedTitle: selectedTitle)
            }
            .fixedSize(horizontal: true, vertical: false)
            VStack(alignment: .leading, spacing: DesignTokens.Spacing.x2) {
                label
                picker(sections, selectedTitle: selectedTitle)
                    .frame(maxWidth: .infinity)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private var label: some View {
        Text("选择传感器")
            .foregroundStyle(DesignTokens.Colors.textSecondary)
            .accessibilityHidden(true)
    }

    private func picker(_ sections: [SelectMenu<String>.Section], selectedTitle: String) -> some View {
        SelectMenu(
            String(localized: "选择传感器"), selection: $sensorID, sections: sections)
            .controlSize(.small)
            .help(selectedTitle)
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
        let details = pointDetails
        let actions = pointActions
        ViewThatFits(in: .horizontal) {
            HStack(spacing: 12) {
                details.fixedSize(horizontal: true, vertical: false)
                Spacer(minLength: 0)
                actions
            }
            VStack(alignment: .leading, spacing: 8) {
                details
                HStack(spacing: 0) {
                    Spacer(minLength: 0)
                    actions
                }
            }
        }
        .font(DesignTokens.TypeSize.metadataFont.monospacedDigit())
        .controlSize(.small)
    }

    @ViewBuilder private var pointDetails: some View {
        if let index = selection, points.indices.contains(index) {
            let point = points[index]
            HStack(spacing: 12) {
                HStack(spacing: 4) {
                    navigationButton("上一个点", symbol: "chevron.left", destination: index - 1)
                    Text("点 \(index + 1)")
                        .foregroundStyle(DesignTokens.Colors.accentText)
                    navigationButton("下一个点", symbol: "chevron.right", destination: index + 1)
                }
                Stepper(
                    value: pointValue(at: index, displayed: point, field: \.celsius),
                    in: FanCurveEditing.temperatureRange, step: 1
                ) {
                    Text(DisplayFormat.temperature(point.celsius, unit: unit, fractionDigits: 0))
                        .frame(minWidth: 48, alignment: .trailing)
                }
                .accessibilityLabel("点 \(index + 1) 的温度")
                Stepper(value: pointValue(at: index, displayed: point, field: \.percent), in: 0...100, step: 1) {
                    Text("\(DisplayFormat.number(point.percent, fractionDigits: 0))%")
                        .frame(minWidth: 34, alignment: .trailing)
                }
                .accessibilityLabel("点 \(index + 1) 的转速")
            }
        } else {
            Label("拖动点调整，双击空白处添加、双击点删除；选中后可用方向键微调。", systemImage: "hand.draw")
                .foregroundStyle(DesignTokens.Colors.textSecondary)
                .fixedSize(horizontal: false, vertical: true)
        }
    }

    private var pointActions: some View {
        HStack(spacing: 8) {
            Button(action: addPoint) { Label("添加点", systemImage: "plus") }
                .disabled(FanCurveEditing.insertingInWidestGap(points) == nil)
            Button(action: removeSelected) { Label("删除点", systemImage: "minus") }
                .disabled(selection == nil || points.count <= FanCurveEditing.pointCount.lowerBound)
        }
        .buttonStyle(SoftButtonStyle())
        .fixedSize(horizontal: true, vertical: false)
    }

    private func navigationButton(_ title: LocalizedStringKey, symbol: String, destination: Int) -> some View {
        Button {
            selection = destination
        } label: {
            Image(systemName: symbol)
                .frame(width: 20, height: 20)
        }
        .buttonStyle(QuietButtonStyle())
        .foregroundStyle(DesignTokens.Colors.textSecondary)
        .help(Text(title))
        .accessibilityLabel(Text(title))
        .disabled(!points.indices.contains(destination))
    }

    private func pointValue(
        at index: Int, displayed point: FanCurvePoint, field: WritableKeyPath<FanCurvePoint, Double>
    ) -> Binding<Double> {
        Binding(
            get: { points.indices.contains(index) ? points[index][keyPath: field] : point[keyPath: field] },
            set: { value in
                guard points.indices.contains(index) else { return }
                var target = points[index]
                target[keyPath: field] = value
                points = FanCurveEditing.moving(points, index: index, to: target)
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
