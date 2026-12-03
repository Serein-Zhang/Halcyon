import Foundation
import HalcyonCore
import HalcyonUI
import HalcyonPlatform
import SwiftUI

// MARK: - CPU

struct PerformanceHistoryProjectionKey: Hashable {
    let chartRange: Int
    let historyLength: Int
}

struct CPUCard: View {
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
                CPUCardProjection(metrics: snapshot?.system)
            }) { projection in
            let metrics = projection.metrics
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
                PerformanceLevels(levels: metrics?.cpuPerformanceLevels, loaded: metrics != nil)
            } footer: {
                Text("整体占用是全部逻辑核心的平均值，逐核心占用分别为 0–100%；平均负载是运行或等待运行的线程数的平均值，不是百分比。")
                    .monitoringFootnote()
            }
        }
    }

    private var chart: some View {
        SystemHistoryChart(
            historyUpdates: historyUpdates,
            historyWindowCache: historyWindowCache,
            chartRange: chartRange, historyLength: historyLength
        ) { charts in
            LiveChart(
                title: String(localized: "CPU 占用历史"),
                series: [
                    .init(
                        id: "cpu", name: "CPU", color: DesignTokens.Colors.cpu,
                        points: charts.points("performance.cpu", \.cpuUsage, multiplier: 100))
                ],
                domain: charts.domain, format: { DisplayFormat.percent($0 / 100) },
                scale: .percentage, height: 120, startLabel: charts.startLabel)
        }
    }
}

private struct CPUCardProjection: Equatable {
    struct Signature: Equatable {
        let loaded: Bool
        let usage: String
        let usageCaption: String
        let coreReadings: [String]
        let loads: [String]
        let levels: [String]
    }

    let metrics: SystemMetrics?
    private let signature: Signature

    init(metrics: SystemMetrics?) {
        self.metrics = metrics
        let usage = SystemValue.fraction(metrics?.cpuUsage)
        let coreCount = metrics?.cpuCoreUsage?.count ?? 0
        let caption: String
        if let usage, coreCount > 0 {
            caption = String(
                localized:
                    "约等于 \(DisplayFormat.number(usage * Double(coreCount), fractionDigits: 1)) 个核心满载 · 共 \(coreCount) 核"
            )
        } else {
            caption = ""
        }
        signature = Signature(
            loaded: metrics != nil,
            usage: DisplayFormat.percentValue(usage),
            usageCaption: caption,
            coreReadings: (metrics?.cpuCoreUsage ?? []).map {
                DisplayFormat.percent(SystemValue.fraction($0))
            },
            loads: [
                SystemValue.load(metrics?.loadAverage1),
                SystemValue.load(metrics?.loadAverage5),
                SystemValue.load(metrics?.loadAverage15),
            ],
            levels: (metrics?.cpuPerformanceLevels ?? []).map {
                "\($0.index)|\($0.name ?? "")|\($0.logicalCPUCount.map(String.init) ?? "")"
            })
    }

    static func == (lhs: Self, rhs: Self) -> Bool {
        lhs.signature == rhs.signature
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
            let loads = [metrics?.loadAverage1, metrics?.loadAverage5, metrics?.loadAverage15]
                .map { SystemValue.load($0) }
            let loadsKnown = loads.contains { $0 != DisplayFormat.unavailable }
            let loadText = loadsKnown ? loads.joined(separator: " / ") : DisplayFormat.unavailable
            VStack(alignment: .leading, spacing: DesignTokens.Spacing.x1) {
                Text("平均负载（1 / 5 / 15 分钟）")
                    .font(DesignTokens.TypeSize.metadataFont)
                    .foregroundStyle(DesignTokens.Colors.textTertiary)
                Text(verbatim: loadText)
                    .font(DesignTokens.TypeSize.bodyFont)
                    .monospacedDigit()
                    .foregroundStyle(
                        loadsKnown ? DesignTokens.Colors.textPrimary : DesignTokens.Colors.textTertiary)
                    .accessibilityLabel(loadsKnown ? Text(verbatim: loadText) : Text("不可用"))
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
                if cores.isEmpty {
                    Text(verbatim: DisplayFormat.unavailable)
                        .foregroundStyle(DesignTokens.Colors.textTertiary)
                        .accessibilityLabel(Text("不可用"))
                }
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
        .accessibilityValue(Text(verbatim: valid == nil ? String(localized: "不可用") : percent))
    }
}

/// The OS does not expose a reliable core-index-to-tier mapping; never invent P/E usage.
private struct PerformanceLevels: View {
    let levels: [CPUPerformanceLevel]?
    /// False until the first sample: nothing has been reported yet, so nothing is “missing”.
    let loaded: Bool

    var body: some View {
        if let levels, !levels.isEmpty {
            VStack(alignment: .leading, spacing: DesignTokens.Spacing.x2) {
                Text("系统报告的性能级别")
                    .font(DesignTokens.TypeSize.metadataFont)
                    .foregroundStyle(DesignTokens.Colors.textSecondary)
                ViewThatFits(in: .horizontal) {
                    HStack(spacing: DesignTokens.Spacing.x2) {
                        ForEach(Array(levels.enumerated()), id: \.element.index) { index, level in
                            if index > 0 {
                                Text("·")
                                    .foregroundStyle(DesignTokens.Colors.textTertiary)
                                    .accessibilityHidden(true)
                            }
                            levelLabel(level)
                                .fixedSize(horizontal: true, vertical: false)
                        }
                    }
                    VStack(alignment: .leading, spacing: DesignTokens.Spacing.x2) {
                        ForEach(levels, id: \.index) { level in
                            levelLabel(level)
                        }
                    }
                }
                Text("核心编号与性能级别的对应关系不可读，因此不推断分组。")
                    .monitoringFootnote()
            }
        } else if loaded {
            Text("系统未报告性能级别。")
                .font(DesignTokens.TypeSize.metadataFont)
                .foregroundStyle(DesignTokens.Colors.textTertiary)
                .accessibilityLabel("系统报告的性能级别")
                .accessibilityValue(String(localized: "不可用"))
        } else {
            HStack {
                Text("系统报告的性能级别")
                    .foregroundStyle(DesignTokens.Colors.textSecondary)
                Spacer()
                Text(verbatim: DisplayFormat.unavailable)
                    .foregroundStyle(DesignTokens.Colors.textTertiary)
                    .accessibilityLabel(Text("不可用"))
            }
            .font(DesignTokens.TypeSize.metadataFont)
            .accessibilityElement(children: .combine)
        }
    }

    /// macOS can also report tier names other than Performance and Efficiency.
    private func levelName(_ level: CPUPerformanceLevel) -> String {
        if let name = level.name, !name.isEmpty {
            switch name {
            case "Performance": return String(localized: "性能核")
            case "Efficiency": return String(localized: "能效核")
            default: return name
            }
        }
        return String(localized: "级别 \(level.index)")
    }

    private func levelLabel(_ level: CPUPerformanceLevel) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: DesignTokens.Spacing.x2) {
            if let count = level.logicalCPUCount, level.name == "Performance" {
                Text("性能核 \(count) 个")
            } else if let count = level.logicalCPUCount, level.name == "Efficiency" {
                Text("能效核 \(count) 个")
            } else {
                Text(verbatim: levelName(level))
                if let count = level.logicalCPUCount {
                    Text("\(count) 个逻辑核心")
                        .foregroundStyle(DesignTokens.Colors.textSecondary)
                } else {
                    Text(verbatim: DisplayFormat.unavailable)
                        .foregroundStyle(DesignTokens.Colors.textTertiary)
                        .accessibilityLabel("不可用")
                }
            }
        }
        .font(DesignTokens.TypeSize.bodyFont)
        .monospacedDigit()
        .fixedSize(horizontal: false, vertical: true)
        .accessibilityElement(children: .combine)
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
