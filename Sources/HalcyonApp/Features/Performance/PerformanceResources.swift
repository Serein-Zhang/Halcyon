import Foundation
import HalcyonCore
import HalcyonUI
import HalcyonPlatform
import SwiftUI

// MARK: - GPU, disk and network

struct GPUCard: View {
    let metrics: SystemMetrics?
    let charts: SystemCharts

    var body: some View {
        let fraction = SystemValue.fraction(metrics?.gpuUsagePercent.map { $0 / 100 })
        DesignCard {
            CardHeaderRow("GPU", symbol: "rectangle.3.group", tint: DesignTokens.Colors.gpu)
        } content: {
            DesignReadout(
                label: String(localized: "GPU 占用"),
                value: fraction.map { DisplayFormat.percentValue($0) },
                numericValue: fraction.map { $0 * 100 }, unit: "%")
            LoadIntensityBar(fraction: fraction, tint: DesignTokens.Colors.gpu)
            LiveChart(
                title: String(localized: "GPU 占用历史"),
                series: [
                    .init(
                        id: "gpu", name: "GPU", color: DesignTokens.Colors.gpu,
                        points: charts.points(\.gpuPercent))
                ],
                domain: charts.domain, format: { DisplayFormat.percent($0 / 100) },
                scale: .percentage, height: 120, startLabel: charts.startLabel)
        } footer: {
            Text("显示首个可读取 GPU 的设备占用；部分机型可能不可读。")
                .performanceFootnote()
        }
    }
}

struct DiskCard: View {
    let metrics: SystemMetrics?
    let charts: SystemCharts

    var body: some View {
        let used = SystemValue.usedFraction(
            available: metrics?.diskAvailableBytes, total: metrics?.diskTotalBytes)
        let status: Color? = if let used, used >= 0.95 {
            DesignTokens.Colors.statusCritical
        } else if let used, used >= 0.85 {
            DesignTokens.Colors.statusAttention
        } else { nil }
        DesignCard {
            CardHeaderRow(String(localized: "磁盘"), symbol: "internaldrive", tint: DesignTokens.Colors.disk)
        } content: {
            ByteReadout(
                label: String(localized: "启动卷可用容量"), bytes: metrics?.diskAvailableBytes,
                style: .file)
            FactRow(label: String(localized: "总量"), value: SystemValue.disk(metrics?.diskTotalBytes))
            LoadIntensityBar(fraction: used, tint: DesignTokens.Colors.disk, statusColor: status)
            HStack(alignment: .top, spacing: DesignTokens.Spacing.x4) {
                RateReadout(label: String(localized: "读取"), rate: metrics?.diskReadBytesPerSecond)
                Spacer(minLength: 0)
                RateReadout(label: String(localized: "写入"), rate: metrics?.diskWriteBytesPerSecond)
            }
            LiveChart(
                title: "",
                series: [
                    .init(id: "read", name: String(localized: "读取"), color: DesignTokens.Colors.disk, points: charts.points(\.diskReadBytesPerSecond)),
                    .init(id: "write", name: String(localized: "写入"), color: DesignTokens.Colors.disk, points: charts.points(\.diskWriteBytesPerSecond), dashed: true),
                ],
                domain: charts.domain, format: { SystemValue.rate($0) },
                axisFormat: { SystemValue.axisRate($0) },
                scale: .automatic(minimumSpan: 1024, floor: 0), height: 120,
                startLabel: charts.startLabel)
                .accessibilityLabel("磁盘读写历史")
        } footer: {
            Text("容量为启动卷；可用容量取系统报告的「重要用途」值。速率为可读取的磁盘设备合计。")
                .performanceFootnote()
        }
    }
}

struct NetworkCard: View {
    let metrics: SystemMetrics?
    let charts: SystemCharts

    var body: some View {
        DesignCard {
            CardHeaderRow(String(localized: "网络"), symbol: "network", tint: DesignTokens.Colors.networkDownload)
        } content: {
            FactRow(
                label: String(localized: "主物理接口"),
                value: metrics?.networkInterfaceName ?? DisplayFormat.unavailable)
            HStack(alignment: .top, spacing: DesignTokens.Spacing.x4) {
                RateReadout(
                    label: String(localized: "下载"), rate: metrics?.networkDownloadBytesPerSecond)
                Spacer(minLength: 0)
                RateReadout(
                    label: String(localized: "上传"), rate: metrics?.networkUploadBytesPerSecond)
            }
            LiveChart(
                title: "",
                series: [
                    .init(id: "download", name: String(localized: "下载"), color: DesignTokens.Colors.networkDownload, points: charts.points(\.networkDownloadBytesPerSecond)),
                    .init(id: "upload", name: String(localized: "上传"), color: DesignTokens.Colors.networkUpload, points: charts.points(\.networkUploadBytesPerSecond)),
                ],
                domain: charts.domain, format: { SystemValue.rate($0) },
                axisFormat: { SystemValue.axisRate($0) },
                scale: .automatic(minimumSpan: 1024, floor: 0), height: 120,
                startLabel: charts.startLabel)
                .accessibilityLabel("网络速率历史")
        } footer: {
            Text("速率为可读取的物理网卡合计，不包括回环和虚拟接口。")
                .performanceFootnote()
        }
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

struct FactRow: View {
    let label: String
    let value: String

    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: DesignTokens.Spacing.x3) {
            Text(label).foregroundStyle(DesignTokens.Colors.textSecondary)
            Spacer(minLength: 8)
            Text(verbatim: value)
                .monospacedDigit()
                .foregroundStyle(value == DisplayFormat.unavailable
                    ? DesignTokens.Colors.textTertiary : DesignTokens.Colors.textPrimary)
                .fixedSize(horizontal: false, vertical: true)
        }
        .font(DesignTokens.TypeSize.bodyFont)
        .accessibilityElement(children: .combine)
    }
}

enum SystemValue {
    static func fraction(_ value: Double?) -> Double? {
        value.flatMap { $0.isFinite && (0...1).contains($0) ? $0 : nil }
    }

    static func memory(_ value: UInt64?) -> String {
        guard let value, value <= UInt64(Int64.max) else { return DisplayFormat.unavailable }
        return ByteCountFormatter.string(fromByteCount: Int64(value), countStyle: .memory)
    }

    static func disk(_ value: UInt64?) -> String {
        guard let value, value <= UInt64(Int64.max) else { return DisplayFormat.unavailable }
        return ByteCountFormatter.string(fromByteCount: Int64(value), countStyle: .file)
    }

    static func byteParts(_ value: UInt64?, style: ByteCountFormatter.CountStyle) -> (value: String, unit: String)? {
        guard let value, value <= UInt64(Int64.max) else { return nil }
        let formatter = ByteCountFormatter()
        formatter.countStyle = style
        formatter.allowsNonnumericFormatting = false
        formatter.includesUnit = false
        let count = formatter.string(fromByteCount: Int64(value))
        formatter.includesCount = false
        formatter.includesUnit = true
        return (count, formatter.string(fromByteCount: Int64(value)))
    }

    static func usedFraction(available: UInt64?, total: UInt64?) -> Double? {
        guard let available, let total, total > 0, available <= total else { return nil }
        return Double(total - available) / Double(total)
    }

    static func rate(_ value: Double?) -> String {
        guard let value, value.isFinite, value >= 0, value < Double(Int64.max) else {
            return DisplayFormat.unavailable
        }
        let formatter = ByteCountFormatter()
        formatter.countStyle = .file
        formatter.allowsNonnumericFormatting = false
        return formatter.string(fromByteCount: Int64(value)) + "/s"
    }

    static func axisRate(_ value: Double) -> String {
        value == 0 ? "0" : rate(value)
    }

    static func load(_ value: Double?) -> String {
        guard let value, value.isFinite, value >= 0 else { return DisplayFormat.unavailable }
        return DisplayFormat.number(value, fractionDigits: 2)
    }
}

extension Text {
    func performanceFootnote() -> some View {
        font(DesignTokens.TypeSize.metadataFont)
            .foregroundStyle(DesignTokens.Colors.textSecondary)
            .fixedSize(horizontal: false, vertical: true)
    }
}
