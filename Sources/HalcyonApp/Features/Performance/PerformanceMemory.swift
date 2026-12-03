import Foundation
import HalcyonCore
import HalcyonUI
import HalcyonPlatform
import SwiftUI

// MARK: - Memory

struct MemoryCard: View {
    let snapshotUpdates: SampledValue<HardwareSnapshot?>
    let historyUpdates: SampledValue<TelemetryHistory>
    let historyWindowCache: MonitoringHistoryWindowCache
    let chartRange: ChartRange
    let historyLength: HistoryLength

    private var pressureColor: Color? {
        switch snapshotUpdates.value?.system?.memoryPressure {
        case .warning: DesignTokens.Colors.statusAttention
        case .critical: DesignTokens.Colors.statusCritical
        case .normal, nil: nil
        }
    }

    var body: some View {
        SampledProjection(
            source: snapshotUpdates,
            key: PerformanceHistoryProjectionKey(
                chartRange: chartRange.rawValue, historyLength: historyLength.rawValue),
            project: { snapshot in
                MemoryCardProjection(metrics: snapshot?.system)
            }) { projection in
            let metrics = projection.metrics
            let composition = MemoryComposition(
                used: metrics?.memoryUsedBytes, cached: metrics?.memoryCachedBytes,
                total: metrics?.memoryTotalBytes)
            DesignCard {
                ViewThatFits(in: .horizontal) {
                    MemoryCardInlineHeader(pressure: metrics?.memoryPressure, short: false)
                    MemoryCardInlineHeader(pressure: metrics?.memoryPressure, short: true)
                    VStack(alignment: .leading, spacing: DesignTokens.Spacing.x2) {
                        MemoryCardHeading()
                        MemoryPressurePill(pressure: metrics?.memoryPressure, short: true)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                }
            } content: {
                VStack(alignment: .leading, spacing: DesignTokens.Spacing.x2) {
                    ByteReadout(
                        label: String(localized: "已用"), bytes: metrics?.memoryUsedBytes,
                        style: .memory)
                        .accessibilityLabel("已用内存")
                    FactRow(label: String(localized: "总量"), bytes: metrics?.memoryTotalBytes, style: .memory)
                    composition.bar(statusColor: pressureColor)
                    composition.legend
                }
                // Activity Monitor's terms. Swap shows only what is used: macOS grows its swap files
                // on demand, so their current size is not a capacity and is not shown as a total.
                VStack(alignment: .leading, spacing: DesignTokens.Spacing.x3) {
                    FactRow(label: String(localized: "联动内存"), bytes: metrics?.memoryWiredBytes, style: .memory)
                    HairlineDivider()
                    FactRow(label: String(localized: "被压缩"), bytes: metrics?.memoryCompressedBytes, style: .memory)
                    HairlineDivider()
                    FactRow(label: String(localized: "已缓存文件"), bytes: metrics?.memoryCachedBytes, style: .memory)
                    HairlineDivider()
                    FactRow(label: String(localized: "已使用的交换"), bytes: metrics?.swapUsedBytes, style: .memory)
                }
                SystemHistoryChart(
                    historyUpdates: historyUpdates, historyWindowCache: historyWindowCache,
                    chartRange: chartRange, historyLength: historyLength
                ) { charts in
                    LiveChart(
                        title: String(localized: "内存占用历史"),
                        series: [
                            .init(
                                id: "memory", name: String(localized: "已用"),
                                color: DesignTokens.Colors.memory,
                                points: charts.points(
                                    "performance.memory", \.memoryUsedFraction, multiplier: 100))
                        ],
                        domain: charts.domain, format: { DisplayFormat.percent($0 / 100) },
                        scale: .percentage, height: 120, startLabel: charts.startLabel)
                }
                // Whitespace, not another hairline, parts the chart from the rows above.
                .padding(.top, DesignTokens.Spacing.x2)
            } footer: {
                Text("已用内存包括 App 内存、联动和被压缩内存；已缓存文件可回收，不计入已用。")
                    .monitoringFootnote()
            }
        }
    }
}
@MainActor
private struct MemoryCardProjection: @preconcurrency Equatable {
    struct Signature: Equatable {
        let pressure: MemoryPressure?
        let bytes: [String]
        let usedPercent: String
        let cachedPercent: String
    }

    let metrics: SystemMetrics?
    private let signature: Signature

    init(metrics: SystemMetrics?) {
        self.metrics = metrics
        let composition = MemoryComposition(
            used: metrics?.memoryUsedBytes, cached: metrics?.memoryCachedBytes,
            total: metrics?.memoryTotalBytes)
        signature = Signature(
            pressure: metrics?.memoryPressure,
            bytes: [
                Self.byteText(metrics?.memoryUsedBytes),
                Self.byteText(metrics?.memoryTotalBytes),
                Self.byteText(metrics?.memoryWiredBytes),
                Self.byteText(metrics?.memoryCompressedBytes),
                Self.byteText(metrics?.memoryCachedBytes),
                Self.byteText(metrics?.swapUsedBytes),
            ],
            usedPercent: DisplayFormat.percent(composition.usedFraction),
            cachedPercent: DisplayFormat.percent(composition.cachedFraction))
    }

    static func == (lhs: Self, rhs: Self) -> Bool {
        lhs.signature == rhs.signature
    }

    private static func byteText(_ value: UInt64?) -> String {
        guard let parts = SystemValue.byteParts(value, style: .memory) else {
            return DisplayFormat.unavailable
        }
        return "\(parts.value)|\(parts.unit)"
    }
}

/// Cached files are separate from used memory; wired and compressed pages are already in used.
@MainActor
private struct MemoryComposition {
    let usedFraction: Double?
    let cachedFraction: Double?

    init(used: UInt64?, cached: UInt64?, total: UInt64?) {
        guard let used, let total, total > 0, used <= total else {
            usedFraction = nil
            cachedFraction = nil
            return
        }
        let fraction = Double(used) / Double(total)
        usedFraction = fraction
        cachedFraction = cached.map { min(Double($0) / Double(total), 1 - fraction) }
    }

    func bar(statusColor: Color?) -> some View {
        ZStack {
            LoadIntensityBar(
                fraction: usedFraction.map { $0 + (cachedFraction ?? 0) },
                tint: DesignTokens.Colors.memory.opacity(0.3), height: 6)
            LoadIntensityBar(
                fraction: usedFraction, tint: DesignTokens.Colors.memory,
                statusColor: statusColor, height: 6)
        }
    }

    var legend: some View {
        HStack(spacing: DesignTokens.Spacing.x4) {
            legendItem(String(localized: "已用"), fraction: usedFraction, opacity: 1)
            legendItem(String(localized: "已缓存文件"), fraction: cachedFraction, opacity: 0.3)
        }
        .font(DesignTokens.TypeSize.metadataFont)
    }

    private func legendItem(_ title: String, fraction: Double?, opacity: Double) -> some View {
        HStack(spacing: DesignTokens.Spacing.x1) {
            Circle().fill(DesignTokens.Colors.memory.opacity(opacity)).frame(width: 6, height: 6)
                .accessibilityHidden(true)
            Text(title).foregroundStyle(DesignTokens.Colors.textSecondary)
            Text(verbatim: DisplayFormat.percent(fraction))
                .monospacedDigit()
                .foregroundStyle(fraction == nil
                    ? DesignTokens.Colors.textTertiary : DesignTokens.Colors.textSecondary)
        }
        .accessibilityElement(children: .combine)
    }
}

private struct MemoryCardHeading: View {
    var body: some View {
        HStack(spacing: DesignTokens.Spacing.x2) {
            Image(systemName: "memorychip")
                .font(.system(size: 13, weight: .medium))
                .foregroundStyle(DesignTokens.Colors.memory)
                .accessibilityHidden(true)
            Text("内存")
                .font(DesignTokens.TypeSize.cardTitleFont)
                .foregroundStyle(DesignTokens.Colors.textSecondary)
                .fixedSize(horizontal: true, vertical: false)
        }
    }
}

private struct MemoryCardInlineHeader: View {
    let pressure: MemoryPressure?
    let short: Bool

    var body: some View {
        HStack(spacing: DesignTokens.Spacing.x2) {
            MemoryCardHeading()
            Spacer(minLength: DesignTokens.Spacing.x2)
            MemoryPressurePill(pressure: pressure, short: short)
                .fixedSize(horizontal: true, vertical: false)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}

/// Measure every short status so changing pressure never changes the number of columns.
struct MemoryCardCompactHeaderProbe: View {
    var body: some View {
        ZStack {
            MemoryCardInlineHeader(pressure: .normal, short: true)
            MemoryCardInlineHeader(pressure: .warning, short: true)
            MemoryCardInlineHeader(pressure: .critical, short: true)
            MemoryCardInlineHeader(pressure: nil, short: true)
        }
        .fixedSize()
        .hidden()
        .accessibilityHidden(true)
    }
}

private struct MemoryPressurePill: View {
    let pressure: MemoryPressure?
    let short: Bool

    var body: some View {
        let (title, color): (String, Color) =
            switch pressure {
            case .normal: (String(localized: "正常"), DesignTokens.Colors.textSecondary)
            case .warning: (String(localized: "警告"), DesignTokens.Colors.statusAttention)
            case .critical: (String(localized: "严重"), DesignTokens.Colors.statusCritical)
            case nil: (DisplayFormat.unavailable, DesignTokens.Colors.textTertiary)
            }
        let fullTitle = String(localized: "内存压力 · \(title)")
        let visibleTitle = short ? String(localized: "压力 · \(title)") : fullTitle
        StatusCapsule(title: visibleTitle, color: color)
        .help(fullTitle)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("内存压力")
        .accessibilityValue(title == DisplayFormat.unavailable ? String(localized: "不可用") : title)
    }
}
