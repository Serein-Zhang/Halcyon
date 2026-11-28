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
    @AppStorage(SettingsKey.samplingInterval) private var samplingInterval = AppSettings.standard
        .samplingInterval

    var body: some View {
        let snapshot = state.snapshot
        VStack(alignment: .leading, spacing: 10) {
            header(snapshot)
                .padding(.horizontal, 2)
                .padding(.bottom, 2)
            temperature(snapshot)
                .padding(14)
                .instrumentCard()
            if model.isEnabled(.batteryPower) || model.isEnabled(.performance) {
                stats(snapshot)
            }
            if model.isEnabled(.sensors) {
                keySensors(snapshot)
                    .padding(14)
                    .instrumentCard()
            }
            if model.isEnabled(.fanControl) {
                VStack(alignment: .leading, spacing: 14) {
                    fans(snapshot)
                    Divider()
                    QuickControl()
                }
                .padding(14)
                .instrumentCard()
            }
            footer(snapshot)
        }
        .padding(14)
        .frame(width: 414)
        .tint(Theme.accent)
        .environment(\.surfaceIsActive, model.popoverVisible)
        .environment(\.readingInterval, samplingInterval.seconds)
    }

    private func header(_ snapshot: HardwareSnapshot?) -> some View {
        HStack(spacing: 10) {
            BrandPaperTile(size: 30)
            VStack(alignment: .leading, spacing: 1) {
                Text("清晏")
                    .font(.system(size: 15 + Theme.fontIncrease, weight: .bold))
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
            .buttonStyle(SoftButtonStyle())
            .controlSize(.small)
        }
    }

    /// The reading beside its last half hour, macOS's thermal pressure, and where the reading sits
    /// on the display scale.
    private func temperature(_ snapshot: HardwareSnapshot?) -> some View {
        let reading = snapshot?.temperature
        let celsius = reading.flatMap { $0.celsius.isFinite ? $0.celsius : nil }
        let color = TemperatureScale.valueColor(celsius)
        let spoken = DisplayFormat.temperature(celsius, unit: unit)
        let history = model.history
        let end = history.latest?.date ?? Date()
        let start = end.addingTimeInterval(-30 * 60)
        let points = TelemetryHistory.downsample(
            TelemetryHistory.series(
                history.samples(since: start), maximumGap: max(history.intervalSeconds * 3, 6),
                value: \.temperature),
            maximumCount: 240)
        return VStack(alignment: .leading, spacing: 10) {
            HStack(alignment: .center, spacing: 8) {
                Text("温度")
                    .font(.app(.subheadline).weight(.semibold))
                Text(
                    verbatim: reading?.label
                        ?? (snapshot == nil ? String(localized: "等待读取") : String(localized: "不可用"))
                )
                .font(.app(.caption))
                .foregroundStyle(.secondary)
                .lineLimit(1)
                Spacer(minLength: 8)
                PressureLabel(pressure: snapshot?.pressure)
            }
            HStack(alignment: .bottom, spacing: 16) {
                RollingReadout(
                    text: DisplayFormat.temperatureValue(celsius, unit: unit),
                    font: .instrumentDigits(size: 34, weight: .light),
                    color: celsius == nil ? .secondaryLabelColor : NSColor(color),
                    unit: celsius == nil ? nil : unit.symbol,
                    unitFont: .instrumentDigits(size: 15, weight: .light)
                )
                .fixedSize()
                .accessibilityElement(children: .ignore)
                .accessibilityLabel("温度")
                .accessibilityValue(
                    spoken == DisplayFormat.unavailable ? String(localized: "不可用") : spoken)
                VStack(alignment: .trailing, spacing: 3) {
                    Sparkline(points: points, domain: start...end, tint: color, minimumSpan: 3)
                        .frame(height: 34)
                    Text("近 30 分钟")
                        .font(.app(.caption2))
                        .foregroundStyle(.tertiary)
                }
                .help(
                    history.historyMinutes < 30
                        ? String(localized: "当前历史长度为 \(history.historyMinutes) 分钟；图中仅显示已保留的数据。")
                        : String(localized: "主温度的最近 30 分钟变化。")
                )
                .accessibilityElement(children: .ignore)
                .accessibilityLabel("最近 30 分钟温度变化")
                .accessibilityValue(spoken)
            }
            ScaleBar(
                fraction: celsius.map(TemperatureScale.gaugeFraction), color: color,
                temperature: true)
        }
    }

    private func stats(_ snapshot: HardwareSnapshot?) -> some View {
        ViewThatFits(in: .horizontal) {
            HStack(alignment: .top, spacing: 4) {
                statReadings(snapshot, rowLayout: false)
            }
            VStack(alignment: .leading, spacing: 4) {
                statReadings(snapshot, rowLayout: true)
            }
        }
        .padding(8)
        .instrumentCard()
    }

    @ViewBuilder
    private func statReadings(_ snapshot: HardwareSnapshot?, rowLayout: Bool) -> some View {
        if model.isEnabled(.batteryPower) {
            StatReading(
                page: .batteryPower, symbol: "bolt.fill",
                title: String(localized: "系统功耗"),
                value: DisplayFormat.wattsValue(snapshot?.power.systemWatts), unit: "W",
                rowLayout: rowLayout)
        }
        if model.isEnabled(.performance) {
            let usage = snapshot?.cpuUsage
            StatReading(
                page: .performance, symbol: SidebarPage.performance.symbol,
                title: String(localized: "CPU 占用"),
                value: DisplayFormat.percentValue(usage), unit: "%",
                rowLayout: rowLayout, readoutColor: LoadScale.status(usage))
        }
        if model.isEnabled(.batteryPower) {
            let battery = snapshot?.power.battery
            let fraction = battery?.chargePercent.flatMap {
                $0.isFinite && (0...100).contains($0) ? $0 / 100 : nil
            }
            let refilling = battery?.isCharging == true || battery?.fullyCharged == true
            StatReading(
                page: .batteryPower, symbol: SidebarPage.batteryPower.symbol,
                title: String(localized: "电池"),
                value: DisplayFormat.percentValue(fraction), unit: "%",
                rowLayout: rowLayout,
                readoutColor: refilling ? nil : LoadScale.status(remaining: fraction))
        }
    }

    private func keySensors(_ snapshot: HardwareSnapshot?) -> some View {
        let items = Array(
            KeySensorSelection.items(
                sensors: snapshot?.sensors ?? [], favoriteIDs: preferences.favoriteSensorIDs,
                catalog: model.history.sensorCatalog
            ).prefix(4))
        return VStack(alignment: .leading, spacing: 8) {
            CardHeader(
                String(localized: "关键传感器"), symbol: SidebarPage.sensors.symbol,
                tint: SidebarPage.sensors.tint)
            if items.isEmpty {
                Group {
                    if snapshot == nil {
                        Text("等待读取")
                    } else {
                        Text("没有可用的温度传感器")
                    }
                }
                .font(.app(.callout))
                .foregroundStyle(.secondary)
            } else {
                VStack(spacing: 0) {
                    ForEach(items) { item in
                        let celsius = item.sensor.flatMap { $0.celsius.isFinite ? $0.celsius : nil }
                        Button {
                            actions.showMainWindow(.sensors)
                        } label: {
                            HStack(spacing: 8) {
                                Text(verbatim: item.name)
                                    .lineLimit(1)
                                Spacer(minLength: 8)
                                Text(verbatim: DisplayFormat.temperature(celsius, unit: unit))
                                    .monospacedDigit()
                                    .foregroundStyle(TemperatureScale.valueColor(celsius))
                                Image(systemName: "chevron.right")
                                    .font(.system(size: 9 + Theme.fontIncrease, weight: .semibold))
                                    .foregroundStyle(.tertiary)
                            }
                            .font(.app(.subheadline))
                            .padding(.vertical, 5)
                            .contentShape(Rectangle())
                        }
                        .buttonStyle(
                            RowButtonStyle(
                                highlightInsets: EdgeInsets(
                                    top: 0, leading: -8, bottom: 0, trailing: -8))
                        )
                        .accessibilityLabel("传感器 \(item.name)")
                        .accessibilityValue(
                            DisplayFormat.temperature(item.sensor?.celsius, unit: unit)
                        )
                        .accessibilityHint("打开传感器页面")
                    }
                }
            }
        }
    }

    private func fans(_ snapshot: HardwareSnapshot?) -> some View {
        VStack(alignment: .leading, spacing: 12) {
            CardHeader(
                String(localized: "风扇实际转速"), symbol: SidebarPage.fanControl.symbol,
                tint: SidebarPage.fanControl.tint
            ) {
                Button("更多…") { actions.showMainWindow(.fanControl) }
                    .buttonStyle(QuietButtonStyle(isLink: true))
                    .controlSize(.small)
                    .help("打开「\(SidebarPage.fanControl.title)」")
            }
            Group {
                switch snapshot?.fans {
                case .available(let fans) where !fans.isEmpty:
                    VStack(spacing: 12) {
                        ForEach(fans) { fan in
                            CompactFanRow(fan: fan)
                        }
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
            .font(.app(.callout))
        }
    }

    private func footer(_ snapshot: HardwareSnapshot?) -> some View {
        HStack(spacing: 8) {
            if let snapshot {
                Text("更新于 \(snapshot.sampledAt.formatted(date: .omitted, time: .standard))")
                    .font(.app(.caption))
                    .monospacedDigit()
                    .foregroundStyle(.tertiary)
                    .lineLimit(1)
            }
            Spacer(minLength: 8)
            Button {
                actions.quit()
            } label: {
                Label("退出清晏", systemImage: "power")
            }
            .buttonStyle(QuietButtonStyle())
            .foregroundStyle(.secondary)
        }
        .controlSize(.small)
        .padding(.horizontal, 4)
    }
}

/// One reading from a module without a separate card; it opens that module's page.
private struct StatReading: View {
    let page: SidebarPage
    let symbol: String
    let title: String
    let value: String
    let unit: String
    let rowLayout: Bool
    @Environment(\.appActions) private var actions

    var readoutColor: Color? = nil

    var body: some View {
        let known = value != DisplayFormat.unavailable
        Button {
            actions.showMainWindow(page)
        } label: {
            Group {
                if rowLayout {
                    ViewThatFits(in: .horizontal) {
                        HStack(spacing: 8) {
                            caption.fixedSize(horizontal: true, vertical: false)
                            Spacer(minLength: 8)
                            reading
                        }
                        VStack(alignment: .leading, spacing: 4) {
                            caption
                            reading.frame(maxWidth: .infinity, alignment: .trailing)
                        }
                    }
                } else {
                    VStack(alignment: .leading, spacing: 8) {
                        caption.fixedSize(horizontal: true, vertical: false)
                        reading.frame(maxWidth: .infinity, alignment: .leading)
                    }
                }
            }
            .padding(4)
            .frame(maxWidth: .infinity, alignment: .leading)
            .contentShape(Rectangle())
        }
        .buttonStyle(RowButtonStyle())
        .accessibilityLabel(Text(verbatim: title))
        .accessibilityValue(Text(verbatim: known ? "\(value) \(unit)" : String(localized: "不可用")))
        .accessibilityHint("打开「\(page.title)」")
    }

    private var caption: some View {
        HStack(spacing: 4) {
            Image(systemName: symbol)
            Text(verbatim: title)
                .lineLimit(1)
        }
        .font(.app(.caption))
        .foregroundStyle(.secondary)
    }

    private var reading: some View {
        let known = value != DisplayFormat.unavailable
        return RollingReadout(
            text: value, font: .instrumentDigits(size: 17, weight: .regular),
            color: known
                ? NSColor(readoutColor ?? Color(nsColor: .labelColor)) : .secondaryLabelColor,
            unit: known ? unit : nil,
            unitFont: .instrumentDigits(size: 11, weight: .regular)
        )
        .fixedSize()
    }
}

private struct CompactFanRow: View {
    let fan: FanReading
    @EnvironmentObject private var state: PanelState

    var body: some View {
        let range = ScaleBar.fanRange(fan)
        let target = fan.targetRPM.flatMap { $0.isFinite && $0 >= 0 ? $0 : nil }
        let value = DisplayFormat.rpmValue(fan.rpm)
        let known = value != DisplayFormat.unavailable
        VStack(spacing: 7) {
            HStack(alignment: .center, spacing: 8) {
                FanGlyph(rpm: fan.rpm, tint: Theme.fanColor(fan.id))
                Text("风扇 \(fan.id + 1)")
                    .font(.app(.subheadline))
                Spacer(minLength: 8)
                RollingReadout(
                    text: value, font: .instrumentDigits(size: 15, weight: .medium),
                    color: known ? .labelColor : .secondaryLabelColor,
                    unit: known ? "RPM" : nil,
                    unitFont: .instrumentDigits(size: 10, weight: .regular))
            }
            FanProgressBar(
                fraction: ScaleBar.fraction(fan.rpm, in: range),
                target: ScaleBar.fraction(target, in: range),
                controlling: state.status.isFanfoldControlling, tint: Theme.fanColor(fan.id))
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("风扇 \(fan.id + 1)")
        .accessibilityValue(known ? DisplayFormat.rpm(fan.rpm) : String(localized: "不可用"))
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
        VStack(alignment: .leading, spacing: 10) {
            SegmentedChoice(String(localized: "风扇模式"), options: options, selection: selection)
                .disabled(unsupported || state.helper == .installing || state.isBusy)
            HStack(alignment: .top, spacing: 7) {
                Circle()
                    .fill(ControlStatusTone(status).color)
                    .frame(width: 6, height: 6)
                    .padding(.top, 5)
                    .accessibilityHidden(true)
                Text(
                    "当前：\(state.mode.title(presets: draft.presets, curves: state.curves)) · \(status.detail(presets: draft.presets, curves: state.curves))"
                )
                .font(.app(.caption))
                .foregroundStyle(.secondary)
                .lineLimit(2)
                .fixedSize(horizontal: false, vertical: true)
            }
            .motion(Motion.status, value: status, moves: false)
        }
    }

    private var options: [SegmentedChoice<FanMode>.Option] {
        [SegmentedChoice<FanMode>.Option(.automatic, title: String(localized: "自动"))]
            + BoostLevel.allCases.map {
                SegmentedChoice<FanMode>.Option(.boost($0), title: $0.title)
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
