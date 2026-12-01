import HalcyonCore
import HalcyonPlatform
import HalcyonUI
import SwiftUI

struct OverviewMetricTiles: View {
    @EnvironmentObject private var model: AppModel
    @EnvironmentObject private var state: PanelState
    @EnvironmentObject private var draft: FanControlDraft
    @Environment(\.colorScheme) private var colorScheme
    @AppStorage(SettingsKey.temperatureUnit) private var unit = AppSettings.standard.temperatureUnit

    let metrics: [OverviewMetricKind]
    let snapshot: HardwareSnapshot?
    let history: TelemetryHistory
    let samples: [TelemetrySample]
    let domain: ClosedRange<Date>
    let maximumGap: TimeInterval
    let power: OverviewPowerMetric

    var body: some View {
        let peak = OverviewPeakTemperatureMetric(
            snapshot: snapshot, history: history, samples: samples,
            maximumGap: maximumGap, unit: unit)
        let peakColor =
            peak.celsius.flatMap {
                TemperatureRamp.color(at: $0, scheme: colorScheme)
            } ?? DesignTokens.Colors.textTertiary
        let cpu = snapshot?.cpuUsage.flatMap { $0.isFinite && (0...1).contains($0) ? $0 : nil }
        let cpuPoints = TelemetryHistory.series(samples, maximumGap: maximumGap) {
            $0.cpuUsage.map { $0 * 100 }
        }
        let memory = memoryFraction(snapshot)
        let memoryPoints = TelemetryHistory.series(samples, maximumGap: maximumGap) {
            $0.memoryUsedFraction.map { $0 * 100 }
        }
        let rpm = snapshot?.fanList.compactMap(\.rpm).filter { $0.isFinite && $0 >= 0 }.max()
        let fanPoints = TelemetryHistory.series(samples, maximumGap: maximumGap) {
            $0.fanRPM.values.max()
        }
        let gpu = snapshot?.system?.gpuUsagePercent.flatMap {
            $0.isFinite && (0...100).contains($0) ? $0 : nil
        }
        let gpuPoints = TelemetryHistory.series(samples, maximumGap: maximumGap) { $0.gpuPercent }
        let systemWatts = snapshot?.power.systemWatts.flatMap {
            $0.isFinite && $0 >= 0 ? $0 : nil
        }
        let systemWattsPoints = TelemetryHistory.series(samples, maximumGap: maximumGap) {
            $0.systemWatts.flatMap { $0.isFinite && $0 >= 0 ? $0 : nil }
        }
        let network = OverviewNetworkMetric(
            system: snapshot?.system, samples: samples, maximumGap: maximumGap)

        OverviewReadoutGrid {
            ForEach(metrics) { kind in
                metricTile(
                    kind, snapshot: snapshot, cpu: cpu, cpuPoints: cpuPoints,
                    memory: memory, memoryPoints: memoryPoints,
                    peak: peak, peakColor: peakColor, rpm: rpm, fanPoints: fanPoints,
                    gpu: gpu, gpuPoints: gpuPoints,
                    systemWatts: systemWatts, systemWattsPoints: systemWattsPoints,
                    network: network)
            }
        }
    }

    @ViewBuilder
    private func metricTile(
        _ kind: OverviewMetricKind,
        snapshot: HardwareSnapshot?,
        cpu: Double?, cpuPoints: [SeriesPoint],
        memory: Double?, memoryPoints: [SeriesPoint],
        peak: OverviewPeakTemperatureMetric, peakColor: Color,
        rpm: Double?, fanPoints: [SeriesPoint],
        gpu: Double?, gpuPoints: [SeriesPoint],
        systemWatts: Double?, systemWattsPoints: [SeriesPoint],
        network: OverviewNetworkMetric
    ) -> some View {
        let openPage: (() -> Void)? = {
            let page = Self.destinationPage(for: kind)
            return model.isVisible(page) ? { model.selection = page } : nil
        }()
        // Every trend uses the same stable range as its full chart: percentages are fixed
        // 0–100, other units keep a minimum span, so a few noisy samples never fill the height.
        switch kind {
        case .cpu:
            KeyReadoutTile(
                title: "CPU", value: cpu.map { DisplayFormat.percentValue($0) },
                numericValue: cpu.map { $0 * 100 }, unit: "%",
                points: cpuPoints, domain: domain, tint: DesignTokens.Colors.cpu,
                scale: .percentage, action: openPage)
                .accessibilityHint(String(localized: "打开「性能」"))
        case .memory:
            KeyReadoutTile(
                title: String(localized: "内存"),
                value: memory.map { DisplayFormat.percentValue($0) },
                numericValue: memory.map { $0 * 100 }, unit: "%",
                points: memoryPoints, domain: domain, tint: DesignTokens.Colors.memory,
                scale: .percentage, action: openPage)
                .accessibilityHint(String(localized: "打开「性能」"))
        case .peakTemperature:
            KeyReadoutTile(
                title: String(localized: "最高温度"),
                value: peak.celsius.map { DisplayFormat.temperatureValue($0, unit: unit) },
                numericValue: peak.celsius.map(unit.value(fromCelsius:)),
                unit: unit.symbol, points: peak.points, domain: domain, tint: peakColor,
                readoutColor: peakColor, subtitle: peak.source,
                scale: .automatic(minimumSpan: unit == .celsius ? 6 : 10), action: openPage)
                .accessibilityHint(String(localized: "打开「散热」"))
        case .fanRPM:
            KeyReadoutTile(
                title: String(localized: "风扇实际转速"),
                value: rpm.map { DisplayFormat.rpmValue($0) }, numericValue: rpm, unit: "RPM",
                points: fanPoints, domain: domain, tint: DesignTokens.Colors.fan1,
                scale: .automatic(minimumSpan: 400, floor: 0), action: openPage)
                .help(fanCaption(snapshot))
                .accessibilityHint(String(localized: "打开「折扇」"))
        case .batteryOrPower:
            KeyReadoutTile(
                title: power.title,
                value: power.numericValue == nil ? nil : power.value,
                numericValue: power.numericValue, unit: power.unit,
                points: power.points, domain: domain, tint: DesignTokens.Colors.power,
                readoutColor: power.readoutColor,
                subtitle: power.chargeStatus == .charging ? power.chargeStatus.title : nil,
                scale: power.chartScale, action: openPage)
                .help(power.caption)
                .accessibilityHint(String(localized: "打开「电源」"))
        case .gpu:
            KeyReadoutTile(
                title: "GPU", value: gpu.map { DisplayFormat.number($0, fractionDigits: 0) },
                numericValue: gpu, unit: "%", points: gpuPoints, domain: domain,
                tint: DesignTokens.Colors.gpu, scale: .percentage, action: openPage)
                .accessibilityHint(String(localized: "打开「性能」"))
        case .systemPower:
            KeyReadoutTile(
                title: String(localized: "整机功耗"),
                value: systemWatts.map { DisplayFormat.wattsValue($0) },
                numericValue: systemWatts, unit: "W", points: systemWattsPoints,
                domain: domain, tint: DesignTokens.Colors.power,
                scale: .automatic(minimumSpan: 2, floor: 0), action: openPage)
                .accessibilityHint(String(localized: "打开「电源」"))
        case .network:
            KeyReadoutTile(
                title: String(localized: "网络速率"), value: network.value,
                numericValue: network.numericValue, unit: network.unit,
                points: network.points, domain: domain,
                tint: DesignTokens.Colors.networkDownload, subtitle: network.subtitle,
                scale: .automatic(minimumSpan: 1_024, floor: 0), action: openPage)
                .accessibilityHint(String(localized: "打开「性能」"))
        }
    }

    private static func destinationPage(for kind: OverviewMetricKind) -> SidebarPage {
        switch kind.module {
        case .performance: .performance
        case .sensors: .sensors
        case .fanControl: .fanControl
        case .batteryPower: .batteryPower
        case .sweep: .sweep
        case .dailyTools: .dailyTools
        }
    }

    private func memoryFraction(_ snapshot: HardwareSnapshot?) -> Double? {
        guard let used = snapshot?.system?.memoryUsedBytes,
            let total = snapshot?.system?.memoryTotalBytes, total > 0, used <= total
        else { return nil }
        return Double(used) / Double(total)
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
