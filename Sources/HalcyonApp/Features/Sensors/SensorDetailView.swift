import HalcyonCore
import HalcyonPlatform
import HalcyonUI
import SwiftUI

struct SensorDetailView: View {
    let sensor: TemperatureSensor
    @EnvironmentObject private var state: PanelState
    @EnvironmentObject private var model: AppModel
    @EnvironmentObject private var preferences: SensorPreferences
    @EnvironmentObject private var alerts: TemperatureAlertController
    @Environment(\.dismiss) private var dismiss
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.colorScheme) private var colorScheme
    @AppStorage(SettingsKey.temperatureUnit) private var unit = AppSettings.standard.temperatureUnit
    @AppStorage(SettingsKey.historyLength) private var historyLength = AppSettings.standard
        .historyLength
    @State private var rangeMinutes = 15
    /// Set once the sensor has been added to (or found in) the menu bar from this sheet.
    @State private var shownInMenuBar = false

    private static let ranges = [5, 15, 30, 60]

    var body: some View {
        let history = model.history
        let end = history.latest?.date ?? Date()
        let minutes = min(rangeMinutes, historyLength.rawValue)
        let start = end.addingTimeInterval(-Double(minutes) * 60)
        let values = history.sensorSeries(for: sensor.id, minutes: minutes)
        let points = TelemetryHistory.series(
            values, since: start, maximumGap: max(history.intervalSeconds * 2, 1))
        let current = state.snapshot?.sensors.first { $0.id == sensor.id }?.celsius
        let statistics = history.sensorStatistics[sensor.id]
        ScrollView {
            PageScaffold(
                title: sensor.name,
                subtitle: sensor.source.isEmpty || sensor.source == sensor.name
                    ? sensor.group.title : "\(sensor.group.title) · \(sensor.source)"
            ) {
                Button("完成") { dismiss() }
                    .buttonStyle(PressScaleButtonStyle())
                    .keyboardShortcut(.defaultAction)
            } content: {
                DesignCard(hoverable: false) {
                    CardHeaderRow(String(localized: "历史"), symbol: "chart.xyaxis.line") {
                        SegmentedControl(
                            String(localized: "历史范围"),
                            options: Self.ranges.filter { $0 <= historyLength.rawValue }.map {
                                .init(String(localized: "\($0) 分钟"), value: $0)
                            },
                            selection: Binding(
                                get: { min(rangeMinutes, historyLength.rawValue) },
                                set: { rangeMinutes = $0 }))
                            .controlSize(.small)
                            .frame(maxWidth: 280)
                            .help("图表受设置中的历史长度限制。")
                    }
                } content: {
                    HStack(alignment: .firstTextBaseline, spacing: 18) {
                        statistic(String(localized: "当前"), current, emphasized: true)
                        statistic(String(localized: "最低"), statistics?.minimum)
                        statistic(String(localized: "平均"), statistics?.average)
                        statistic(String(localized: "最高"), statistics?.maximum)
                    }
                    .padding(.vertical, 8)
                    HairlineDivider()
                    LiveChart(
                        title: String(localized: "温度"),
                        series: [.init(
                            id: sensor.id, name: String(localized: "当前"),
                            color: current.flatMap { TemperatureRamp.color(at: $0, scheme: colorScheme) }
                                ?? DesignTokens.Colors.textTertiary,
                            points: points)],
                        domain: start...end,
                        format: { DisplayFormat.temperature($0, unit: unit) },
                        axisFormat: { DisplayFormat.temperatureValue($0, unit: unit, fractionDigits: 0) },
                        scale: .automatic(minimumSpan: 6),
                        threshold: preferences.sensorThresholds[sensor.id] ?? 75,
                        height: 200, startLabel: String(localized: "−\(minutes) 分钟"))
                }
                DesignCard(hoverable: false) {
                    CardHeaderRow(String(localized: "传感器设置"), symbol: "slider.horizontal.3")
                } content: {
                    options
                }
                HStack(alignment: .firstTextBaseline, spacing: 6) {
                    Image(systemName: "info.circle")
                        .accessibilityHidden(true)
                    Text("统计为本次启动以来的值；历史仅保留设置中指定的时长。提醒阈值按摄氏度保存，不改变风扇行为。")
                        .fixedSize(horizontal: false, vertical: true)
                }
                .font(DesignTokens.TypeSize.metadataFont)
                .foregroundStyle(DesignTokens.Colors.textTertiary)
            }
        }
        .frame(minWidth: 650, minHeight: 500)
        .background(DesignTokens.Colors.canvas)
        .onExitCommand { dismiss() }
    }

    /// Where the reading comes from, then what 清晏 does with it: favorite, menu bar, alert.
    private var options: some View {
        let threshold = preferences.sensorThresholds[sensor.id]
        return VStack(alignment: .leading, spacing: 0) {
            OptionRow {
                Text("来源").foregroundStyle(.secondary)
                Spacer(minLength: 16)
                Text(verbatim: sensor.source)
                    .fixedSize(horizontal: false, vertical: true)
            }
            OptionDivider()
            OptionRow {
                Text("原始键").foregroundStyle(.secondary)
                Spacer(minLength: 16)
                Text(verbatim: sensor.id)
                    .font(DesignTokens.TypeSize.bodyFont.monospaced())
                    .fixedSize(horizontal: false, vertical: true)
                    .textSelection(.enabled)
            }
            OptionDivider(section: true)
            OptionRow {
                Toggle(
                    isOn: Binding(
                        get: { preferences.isFavorite(sensor.id) },
                        set: { enabled in
                            if enabled != preferences.isFavorite(sensor.id) {
                                preferences.toggleFavorite(sensor.id)
                            }
                        }
                    )
                ) {
                    Text("收藏").frame(maxWidth: .infinity, alignment: .leading)
                }
                .toggleStyle(.switch)
                .controlSize(.small)
            }
            OptionDivider()
            OptionRow {
                Text("菜单栏")
                Spacer(minLength: 16)
                Button {
                    var configuration = StatusItemsConfiguration.load()
                    if !configuration.items.contains(where: {
                        $0.kind == .sensor && $0.sensorID == sensor.id
                    }) {
                        configuration.items.append(.init(kind: .sensor, sensorID: sensor.id))
                        configuration.save()
                    }
                    withAnimation(DesignTokens.Motion.animation(for: .standard, reduceMotion: reduceMotion)) {
                        shownInMenuBar = true
                    }
                } label: {
                    if shownInMenuBar {
                        Label("已在菜单栏显示", systemImage: "checkmark")
                    } else {
                        Label("显示在菜单栏", systemImage: "menubar.rectangle")
                    }
                }
                .buttonStyle(PressScaleButtonStyle())
                .controlSize(.small)
            }
            OptionDivider(section: true)
            OptionRow {
                Toggle(
                    isOn: Binding(
                        get: { preferences.sensorThresholds[sensor.id] != nil },
                        set: { enabled in
                            if enabled {
                                Task {
                                    if await alerts.requestPermission() {
                                        preferences.setThreshold(80, for: sensor.id)
                                    }
                                }
                            } else {
                                preferences.setThreshold(nil, for: sensor.id)
                            }
                        }
                    )
                ) {
                    HStack(spacing: 8) {
                        Text("该传感器的温度提醒")
                        if alerts.isRequestingAuthorization {
                            ProgressView().controlSize(.small)
                        }
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                }
                .toggleStyle(.switch)
                .controlSize(.small)
                .disabled(alerts.isRequestingAuthorization)
            }
            OptionDivider()
            OptionRow {
                Text("提醒阈值")
                    .accessibilityHidden(true)
                Spacer(minLength: 16)
                Text(DisplayFormat.temperature(threshold, unit: unit, fractionDigits: 0))
                    .monospacedDigit()
                    .foregroundStyle(threshold == nil ? .secondary : .primary)
                Stepper(
                    "提醒阈值",
                    value: Binding(
                        get: { preferences.sensorThresholds[sensor.id] ?? 80 },
                        set: { preferences.setThreshold($0, for: sensor.id) }
                    ), in: -20...125, step: 1
                )
                .labelsHidden()
            }
            .disabled(threshold == nil)
            if let message = alerts.message {
                HStack(alignment: .firstTextBaseline, spacing: 6) {
                    Image(systemName: "info.circle")
                        .accessibilityHidden(true)
                    Text(message)
                }
                .font(DesignTokens.TypeSize.metadataFont)
                .foregroundStyle(DesignTokens.Colors.textSecondary)
                .padding(.bottom, 10)
            }
        }
    }

    private func statistic(_ title: String, _ value: Double?, emphasized: Bool = false)
        -> some View
    {
        SensorTemperatureReadout(
            celsius: value, unit: unit, label: title, size: emphasized ? 44 : 24,
            color: emphasized ? nil : DesignTokens.Colors.textPrimary)
            .frame(maxWidth: .infinity, alignment: .leading)
    }
}

/// One line of the options card: a label leading, its value or control trailing.
private struct OptionRow<Content: View>: View {
    @ViewBuilder let content: Content

    var body: some View {
        HStack(alignment: .center, spacing: 10) { content }
            .font(DesignTokens.TypeSize.bodyFont)
            .foregroundStyle(DesignTokens.Colors.textPrimary)
            .tint(DesignTokens.Colors.accentFill)
            .frame(minHeight: 30)
            .padding(.vertical, 6)
    }
}

/// Parts the rows of the options card; `section` marks a change of subject with more room.
/// `Divider` keeps the line on whole pixels.
private struct OptionDivider: View {
    var section = false

    var body: some View {
        HairlineDivider()
            .padding(.vertical, section ? 6 : 0)
            .accessibilityHidden(true)
    }
}

