import HalcyonCore
import HalcyonPlatform
import HalcyonUI
import SwiftUI

struct OverviewSummaryCards: View {
    let snapshotUpdates: SampledValue<HardwareSnapshot?>
    let historyUpdates: SampledValue<TelemetryHistory>
    let summaries: [OverviewSummaryKind]
    let enabledModules: Set<AppModule>
    let unit: TemperatureUnit
    let onSelect: (SidebarPage) -> Void

    var body: some View {
        // 只有有概览读数卡的模块计入；拂尘、日常工具与扩展不计入。
        let hasOverviewModule =
            enabledModules.contains(.performance) || enabledModules.contains(.sensors)
            || enabledModules.contains(.fanControl) || enabledModules.contains(.batteryPower)
        if !hasOverviewModule {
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
            OverviewSensorSummaryCard(
                snapshotUpdates: snapshotUpdates, historyUpdates: historyUpdates,
                unit: unit, onSelect: { onSelect(.sensors) })
        case .performance:
            OverviewPerformanceSummaryCard(
                snapshotUpdates: snapshotUpdates, onSelect: { onSelect(.performance) })
        case .fanControl:
            OverviewFanControlSummaryCard(
                snapshotUpdates: snapshotUpdates, onSelect: { onSelect(.fanControl) })
        case .batteryPower:
            OverviewBatteryPowerSummaryCard(
                snapshotUpdates: snapshotUpdates, onSelect: { onSelect(.batteryPower) })
        }
    }
}

private struct OverviewSensorSummaryCard: View {
    let snapshotUpdates: SampledValue<HardwareSnapshot?>
    @ObservedObject var historyUpdates: SampledValue<TelemetryHistory>
    @EnvironmentObject private var preferences: SensorPreferences
    @Environment(\.colorScheme) private var colorScheme

    let unit: TemperatureUnit
    let onSelect: () -> Void

    var body: some View {
        let history = historyUpdates.value
        let favoriteIDs = preferences.favoriteSensorIDs
        SampledProjection(source: snapshotUpdates, key: unit.rawValue, project: { snapshot in
            let items = Array(
                KeySensorSelection.items(
                    sensors: snapshot?.sensors ?? [], favoriteIDs: favoriteIDs,
                    catalog: history.sensorCatalog
                ).prefix(3))
            return OverviewSensorSummaryProjection(
                readings: items.map { reading($0, favorites: !favoriteIDs.isEmpty) },
                waiting: snapshot == nil,
                favorites: !favoriteIDs.isEmpty)
        }) { projection in
            OverviewModuleCard(
                page: .sensors, title: String(localized: "重点传感器"), onSelect: onSelect)
            {
                if projection.readings.isEmpty {
                    Text(
                        projection.waiting
                            ? String(localized: "正在读取传感器…")
                            : String(localized: "没有可用的温度传感器"))
                        .font(DesignTokens.TypeSize.bodyFont)
                        .foregroundStyle(DesignTokens.Colors.textSecondary)
                } else {
                    VStack(alignment: .leading, spacing: DesignTokens.Spacing.x3) {
                        SummaryReadings(readings: projection.readings)
                        Text(
                            projection.favorites
                                ? String(localized: "收藏的传感器")
                                : String(localized: "各组最热的传感器"))
                            .font(DesignTokens.TypeSize.metadataFont)
                            .foregroundStyle(DesignTokens.Colors.textTertiary)
                    }
                }
            }
        }
    }

    private func reading(_ item: KeySensorItem, favorites: Bool) -> SummaryReading {
        let celsius = item.sensor.flatMap { $0.celsius.isFinite ? $0.celsius : nil }
        let value = DisplayFormat.temperature(celsius, unit: unit)
        return SummaryReading(
            id: item.id,
            label: favorites ? item.name : (item.sensor?.group.title ?? item.name),
            value: value,
            numericValue: celsius,
            color: celsius.flatMap { TemperatureRamp.color(at: $0, scheme: colorScheme) },
            help: item.detail,
            accessibilityLabel: "\(item.detail) \(value)")
    }
}

private struct OverviewSensorSummaryProjection: Equatable {
    let readings: [SummaryReading]
    let waiting: Bool
    let favorites: Bool
}

private struct OverviewPerformanceSummaryCard: View {
    let snapshotUpdates: SampledValue<HardwareSnapshot?>
    let onSelect: () -> Void

    var body: some View {
        SampledProjection(source: snapshotUpdates, project: { snapshot in
            [
                SummaryReading(id: "cpu", label: "CPU", value: cpuCaption(snapshot)),
                SummaryReading(
                    id: "memory", label: String(localized: "内存"),
                    value: memorySummary(snapshot)),
                SummaryReading(
                    id: "gpu", label: "GPU",
                    value: snapshot?.system?.gpuUsagePercent.flatMap {
                        $0.isFinite && (0...100).contains($0)
                            ? "\(DisplayFormat.number($0, fractionDigits: 0))%" : nil
                    } ?? DisplayFormat.unavailable,
                    numericValue: snapshot?.system?.gpuUsagePercent),
            ]
        }) { readings in
            OverviewModuleCard(page: .performance, onSelect: onSelect) {
                SummaryReadings(readings: readings)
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

    private func cpuCaption(_ snapshot: HardwareSnapshot?) -> String {
        let cores = snapshot?.system?.cpuCoreUsage?.count ?? 0
        guard let usage = snapshot?.cpuUsage, usage.isFinite, (0...1).contains(usage), cores > 0
        else { return DisplayFormat.unavailable }
        return String(
            localized:
                "约等于 \(DisplayFormat.number(usage * Double(cores), fractionDigits: 1)) 个核心满载 · 共 \(cores) 核"
        )
    }
}

private struct OverviewFanControlSummaryCard: View {
    let snapshotUpdates: SampledValue<HardwareSnapshot?>
    @EnvironmentObject private var state: PanelState
    @EnvironmentObject private var draft: FanControlDraft

    let onSelect: () -> Void

    var body: some View {
        SampledProjection(source: snapshotUpdates, project: { snapshot in
            let fans = snapshot?.fanList.sorted { $0.id < $1.id } ?? []
            let mode = SummaryReading(
                id: "mode", label: String(localized: "当前模式"),
                value: state.status.title(presets: draft.presets, curves: state.curves))
            let fanReadings =
                fans.isEmpty
                ? [
                    SummaryReading(
                        id: "fans", label: String(localized: "风扇状态"),
                        value: fanCaption(snapshot))
                ]
                : fans.prefix(2).map { fan in
                    SummaryReading(
                        id: "fan\(fan.id)", label: String(localized: "风扇 \(fan.id + 1)"),
                        value: DisplayFormat.rpm(fan.rpm), numericValue: fan.rpm)
                }
            return [mode] + fanReadings
        }) { readings in
            OverviewModuleCard(page: .fanControl, onSelect: onSelect) {
                SummaryReadings(readings: readings)
            }
            .help(String(localized: "主数字为转速最高的风扇的实际转速。"))
        }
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

private struct OverviewBatteryPowerSummaryCard: View {
    let snapshotUpdates: SampledValue<HardwareSnapshot?>
    let onSelect: () -> Void

    var body: some View {
        SampledProjection(source: snapshotUpdates, project: { snapshot in
            [
                SummaryReading(
                    id: "system", label: String(localized: "整机功耗"),
                    value: DisplayFormat.watts(snapshot?.power.systemWatts),
                    numericValue: snapshot?.power.systemWatts),
                SummaryReading(
                    id: "adapter", label: String(localized: "适配器输入"),
                    value: DisplayFormat.watts(snapshot?.power.adapterInputWatts),
                    numericValue: snapshot?.power.adapterInputWatts),
                SummaryReading(
                    id: "battery", label: String(localized: "电池"),
                    value: batterySummary(snapshot?.power.battery)),
            ]
        }) { readings in
            OverviewModuleCard(page: .batteryPower, onSelect: onSelect) {
                SummaryReadings(readings: readings)
            }
        }
    }

    private func batterySummary(_ battery: BatteryReadings?) -> String {
        let presentation = BatteryPresentation(battery)
        guard let percent = presentation.percent else { return DisplayFormat.unavailable }
        return "\(DisplayFormat.number(percent, fractionDigits: 0))% · \(presentation.chargeStatus.title)"
    }
}

private struct OverviewModuleCard<Content: View>: View {
    let page: SidebarPage
    var title: String? = nil
    let onSelect: () -> Void
    @ViewBuilder var content: Content

    var body: some View {
        let heading = title ?? page.title
        DesignCard(action: onSelect) {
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
