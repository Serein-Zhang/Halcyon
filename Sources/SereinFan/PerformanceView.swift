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
            gap: max(history.intervalSeconds * 3, 6))
        let metrics = state.snapshot?.system
        ScrollView {
            VStack(alignment: .leading, spacing: Theme.sectionSpacing) {
                PageHeader(
                    String(localized: "性能"), subtitle: state.snapshot?.model,
                    symbol: SidebarPage.performance.symbol, tint: SidebarPage.performance.tint
                ) {
                    SegmentedChoice(
                        String(localized: "时间范围"),
                        options: ChartRange.allCases.map {
                            SegmentedChoice<ChartRange>.Option($0, title: $0.title)
                        },
                        selection: Binding($chartRange), fills: false
                    )
                    .fixedSize()
                }
                if chartRange.rawValue > historyLength.rawValue {
                    Label("图表受设置中的历史长度限制。", systemImage: "info.circle")
                        .font(.app(.caption))
                        .foregroundStyle(.secondary)
                }
                CPUCard(metrics: metrics, charts: charts)
                PairedCardsLayout {
                    MemoryCard(metrics: metrics, charts: charts)
                    GPUCard(metrics: metrics, charts: charts)
                    DiskCard(metrics: metrics, charts: charts)
                    NetworkCard(metrics: metrics, charts: charts)
                }
            }
            .padding(Theme.pagePadding)
        }
    }
}

private struct SystemCharts {
    let samples: [TelemetrySample]
    let domain: ClosedRange<Date>
    let gap: TimeInterval

    func points(_ value: KeyPath<TelemetrySample, Double?>) -> [SeriesPoint] {
        TelemetryHistory.downsample(
            TelemetryHistory.series(samples, maximumGap: gap, value: { $0[keyPath: value] }),
            maximumCount: 240)
    }
}

// MARK: - CPU

/// The page's lead card: whole-machine usage beside its history, then every logical core.
private struct CPUCard: View {
    let metrics: SystemMetrics?
    let charts: SystemCharts

    var body: some View {
        VStack(alignment: .leading, spacing: 18) {
            CardHeader("CPU", symbol: "cpu", tint: Theme.cpu)
            ViewThatFits(in: .horizontal) {
                HStack(alignment: .top, spacing: 28) {
                    CPUSummary(metrics: metrics)
                        .frame(width: 236, alignment: .leading)
                    chart
                        .frame(minWidth: 320, idealWidth: 320, maxWidth: .infinity)
                }
                VStack(alignment: .leading, spacing: 18) {
                    CPUSummary(metrics: metrics)
                    chart
                }
            }
            Divider()
            CoreGrid(cores: metrics?.cpuCoreUsage ?? [])
            PerformanceLevels(levels: metrics?.cpuPerformanceLevels)
        }
        .performanceCard()
    }

    private var chart: some View {
        MetricChart(
            title: String(localized: "CPU 占用历史"),
            lines: [.init(id: "cpu", label: "CPU", color: Theme.cpu, points: charts.points(\.cpuUsage))],
            domain: charts.domain, format: { DisplayFormat.percent($0) },
            minimumSpan: 0.1, floor: 0, axisFormat: { DisplayFormat.percent($0) }, height: 140)
    }
}

/// Whole-machine usage, how many cores' worth of work that is, and the load average.
private struct CPUSummary: View {
    let metrics: SystemMetrics?

    var body: some View {
        let usage = metrics?.cpuUsage
        let cores = metrics?.cpuCoreUsage?.count ?? 0
        VStack(alignment: .leading, spacing: 18) {
            VStack(alignment: .leading, spacing: 6) {
                Readout(
                    label: String(localized: "整体占用"), value: DisplayFormat.percentValue(usage),
                    unit: "%", size: 48,
                    color: LoadScale.color(usage, base: .primary))
                if let usage, usage.isFinite, usage >= 0, cores > 0 {
                    Text(
                        "约等于 \(DisplayFormat.number(usage * Double(cores), fractionDigits: 1)) 个核心满载 · 共 \(cores) 核"
                    )
                    .font(.app(.caption))
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
                }
            }
            VStack(alignment: .leading, spacing: 4) {
                Text("平均负载（1 / 5 / 15 分钟）")
                    .font(.app(.caption))
                    .foregroundStyle(.secondary)
                RollingReadout(
                    text: [metrics?.loadAverage1, metrics?.loadAverage5, metrics?.loadAverage15]
                        .map { SystemValue.load($0) }.joined(separator: " / "),
                    font: .instrumentDigits(size: 17, weight: .regular))
            }
            .accessibilityElement(children: .combine)
        }
    }
}

private struct CoreGrid: View {
    let cores: [Double]

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            SectionHeader(String(localized: "逐逻辑核心占用")) {
                if cores.isEmpty {
                    Text(verbatim: DisplayFormat.unavailable)
                }
            }
            if !cores.isEmpty {
                LazyVGrid(
                    columns: [GridItem(.adaptive(minimum: 132), spacing: 22, alignment: .leading)],
                    alignment: .leading, spacing: 14
                ) {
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
        let percent = DisplayFormat.percent(fraction)
        VStack(alignment: .leading, spacing: 6) {
            HStack(alignment: .firstTextBaseline, spacing: 4) {
                Text("CPU \(index)")
                    .foregroundStyle(.secondary)
                Spacer(minLength: 4)
                Text(verbatim: percent)
                    .monospacedDigit()
            }
            .font(.app(.caption))
            MeterBar(
                fraction: fraction.isFinite && (0...1).contains(fraction) ? fraction : nil,
                tint: LoadScale.color(fraction, base: Theme.cpu), height: 5)
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(Text("CPU \(index)"))
        .accessibilityValue(Text(verbatim: percent))
    }
}

/// The tiers the system names (for example Performance and Efficiency), as chips. Core numbers
/// are not mapped to tiers because the system does not report that mapping.
private struct PerformanceLevels: View {
    let levels: [CPUPerformanceLevel]?

    var body: some View {
        if let levels, !levels.isEmpty {
            VStack(alignment: .leading, spacing: 10) {
                SectionHeader(String(localized: "系统报告的性能级别"))
                ViewThatFits(in: .horizontal) {
                    HStack(spacing: 8) { chips(levels) }
                    VStack(alignment: .leading, spacing: 6) { chips(levels) }
                }
                Text("核心编号与性能级别的对应关系不可读，因此不推断分组。")
                    .font(.app(.caption))
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
        } else {
            SectionHeader(String(localized: "系统报告的性能级别")) {
                Text(verbatim: DisplayFormat.unavailable)
            }
        }
    }

    private func chips(_ levels: [CPUPerformanceLevel]) -> some View {
        ForEach(levels, id: \.index) { level in
            LevelChip(level: level)
        }
    }
}

private struct LevelChip: View {
    let level: CPUPerformanceLevel

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: Theme.controlRadius, style: .continuous)
        HStack(alignment: .firstTextBaseline, spacing: 6) {
            Group {
                if let name = level.name, !name.isEmpty {
                    Text(verbatim: name)
                } else {
                    Text("级别 \(level.index)")
                }
            }
            .font(.app(.callout).weight(.medium))
            Group {
                if let count = level.logicalCPUCount {
                    Text("\(count) 个逻辑核心")
                } else {
                    Text(verbatim: DisplayFormat.unavailable)
                }
            }
            .font(.app(.caption))
            .foregroundStyle(.secondary)
        }
        .lineLimit(1)
        .padding(.horizontal, 10)
        .padding(.vertical, 5)
        .background(shape.fill(Theme.cpu.opacity(0.08)))
        .overlay(shape.strokeBorder(Theme.cpu.opacity(0.18), lineWidth: 0.5))
        .accessibilityElement(children: .combine)
    }
}

// MARK: - Memory

private struct MemoryCard: View {
    let metrics: SystemMetrics?
    let charts: SystemCharts

    /// Memory pressure past normal, when load coloring is on; nil otherwise.
    private var pressureColor: Color? {
        guard Palette.loadColorsEnabled else { return nil }
        switch metrics?.memoryPressure {
        case .warning: return Theme.warning
        case .critical: return Theme.alarm
        case .normal, nil: return nil
        }
    }

    var body: some View {
        let composition = MemoryComposition(
            used: metrics?.memoryUsedBytes, cached: metrics?.memoryCachedBytes,
            total: metrics?.memoryTotalBytes, usedColor: pressureColor ?? Theme.memory)
        VStack(alignment: .leading, spacing: 16) {
            CardHeader(String(localized: "内存"), symbol: "memorychip", tint: Theme.memory) {
                MemoryPressurePill(pressure: metrics?.memoryPressure)
            }
            VStack(alignment: .leading, spacing: 10) {
                ViewThatFits(in: .horizontal) {
                    HStack(alignment: .bottom, spacing: 12) {
                        usage
                        Spacer(minLength: 8)
                        composition.legend
                            .padding(.bottom, 7)
                    }
                    VStack(alignment: .leading, spacing: 8) {
                        usage
                        composition.legend
                    }
                }
                composition.bar
            }
            ViewThatFits(in: .horizontal) {
                HStack(alignment: .top, spacing: 20) { memoryStats }
                Grid(alignment: .leading, horizontalSpacing: 20, verticalSpacing: 10) {
                    GridRow {
                        stat(String(localized: "有线"), SystemValue.memory(metrics?.memoryWiredBytes))
                        stat(String(localized: "压缩"), SystemValue.memory(metrics?.memoryCompressedBytes))
                    }
                    GridRow {
                        stat(String(localized: "缓存"), SystemValue.memory(metrics?.memoryCachedBytes))
                        stat(String(localized: "交换已用 / 总量"), swap)
                    }
                }
            }
            MetricChart(
                title: String(localized: "内存占用历史"),
                lines: [.init(id: "memory", label: String(localized: "已用"), color: Theme.memory, points: charts.points(\.memoryUsedFraction))],
                domain: charts.domain, format: { DisplayFormat.percent($0) },
                minimumSpan: 0.1, floor: 0, axisFormat: { DisplayFormat.percent($0) }, height: 105)
        }
        .performanceCard()
    }

    /// Used over total; the used figure matches the other cards' main readings.
    private var usage: some View {
        VStack(alignment: .leading, spacing: 4) {
            Text("已用 / 总量")
                .font(.app(.caption))
                .foregroundStyle(.secondary)
            HStack(alignment: .firstTextBaseline, spacing: 6) {
                Text(verbatim: SystemValue.memory(metrics?.memoryUsedBytes))
                    .font(.system(size: 34 + Theme.fontIncrease, weight: .light).monospacedDigit())
                    .foregroundStyle(pressureColor ?? .primary)
                Text(verbatim: "/ \(SystemValue.memory(metrics?.memoryTotalBytes))")
                    .font(.app(.callout))
                    .foregroundStyle(.secondary)
            }
            .lineLimit(1)
        }
        .accessibilityElement(children: .combine)
        .accessibilityLabel("已用内存与总内存")
    }

    private var swap: String {
        "\(SystemValue.memory(metrics?.swapUsedBytes)) / \(SystemValue.memory(metrics?.swapTotalBytes))"
    }

    @ViewBuilder private var memoryStats: some View {
        stat(String(localized: "有线"), SystemValue.memory(metrics?.memoryWiredBytes))
        stat(String(localized: "压缩"), SystemValue.memory(metrics?.memoryCompressedBytes))
        stat(String(localized: "缓存"), SystemValue.memory(metrics?.memoryCachedBytes))
        stat(String(localized: "交换已用 / 总量"), swap)
    }

    private func stat(_ label: String, _ value: String) -> some View {
        VStack(alignment: .leading, spacing: 3) {
            Text(label)
                .font(.app(.caption))
                .foregroundStyle(.secondary)
            Text(verbatim: value)
                .font(.app(.callout))
                .monospacedDigit()
        }
        .lineLimit(1)
        .fixedSize()
        .accessibilityElement(children: .combine)
    }
}

/// Used and cached memory as shares of the total. Wired and compressed pages are part of used;
/// cached files are not. Nothing is drawn unless both used and total are known.
private struct MemoryComposition {
    static let cachedOpacity = 0.3

    let usedFraction: Double?
    let cachedFraction: Double?
    let usedColor: Color

    init(used: UInt64?, cached: UInt64?, total: UInt64?, usedColor: Color) {
        self.usedColor = usedColor
        guard let used, let total, total > 0, used <= total else {
            usedFraction = nil
            cachedFraction = nil
            return
        }
        let usedFraction = Double(used) / Double(total)
        self.usedFraction = usedFraction
        cachedFraction = cached.map { min(Double($0) / Double(total), 1 - usedFraction) }
    }

    var bar: some View {
        GeometryReader { geometry in
            let width = geometry.size.width
            ZStack(alignment: .leading) {
                Capsule().fill(Color.primary.opacity(0.08))
                HStack(spacing: 2) {
                    if let usedFraction {
                        Rectangle()
                            .fill(
                                LinearGradient(
                                    colors: [usedColor.opacity(0.7), usedColor],
                                    startPoint: .leading, endPoint: .trailing)
                            )
                            .frame(width: width * usedFraction)
                    }
                    if let cachedFraction, cachedFraction > 0 {
                        Rectangle()
                            .fill(Theme.memory.opacity(Self.cachedOpacity))
                            .frame(width: width * cachedFraction)
                    }
                }
                .clipShape(Capsule())
            }
            .clipShape(Capsule())
        }
        .frame(height: 8)
        .accessibilityHidden(true)
    }

    var legend: some View {
        HStack(spacing: 14) {
            legendItem(String(localized: "已用"), usedFraction, color: usedColor)
            legendItem(
                String(localized: "缓存"), cachedFraction,
                color: Theme.memory.opacity(Self.cachedOpacity))
        }
        .font(.app(.caption))
    }

    private func legendItem(_ title: String, _ fraction: Double?, color: Color) -> some View {
        HStack(spacing: 5) {
            RoundedRectangle(cornerRadius: 2, style: .continuous)
                .fill(color)
                .frame(width: 8, height: 8)
                .accessibilityHidden(true)
            Text(title)
                .foregroundStyle(.secondary)
            Text(verbatim: DisplayFormat.percent(fraction))
                .monospacedDigit()
        }
        .fixedSize()
        .accessibilityElement(children: .combine)
    }
}

private struct MemoryPressurePill: View {
    let pressure: MemoryPressure?

    var body: some View {
        let (title, color): (String, Color) =
            switch pressure {
            case .normal: (String(localized: "正常"), Theme.normalTemperature)
            case .warning: (String(localized: "警告"), Theme.warning)
            case .critical: (String(localized: "严重"), Theme.alarm)
            case nil: (DisplayFormat.unavailable, Theme.faint)
            }
        StatusPill(title: String(localized: "内存压力 \(title)"), color: color)
            .motion(Motion.status, value: pressure, moves: false)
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
        let fraction = metrics?.gpuUsagePercent.map { $0 / 100 }
        VStack(alignment: .leading, spacing: 16) {
            CardHeader("GPU", symbol: "rectangle.3.group", tint: Theme.gpu)
            VStack(alignment: .leading, spacing: 10) {
                Readout(
                    label: String(localized: "GPU 占用"), value: DisplayFormat.percentValue(fraction),
                    unit: "%", size: 34,
                    color: LoadScale.color(fraction, base: .primary))
                MeterBar(
                    fraction: fraction.flatMap { $0.isFinite && $0 >= 0 ? $0 : nil },
                    tint: LoadScale.color(fraction, base: Theme.gpu), height: 8)
            }
            MetricChart(
                title: String(localized: "GPU 占用历史"),
                lines: [.init(id: "gpu", label: "GPU", color: Theme.gpu, points: charts.points(\.gpuPercent))],
                domain: charts.domain, format: { DisplayFormat.percent($0 / 100) },
                minimumSpan: 10, floor: 0, axisFormat: { DisplayFormat.percent($0 / 100) }, height: 105)
            Text("显示首个可读取 GPU 的设备占用；部分机型可能不可读。")
                .performanceFootnote()
        }
        .performanceCard()
    }
}

private struct DiskCard: View {
    let metrics: SystemMetrics?
    let charts: SystemCharts

    var body: some View {
        let available = metrics?.diskAvailableBytes
        let total = metrics?.diskTotalBytes
        VStack(alignment: .leading, spacing: 16) {
            CardHeader(String(localized: "磁盘"), symbol: "internaldrive", tint: Theme.disk)
            VStack(alignment: .leading, spacing: 8) {
                FactRow(
                    label: String(localized: "启动卷可用 / 总量"),
                    value: "\(SystemValue.disk(available)) / \(SystemValue.disk(total))")
                let used = SystemValue.usedFraction(available: available, total: total)
                MeterBar(
                    fraction: used,
                    tint: LoadScale.color(used, base: Theme.disk, warning: 0.85, critical: 0.95), height: 8)
            }
            HStack(alignment: .top, spacing: 28) {
                Readout(label: String(localized: "读取"), value: SystemValue.rate(metrics?.diskReadBytesPerSecond))
                Readout(label: String(localized: "写入"), value: SystemValue.rate(metrics?.diskWriteBytesPerSecond))
            }
            MetricChart(
                title: String(localized: "磁盘读写历史"),
                lines: [
                    .init(id: "read", label: String(localized: "读取"), color: Theme.disk, points: charts.points(\.diskReadBytesPerSecond)),
                    .init(id: "write", label: String(localized: "写入"), color: Theme.disk, points: charts.points(\.diskWriteBytesPerSecond), dash: [4, 3]),
                ],
                domain: charts.domain, format: { SystemValue.rate($0) },
                minimumSpan: 1024, floor: 0, axisFormat: { SystemValue.axisRate($0) }, height: 105)
            Text("容量为启动卷；可用容量取系统报告的「重要用途」值。速率为可读取的磁盘设备合计。")
                .performanceFootnote()
        }
        .performanceCard()
    }
}

private struct NetworkCard: View {
    let metrics: SystemMetrics?
    let charts: SystemCharts

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            CardHeader(String(localized: "网络"), symbol: "network", tint: Theme.networkDownload)
            FactRow(
                label: String(localized: "主物理接口"),
                value: metrics?.networkInterfaceName ?? DisplayFormat.unavailable)
            HStack(alignment: .top, spacing: 28) {
                networkReadout(
                    String(localized: "下载"),
                    SystemValue.rate(metrics?.networkDownloadBytesPerSecond),
                    color: Theme.networkDownload)
                networkReadout(
                    String(localized: "上传"), SystemValue.rate(metrics?.networkUploadBytesPerSecond),
                    color: Theme.networkUpload)
            }
            MetricChart(
                title: String(localized: "网络速率历史"),
                lines: [
                    .init(id: "download", label: String(localized: "下载"), color: Theme.networkDownload, points: charts.points(\.networkDownloadBytesPerSecond)),
                    .init(id: "upload", label: String(localized: "上传"), color: Theme.networkUpload, points: charts.points(\.networkUploadBytesPerSecond), dash: [4, 3]),
                ],
                domain: charts.domain, format: { SystemValue.rate($0) },
                minimumSpan: 1024, floor: 0, axisFormat: { SystemValue.axisRate($0) }, height: 105)
            Text("速率为可读取的物理网卡合计，不包括回环和虚拟接口。")
                .performanceFootnote()
        }
        .performanceCard()
    }

    /// A rate led by its series color, so the user's download/upload pairing reads at a glance.
    private func networkReadout(_ label: String, _ value: String, color: Color) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 6) {
            Circle()
                .fill(color)
                .frame(width: 7, height: 7)
                .alignmentGuide(.firstTextBaseline) { $0[.bottom] }
                .accessibilityHidden(true)
            Readout(label: label, value: value)
        }
    }
}

/// A labeled fact on one line: the label leads, the value trails in tabular digits.
private struct FactRow: View {
    let label: String
    let value: String

    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: 12) {
            Text(label)
                .foregroundStyle(.secondary)
                .lineLimit(1)
            Spacer(minLength: 8)
            Text(verbatim: value)
                .monospacedDigit()
                .lineLimit(1)
        }
        .font(.app(.callout))
        .accessibilityElement(children: .combine)
    }
}

private enum SystemValue {
    static func memory(_ value: UInt64?) -> String {
        guard let value, value <= UInt64(Int64.max) else { return DisplayFormat.unavailable }
        return ByteCountFormatter.string(fromByteCount: Int64(value), countStyle: .memory)
    }

    static func disk(_ value: UInt64?) -> String {
        guard let value, value <= UInt64(Int64.max) else { return DisplayFormat.unavailable }
        return ByteCountFormatter.string(fromByteCount: Int64(value), countStyle: .file)
    }

    /// The share of the volume not available, for the capacity bar; nil unless both are known.
    static func usedFraction(available: UInt64?, total: UInt64?) -> Double? {
        guard let available, let total, total > 0, available <= total else { return nil }
        return Double(total - available) / Double(total)
    }

    /// Bytes per second in the largest whole unit; an idle zero reads as a number, not a word.
    static func rate(_ value: Double?) -> String {
        guard let value, value.isFinite, value >= 0, value < Double(Int64.max) else {
            return DisplayFormat.unavailable
        }
        let formatter = ByteCountFormatter()
        formatter.countStyle = .file
        formatter.allowsNonnumericFormatting = false
        return formatter.string(fromByteCount: Int64(value)) + "/s"
    }

    /// Axis labels: the zero line needs no unit.
    static func axisRate(_ value: Double) -> String {
        value == 0 ? "0" : rate(value)
    }

    static func load(_ value: Double?) -> String {
        guard let value, value.isFinite, value >= 0 else { return DisplayFormat.unavailable }
        return DisplayFormat.number(value, fractionDigits: 2)
    }
}

extension Text {
    /// Fine print at the foot of a card. It takes any height the card has to spare above it, so
    /// the notes of paired cards sit on the same line.
    fileprivate func performanceFootnote() -> some View {
        font(.app(.caption))
            .foregroundStyle(.secondary)
            .fixedSize(horizontal: false, vertical: true)
            .frame(maxHeight: .infinity, alignment: .bottomLeading)
    }
}

extension View {
    /// The card surface of this page. Cards fill the height their row offers, so paired cards
    /// line up; on their own they keep their natural height.
    fileprivate func performanceCard() -> some View {
        padding(Theme.cardPadding)
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
            .instrumentCard()
    }
}

// MARK: - Layout shared with BatteryPowerView

/// Cards in two equal columns when each column gets at least `minimumColumnWidth`, otherwise
/// in one. Every card in a row is offered the height of the row's tallest card, so neighbors
/// line up top and bottom.
struct PairedCardsLayout: Layout {
    var minimumColumnWidth: CGFloat = 330
    var spacing: CGFloat = Theme.gridSpacing

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        let width = proposal.width ?? minimumColumnWidth
        let heights = rowHeights(subviews, width: width)
        let gaps = spacing * CGFloat(max(heights.count - 1, 0))
        return CGSize(width: width, height: heights.reduce(0, +) + gaps)
    }

    func placeSubviews(
        in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()
    ) {
        let columns = columnCount(bounds.width)
        let width = columnWidth(bounds.width, columns: columns)
        var y = bounds.minY
        for (row, height) in rowHeights(subviews, width: bounds.width).enumerated() {
            for column in 0..<columns where row * columns + column < subviews.count {
                subviews[row * columns + column].place(
                    at: CGPoint(x: bounds.minX + CGFloat(column) * (width + spacing), y: y),
                    anchor: .topLeading, proposal: ProposedViewSize(width: width, height: height))
            }
            y += height + spacing
        }
    }

    private func columnCount(_ width: CGFloat) -> Int {
        width >= minimumColumnWidth * 2 + spacing ? 2 : 1
    }

    private func columnWidth(_ width: CGFloat, columns: Int) -> CGFloat {
        (width - spacing * CGFloat(columns - 1)) / CGFloat(columns)
    }

    private func rowHeights(_ subviews: Subviews, width: CGFloat) -> [CGFloat] {
        let columns = columnCount(width)
        let proposal = ProposedViewSize(width: columnWidth(width, columns: columns), height: nil)
        return stride(from: 0, to: subviews.count, by: columns).map { start in
            subviews[start..<min(start + columns, subviews.count)]
                .map { $0.sizeThatFits(proposal).height }
                .max() ?? 0
        }
    }
}
