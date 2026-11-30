import Foundation
import HalcyonCore
import HalcyonUI
import HalcyonPlatform
import SwiftUI

// MARK: - CPU

struct CPUCard: View {
    let metrics: SystemMetrics?
    let charts: SystemCharts

    var body: some View {
        DesignCard {
            CardHeaderRow("CPU", symbol: "cpu", tint: DesignTokens.Colors.cpu)
        } content: {
            ViewThatFits(in: .horizontal) {
                HStack(alignment: .top, spacing: DesignTokens.Spacing.sectionGap) {
                    CPUSummary(metrics: metrics)
                        .frame(width: 208, alignment: .leading)
                    chart.frame(minWidth: 280, maxWidth: .infinity)
                }
                VStack(alignment: .leading, spacing: DesignTokens.Spacing.cardGap) {
                    CPUSummary(metrics: metrics)
                    chart
                }
            }
            HairlineDivider()
            CoreGrid(cores: metrics?.cpuCoreUsage ?? [])
            PerformanceLevels(levels: metrics?.cpuPerformanceLevels)
        }
    }

    private var chart: some View {
        LiveChart(
            title: String(localized: "CPU 占用历史"),
            series: [
                .init(
                    id: "cpu", name: "CPU", color: DesignTokens.Colors.cpu,
                    points: charts.points(\.cpuUsage, multiplier: 100))
            ],
            domain: charts.domain, format: { DisplayFormat.percent($0 / 100) },
            scale: .percentage, height: 120, startLabel: charts.startLabel)
    }
}

private struct CPUSummary: View {
    let metrics: SystemMetrics?

    var body: some View {
        let usage = SystemValue.fraction(metrics?.cpuUsage)
        let cores = metrics?.cpuCoreUsage?.count ?? 0
        VStack(alignment: .leading, spacing: DesignTokens.Spacing.x3) {
            DesignReadout(
                label: String(localized: "整体占用"),
                value: usage.map { DisplayFormat.percentValue($0) },
                numericValue: usage.map { $0 * 100 }, unit: "%",
                size: DesignTokens.TypeSize.primaryReadout)
            if let usage, cores > 0 {
                Text(
                    "约等于 \(DisplayFormat.number(usage * Double(cores), fractionDigits: 1)) 个核心满载 · 共 \(cores) 核"
                )
                .font(DesignTokens.TypeSize.metadataFont)
                .foregroundStyle(DesignTokens.Colors.textSecondary)
                .fixedSize(horizontal: false, vertical: true)
            }
            VStack(alignment: .leading, spacing: DesignTokens.Spacing.x1) {
                Text("平均负载（1 / 5 / 15 分钟）")
                    .font(DesignTokens.TypeSize.metadataFont)
                    .foregroundStyle(DesignTokens.Colors.textTertiary)
                Text(verbatim: [metrics?.loadAverage1, metrics?.loadAverage5, metrics?.loadAverage15]
                    .map { SystemValue.load($0) }.joined(separator: " / "))
                    .font(DesignTokens.TypeSize.bodyFont)
                    .monospacedDigit()
                    .foregroundStyle(DesignTokens.Colors.textPrimary)
            }
            .accessibilityElement(children: .combine)
        }
    }
}

private struct CoreGrid: View {
    let cores: [Double]

    var body: some View {
        VStack(alignment: .leading, spacing: DesignTokens.Spacing.x3) {
            HStack {
                Text("逐逻辑核心占用")
                Spacer()
                if cores.isEmpty { Text(verbatim: DisplayFormat.unavailable) }
            }
            .font(DesignTokens.TypeSize.metadataFont)
            .foregroundStyle(DesignTokens.Colors.textSecondary)
            if !cores.isEmpty {
                BalancedCoreLayout {
                    ForEach(cores.indices, id: \.self) { index in
                        CoreMeter(index: index, fraction: cores[index])
                    }
                }
            }
        }
    }
}

private struct CoreMeter: View {
    let index: Int
    let fraction: Double

    var body: some View {
        let valid = SystemValue.fraction(fraction)
        let percent = DisplayFormat.percent(valid)
        VStack(alignment: .leading, spacing: DesignTokens.Spacing.x1) {
            HStack(alignment: .firstTextBaseline, spacing: DesignTokens.Spacing.x1) {
                Text("CPU \(index)")
                    .foregroundStyle(DesignTokens.Colors.textSecondary)
                Spacer(minLength: 4)
                Text(verbatim: percent)
                    .monospacedDigit()
                    .foregroundStyle(valid == nil
                        ? DesignTokens.Colors.textTertiary : DesignTokens.Colors.textPrimary)
            }
            .font(DesignTokens.TypeSize.metadataFont)
            LoadIntensityBar(fraction: valid, tint: DesignTokens.Colors.cpu, height: 4)
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(Text("CPU \(index)"))
        .accessibilityValue(Text(verbatim: percent))
    }
}

/// The OS does not expose a reliable core-index-to-tier mapping; never invent P/E usage.
private struct PerformanceLevels: View {
    let levels: [CPUPerformanceLevel]?

    var body: some View {
        if let levels, !levels.isEmpty {
            VStack(alignment: .leading, spacing: DesignTokens.Spacing.x2) {
                Text("系统报告的性能级别")
                    .font(DesignTokens.TypeSize.metadataFont)
                    .foregroundStyle(DesignTokens.Colors.textSecondary)
                ViewThatFits(in: .horizontal) {
                    HStack(spacing: DesignTokens.Spacing.x4) { levelLabels(levels) }
                    VStack(alignment: .leading, spacing: DesignTokens.Spacing.x2) { levelLabels(levels) }
                }
                Text("核心编号与性能级别的对应关系不可读，因此不推断分组。")
                    .performanceFootnote()
            }
        } else {
            Text("系统未报告性能级别。")
                .font(DesignTokens.TypeSize.metadataFont)
                .foregroundStyle(DesignTokens.Colors.textTertiary)
                .accessibilityLabel("系统报告的性能级别")
                .accessibilityValue(DisplayFormat.unavailable)
        }
    }

    private func levelLabels(_ levels: [CPUPerformanceLevel]) -> some View {
        ForEach(levels, id: \.index) { level in
            HStack(alignment: .firstTextBaseline, spacing: DesignTokens.Spacing.x2) {
                if let name = level.name, !name.isEmpty {
                    Text(verbatim: name)
                } else {
                    Text("级别 \(level.index)")
                }
                if let count = level.logicalCPUCount {
                    Text("\(count) 个逻辑核心")
                        .foregroundStyle(DesignTokens.Colors.textSecondary)
                } else {
                    Text(verbatim: DisplayFormat.unavailable)
                        .foregroundStyle(DesignTokens.Colors.textTertiary)
                }
            }
            .font(DesignTokens.TypeSize.bodyFont)
            .monospacedDigit()
            .fixedSize(horizontal: false, vertical: true)
            .accessibilityElement(children: .combine)
        }
    }
}

// MARK: - Compact performance layouts

/// Core counts stay balanced across rows without inventing performance/efficiency groups.
struct BalancedCoreLayout: Layout {
    var spacing: CGFloat = DesignTokens.Spacing.cardGap
    var rowSpacing: CGFloat = DesignTokens.Spacing.x3
    var minimumWidth: CGFloat = 104

    func columnCount(for count: Int, width: CGFloat) -> Int {
        guard count > 0 else { return 1 }
        let capacity = min(count, max(1, Int((width + spacing) / (minimumWidth + spacing))))
        let rows = (count + capacity - 1) / capacity
        return (count + rows - 1) / rows
    }

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        let width = proposal.width ?? minimumWidth
        let columns = columnCount(for: subviews.count, width: width)
        let rows = (subviews.count + columns - 1) / columns
        let cellWidth = (width - CGFloat(columns - 1) * spacing) / CGFloat(columns)
        let cellHeight = subviews.reduce(CGFloat.zero) {
            max($0, $1.sizeThatFits(ProposedViewSize(width: cellWidth, height: nil)).height)
        }
        return CGSize(
            width: width,
            height: CGFloat(rows) * cellHeight + CGFloat(max(rows - 1, 0)) * rowSpacing)
    }

    func placeSubviews(
        in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()
    ) {
        let columns = columnCount(for: subviews.count, width: bounds.width)
        let width = (bounds.width - CGFloat(columns - 1) * spacing) / CGFloat(columns)
        let cellProposal = ProposedViewSize(width: width, height: nil)
        let height = subviews.reduce(CGFloat.zero) { max($0, $1.sizeThatFits(cellProposal).height) }
        for index in subviews.indices {
            subviews[index].place(
                at: CGPoint(
                    x: bounds.minX + CGFloat(index % columns) * (width + spacing),
                    y: bounds.minY + CGFloat(index / columns) * (height + rowSpacing)),
                anchor: .topLeading, proposal: cellProposal)
        }
    }
}
