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

    private var sensorSections: [SelectMenu<String>.Section] {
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
        HStack(spacing: 10) {
            Text("选择传感器")
                .foregroundStyle(DesignTokens.Colors.textSecondary)
                .accessibilityHidden(true)
            SelectMenu(
                String(localized: "选择传感器"), selection: $sensorID, sections: sensorSections)
                .controlSize(.small)
                .frame(maxWidth: .infinity, alignment: .leading)
        }
        .frame(maxWidth: 360, alignment: .leading)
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
