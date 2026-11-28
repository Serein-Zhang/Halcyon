import Foundation
import HalcyonCore
import HalcyonUI
import MistCore
import SwiftUI

/// System values are sampled locally; an unavailable measurement is never displayed as zero.
struct PerformanceView: View {
    @EnvironmentObject private var state: PanelState
    @EnvironmentObject private var model: AppModel
    @AppStorage(SettingsKey.historyLength) private var historyLength = AppSettings.standard.historyLength
    @AppStorage(SettingsKey.chartRange) private var chartRange = ChartRange.fifteenMinutes

    var body: some View {
        let history = model.history
        let end = history.latest?.date ?? Date()
        let start = end.addingTimeInterval(-chartRange.seconds(limitedBy: historyLength))
        let charts = SystemCharts(
            samples: history.samples(since: start), domain: start...end,
            gap: history.intervalSeconds * 2)
        let metrics = state.snapshot?.system
        ScrollView {
            PageScaffold(
                title: String(localized: "性能"), subtitle: state.snapshot?.model,
                actions: {
                    SegmentedControl(
                        String(localized: "时间范围"),
                        options: ChartRange.allCases.map {
                            SegmentedControl<ChartRange>.Option($0.title, value: $0)
                        },
                        selection: $chartRange)
                    .fixedSize()
                }
            ) {
                VStack(alignment: .leading, spacing: DesignTokens.Spacing.cardGap) {
                    if chartRange.rawValue > historyLength.rawValue {
                        Label("图表受设置中的历史长度限制。", systemImage: "info.circle")
                            .font(DesignTokens.TypeSize.metadataFont)
                            .foregroundStyle(DesignTokens.Colors.textSecondary)
                    }
                    CPUCard(metrics: metrics, charts: charts)
                    PerformanceCardsLayout(minimumColumnWidth: 260) {
                        MemoryCard(metrics: metrics, charts: charts)
                        GPUCard(metrics: metrics, charts: charts)
                        DiskCard(metrics: metrics, charts: charts)
                        NetworkCard(metrics: metrics, charts: charts)
                    }
                }
            }
        }
        .background(DesignTokens.Colors.canvas)
        .environment(\.readingInterval, history.intervalSeconds)
    }
}

private struct SystemCharts {
    let samples: [TelemetrySample]
    let domain: ClosedRange<Date>
    let gap: TimeInterval

    var startLabel: String {
        String(localized: "−\(Int(domain.upperBound.timeIntervalSince(domain.lowerBound) / 60)) 分")
    }

    /// Keep original timestamps: decimating before LiveChart would turn valid samples into gaps.
    func points(_ value: KeyPath<TelemetrySample, Double?>, multiplier: Double = 1) -> [SeriesPoint] {
        TelemetryHistory.series(samples, maximumGap: gap) { sample in
            sample[keyPath: value].flatMap { value in
                guard value.isFinite, value >= 0 else { return nil }
                return value * multiplier
            }
        }
    }
}

// MARK: - CPU

private struct CPUCard: View {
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
                size: DesignTokens.TypeSize.primaryReadout, color: DesignTokens.Colors.cpu)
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
            FactRow(
                label: String(localized: "系统报告的性能级别"),
                value: DisplayFormat.unavailable)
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

// MARK: - Memory

private struct MemoryCard: View {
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
                    style: .memory, color: DesignTokens.Colors.memory)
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

// MARK: - GPU, disk and network

private struct GPUCard: View {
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
                numericValue: fraction.map { $0 * 100 }, unit: "%",
                color: DesignTokens.Colors.gpu)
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

private struct DiskCard: View {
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
                style: .file, color: DesignTokens.Colors.disk)
            FactRow(label: String(localized: "总量"), value: SystemValue.disk(metrics?.diskTotalBytes))
            LoadIntensityBar(fraction: used, tint: DesignTokens.Colors.disk, statusColor: status)
            HStack(alignment: .top, spacing: DesignTokens.Spacing.x4) {
                RateReadout(label: String(localized: "读取"), rate: metrics?.diskReadBytesPerSecond, color: DesignTokens.Colors.disk)
                Spacer(minLength: 0)
                RateReadout(label: String(localized: "写入"), rate: metrics?.diskWriteBytesPerSecond, color: DesignTokens.Colors.disk)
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

private struct NetworkCard: View {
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
                    label: String(localized: "下载"), rate: metrics?.networkDownloadBytesPerSecond,
                    color: DesignTokens.Colors.networkDownload)
                Spacer(minLength: 0)
                RateReadout(
                    label: String(localized: "上传"), rate: metrics?.networkUploadBytesPerSecond,
                    color: DesignTokens.Colors.networkUpload)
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
private struct ByteReadout: View {
    let label: String
    let bytes: UInt64?
    let style: ByteCountFormatter.CountStyle
    let color: Color

    var body: some View {
        let reading = SystemValue.byteParts(bytes, style: style)
        DesignReadout(
            label: label, value: reading?.value, numericValue: bytes.map(Double.init),
            unit: reading?.unit, color: color)
    }
}

private struct RateReadout: View {
    let label: String
    let rate: Double?
    let color: Color

    var body: some View {
        let bytes = rate.flatMap { value -> UInt64? in
            guard value.isFinite, value >= 0, value < Double(Int64.max) else { return nil }
            return UInt64(value)
        }
        let reading = SystemValue.byteParts(bytes, style: .file)
        DesignReadout(
            label: label, value: reading?.value, numericValue: rate,
            unit: reading.map { $0.unit + "/s" }, color: color)
    }
}

private struct FactRow: View {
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

private enum SystemValue {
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
    fileprivate func performanceFootnote() -> some View {
        font(DesignTokens.TypeSize.metadataFont)
            .foregroundStyle(DesignTokens.Colors.textSecondary)
            .fixedSize(horizontal: false, vertical: true)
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

/// Each column follows its own content height; a short GPU card never inherits memory's gaps.
private struct PerformanceCardsLayout: Layout {
    var minimumColumnWidth: CGFloat
    var spacing: CGFloat = DesignTokens.Spacing.cardGap

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        let width = proposal.width ?? minimumColumnWidth
        let columns = width >= minimumColumnWidth * 2 + spacing ? 2 : 1
        let cellWidth = (width - CGFloat(columns - 1) * spacing) / CGFloat(columns)
        let cellProposal = ProposedViewSize(width: cellWidth, height: nil)
        var leading: CGFloat = 0
        var trailing: CGFloat = 0
        for index in subviews.indices {
            let height = subviews[index].sizeThatFits(cellProposal).height + spacing
            if index % columns == 0 { leading += height } else { trailing += height }
        }
        return CGSize(width: width, height: max(0, max(leading, trailing) - spacing))
    }

    func placeSubviews(
        in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()
    ) {
        let columns = bounds.width >= minimumColumnWidth * 2 + spacing ? 2 : 1
        let width = (bounds.width - CGFloat(columns - 1) * spacing) / CGFloat(columns)
        let cellProposal = ProposedViewSize(width: width, height: nil)
        var leading = bounds.minY
        var trailing = bounds.minY
        for index in subviews.indices {
            let isLeading = index % columns == 0
            subviews[index].place(
                at: CGPoint(
                    x: bounds.minX + (isLeading ? 0 : width + spacing),
                    y: isLeading ? leading : trailing),
                anchor: .topLeading, proposal: cellProposal)
            let height = subviews[index].sizeThatFits(cellProposal).height + spacing
            if isLeading { leading += height } else { trailing += height }
        }
    }
}
