import Foundation
import HalcyonCore
import HalcyonUI
import HalcyonPlatform
import SwiftUI

// MARK: - GPU, disk and network

struct GPUCard: View {
    let snapshotUpdates: SampledValue<HardwareSnapshot?>
    let historyUpdates: SampledValue<TelemetryHistory>
    let historyWindowCache: MonitoringHistoryWindowCache
    let chartRange: ChartRange
    let historyLength: HistoryLength

    var body: some View {
        SampledProjection(
            source: snapshotUpdates,
            key: PerformanceHistoryProjectionKey(
                chartRange: chartRange.rawValue, historyLength: historyLength.rawValue),
            project: { snapshot in
                GPUCardProjection(snapshot: snapshot)
            }) { projection in
            let fraction = projection.fraction
            DesignCard {
                CardHeaderRow("GPU", symbol: "rectangle.3.group", tint: DesignTokens.Colors.gpu)
            } content: {
                DesignReadout(
                    label: String(localized: "GPU 占用"),
                    value: fraction.map { DisplayFormat.percentValue($0) },
                    numericValue: fraction.map { $0 * 100 }, unit: "%")
                LoadIntensityBar(fraction: fraction, tint: DesignTokens.Colors.gpu)
                SystemHistoryChart(
                    historyUpdates: historyUpdates, historyWindowCache: historyWindowCache,
                    chartRange: chartRange, historyLength: historyLength
                ) { charts in
                    LiveChart(
                        title: String(localized: "GPU 占用历史"),
                        series: [
                            .init(
                                id: "gpu", name: "GPU", color: DesignTokens.Colors.gpu,
                                points: charts.points("performance.gpu", \.gpuPercent))
                        ],
                        domain: charts.domain, format: { DisplayFormat.percent($0 / 100) },
                        scale: .percentage, height: 120, startLabel: charts.startLabel)
                }
            } footer: {
                Text("显示首个可读取 GPU 的设备占用；部分机型可能不可读。")
                    .monitoringFootnote()
            }
        }
    }
}

struct DiskCard: View {
    let snapshotUpdates: SampledValue<HardwareSnapshot?>
    let historyUpdates: SampledValue<TelemetryHistory>
    let historyWindowCache: MonitoringHistoryWindowCache
    let chartRange: ChartRange
    let historyLength: HistoryLength

    var body: some View {
        SampledProjection(
            source: snapshotUpdates,
            key: PerformanceHistoryProjectionKey(
                chartRange: chartRange.rawValue, historyLength: historyLength.rawValue),
            project: { snapshot in
                DiskCardProjection(metrics: snapshot?.system)
            }) { projection in
            let metrics = projection.metrics
            // The bar shows the same quantity as the readout above it: the share still available.
            let available = SystemValue.availableFraction(
                available: metrics?.diskAvailableBytes, total: metrics?.diskTotalBytes)
            let status: Color? = if let available, available <= 0.05 {
                DesignTokens.Colors.statusCritical
            } else if let available, available <= 0.15 {
                DesignTokens.Colors.statusAttention
            } else { nil }
            DesignCard {
                CardHeaderRow(String(localized: "磁盘"), symbol: "internaldrive", tint: DesignTokens.Colors.disk)
            } content: {
                ByteReadout(
                    label: String(localized: "启动卷可用容量"), bytes: metrics?.diskAvailableBytes,
                    style: .file)
                FactRow(label: String(localized: "总量"), bytes: metrics?.diskTotalBytes, style: .file)
                LoadIntensityBar(fraction: available, tint: DesignTokens.Colors.disk, statusColor: status)
                HStack(alignment: .top, spacing: 24) {
                    RateReadout(label: String(localized: "读取"), rate: metrics?.diskReadBytesPerSecond)
                        .frame(maxWidth: .infinity, alignment: .leading)
                    RateReadout(label: String(localized: "写入"), rate: metrics?.diskWriteBytesPerSecond)
                        .frame(maxWidth: .infinity, alignment: .leading)
                }
                SystemHistoryChart(
                    historyUpdates: historyUpdates, historyWindowCache: historyWindowCache,
                    chartRange: chartRange, historyLength: historyLength
                ) { charts in
                    LiveChart(
                        title: String(localized: "磁盘读写历史"),
                        series: [
                            .init(
                                id: "read", name: String(localized: "读取"),
                                color: DesignTokens.Colors.disk,
                                points: charts.points("performance.disk.read", \.diskReadBytesPerSecond)),
                            .init(
                                id: "write", name: String(localized: "写入"),
                                color: DesignTokens.Colors.disk,
                                points: charts.points("performance.disk.write", \.diskWriteBytesPerSecond), dashed: true),
                        ],
                        domain: charts.domain, format: { SystemValue.rate($0) },
                        axisFormat: { SystemValue.axisRate($0) },
                        scale: .automatic(minimumSpan: 1024, floor: 0), height: 120,
                        startLabel: charts.startLabel)
                }
            } footer: {
                Text("容量为启动卷；可用容量取系统报告的「重要用途」值。速率为可读取的磁盘设备合计。")
                    .monitoringFootnote()
            }
        }
    }
}

struct NetworkCard: View {
    let snapshotUpdates: SampledValue<HardwareSnapshot?>
    let historyUpdates: SampledValue<TelemetryHistory>
    let historyWindowCache: MonitoringHistoryWindowCache
    let chartRange: ChartRange
    let historyLength: HistoryLength

    @AppStorage(NetworkInterfaceSelection.defaultsKey) private var storedSelection = "auto"

    var body: some View {
        let selection = NetworkInterfaceSelection(storageValue: storedSelection)
        SampledProjection(
            source: snapshotUpdates,
            key: PerformanceHistoryProjectionKey(
                chartRange: chartRange.rawValue, historyLength: historyLength.rawValue),
            project: { snapshot in
                NetworkCardProjection(metrics: snapshot?.system, selection: selection)
            }) { projection in
            let metrics = projection.metrics
            let selection = projection.selection
            let hasCurrentSelection = metrics?.networkSelection == selection
            let isDisconnected = hasCurrentSelection
                && NetworkSelectionPresentation.disconnectedText(metrics) != nil
            DesignCard {
                CardHeaderRow(
                    String(localized: "网络"), symbol: "network",
                    tint: DesignTokens.Colors.networkDownload
                ) {
                    PerformanceNetworkSelector(
                        storedSelection: $storedSelection, metrics: metrics)
                }
            } content: {
                if isDisconnected {
                    NetworkDisconnectedRow(
                        symbol: projection.disconnectedSymbol, detail: projection.disconnectedDetail)
                } else {
                    HStack(alignment: .top, spacing: 24) {
                        RateReadout(
                            label: String(localized: "下载"),
                            rate: hasCurrentSelection ? metrics?.networkDownloadBytesPerSecond : nil)
                            .frame(maxWidth: .infinity, alignment: .leading)
                        RateReadout(
                            label: String(localized: "上传"),
                            rate: hasCurrentSelection ? metrics?.networkUploadBytesPerSecond : nil)
                            .frame(maxWidth: .infinity, alignment: .leading)
                    }
                }
                SystemHistoryChart(
                    historyUpdates: historyUpdates, historyWindowCache: historyWindowCache,
                    chartRange: chartRange, historyLength: historyLength
                ) { charts in
                    LiveChart(
                        title: String(localized: "网络速率历史"),
                        series: [
                            .init(
                                id: "download", name: String(localized: "下载"),
                                color: DesignTokens.Colors.networkDownload,
                                points: charts.points(
                                    "performance.network.download", \.networkDownloadBytesPerSecond)),
                            .init(
                                id: "upload", name: String(localized: "上传"),
                                color: DesignTokens.Colors.networkUpload,
                                points: charts.points(
                                    "performance.network.upload", \.networkUploadBytesPerSecond)),
                        ],
                        domain: charts.domain, format: { SystemValue.rate($0) },
                        axisFormat: { SystemValue.axisRate($0) },
                        scale: .automatic(minimumSpan: 1024, floor: 0), height: 120,
                        startLabel: charts.startLabel)
                }
            } footer: {
                Text(verbatim: projection.footnote)
                    .monitoringFootnote()
            }
        }
    }
}
private struct PerformanceNetworkSelector: View {
    @Binding var storedSelection: String
    let metrics: SystemMetrics?

    private var selection: NetworkInterfaceSelection {
        NetworkInterfaceSelection(storageValue: storedSelection)
    }

    private var sections: [SelectMenu<NetworkInterfaceSelection>.Section] {
        NetworkSelectionPresentation.menuSections(
            interfaces: metrics?.networkInterfaces, selection: selection,
            primaryName: metrics?.networkPrimaryInterfaceName
        ).enumerated().map { index, section in
            SelectMenu<NetworkInterfaceSelection>.Section(
                section.title, id: index,
                options: section.entries.map { entry in
                    SelectMenu<NetworkInterfaceSelection>.Option(
                        entry.title, value: entry.selection, detail: entry.detail)
                })
        }
    }

    var body: some View {
        SelectMenu(
            String(localized: "监测的网络"),
            selection: Binding(
                get: { selection },
                set: { storedSelection = $0.storageValue }),
            sections: sections,
            triggerTitle: NetworkSelectionPresentation.selectionLabel(selection, metrics: metrics)
        )
        .controlSize(.small)
        .frame(maxWidth: 200)
    }
}

private struct NetworkDisconnectedRow: View {
    let symbol: String
    let detail: String

    var body: some View {
        HStack(alignment: .center, spacing: DesignTokens.Spacing.x2) {
            Image(systemName: symbol)
                .font(.system(size: 13, weight: .medium))
                .foregroundStyle(DesignTokens.Colors.textTertiary)
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: DesignTokens.Spacing.x1) {
                Text("未连接")
                    .font(DesignTokens.TypeSize.bodyFont)
                    .foregroundStyle(DesignTokens.Colors.textSecondary)
                Text(verbatim: detail)
                    .font(DesignTokens.TypeSize.metadataFont)
                    .foregroundStyle(DesignTokens.Colors.textSecondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .frame(maxWidth: .infinity, minHeight: 44, alignment: .leading)
        .accessibilityElement(children: .combine)
    }
}

private struct GPUCardProjection: Equatable {
    let fraction: Double?
    private let display: String

    init(snapshot: HardwareSnapshot?) {
        fraction = SystemValue.fraction(snapshot?.system?.gpuUsagePercent.map { $0 / 100 })
        display = DisplayFormat.percentValue(fraction)
    }

    static func == (lhs: Self, rhs: Self) -> Bool {
        lhs.display == rhs.display
    }
}

private struct DiskCardProjection: Equatable {
    let metrics: SystemMetrics?
    private let display: [String]

    init(metrics: SystemMetrics?) {
        self.metrics = metrics
        let available = SystemValue.availableFraction(
            available: metrics?.diskAvailableBytes, total: metrics?.diskTotalBytes)
        display = [
            Self.byteText(metrics?.diskAvailableBytes),
            Self.byteText(metrics?.diskTotalBytes),
            DisplayFormat.percent(available),
            Self.diskSeverity(available),
            Self.rateText(metrics?.diskReadBytesPerSecond),
            Self.rateText(metrics?.diskWriteBytesPerSecond),
        ]
    }

    static func == (lhs: Self, rhs: Self) -> Bool {
        lhs.display == rhs.display
    }

    private static func diskSeverity(_ available: Double?) -> String {
        guard let available else { return "unknown" }
        if available <= 0.05 { return "critical" }
        if available <= 0.15 { return "attention" }
        return "normal"
    }

    private static func byteText(_ bytes: UInt64?) -> String {
        guard let parts = SystemValue.byteParts(bytes, style: .file) else {
            return DisplayFormat.unavailable
        }
        return "\(parts.value)|\(parts.unit)"
    }

    private static func rateText(_ rate: Double?) -> String {
        guard let rate, rate.isFinite, rate >= 0, rate < Double(Int64.max) else {
            return DisplayFormat.unavailable
        }
        return byteText(UInt64(rate))
    }
}

private struct NetworkCardProjection: Equatable {
    let metrics: SystemMetrics?
    let selection: NetworkInterfaceSelection
    private let sampledSelection: NetworkInterfaceSelection?
    private let networkConnected: Bool?
    private let interfaces: [InterfaceSummary]?
    private let interfaceName: String?
    private let primaryInterfaceName: String?
    private let downloadDisplay: String
    private let uploadDisplay: String

    init(metrics: SystemMetrics?, selection: NetworkInterfaceSelection) {
        self.metrics = metrics
        self.selection = selection
        sampledSelection = metrics?.networkSelection
        networkConnected = metrics?.networkConnected
        interfaces = metrics?.networkInterfaces?.map { InterfaceSummary(info: $0) }
        interfaceName = metrics?.networkInterfaceName
        primaryInterfaceName = metrics?.networkPrimaryInterfaceName
        downloadDisplay = Self.rateText(metrics?.networkDownloadBytesPerSecond)
        uploadDisplay = Self.rateText(metrics?.networkUploadBytesPerSecond)
    }

    static func == (lhs: Self, rhs: Self) -> Bool {
        lhs.selection == rhs.selection
            && lhs.sampledSelection == rhs.sampledSelection
            && lhs.networkConnected == rhs.networkConnected
            && lhs.interfaces == rhs.interfaces
            && lhs.interfaceName == rhs.interfaceName
            && lhs.primaryInterfaceName == rhs.primaryInterfaceName
            && lhs.downloadDisplay == rhs.downloadDisplay
            && lhs.uploadDisplay == rhs.uploadDisplay
    }

    var disconnectedSymbol: String {
        let selectedName: String
        switch selection {
        case .automatic:
            guard let primaryInterfaceName else { return "network.slash" }
            selectedName = primaryInterfaceName
        case .allPhysical:
            return "network.slash"
        case .interface(let name):
            selectedName = name
        }
        return metrics?.networkInterfaces?.first { $0.name == selectedName }?.kind == .wifi
            ? "wifi.slash" : "network.slash"
    }

    var disconnectedDetail: String {
        if case .automatic = selection, primaryInterfaceName == nil {
            return String(localized: "当前没有可用的网络连接。")
        }
        let label = NetworkSelectionPresentation.selectionLabel(selection, metrics: metrics)
        return String(localized: "\(label) 未连接，重新连接后自动恢复读数。")
    }

    var footnote: String {
        let scope: String
        switch selection {
        case .automatic:
            scope = String(localized: "跟随系统当前的主网络连接。")
        case .allPhysical:
            scope = String(localized: "所有已连接物理网卡（Wi‑Fi、以太网）合计，不包括回环、VPN 和虚拟接口。")
        case .interface(let name):
            let label = NetworkSelectionPresentation.interfaceLabel(
                name: name, interfaces: metrics?.networkInterfaces)
            scope = String(localized: "只统计 \(label)。")
        }
        return "\(scope) \(String(localized: "切换后，历史从切换时起按新选择记录。"))"
    }

    private struct InterfaceSummary: Equatable {
        let name: String
        let displayName: String?
        let kind: NetworkInterfaceKind
        let isConnected: Bool

        init(info: NetworkInterfaceInfo) {
            name = info.name
            displayName = info.displayName
            kind = info.kind
            isConnected = info.isConnected
        }
    }

    private static func rateText(_ rate: Double?) -> String {
        guard let rate, rate.isFinite, rate >= 0, rate < Double(Int64.max) else {
            return DisplayFormat.unavailable
        }
        guard let parts = SystemValue.byteParts(UInt64(rate), style: .file) else {
            return DisplayFormat.unavailable
        }
        return "\(parts.value)|\(parts.unit)"
    }
}

/// Keep count and units on separate typographic levels without guessing a byte unit.
struct ByteReadout: View {
    let label: String
    let bytes: UInt64?
    let style: ByteCountFormatter.CountStyle

    var body: some View {
        let reading = SystemValue.byteParts(bytes, style: style)
        DesignReadout(
            label: label, value: reading?.value, numericValue: bytes.map(Double.init),
            unit: reading?.unit)
    }
}

private struct RateReadout: View {
    let label: String
    let rate: Double?

    var body: some View {
        let bytes = rate.flatMap { value -> UInt64? in
            guard value.isFinite, value >= 0, value < Double(Int64.max) else { return nil }
            return UInt64(value)
        }
        let reading = SystemValue.byteParts(bytes, style: .file)
        DesignReadout(
            label: label, value: reading?.value, numericValue: rate,
            unit: reading.map { $0.unit + "/s" })
    }
}

enum SystemValue {
    nonisolated(unsafe) private static let formatterLock = NSLock()
    nonisolated(unsafe) private static let fileFormatter = ByteCountFormatter()
    nonisolated(unsafe) private static let memoryFormatter = ByteCountFormatter()

    private static func withFormatter<T>(
        style: ByteCountFormatter.CountStyle, _ operation: (ByteCountFormatter) -> T
    ) -> T {
        formatterLock.lock()
        defer { formatterLock.unlock() }
        let formatter = style == .memory ? memoryFormatter : fileFormatter
        formatter.countStyle = style
        formatter.allowsNonnumericFormatting = false
        return operation(formatter)
    }

    static func fraction(_ value: Double?) -> Double? {
        value.flatMap { $0.isFinite && (0...1).contains($0) ? $0 : nil }
    }

    static func memory(_ value: UInt64?) -> String {
        guard let value, value <= UInt64(Int64.max) else { return DisplayFormat.unavailable }
        return withFormatter(style: .memory) { formatter in
            formatter.includesCount = true
            formatter.includesUnit = true
            formatter.allowsNonnumericFormatting = true
            return formatter.string(fromByteCount: Int64(value))
        }
    }

    static func byteParts(
        _ value: UInt64?, style: ByteCountFormatter.CountStyle
    ) -> (value: String, unit: String)? {
        guard let value, value <= UInt64(Int64.max) else { return nil }
        return withFormatter(style: style) { formatter in
            formatter.includesCount = true
            formatter.includesUnit = false
            let count = formatter.string(fromByteCount: Int64(value))
            formatter.includesCount = false
            formatter.includesUnit = true
            let unit = formatter.string(fromByteCount: Int64(value))
            formatter.includesCount = true
            return (count, unit)
        }
    }

    static func availableFraction(available: UInt64?, total: UInt64?) -> Double? {
        guard let available, let total, total > 0, available <= total else { return nil }
        return Double(available) / Double(total)
    }

    static func rate(_ value: Double?) -> String {
        guard let value, value.isFinite, value >= 0, value < Double(Int64.max) else {
            return DisplayFormat.unavailable
        }
        return withFormatter(style: .file) { formatter in
            formatter.includesCount = true
            formatter.includesUnit = true
            return formatter.string(fromByteCount: Int64(value)) + "/s"
        }
    }

    static func axisRate(_ value: Double) -> String {
        value == 0 ? "0" : rate(value)
    }

    static func load(_ value: Double?) -> String {
        guard let value, value.isFinite, value >= 0 else { return DisplayFormat.unavailable }
        return DisplayFormat.number(value, fractionDigits: 2)
    }
}
