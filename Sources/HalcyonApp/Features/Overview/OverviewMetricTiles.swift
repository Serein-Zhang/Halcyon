import HalcyonCore
import HalcyonPlatform
import HalcyonUI
import SwiftUI

struct OverviewMetricTiles: View {
    let metrics: [OverviewMetricKind]
    let snapshotUpdates: SampledValue<HardwareSnapshot?>
    @ObservedObject var historyUpdates: SampledValue<TelemetryHistory>
    let unit: TemperatureUnit
    let actionFor: (OverviewMetricKind) -> (() -> Void)?

    var body: some View {
        let currentHistory = historyUpdates.value
        let primaryTemperatureSource =
            snapshotUpdates.value?.primaryTemperatureSource
            ?? currentHistory.latest?.temperatureSource ?? .chipMaximum
        let history = OverviewMetricHistoryProjection(
            history: currentHistory, unit: unit,
            primaryTemperatureSource: primaryTemperatureSource)
        OverviewReadoutGrid {
            ForEach(metrics) { kind in
                OverviewMetricSurface(
                    kind: kind, snapshotUpdates: snapshotUpdates,
                    history: history, unit: unit, action: actionFor(kind))
            }
        }
    }
}

private struct OverviewMetricContentKey: Hashable {
    let unitRawValue: String
    let actionAvailable: Bool
}

private struct OverviewMetricPresentation: Equatable {
    let title: String
    let value: String?
    let numericValue: Double?
    let unit: String?
    let subtitle: String?
    let tint: Color
    let readoutColor: Color?
    let scale: LiveChartScale
    let help: String?
    var statusText: String? = nil

    static func == (lhs: Self, rhs: Self) -> Bool {
        lhs.title == rhs.title && lhs.value == rhs.value && lhs.unit == rhs.unit
            && lhs.subtitle == rhs.subtitle && lhs.tint == rhs.tint
            && lhs.readoutColor == rhs.readoutColor && lhs.scale == rhs.scale
            && lhs.help == rhs.help && lhs.statusText == rhs.statusText
    }
}

private struct OverviewMetricSurface: View {
    let kind: OverviewMetricKind
    let snapshotUpdates: SampledValue<HardwareSnapshot?>
    let history: OverviewMetricHistoryProjection
    let unit: TemperatureUnit
    let action: (() -> Void)?
    @EnvironmentObject private var state: PanelState
    @EnvironmentObject private var draft: FanControlDraft
    @Environment(\.colorScheme) private var colorScheme

    var body: some View {
        SampledProjection(
            source: snapshotUpdates,
            key: OverviewMetricContentKey(
                unitRawValue: unit.rawValue, actionAvailable: action != nil),
            project: { snapshot in
                OverviewMetricSurfaceProjection(
                    presentation: makePresentation(snapshot: snapshot),
                    points: history.points(for: kind, snapshot: snapshot),
                    domain: history.domain)
            }
        ) { projection in
            let presentation = projection.presentation
            DesignCard(tint: presentation.tint, action: action) {
                OverviewMetricHeader(
                    title: presentation.title, subtitle: presentation.subtitle,
                    action: action != nil)
            } content: {
                VStack(alignment: .leading, spacing: 0) {
                    OverviewMetricReadout(presentation: presentation)
                        .equatable()
                    if let subtitle = presentation.subtitle {
                        OverviewMetricOverflowSubtitle(
                            title: presentation.title, subtitle: subtitle, action: action != nil)
                    }
                    Spacer(minLength: DesignTokens.Spacing.x3)
                    metricSparkline(presentation: presentation, projection: projection)
                        .frame(height: 32)
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
            }
            .help(presentation.help ?? "")
            .accessibilityHint(accessibilityHint)
        }
    }

    @ViewBuilder
    private func metricSparkline(
        presentation: OverviewMetricPresentation, projection: OverviewMetricSurfaceProjection
    ) -> some View {
        if case .peakTemperature = kind {
            Sparkline(
                points: projection.points, domain: projection.domain,
                tint: presentation.tint, scale: presentation.scale,
                coloring: .temperature(threshold: temperatureThreshold))
        } else {
            Sparkline(
                points: projection.points, domain: projection.domain,
                tint: presentation.tint, scale: presentation.scale)
        }
    }

    private var temperatureThreshold: Double {
        unit.value(fromCelsius: TemperatureChartThreshold.celsius)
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
            let celsius = PrimaryTemperatureDisplay.celsius(snapshot)
            let tint =
                celsius.flatMap {
                    TemperatureRamp.color(at: $0, scheme: colorScheme)
                } ?? DesignTokens.Colors.textTertiary
            return OverviewMetricPresentation(
                title: String(localized: "主温度"),
                value: celsius.map { DisplayFormat.temperatureValue($0, unit: unit) },
                numericValue: celsius.map(unit.value(fromCelsius:)),
                unit: unit.symbol, subtitle: PrimaryTemperatureDisplay.sourceDetail(snapshot),
                tint: tint, readoutColor: tint,
                scale: .automatic(minimumSpan: unit == .celsius ? 6 : 10), help: nil)
        case .fanRPM:
            let fans = snapshot?.fanList ?? []
            let rpm = fans.compactMap { fan in
                fan.rpm.flatMap { $0.isFinite && $0 >= 0 ? $0 : nil }
            }.max()
            let subtitle =
                fans.count > 1 && rpm != nil
                ? String(localized: "\(fans.count) 台中最快")
                : nil
            return OverviewMetricPresentation(
                title: kind.title, value: rpm.map { DisplayFormat.rpmValue($0) },
                numericValue: rpm, unit: "RPM", subtitle: subtitle,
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
            let parts = total.flatMap { total in
                total < Double(Int64.max)
                    ? SystemValue.byteParts(UInt64(total), style: .file) : nil
            }
            let statusText = NetworkSelectionPresentation.disconnectedText(system)
            return OverviewMetricPresentation(
                title: kind.title, value: parts?.value, numericValue: total,
                unit: parts.map { "\($0.unit)/s" },
                subtitle: system.map {
                    NetworkSelectionPresentation.selectionLabel($0.networkSelection, metrics: $0)
                },
                tint: DesignTokens.Colors.networkDownload,
                readoutColor: nil, scale: .automatic(minimumSpan: 1_024, floor: 0), help: nil,
                statusText: statusText)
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
            return String(
                localized:
                    "\(state.status.title(presets: draft.presets, curves: state.curves)) · \(fans.count) 台风扇"
            )
        case .fanless: return String(localized: "此机型没有风扇")
        case .unsupported: return String(localized: "不支持风扇监测")
        case .available, .unavailable, .notSampled: return String(localized: "风扇读数不可用")
        case nil: return String(localized: "正在读取风扇")
        }
    }
}

private struct OverviewMetricHeader: View {
    let title: String
    let subtitle: String?
    let action: Bool

    var body: some View {
        ViewThatFits(in: .horizontal) {
            Self.row(title: title, subtitle: subtitle, action: action)
            Self.row(title: title, subtitle: nil, action: action)
        }
        .frame(height: 16, alignment: .leading)
        .help(subtitle ?? "")
    }

    static func row(title: String, subtitle: String?, action: Bool) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: DesignTokens.Spacing.x1) {
            Text(title)
                .font(DesignTokens.TypeSize.cardTitleFont)
                .foregroundStyle(DesignTokens.Colors.textSecondary)
                .fixedSize(horizontal: true, vertical: false)
            if let subtitle {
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

/// Shows the subtitle under the reading when a narrow card cannot fit it beside the title, so
/// qualifiers such as "Fastest of 2" are not lost. When the header fits, this renders nothing.
private struct OverviewMetricOverflowSubtitle: View {
    let title: String
    let subtitle: String
    let action: Bool

    var body: some View {
        ViewThatFits(in: .horizontal) {
            OverviewMetricHeader.row(title: title, subtitle: subtitle, action: action)
                .hidden()
                .frame(height: 0)
            Text(subtitle)
                .font(DesignTokens.TypeSize.metadataFont)
                .foregroundStyle(DesignTokens.Colors.textTertiary)
                .lineLimit(1)
                .truncationMode(.tail)
                .padding(.top, DesignTokens.Spacing.x1)
        }
        .accessibilityHidden(true)
    }
}

private struct OverviewMetricReadout: View, @preconcurrency Equatable {
    let presentation: OverviewMetricPresentation

    static func == (lhs: Self, rhs: Self) -> Bool {
        lhs.presentation == rhs.presentation
    }

    @ViewBuilder
    var body: some View {
        let statusText = presentation.statusText
        let readout = DesignReadout(
            value: statusText ?? presentation.value,
            numericValue: statusText == nil ? presentation.numericValue : nil,
            unit: statusText == nil ? presentation.unit : nil, size: 24,
            color: statusText == nil
                ? presentation.readoutColor ?? DesignTokens.Colors.textPrimary
                : DesignTokens.Colors.textTertiary)
        if let statusText {
            readout.accessibilityValue(Text(verbatim: statusText))
        } else {
            readout
        }
    }
}

private enum OverviewMetricHistoryKind: Hashable {
    case cpu, memory, fanRPM, gpu, systemPower, network
}

private struct OverviewMetricHistoryProjection {
    let domain: ClosedRange<Date>
    let points: [OverviewMetricHistoryKind: [SeriesPoint]]
    let primaryTemperaturePoints: [SeriesPoint]
    let batteryPercentPoints: [SeriesPoint]

    init(
        history: TelemetryHistory, unit: TemperatureUnit,
        primaryTemperatureSource: PrimaryTemperatureSource
    ) {
        let end = history.latest?.date ?? Date()
        let start = end.addingTimeInterval(-60)
        domain = start...end
        let maximumGap = max(history.intervalSeconds * 2, 4)
        let samples = history.samples(since: start)
        points = [
            .cpu: TelemetryHistory.series(samples, maximumGap: maximumGap) {
                $0.cpuUsage.map { $0 * 100 }
            },
            .memory: TelemetryHistory.series(samples, maximumGap: maximumGap) {
                $0.memoryUsedFraction.map { $0 * 100 }
            },
            .fanRPM: TelemetryHistory.series(samples, maximumGap: maximumGap) {
                $0.fanRPM.values.max()
            },
            .gpu: TelemetryHistory.series(samples, maximumGap: maximumGap) { $0.gpuPercent },
            .systemPower: TelemetryHistory.series(samples, maximumGap: maximumGap) {
                $0.systemWatts.flatMap { $0.isFinite && $0 >= 0 ? $0 : nil }
            },
            .network: TelemetryHistory.series(samples, maximumGap: maximumGap) { sample in
                let download = sample.networkDownloadBytesPerSecond.flatMap {
                    $0.isFinite && $0 >= 0 ? $0 : nil
                }
                let upload = sample.networkUploadBytesPerSecond.flatMap {
                    $0.isFinite && $0 >= 0 ? $0 : nil
                }
                switch (download, upload) {
                case (let download?, let upload?): return download + upload
                case (let download?, nil): return download
                case (nil, let upload?): return upload
                case (nil, nil): return nil
                }
            },
        ]
        primaryTemperaturePoints = TelemetryHistory.series(
            samples, maximumGap: maximumGap
        ) {
            $0.temperatureSource == primaryTemperatureSource ? $0.temperature : nil
        }.map { point in
            SeriesPoint(
                date: point.date,
                value: unit.value(fromCelsius: point.value),
                segment: point.segment)
        }
        batteryPercentPoints = TelemetryHistory.series(samples, maximumGap: maximumGap) {
            BatteryPresentation.validPercent($0.batteryPercent)
        }
    }

    func points(for metric: OverviewMetricKind, snapshot: HardwareSnapshot?) -> [SeriesPoint] {
        switch metric {
        case .cpu: return points[.cpu] ?? []
        case .memory: return points[.memory] ?? []
        case .peakTemperature: return primaryTemperaturePoints
        case .fanRPM: return points[.fanRPM] ?? []
        case .batteryOrPower:
            return BatteryPresentation(snapshot?.power.battery).fraction == nil
                ? points[.systemPower] ?? [] : batteryPercentPoints
        case .gpu: return points[.gpu] ?? []
        case .systemPower: return points[.systemPower] ?? []
        case .network: return points[.network] ?? []
        }
    }
}

private struct OverviewMetricSurfaceProjection: Equatable {
    let presentation: OverviewMetricPresentation
    let points: [SeriesPoint]
    let domain: ClosedRange<Date>
}
