import Charts
import HalcyonCore
import HalcyonUI
import MistCore
import SwiftUI

struct SensorDetailView: View {
    let sensor: TemperatureSensor
    @EnvironmentObject private var state: PanelState
    @EnvironmentObject private var model: AppModel
    @EnvironmentObject private var preferences: SensorPreferences
    @EnvironmentObject private var alerts: TemperatureAlertController
    @Environment(\.dismiss) private var dismiss
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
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
            values, since: start, maximumGap: max(history.intervalSeconds * 3, 6))
        let current = state.snapshot?.sensors.first { $0.id == sensor.id }?.celsius
        let statistics = history.sensorStatistics[sensor.id]
        ScrollView {
            VStack(alignment: .leading, spacing: 18) {
                PageHeader(
                    sensor.name, subtitle: "\(sensor.group.title) · \(sensor.source)",
                    symbol: sensor.group.iconSymbol, tint: SidebarPage.sensors.tint
                ) {
                    Button("完成") { dismiss() }
                        .buttonStyle(PrimaryButtonStyle())
                        .keyboardShortcut(.defaultAction)
                }
                VStack(alignment: .leading, spacing: 14) {
                    CardHeader(
                        String(localized: "历史"), symbol: "chart.xyaxis.line",
                        tint: SidebarPage.sensors.tint
                    ) {
                        SegmentedChoice(
                            String(localized: "历史范围"),
                            options: Self.ranges.map {
                                SegmentedChoice<Int>.Option(
                                    $0, title: String(localized: "\($0) 分钟"),
                                    disabled: $0 > historyLength.rawValue)
                            },
                            selection: Binding(
                                get: { min(rangeMinutes, historyLength.rawValue) },
                                set: { if let value = $0 { rangeMinutes = value } }),
                            fills: false
                        )
                        .controlSize(.small)
                        .fixedSize()
                        .help("图表受设置中的历史长度限制。")
                    }
                    HStack(spacing: 10) {
                        statistic(String(localized: "当前"), current, emphasized: true)
                        statistic(String(localized: "最低"), statistics?.minimum)
                        statistic(String(localized: "平均"), statistics?.average)
                        statistic(String(localized: "最高"), statistics?.maximum)
                    }
                    .fixedSize(horizontal: false, vertical: true)
                    SensorHistoryChart(
                        points: points, domain: start...end, unit: unit,
                        color: TemperatureScale.valueColor(current)
                    )
                    .padding(.horizontal, 14)
                    .padding(.top, 12)
                    .padding(.bottom, 10)
                    .background(
                        RoundedRectangle(cornerRadius: 12, style: .continuous).fill(Theme.panel)
                    )
                }
                .padding(Theme.cardPadding)
                .instrumentCard()
                options
                HStack(alignment: .firstTextBaseline, spacing: 6) {
                    Image(systemName: "info.circle")
                        .accessibilityHidden(true)
                    Text("统计为本次启动以来的值；历史仅保留设置中指定的时长。提醒阈值按摄氏度保存，不改变风扇行为。")
                        .fixedSize(horizontal: false, vertical: true)
                }
                .font(.app(.caption))
                .foregroundStyle(.secondary)
            }
            .padding(24)
        }
        .frame(minWidth: 650, minHeight: 500)
        .background(PageBackdrop())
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
                    .lineLimit(1)
                    .truncationMode(.middle)
            }
            OptionDivider()
            OptionRow {
                Text("原始键").foregroundStyle(.secondary)
                Spacer(minLength: 16)
                Text(verbatim: sensor.id)
                    .font(.app(.body).monospaced())
                    .lineLimit(1)
                    .truncationMode(.middle)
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
                    withAnimation(reduceMotion ? nil : Motion.status) { shownInMenuBar = true }
                } label: {
                    if shownInMenuBar {
                        Label("已在菜单栏显示", systemImage: "checkmark")
                    } else {
                        Label("显示在菜单栏", systemImage: "menubar.rectangle")
                    }
                }
                .buttonStyle(SoftButtonStyle())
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
                .font(.app(.caption))
                .foregroundStyle(.secondary)
                .padding(.bottom, 10)
            }
        }
        .padding(.horizontal, Theme.cardPadding)
        .padding(.vertical, 6)
        .instrumentCard()
    }

    private func statistic(_ title: String, _ value: Double?, emphasized: Bool = false)
        -> some View
    {
        SensorStatTile {
            Readout(
                label: title, value: DisplayFormat.temperatureValue(value, unit: unit),
                unit: unit.symbol, size: emphasized ? 20 : 16,
                color: emphasized ? TemperatureScale.valueColor(value) : .primary)
        }
    }
}

/// One line of the options card: a label leading, its value or control trailing.
private struct OptionRow<Content: View>: View {
    @ViewBuilder let content: Content

    var body: some View {
        HStack(alignment: .center, spacing: 10) { content }
            .frame(minHeight: 30)
            .padding(.vertical, 6)
    }
}

/// Parts the rows of the options card; `section` marks a change of subject with more room.
/// `Divider` keeps the line on whole pixels.
private struct OptionDivider: View {
    var section = false

    var body: some View {
        Divider()
            .padding(.vertical, section ? 6 : 0)
            .accessibilityHidden(true)
    }
}

/// The sensor's temperature in display units over the chosen window, with the reading under
/// the pointer. Gaps in the samples break the line; an empty window draws nothing.
private struct SensorHistoryChart: View {
    let points: [SeriesPoint]
    let domain: ClosedRange<Date>
    let unit: TemperatureUnit
    let color: Color

    @State private var hoverDate: Date?

    private static let height: CGFloat = 200

    var body: some View {
        let hovered = hoverDate.flatMap { Self.nearest(in: points, to: $0) }
        VStack(alignment: .leading, spacing: 8) {
            HStack(alignment: .firstTextBaseline, spacing: 12) {
                Text("温度").font(.app(.subheadline).weight(.semibold))
                if let hovered {
                    Text(hovered.date.formatted(date: .omitted, time: .standard))
                        .font(.app(.caption))
                        .foregroundStyle(.secondary)
                        .monospacedDigit()
                    Spacer(minLength: 8)
                    Text(DisplayFormat.temperature(hovered.value, unit: unit))
                        .font(.app(.callout).weight(.medium))
                        .monospacedDigit()
                } else {
                    Spacer(minLength: 8)
                }
            }
            if points.isEmpty {
                Text("暂无历史数据")
                    .font(.app(.callout))
                    .foregroundStyle(.secondary)
                    .frame(maxWidth: .infinity, minHeight: Self.height)
            } else {
                // New samples redraw the line in place; animating them would replay it each tick.
                chart(hovered: hovered)
                    .frame(height: Self.height)
                    .transaction { $0.animation = nil }
            }
        }
        .accessibilityElement(children: .contain)
        .accessibilityLabel("\(String(localized: "温度"))历史")
    }

    private func chart(hovered: SeriesPoint?) -> some View {
        let plotted = points.map { unit.value(fromCelsius: $0.value) }
        let low = plotted.min() ?? 0
        let high = plotted.max() ?? 1
        // Frame the data instead of starting at zero; keep at least a 6° window.
        let padding = max((6 - (high - low)) / 2, 0) + 1
        let floor = low - padding
        let time = String(localized: "时间")
        let temperature = String(localized: "温度")
        let segment = String(localized: "区间")
        return Chart {
            ForEach(points) { point in
                AreaMark(
                    x: .value(time, point.date),
                    yStart: .value(temperature, floor),
                    yEnd: .value(temperature, unit.value(fromCelsius: point.value)),
                    series: .value(segment, point.segment)
                )
                .foregroundStyle(
                    LinearGradient(
                        colors: [color.opacity(0.2), color.opacity(0)],
                        startPoint: .top, endPoint: .bottom)
                )
                .interpolationMethod(.monotone)
                LineMark(
                    x: .value(time, point.date),
                    y: .value(temperature, unit.value(fromCelsius: point.value)),
                    series: .value(segment, point.segment)
                )
                .foregroundStyle(color)
                .lineStyle(StrokeStyle(lineWidth: 1.75, lineCap: .round, lineJoin: .round))
                .interpolationMethod(.monotone)
            }
            if let hovered {
                RuleMark(x: .value(time, hovered.date))
                    .foregroundStyle(Color.secondary.opacity(0.6))
                    .lineStyle(StrokeStyle(lineWidth: 1, dash: [3, 3]))
                PointMark(
                    x: .value(time, hovered.date),
                    y: .value(temperature, unit.value(fromCelsius: hovered.value))
                )
                .foregroundStyle(color)
                .symbolSize(40)
            }
        }
        .chartXScale(domain: domain)
        .chartYScale(domain: floor...(high + padding))
        .chartLegend(.hidden)
        .chartXAxis {
            AxisMarks(values: .automatic(desiredCount: 4)) { _ in
                AxisGridLine(stroke: StrokeStyle(lineWidth: 0.5)).foregroundStyle(Theme.faint)
                AxisValueLabel(format: .dateTime.hour().minute(), anchor: .top)
                    .font(.system(size: 11 + Theme.fontIncrease, design: .monospaced))
                    .foregroundStyle(Theme.faint)
            }
        }
        .chartYAxis {
            AxisMarks(position: .trailing, values: .automatic(desiredCount: 4)) { _ in
                AxisGridLine(stroke: StrokeStyle(lineWidth: 0.5)).foregroundStyle(Theme.faint)
                AxisValueLabel()
                    .font(.system(size: 11 + Theme.fontIncrease, design: .monospaced))
                    .foregroundStyle(Theme.faint)
            }
        }
        .chartOverlay { proxy in
            GeometryReader { geometry in
                Rectangle()
                    .fill(.clear)
                    .contentShape(Rectangle())
                    .onContinuousHover { phase in
                        switch phase {
                        case .active(let location):
                            guard let frame = Self.plotFrame(proxy, in: geometry) else { return }
                            hoverDate = proxy.value(atX: location.x - frame.minX, as: Date.self)
                        case .ended:
                            hoverDate = nil
                        }
                    }
            }
        }
    }

    /// The point closest in time to `date`; points are in time order.
    private static func nearest(in points: [SeriesPoint], to date: Date) -> SeriesPoint? {
        guard !points.isEmpty else { return nil }
        var low = 0
        var high = points.count - 1
        while low < high {
            let middle = (low + high) / 2
            if points[middle].date < date { low = middle + 1 } else { high = middle }
        }
        if low > 0,
            abs(points[low - 1].date.timeIntervalSince(date))
                < abs(points[low].date.timeIntervalSince(date))
        {
            return points[low - 1]
        }
        return points[low]
    }

    private static func plotFrame(_ proxy: ChartProxy, in geometry: GeometryProxy) -> CGRect? {
        if #available(macOS 14.0, *) {
            return proxy.plotFrame.map { geometry[$0] }
        }
        return geometry[proxy.plotAreaFrame]
    }
}
