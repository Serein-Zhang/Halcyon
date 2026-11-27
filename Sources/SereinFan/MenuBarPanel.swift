import HalcyonCore
import HalcyonUI
import MistCore
import SwiftUI

/// Compact menu-bar popover. The visible labels and fan-mode control are used by automation.
struct MenuBarPanel: View {
    @EnvironmentObject private var state: PanelState
    @EnvironmentObject private var model: AppModel
    @EnvironmentObject private var preferences: SensorPreferences
    @Environment(\.appActions) private var actions
    @AppStorage(SettingsKey.temperatureUnit) private var unit = AppSettings.standard.temperatureUnit

    var body: some View {
        let snapshot = state.snapshot
        VStack(alignment: .leading, spacing: 10) {
            header(snapshot)
            temperature(snapshot)
                .padding(12)
                .instrumentCard()
            if model.isEnabled(.sensors) {
                keySensors(snapshot)
                    .padding(12)
                    .instrumentCard()
            }
            if model.isEnabled(.fanControl) {
                fans(snapshot)
                    .padding(12)
                    .instrumentCard()
            }
            if model.isEnabled(.batteryPower) || model.isEnabled(.performance) {
                HStack(spacing: 8) {
                    if model.isEnabled(.batteryPower) {
                        MiniStat(
                            title: String(localized: "系统功耗"),
                            value: DisplayFormat.watts(snapshot?.power.systemWatts))
                        Divider().frame(height: 30)
                    }
                    if model.isEnabled(.performance) {
                        MiniStat(
                            title: String(localized: "CPU 占用"),
                            value: DisplayFormat.percent(snapshot?.cpuUsage))
                        if model.isEnabled(.batteryPower) {
                            Divider().frame(height: 30)
                        }
                    }
                    if model.isEnabled(.batteryPower) {
                        MiniStat(
                            title: String(localized: "电池"),
                            value: DisplayFormat.percent(
                                (snapshot?.power.battery?.chargePercent).map { $0 / 100 }))
                    }
                }
                .padding(12)
                .instrumentCard()
            }
            if model.isEnabled(.fanControl) {
                QuickControl()
                    .padding(12)
                    .instrumentCard()
            }
            footer
        }
        .padding(14)
        .frame(width: 414)
        .tint(.accentColor)
        .environment(\.surfaceIsActive, model.popoverVisible)
    }

    private func header(_ snapshot: HardwareSnapshot?) -> some View {
        HStack(spacing: 10) {
            BrandGlyph()
                .foregroundStyle(.primary)
                .frame(width: 20, height: 12)
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 1) {
                Text("清晏")
                    .font(.app(.headline))
                    .accessibilityAddTraits(.isHeader)
                Text(verbatim: snapshot?.model ?? String(localized: "等待读取机型"))
                    .font(.app(.caption))
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
            }
            Spacer(minLength: 8)
            Button {
                actions.showMainWindow(nil)
            } label: {
                Label("打开主窗口", systemImage: "macwindow")
            }
            .buttonStyle(QuietButtonStyle())
            .controlSize(.small)
        }
    }

    private func temperature(_ snapshot: HardwareSnapshot?) -> some View {
        let reading = snapshot?.temperature
        let celsius = reading.flatMap { $0.celsius.isFinite ? $0.celsius : nil }
        let history = model.history
        let end = history.latest?.date ?? Date()
        let start = end.addingTimeInterval(-30 * 60)
        let points = TelemetryHistory.downsample(
            TelemetryHistory.series(
                history.samples(since: start), maximumGap: max(history.intervalSeconds * 3, 6),
                value: \.temperature),
            maximumCount: 240)
        return VStack(alignment: .leading, spacing: 8) {
            HStack(alignment: .center, spacing: 12) {
                Readout(
                    label: String(localized: "温度"),
                    value: DisplayFormat.temperatureValue(celsius, unit: unit),
                    unit: unit.symbol, size: 30,
                    color: TemperatureScale.valueColor(celsius))
                Spacer(minLength: 8)
                PressureLabel(pressure: snapshot?.pressure)
            }
            Text(
                verbatim: reading?.label
                    ?? (snapshot == nil ? String(localized: "等待读取") : String(localized: "不可用"))
            )
            .font(.app(.caption))
            .foregroundStyle(.secondary)
            ScaleBar(
                fraction: celsius.map { min(max(($0 - 20) / 90, 0), 1) },
                color: TemperatureScale.valueColor(celsius))
            HStack(spacing: 8) {
                Text("近 30 分钟")
                    .font(.app(.caption2))
                    .foregroundStyle(.secondary)
                Sparkline(
                    points: points, domain: start...end, tint: TemperatureScale.valueColor(celsius),
                    minimumSpan: 3
                )
                .frame(height: 24)
            }
            .help(
                history.historyMinutes < 30
                    ? String(localized: "当前历史长度为 \(history.historyMinutes) 分钟；图中仅显示已保留的数据。")
                    : String(localized: "主温度的最近 30 分钟变化。")
            )
            .accessibilityElement(children: .ignore)
            .accessibilityLabel("最近 30 分钟温度变化")
            .accessibilityValue(DisplayFormat.temperature(celsius, unit: unit))
        }
    }

    private func keySensors(_ snapshot: HardwareSnapshot?) -> some View {
        let items = Array(
            KeySensorSelection.items(
                sensors: snapshot?.sensors ?? [], favoriteIDs: preferences.favoriteSensorIDs,
                catalog: model.history.sensorCatalog
            ).prefix(4))
        return VStack(alignment: .leading, spacing: 6) {
            SectionHeader(String(localized: "关键传感器"))
            if items.isEmpty {
                Text("—")
                    .font(.app(.caption))
                    .foregroundStyle(.secondary)
            } else {
                ForEach(items) { item in
                    Button {
                        actions.showMainWindow(.sensors)
                    } label: {
                        HStack(spacing: 8) {
                            Text(verbatim: item.name)
                                .lineLimit(1)
                            Spacer(minLength: 8)
                            Text(DisplayFormat.temperature(item.sensor?.celsius, unit: unit))
                                .monospacedDigit()
                                .foregroundStyle(TemperatureScale.valueColor(item.sensor?.celsius))
                        }
                        .font(.app(.caption))
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(RowButtonStyle())
                    .accessibilityLabel("传感器 \(item.name)")
                    .accessibilityValue(DisplayFormat.temperature(item.sensor?.celsius, unit: unit))
                    .accessibilityHint("打开传感器页面")
                }
            }
        }
    }

    private func fans(_ snapshot: HardwareSnapshot?) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("风扇实际转速").font(.app(.subheadline).weight(.semibold))
            switch snapshot?.fans {
            case .available(let fans) where !fans.isEmpty:
                ForEach(fans) { fan in
                    CompactFanRow(fan: fan)
                }
            case .available, .unavailable:
                Text("风扇读数不可用").foregroundStyle(.secondary)
            case .fanless:
                Text("此机型没有风扇").foregroundStyle(.secondary)
            case .unsupported:
                Text("不支持风扇监测").foregroundStyle(.secondary)
            case .notSampled, nil:
                Text("等待读取").foregroundStyle(.secondary)
            }
        }
    }

    private var footer: some View {
        HStack {
            Spacer()
            Button("退出清晏") { actions.quit() }
                .buttonStyle(QuietButtonStyle())
        }
        .controlSize(.small)
    }
}

private struct CompactFanRow: View {
    let fan: FanReading
    @EnvironmentObject private var state: PanelState

    var body: some View {
        let range = ScaleBar.fanRange(fan)
        let target = fan.targetRPM.flatMap { $0.isFinite && $0 >= 0 ? $0 : nil }
        let spokenSpeed = DisplayFormat.rpm(fan.rpm)
        VStack(spacing: 6) {
            HStack(spacing: 8) {
                FanGlyph(rpm: fan.rpm, tint: Theme.fanColor(fan.id))
                Text("风扇 \(fan.id + 1)")
                Spacer(minLength: 8)
                Text(DisplayFormat.rpmValue(fan.rpm))
                    .font(.system(size: 15 + Theme.fontIncrease, weight: .medium).monospacedDigit())
                Text("RPM")
                    .font(.app(.caption))
                    .foregroundStyle(.secondary)
            }
            FanProgressBar(
                fraction: ScaleBar.fraction(fan.rpm, in: range),
                target: ScaleBar.fraction(target, in: range),
                controlling: state.status.isFanfoldControlling, tint: Theme.fanColor(fan.id))
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("风扇 \(fan.id + 1)")
        .accessibilityValue(
            spokenSpeed == DisplayFormat.unavailable ? String(localized: "不可用") : spokenSpeed)
    }
}

private struct MiniStat: View {
    let title: String
    let value: String

    var body: some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(title)
                .font(.app(.caption))
                .foregroundStyle(.secondary)
                .lineLimit(1)
            Text(verbatim: value)
                .font(.app(.callout).monospacedDigit())
                .lineLimit(1)
                .minimumScaleFactor(0.8)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .accessibilityElement(children: .combine)
    }
}

/// System automatic and the boost levels; presets and custom targets live in the main window,
/// which also presents the install sheet when a mode needs the helper.
private struct QuickControl: View {
    @EnvironmentObject private var state: PanelState
    @EnvironmentObject private var draft: FanControlDraft
    @Environment(\.appActions) private var actions

    var body: some View {
        let status = state.status
        let unsupported: Bool = {
            if case .unsupported = state.controlSupport { return true }
            return false
        }()
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 8) {
                Picker("风扇模式", selection: selection) {
                    Text("自动").tag(Optional(FanMode.automatic))
                    ForEach(BoostLevel.allCases, id: \.self) { level in
                        Text(level.title).tag(Optional(FanMode.boost(level)))
                    }
                }
                .pickerStyle(.segmented)
                .labelsHidden()
                .disabled(unsupported || state.helper == .installing || state.isBusy)
                Button("更多…") { actions.showMainWindow(.fanControl) }
                    .buttonStyle(QuietButtonStyle(isLink: true))
                    .controlSize(.small)
            }
            Text(
                "当前：\(state.mode.title(presets: draft.presets, curves: state.curves)) · \(status.detail(presets: draft.presets, curves: state.curves))"
            )
            .font(.app(.caption))
            .foregroundStyle(.secondary)
            .lineLimit(2)
            .fixedSize(horizontal: false, vertical: true)
            .motion(Motion.status, value: status, moves: false)
        }
    }

    /// A preset or custom mode selects none of the four segments.
    private var selection: Binding<FanMode?> {
        Binding(
            get: {
                switch state.mode {
                case .automatic, .boost: return state.mode
                default: return nil
                }
            },
            set: { mode in
                guard let mode else { return }
                Task {
                    await state.select(mode, presets: draft.presets)
                    if state.installRequest != nil { actions.showMainWindow(.fanControl) }
                }
            })
    }
}
