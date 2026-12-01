import HalcyonCore
import HalcyonPlatform
import HalcyonUI
import SwiftUI

struct OverviewSummaryCards: View {
    @EnvironmentObject private var model: AppModel
    @EnvironmentObject private var state: PanelState
    @EnvironmentObject private var draft: FanControlDraft
    @EnvironmentObject private var preferences: SensorPreferences
    @AppStorage(SettingsKey.temperatureUnit) private var unit = AppSettings.standard.temperatureUnit

    let snapshot: HardwareSnapshot?
    let power: OverviewPowerMetric
    let summaries: [OverviewSummaryKind]
    let enabledModules: Set<AppModule>

    var body: some View {
        let hasAnyModule =
            enabledModules.contains(.performance) || enabledModules.contains(.sensors)
            || enabledModules.contains(.fanControl) || enabledModules.contains(.batteryPower)
        if !hasAnyModule {
            FanStateCard(
                symbol: "square.grid.2x2", title: String(localized: "没有开启的模块"),
                detail: String(localized: "可在「设置 › 模块」中开启。"))
        } else if !summaries.isEmpty {
            let column = GridItem(.flexible(), spacing: DesignTokens.Spacing.cardGap, alignment: .topLeading)
            LazyVGrid(
                columns: summaries.count == 1 ? [column] : [column, column],
                spacing: DesignTokens.Spacing.cardGap
            ) {
                ForEach(summaries) { summary in
                    summaryCard(summary)
                        .frame(maxHeight: .infinity, alignment: .top)
                }
            }
        }
    }

    @ViewBuilder
    private func summaryCard(_ summary: OverviewSummaryKind) -> some View {
        switch summary {
        case .sensors:
            let items = Array(
                KeySensorSelection.items(
                    sensors: snapshot?.sensors ?? [],
                    favoriteIDs: preferences.favoriteSensorIDs,
                    catalog: model.history.sensorCatalog
                ).prefix(3))
            OverviewModuleCard(page: .sensors, title: String(localized: "重点传感器")) {
                OverviewKeySensorRows(
                    items: items, unit: unit, waiting: snapshot == nil,
                    favorites: !preferences.favoriteSensorIDs.isEmpty)
            }
        case .performance:
            OverviewModuleCard(page: .performance) {
                SummaryReadings(readings: [
                    SummaryReading(id: "cpu", label: "CPU", value: cpuCaption(snapshot)),
                    SummaryReading(
                        id: "memory", label: String(localized: "内存"),
                        value: memorySummary(snapshot)),
                    SummaryReading(
                        id: "gpu", label: "GPU",
                        value: snapshot?.system?.gpuUsagePercent.flatMap {
                            $0.isFinite && (0...100).contains($0)
                                ? "\(DisplayFormat.number($0, fractionDigits: 0))%" : nil
                        } ?? DisplayFormat.unavailable),
                ])
            }
        case .fanControl:
            let fans = snapshot?.fanList.sorted { $0.id < $1.id } ?? []
            let mode = SummaryReading(
                id: "mode", label: String(localized: "当前模式"),
                value: state.status.title(presets: draft.presets, curves: state.curves))
            let fanReadings =
                fans.isEmpty
                ? [
                    SummaryReading(
                        id: "fans", label: String(localized: "风扇状态"), value: fanCaption(snapshot))
                ]
                : fans.prefix(2).map { fan in
                    SummaryReading(
                        id: "fan\(fan.id)", label: String(localized: "风扇 \(fan.id + 1)"),
                        value: DisplayFormat.rpm(fan.rpm))
                }
            OverviewModuleCard(page: .fanControl) {
                SummaryReadings(readings: [mode] + fanReadings)
            }
            .help(String(localized: "主数字为转速最高的风扇的实际转速。"))
        case .batteryPower:
            OverviewModuleCard(page: .batteryPower) {
                SummaryReadings(readings: [
                    SummaryReading(
                        id: "system", label: String(localized: "整机功耗"),
                        value: DisplayFormat.watts(snapshot?.power.systemWatts)),
                    SummaryReading(
                        id: "adapter", label: String(localized: "适配器输入"),
                        value: DisplayFormat.watts(snapshot?.power.adapterInputWatts)),
                    SummaryReading(
                        id: "battery", label: String(localized: "电池"),
                        value: batterySummary(snapshot?.power.battery)),
                ])
            }
        }
    }

    private func memorySummary(_ snapshot: HardwareSnapshot?) -> String {
        guard let used = snapshot?.system?.memoryUsedBytes,
            let total = snapshot?.system?.memoryTotalBytes, total > 0,
            used <= UInt64(Int64.max), total <= UInt64(Int64.max)
        else { return DisplayFormat.unavailable }
        let usedText = ByteCountFormatter.string(fromByteCount: Int64(used), countStyle: .memory)
        let totalText = ByteCountFormatter.string(fromByteCount: Int64(total), countStyle: .memory)
        return "\(usedText) / \(totalText)"
    }

    private func batterySummary(_ battery: BatteryReadings?) -> String {
        let presentation = BatteryPresentation(battery)
        guard let percent = presentation.percent else { return DisplayFormat.unavailable }
        return "\(DisplayFormat.number(percent, fractionDigits: 0))% · \(presentation.chargeStatus.title)"
    }

    private func cpuCaption(_ snapshot: HardwareSnapshot?) -> String {
        let cores = snapshot?.system?.cpuCoreUsage?.count ?? 0
        guard let usage = snapshot?.cpuUsage, usage.isFinite, (0...1).contains(usage), cores > 0
        else { return DisplayFormat.unavailable }
        return String(
            localized:
                "约等于 \(DisplayFormat.number(usage * Double(cores), fractionDigits: 1)) 个核心满载 · 共 \(cores) 核"
        )
    }

    private func fanCaption(_ snapshot: HardwareSnapshot?) -> String {
        switch snapshot?.fans {
        case .available(let fans) where !fans.isEmpty:
            String(
                localized:
                    "\(state.status.title(presets: draft.presets, curves: state.curves)) · \(fans.count) 台风扇"
            )
        case .fanless: String(localized: "此机型没有风扇")
        case .unsupported: String(localized: "不支持风扇监测")
        case .available, .unavailable, .notSampled: String(localized: "风扇读数不可用")
        case nil: String(localized: "正在读取风扇")
        }
    }
}

private struct OverviewModuleCard<Content: View>: View {
    let page: SidebarPage
    var title: String? = nil
    @ViewBuilder var content: Content
    @EnvironmentObject private var model: AppModel

    var body: some View {
        let heading = title ?? page.title
        DesignCard(action: { model.selection = page }) {
            CardHeaderRow(heading, symbol: page.symbol) {
                Image(systemName: "chevron.right")
                    .font(DesignTokens.TypeSize.disclosureFont)
                    .foregroundStyle(DesignTokens.Colors.textTertiary)
                    .accessibilityHidden(true)
            }
        } content: {
            content
                .frame(maxWidth: .infinity, alignment: .topLeading)
        }
        .accessibilityLabel(heading)
        .accessibilityHint(String(localized: "打开「\(page.title)」"))
    }
}

private struct FanStateCard: View {
    let symbol: String
    let title: String
    let detail: String

    var body: some View {
        DesignCard {
            EmptyStateView(symbol: symbol, title: title, message: detail)
        }
    }
}
