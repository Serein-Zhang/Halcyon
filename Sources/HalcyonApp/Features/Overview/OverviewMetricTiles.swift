import HalcyonCore
import HalcyonPlatform
import HalcyonUI
import SwiftUI

struct OverviewMetricTiles: View {
    let metrics: [OverviewMetricKind]
    let snapshotUpdates: SampledValue<HardwareSnapshot?>
    let historyUpdates: SampledValue<TelemetryHistory>
    let unit: TemperatureUnit
    let actionFor: (OverviewMetricKind) -> (() -> Void)?

    var body: some View {
        OverviewReadoutGrid {
            ForEach(metrics) { kind in
                OverviewMetricSurface(
                    kind: kind, snapshotUpdates: snapshotUpdates,
                    historyUpdates: historyUpdates, unit: unit, action: actionFor(kind))
            }
        }
    }
}

private struct OverviewMetricPresentation {
    let title: String
    let value: String?
    let numericValue: Double?
    let unit: String?
    let subtitle: String?
    let tint: Color
    let readoutColor: Color?
    let scale: LiveChartScale
    let help: String?
}

private struct OverviewMetricSurface: View {
    let kind: OverviewMetricKind
    @ObservedObject var snapshotUpdates: SampledValue<HardwareSnapshot?>
    let historyUpdates: SampledValue<TelemetryHistory>
    let unit: TemperatureUnit
    let action: (() -> Void)?
    @EnvironmentObject private var state: PanelState
    @EnvironmentObject private var draft: FanControlDraft
    @Environment(\.colorScheme) private var colorScheme

    var body: some View {
        let snapshot = snapshotUpdates.value
        let presentation = makePresentation(snapshot: snapshot)
        DesignCard(tint: presentation.tint, action: action) {
            OverviewMetricHeader(
                title: presentation.title, subtitle: presentation.subtitle,
                action: action != nil)
        } content: {
            VStack(alignment: .leading, spacing: 0) {
                OverviewMetricReadout(presentation: presentation)
                Spacer(minLength: DesignTokens.Spacing.x3)
                metricSparkline(presentation: presentation)
                    .frame(height: 32)
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        }
        .help(presentation.help ?? "")
        .accessibilityHint(accessibilityHint)
    }

    @ViewBuilder
    private func metricSparkline(presentation: OverviewMetricPresentation) -> some View {
        switch kind {
        case .peakTemperature:
            OverviewMetricSnapshotHistorySparkline(
                metric: .peakTemperature, snapshotUpdates: snapshotUpdates,
                historyUpdates: historyUpdates, unit: unit,
                tint: presentation.tint, scale: presentation.scale)
        case .batteryOrPower:
            OverviewMetricSnapshotHistorySparkline(
                metric: .batteryOrPower, snapshotUpdates: snapshotUpdates,
                historyUpdates: historyUpdates, unit: unit,
                tint: presentation.tint, scale: presentation.scale)
        case .cpu:
            OverviewMetricHistorySparkline(
                metric: .cpu, historyUpdates: historyUpdates,
                tint: presentation.tint, scale: presentation.scale)
        case .memory:
            OverviewMetricHistorySparkline(
                metric: .memory, historyUpdates: historyUpdates,
                tint: presentation.tint, scale: presentation.scale)
        case .fanRPM:
            OverviewMetricHistorySparkline(
                metric: .fanRPM, historyUpdates: historyUpdates,
                tint: presentation.tint, scale: presentation.scale)
        case .gpu:
            OverviewMetricHistorySparkline(
                metric: .gpu, historyUpdates: historyUpdates,
                tint: presentation.tint, scale: presentation.scale)
        case .systemPower:
            OverviewMetricHistorySparkline(
                metric: .systemPower, historyUpdates: historyUpdates,
                tint: presentation.tint, scale: presentation.scale)
        case .network:
            OverviewMetricHistorySparkline(
                metric: .network, historyUpdates: historyUpdates,
                tint: presentation.tint, scale: presentation.scale)
        }
    }

    private var accessibilityHint: String {
        let page: SidebarPage
        switch kind.module {
        case .performance: page = .performance
        case .sensors: page = .sensors
        case .fanControl: page = .fanControl
        case .batteryPower: page = .batteryPower
        case .sweep: page = .sweep
        case .dailyTools: page = .dailyTools
        }
        return String(localized: "打开「\(page.title)」")
    }

    private func makePresentation(snapshot: HardwareSnapshot?) -> OverviewMetricPresentation {
        switch kind {
        case .cpu:
            let cpu = snapshot?.cpuUsage.flatMap {
                $0.isFinite && (0...1).contains($0) ? $0 : nil
            }
            return OverviewMetricPresentation(
                title: "CPU", value: cpu.map { DisplayFormat.percentValue($0) },
                numericValue: cpu.map { $0 * 100 }, unit: "%",
                subtitle: nil, tint: DesignTokens.Colors.cpu, readoutColor: nil,
                scale: .percentage, help: nil)
        case .memory:
            let fraction = memoryFraction(snapshot)
            return OverviewMetricPresentation(
                title: String(localized: "内存"),
                value: fraction.map { DisplayFormat.percentValue($0) },
                numericValue: fraction.map { $0 * 100 }, unit: "%",
                subtitle: nil, tint: DesignTokens.Colors.memory, readoutColor: nil,
                scale: .percentage, help: nil)
        case .peakTemperature:
            let hottest = hottestReading(snapshot)
            let tint =
                (hottest?.celsius).flatMap {
                    TemperatureRamp.color(at: $0, scheme: colorScheme)
                } ?? DesignTokens.Colors.textTertiary
            return OverviewMetricPresentation(
                title: kind.title,
                value: (hottest?.celsius).map { DisplayFormat.temperatureValue($0, unit: unit) },
                numericValue: (hottest?.celsius).map(unit.value(fromCelsius:)),
                unit: unit.symbol, subtitle: hottest?.label, tint: tint, readoutColor: tint,
                scale: .automatic(minimumSpan: unit == .celsius ? 6 : 10), help: nil)
        case .fanRPM:
            let rpm = snapshot?.fanList.compactMap(\.rpm)
                .filter { $0.isFinite && $0 >= 0 }.max()
            return OverviewMetricPresentation(
                title: kind.title, value: rpm.map { DisplayFormat.rpmValue($0) },
                numericValue: rpm, unit: "RPM", subtitle: nil,
                tint: DesignTokens.Colors.fan1, readoutColor: nil,
                scale: .automatic(minimumSpan: 400, floor: 0), help: fanCaption(snapshot))
        case .batteryOrPower:
            let battery = snapshot?.power.battery
            let batteryPresentation = BatteryPresentation(battery)
            if let fraction = batteryPresentation.fraction {
                return OverviewMetricPresentation(
                    title: String(localized: "电池电量"),
                    value: DisplayFormat.percentValue(fraction), numericValue: fraction * 100,
                    unit: "%", subtitle: batteryPresentation.chargeStatus == .charging
                        ? batteryPresentation.chargeStatus.title : nil,
                    tint: DesignTokens.Colors.power,
                    readoutColor: batteryPresentation.severity.readoutColor,
                    scale: .percentage,
                    help: String(localized: "整机功耗 \(DisplayFormat.watts(snapshot?.power.systemWatts))"))
            }
            let numericValue = snapshot?.power.systemWatts.flatMap {
                $0.isFinite && $0 >= 0 ? $0 : nil
            }
            let context =
                battery == nil
                ? String(localized: "适配器输入 \(DisplayFormat.watts(snapshot?.power.adapterInputWatts))")
                : String(localized: "电池电量") + " " + DisplayFormat.unavailable
            return OverviewMetricPresentation(
                title: String(localized: "整机功耗"),
                value: numericValue.map { DisplayFormat.wattsValue($0) },
                numericValue: numericValue, unit: "W", subtitle: nil,
                tint: DesignTokens.Colors.power,
                readoutColor: numericValue == nil
                    ? DesignTokens.Colors.textTertiary : DesignTokens.Colors.textPrimary,
                scale: .automatic(minimumSpan: 2, floor: 0),
                help: String(localized: "整机功耗") + " · " + context)
        case .gpu:
            let gpu = snapshot?.system?.gpuUsagePercent.flatMap {
                $0.isFinite && (0...100).contains($0) ? $0 : nil
            }
            return OverviewMetricPresentation(
                title: "GPU", value: gpu.map { DisplayFormat.number($0, fractionDigits: 0) },
                numericValue: gpu, unit: "%", subtitle: nil,
                tint: DesignTokens.Colors.gpu, readoutColor: nil,
                scale: .percentage, help: nil)
        case .systemPower:
            let watts = snapshot?.power.systemWatts.flatMap {
                $0.isFinite && $0 >= 0 ? $0 : nil
            }
            return OverviewMetricPresentation(
                title: String(localized: "整机功耗"),
                value: watts.map { DisplayFormat.wattsValue($0) },
                numericValue: watts, unit: "W", subtitle: nil,
                tint: DesignTokens.Colors.power, readoutColor: nil,
                scale: .automatic(minimumSpan: 2, floor: 0), help: nil)
        case .network:
            let system = snapshot?.system
            let down = system?.networkDownloadBytesPerSecond.flatMap {
                $0.isFinite && $0 >= 0 ? $0 : nil
            }
            let up = system?.networkUploadBytesPerSecond.flatMap {
                $0.isFinite && $0 >= 0 ? $0 : nil
            }
            let total: Double? = {
                switch (down, up) {
                case (let down?, let up?): return down + up
                case (let down?, nil): return down
                case (nil, let up?): return up
                case (nil, nil): return nil
                }
            }()
            var value: String?
            var unit: String?
            if let total, total < Double(Int64.max) {
                let formatter = ByteCountFormatter()
                formatter.countStyle = .file
                formatter.allowsNonnumericFormatting = false
                formatter.includesUnit = false
                value = formatter.string(fromByteCount: Int64(total))
                formatter.includesCount = false
                formatter.includesUnit = true
                unit = "\(formatter.string(fromByteCount: Int64(total)))/s"
            }
            return OverviewMetricPresentation(
                title: kind.title, value: value, numericValue: total,
                unit: unit, subtitle: system?.networkInterfaceName,
                tint: DesignTokens.Colors.networkDownload, readoutColor: nil,
                scale: .automatic(minimumSpan: 1_024, floor: 0), help: nil)
        }
    }

    private func hottestReading(_ snapshot: HardwareSnapshot?) -> TemperatureReading? {
        var hottest = snapshot?.temperature.flatMap { $0.celsius.isFinite ? $0 : nil }
        for sensor in snapshot?.sensors ?? [] where sensor.celsius.isFinite {
            if sensor.celsius > (hottest?.celsius ?? -.infinity) {
                hottest = TemperatureReading(label: sensor.name, celsius: sensor.celsius)
            }
        }
        return hottest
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

private struct OverviewMetricHeader: View {
    let title: String
    let subtitle: String?
    let action: Bool

    var body: some View {
        ViewThatFits(in: .horizontal) {
            header(showingSubtitle: true)
            header(showingSubtitle: false)
        }
        .frame(height: 16, alignment: .leading)
        .help(subtitle ?? "")
    }

    private func header(showingSubtitle: Bool) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: DesignTokens.Spacing.x1) {
            Text(title)
                .font(DesignTokens.TypeSize.cardTitleFont)
                .foregroundStyle(DesignTokens.Colors.textSecondary)
                .fixedSize(horizontal: true, vertical: false)
            if showingSubtitle, let subtitle {
                Text(subtitle)
                    .font(DesignTokens.TypeSize.metadataFont)
                    .foregroundStyle(DesignTokens.Colors.textTertiary)
                    .lineLimit(1)
                    .fixedSize(horizontal: true, vertical: false)
            }
            Spacer(minLength: 0)
            if action {
                Image(systemName: "chevron.right")
                    .font(DesignTokens.TypeSize.disclosureFont)
                    .foregroundStyle(DesignTokens.Colors.textTertiary)
                    .accessibilityHidden(true)
            }
        }
    }
}

private struct OverviewMetricReadout: View {
    let presentation: OverviewMetricPresentation

    var body: some View {
        DesignReadout(
            value: presentation.value, numericValue: presentation.numericValue,
            unit: presentation.unit, size: 24,
            color: presentation.readoutColor ?? DesignTokens.Colors.textPrimary)
    }
}

private enum OverviewMetricHistoryKind {
    case cpu, memory, fanRPM, gpu, systemPower, network
}

private enum OverviewMetricSnapshotHistoryKind {
    case peakTemperature, batteryOrPower
}

private struct OverviewMetricHistorySparkline: View {
    let metric: OverviewMetricHistoryKind
    @ObservedObject var historyUpdates: SampledValue<TelemetryHistory>
    let tint: Color
    let scale: LiveChartScale

    var body: some View {
        let history = historyUpdates.value
        let end = history.latest?.date ?? Date()
        let domain = end.addingTimeInterval(-60)...end
        let maximumGap = max(history.intervalSeconds * 2, 4)
        let samples = history.samples(since: domain.lowerBound)
        let points: [SeriesPoint]
        switch metric {
        case .cpu:
            points = TelemetryHistory.series(samples, maximumGap: maximumGap) {
                $0.cpuUsage.map { $0 * 100 }
            }
        case .memory:
            points = TelemetryHistory.series(samples, maximumGap: maximumGap) {
                $0.memoryUsedFraction.map { $0 * 100 }
            }
        case .fanRPM:
            points = TelemetryHistory.series(samples, maximumGap: maximumGap) {
                $0.fanRPM.values.max()
            }
        case .gpu:
            points = TelemetryHistory.series(samples, maximumGap: maximumGap) { $0.gpuPercent }
        case .systemPower:
            points = TelemetryHistory.series(samples, maximumGap: maximumGap) {
                $0.systemWatts.flatMap { $0.isFinite && $0 >= 0 ? $0 : nil }
            }
        case .network:
            points = OverviewNetworkMetric(
                system: nil, samples: samples, maximumGap: maximumGap).points
        }
        return Sparkline(points: points, domain: domain, tint: tint, scale: scale)
    }
}

private struct OverviewMetricSnapshotHistorySparkline: View {
    let metric: OverviewMetricSnapshotHistoryKind
    @ObservedObject var snapshotUpdates: SampledValue<HardwareSnapshot?>
    @ObservedObject var historyUpdates: SampledValue<TelemetryHistory>
    let unit: TemperatureUnit
    let tint: Color
    let scale: LiveChartScale

    var body: some View {
        let history = historyUpdates.value
        let snapshot = snapshotUpdates.value
        let end = history.latest?.date ?? Date()
        let domain = end.addingTimeInterval(-60)...end
        let maximumGap = max(history.intervalSeconds * 2, 4)
        let samples = history.samples(since: domain.lowerBound)
        let points: [SeriesPoint]
        switch metric {
        case .peakTemperature:
            points = OverviewPeakTemperatureMetric(
                snapshot: snapshot, history: history, samples: samples,
                maximumGap: maximumGap, unit: unit).points
        case .batteryOrPower:
            points = OverviewPowerMetric(
                power: snapshot?.power, samples: samples, maximumGap: maximumGap).points
        }
        return Sparkline(points: points, domain: domain, tint: tint, scale: scale)
    }
}
