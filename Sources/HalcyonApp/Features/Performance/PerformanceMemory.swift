import Foundation
import HalcyonCore
import HalcyonUI
import HalcyonPlatform
import SwiftUI

// MARK: - Memory

struct MemoryCard: View {
    let metrics: SystemMetrics?
    let charts: SystemCharts

    private var pressureColor: Color? {
        switch metrics?.memoryPressure {
        case .warning: DesignTokens.Colors.statusAttention
        case .critical: DesignTokens.Colors.statusCritical
        case .normal, nil: nil
        }
    }

    var body: some View {
        let composition = MemoryComposition(
            used: metrics?.memoryUsedBytes, cached: metrics?.memoryCachedBytes,
            total: metrics?.memoryTotalBytes)
        DesignCard {
            CardHeaderRow(String(localized: "内存"), symbol: "memorychip", tint: DesignTokens.Colors.memory) {
                MemoryPressurePill(pressure: metrics?.memoryPressure)
            }
        } content: {
            VStack(alignment: .leading, spacing: DesignTokens.Spacing.x2) {
                ByteReadout(
                    label: String(localized: "已用"), bytes: metrics?.memoryUsedBytes,
                    style: .memory)
                    .accessibilityLabel("已用内存与总内存")
                FactRow(label: String(localized: "总量"), value: SystemValue.memory(metrics?.memoryTotalBytes))
                composition.bar(statusColor: pressureColor)
                composition.legend
            }
            Grid(alignment: .leading, horizontalSpacing: 16, verticalSpacing: 12) {
                GridRow {
                    stat(String(localized: "有线"), SystemValue.memory(metrics?.memoryWiredBytes))
                    stat(String(localized: "压缩"), SystemValue.memory(metrics?.memoryCompressedBytes))
                }
                GridRow {
                    stat(String(localized: "缓存"), SystemValue.memory(metrics?.memoryCachedBytes))
                    stat(
                        String(localized: "交换已用 / 总量"),
                        "\(SystemValue.memory(metrics?.swapUsedBytes)) / \(SystemValue.memory(metrics?.swapTotalBytes))")
                }
            }
            LiveChart(
                title: String(localized: "内存占用历史"),
                series: [
                    .init(
                        id: "memory", name: String(localized: "已用"), color: DesignTokens.Colors.memory,
                        points: charts.points(\.memoryUsedFraction, multiplier: 100))
                ],
                domain: charts.domain, format: { DisplayFormat.percent($0 / 100) },
                scale: .percentage, height: 120, startLabel: charts.startLabel)
        }
    }

    private func stat(_ label: String, _ value: String) -> some View {
        VStack(alignment: .leading, spacing: DesignTokens.Spacing.x1) {
            Text(label)
                .font(DesignTokens.TypeSize.metadataFont)
                .foregroundStyle(DesignTokens.Colors.textTertiary)
            Text(verbatim: value)
                .font(DesignTokens.TypeSize.bodyFont)
                .monospacedDigit()
                .foregroundStyle(DesignTokens.Colors.textPrimary)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .accessibilityElement(children: .combine)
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
            legendItem(String(localized: "缓存"), fraction: cachedFraction, opacity: 0.3)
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
                .foregroundStyle(DesignTokens.Colors.textSecondary)
        }
        .accessibilityElement(children: .combine)
    }
}

private struct MemoryPressurePill: View {
    let pressure: MemoryPressure?

    var body: some View {
        let (title, color): (String, Color) =
            switch pressure {
            case .normal: (String(localized: "正常"), DesignTokens.Colors.textSecondary)
            case .warning: (String(localized: "警告"), DesignTokens.Colors.statusAttention)
            case .critical: (String(localized: "严重"), DesignTokens.Colors.statusCritical)
            case nil: (DisplayFormat.unavailable, DesignTokens.Colors.textTertiary)
            }
        StatusCapsule(title: String(localized: "内存压力 \(title)"), color: color)
            .accessibilityElement(children: .ignore)
            .accessibilityLabel("内存压力")
            .accessibilityValue(title)
    }
}
