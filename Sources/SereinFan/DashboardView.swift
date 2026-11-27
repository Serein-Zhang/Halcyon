import HalcyonCore
import HalcyonUI
import MistCore
import SwiftUI

struct DashboardView: View {
    @EnvironmentObject private var state: PanelState
    @EnvironmentObject private var model: AppModel
    @EnvironmentObject private var draft: FanControlDraft
    @AppStorage(SettingsKey.temperatureUnit) private var unit = AppSettings.standard.temperatureUnit

    var body: some View {
        let snapshot = state.snapshot
        let history = model.history
        let hasCards = model.isEnabled(.performance) || model.isEnabled(.sensors)
            || model.isEnabled(.fanControl) || model.isEnabled(.batteryPower)
        ScrollView {
            VStack(alignment: .leading, spacing: Theme.sectionSpacing) {
                PageHeader(String(localized: "总览"), subtitle: subtitle(snapshot)) {
                    PressureLabel(pressure: snapshot?.pressure)
                }
                if model.isEnabled(.fanControl), state.status != .automatic {
                    ControlBanner()
                        .transition(.opacity)
                }
                if hasCards {
                    let end = history.latest?.date ?? Date()
                    let domain = end.addingTimeInterval(-60)...end
                    let samples = history.samples(since: domain.lowerBound)
                    let gap = max(history.intervalSeconds * 3, 6)
                    LazyVGrid(
                        columns: [GridItem(.adaptive(minimum: 230), spacing: 12)],
                        alignment: .leading, spacing: 12
                    ) {
                        if model.isEnabled(.performance) {
                            let usage = snapshot?.cpuUsage
                            let cores = snapshot?.system?.cpuCoreUsage?.count ?? 0
                            let caption: String = {
                                guard let usage, usage.isFinite, usage >= 0, cores > 0 else {
                                    return String(localized: "整机 CPU 占用")
                                }
                                return String(localized: "约等于 \(DisplayFormat.number(usage * Double(cores), fractionDigits: 1)) 个核心满载 · 共 \(cores) 核")
                            }()
                            CategoryCard(
                                page: .performance, tint: Theme.cpu,
                                value: DisplayFormat.percentValue(usage), unit: "%",
                                caption: caption,
                                points: TelemetryHistory.series(samples, maximumGap: gap, value: \.cpuUsage),
                                domain: domain, minimumSpan: 0.1)
                        }
                        if model.isEnabled(.sensors) {
                            let reading = snapshot?.temperature
                            let celsius = reading.flatMap { $0.celsius.isFinite ? $0.celsius : nil }
                            let color = TemperatureScale.valueColor(celsius)
                            let stats = history.temperatureStatistics
                            CategoryCard(
                                page: .sensors, tint: color,
                                value: DisplayFormat.temperatureValue(celsius, unit: unit),
                                unit: unit.symbol, valueColor: color,
                                caption: String(localized: "会话最低 \(DisplayFormat.temperature(stats?.minimum, unit: unit)) · 最高 \(DisplayFormat.temperature(stats?.maximum, unit: unit))"),
                                points: TelemetryHistory.series(samples, maximumGap: gap, value: \.temperature),
                                domain: domain, minimumSpan: 3)
                        }
                        if model.isEnabled(.fanControl) {
                            let fastestRPM = (snapshot?.fanList ?? []).lazy.compactMap(\.rpm)
                                .filter { $0.isFinite }.max()
                            let caption: String = {
                                switch snapshot?.fans {
                                case .available(let fans) where !fans.isEmpty:
                                    return String(localized: "\(state.status.title(presets: draft.presets, curves: state.curves)) · \(fans.count) 台风扇")
                                case .fanless:
                                    return String(localized: "此机型没有风扇")
                                case .unsupported:
                                    return String(localized: "不支持风扇监测")
                                case .available, .unavailable, .notSampled:
                                    return String(localized: "风扇读数不可用")
                                case nil:
                                    return String(localized: "正在读取风扇")
                                }
                            }()
                            CategoryCard(
                                page: .fanControl, tint: Theme.fanColor(0),
                                value: DisplayFormat.rpmValue(fastestRPM), unit: "RPM",
                                caption: caption,
                                points: TelemetryHistory.series(samples, maximumGap: gap) {
                                    $0.fanRPM.values.max()
                                },
                                domain: domain, minimumSpan: 400,
                                help: String(localized: "主数字为转速最高的风扇的实际转速。"))
                        }
                        if model.isEnabled(.batteryPower) {
                            let power = snapshot?.power
                            let battery = power?.battery
                            let percent = battery?.chargePercent
                            CategoryCard(
                                page: .batteryPower, tint: Theme.battery,
                                value: percent.map { DisplayFormat.percentValue($0 / 100) }
                                    ?? DisplayFormat.wattsValue(power?.systemWatts),
                                unit: percent == nil ? "W" : "%",
                                caption: battery != nil
                                    ? String(localized: "整机功耗 \(DisplayFormat.watts(power?.systemWatts))")
                                    : String(localized: "适配器输入 \(DisplayFormat.watts(power?.adapterInputWatts))"),
                                points: TelemetryHistory.series(samples, maximumGap: gap) {
                                    battery != nil ? $0.batteryPercent : $0.systemWatts
                                },
                                domain: domain, minimumSpan: 5)
                        }
                    }
                } else {
                    FanStateCard(
                        symbol: "square.grid.2x2", title: String(localized: "没有开启的模块"),
                        detail: String(localized: "可在「设置 › 模块」中开启。"))
                }
            }
            .padding(Theme.pagePadding)
            .motion(Motion.page, value: model.isEnabled(.fanControl) && state.status != .automatic)
        }
    }

    private func subtitle(_ snapshot: HardwareSnapshot?) -> String {
        guard let snapshot else { return String(localized: "正在读取传感器…") }
        return String(
            localized:
                "\(snapshot.model) · 更新于 \(snapshot.sampledAt.formatted(date: .omitted, time: .standard))"
        )
    }
}

/// One line whenever the fans are not simply under system control.
struct ControlBanner: View {
    @EnvironmentObject private var state: PanelState
    @EnvironmentObject private var draft: FanControlDraft

    var body: some View {
        let status = state.status
        HStack(alignment: .center, spacing: Theme.rowSpacing) {
            VStack(alignment: .leading, spacing: 3) {
                Text(status.title(presets: draft.presets, curves: state.curves))
                    .font(.app(.subheadline).weight(.medium))
                    .foregroundStyle(
                        status.isFanfoldControlling ? Color.accentColor : Color.primary)
                Text(status.detail(presets: draft.presets, curves: state.curves))
                    .font(.app(.caption))
                    .foregroundStyle(.secondary)
                    .lineLimit(2)
            }
            Spacer(minLength: 12)
            if status.isFanfoldControlling {
                Button("切回自动") {
                    Task { await state.select(.automatic, presets: draft.presets) }
                }
                .buttonStyle(SoftButtonStyle())
                .disabled(state.isBusy)
            }
        }
        .padding(16)
        .instrumentCard()
        .motion(Motion.status, value: status, moves: false)
    }
}

private struct CategoryCard: View {
    let page: SidebarPage
    let tint: Color
    let value: String
    let unit: String?
    var valueColor: Color = .primary
    let caption: String
    let points: [SeriesPoint]
    let domain: ClosedRange<Date>
    let minimumSpan: Double
    var help: String? = nil
    @EnvironmentObject private var model: AppModel

    var body: some View {
        let spokenValue = [value, value == DisplayFormat.unavailable ? nil : unit, caption]
            .compactMap { $0 }
            .joined(separator: ", ")
        Button {
            model.selection = page
        } label: {
            VStack(alignment: .leading, spacing: 10) {
                CardHeader(page.title, symbol: page.symbol, tint: tint) {
                    Image(systemName: "chevron.right")
                }
                RollingReadout(
                    text: value, font: .instrumentDigits(size: 30, weight: .light),
                    color: NSColor(valueColor), unit: value == DisplayFormat.unavailable ? nil : unit,
                    unitFont: .instrumentDigits(size: 13, weight: .regular))
                Text(verbatim: caption)
                    .font(.app(.caption))
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
                Sparkline(points: points, domain: domain, tint: tint, minimumSpan: minimumSpan)
                    .frame(height: 28)
            }
            .padding(16)
            .frame(maxWidth: .infinity, minHeight: 150, alignment: .topLeading)
            .contentShape(Rectangle())
        }
        .buttonStyle(CardButtonStyle())
        .help(help ?? "")
        .accessibilityLabel(Text(verbatim: page.title))
        .accessibilityValue(Text(verbatim: spokenValue))
        .accessibilityHint("打开「\(page.title)」")
    }
}

struct FanStateCard: View {
    let symbol: String
    let title: String
    let detail: String

    var body: some View {
        HStack(alignment: .top, spacing: Theme.rowSpacing) {
            Image(systemName: symbol)
                .foregroundStyle(.secondary)
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 3) {
                Text(title).font(.app(.subheadline).weight(.medium))
                Text(detail).font(.app(.caption)).foregroundStyle(.secondary)
            }
            Spacer(minLength: 0)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(18)
        .instrumentCard()
        .accessibilityElement(children: .combine)
    }
}

/// A favorite remains visible when its current reading is temporarily unavailable.
struct KeySensorItem: Identifiable {
    let id: String
    let sensor: TemperatureSensor?
    let name: String
}

enum KeySensorSelection {
    static func items(
        sensors: [TemperatureSensor], favoriteIDs: [String], catalog: [String: TemperatureSensor]
    ) -> [KeySensorItem] {
        if !favoriteIDs.isEmpty {
            return favoriteIDs.map { id in
                let current = sensors.first { $0.id == id }
                return KeySensorItem(
                    id: id, sensor: current, name: current?.name ?? catalog[id]?.name ?? id)
            }
        }
        return TemperatureSensorGroup.allCases.filter { $0 != .smcRaw }.compactMap { group in
            sensors.filter { $0.group == group && $0.celsius.isFinite }
                .max { $0.celsius < $1.celsius }
                .map { KeySensorItem(id: $0.id, sensor: $0, name: $0.name) }
        }
    }
}

