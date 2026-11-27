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
                PageHeader(String(localized: "性能"), subtitle: state.snapshot?.model) {
                    Picker("时间范围", selection: $chartRange) {
                        ForEach(ChartRange.allCases) { range in
                            Text(range.title).tag(range)
                        }
                    }
                    .pickerStyle(.segmented)
                    .labelsHidden()
                    .fixedSize()
                }
                if chartRange.rawValue > historyLength.rawValue {
                    Text("图表受设置中的历史长度限制。")
                        .font(.app(.caption))
                        .foregroundStyle(.secondary)
                }
                CPUCard(metrics: metrics, charts: charts)
                MemoryCard(metrics: metrics, charts: charts)
                GPUCard(metrics: metrics, charts: charts)
                DiskCard(metrics: metrics, charts: charts)
                NetworkCard(metrics: metrics, charts: charts)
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

private struct CPUCard: View {
    let metrics: SystemMetrics?
    let charts: SystemCharts

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            CardHeader("CPU", symbol: "cpu", tint: Theme.cpu)
            Readout(label: String(localized: "整体占用"), value: DisplayFormat.percentValue(metrics?.cpuUsage), unit: "%", size: 36)
            MetricChart(
                title: String(localized: "CPU 占用历史"),
                lines: [.init(id: "cpu", label: "CPU", color: Theme.cpu, points: charts.points(\.cpuUsage))],
                domain: charts.domain, format: { DisplayFormat.percent($0) },
                minimumSpan: 0.1, floor: 0, axisFormat: { DisplayFormat.percent($0) }, height: 105)
            SectionHeader(String(localized: "逐逻辑核心占用"))
            if let cores = metrics?.cpuCoreUsage, !cores.isEmpty {
                LazyVGrid(columns: [GridItem(.adaptive(minimum: 150), spacing: 16)], spacing: 12) {
                    ForEach(cores.indices, id: \.self) { index in
                        let fraction = cores[index]
                        VStack(alignment: .leading, spacing: 4) {
                            HStack {
                                Text("CPU \(index)")
                                Spacer()
                                Text(DisplayFormat.percent(fraction)).monospacedDigit()
                            }
                            .font(.app(.caption))
                            if fraction.isFinite, (0...1).contains(fraction) {
                                ProgressView(value: fraction)
                                    .tint(Theme.cpu)
                                    .accessibilityLabel(Text("CPU \(index)"))
                                    .accessibilityValue(Text(DisplayFormat.percent(fraction)))
                            } else {
                                Text("—").foregroundStyle(.secondary)
                            }
                        }
                    }
                }
            } else {
                Text("—").foregroundStyle(.secondary)
            }
            SectionHeader(String(localized: "系统报告的性能级别"))
            if let levels = metrics?.cpuPerformanceLevels, !levels.isEmpty {
                ForEach(levels, id: \.index) { level in
                    HStack {
                        if let name = level.name, !name.isEmpty {
                            Text(verbatim: name)
                        } else {
                            Text("级别 \(level.index)")
                        }
                        Spacer()
                        if let count = level.logicalCPUCount {
                            Text("\(count) 个逻辑核心")
                        } else {
                            Text("—")
                        }
                    }
                    .font(.app(.callout))
                }
                Text("核心编号与性能级别的对应关系不可读，因此不推断分组。")
                    .font(.app(.caption))
                    .foregroundStyle(.secondary)
            } else {
                Text("—").foregroundStyle(.secondary)
            }
            HStack {
                Text("平均负载（1 / 5 / 15 分钟）")
                Spacer()
                Text(verbatim: [metrics?.loadAverage1, metrics?.loadAverage5, metrics?.loadAverage15]
                    .map { SystemValue.load($0) }.joined(separator: " / "))
                    .monospacedDigit()
            }
            .font(.app(.callout))
        }
        .padding(20)
        .frame(maxWidth: .infinity, alignment: .leading)
        .instrumentCard()
    }
}

private struct MemoryCard: View {
    let metrics: SystemMetrics?
    let charts: SystemCharts

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            CardHeader(String(localized: "内存"), symbol: "memorychip", tint: Theme.memory)
            Text("已用 / 总量").font(.app(.caption)).foregroundStyle(.secondary)
            HStack(alignment: .firstTextBaseline, spacing: 6) {
                Text(SystemValue.memory(metrics?.memoryUsedBytes)).font(.app(.title2).monospacedDigit())
                Text("/").foregroundStyle(.secondary)
                Text(SystemValue.memory(metrics?.memoryTotalBytes)).foregroundStyle(.secondary)
            }
            .accessibilityElement(children: .combine)
            .accessibilityLabel("已用内存与总内存")
            Grid(alignment: .leading, horizontalSpacing: 24, verticalSpacing: 8) {
                GridRow {
                    LabeledContent("有线", value: SystemValue.memory(metrics?.memoryWiredBytes))
                    LabeledContent("压缩", value: SystemValue.memory(metrics?.memoryCompressedBytes))
                }
                GridRow {
                    LabeledContent("缓存", value: SystemValue.memory(metrics?.memoryCachedBytes))
                    LabeledContent("交换已用 / 总量", value: "\(SystemValue.memory(metrics?.swapUsedBytes)) / \(SystemValue.memory(metrics?.swapTotalBytes))")
                }
                GridRow {
                    LabeledContent("内存压力") { MemoryPressureText(pressure: metrics?.memoryPressure) }
                }
            }
            .font(.app(.callout))
            MetricChart(
                title: String(localized: "内存占用历史"),
                lines: [.init(id: "memory", label: String(localized: "已用"), color: Theme.memory, points: charts.points(\.memoryUsedFraction))],
                domain: charts.domain, format: { DisplayFormat.percent($0) },
                minimumSpan: 0.1, floor: 0, axisFormat: { DisplayFormat.percent($0) }, height: 105)
        }
        .padding(20)
        .frame(maxWidth: .infinity, alignment: .leading)
        .instrumentCard()
    }
}

private struct MemoryPressureText: View {
    let pressure: MemoryPressure?

    var body: some View {
        switch pressure {
        case .normal: Text("正常")
        case .warning: Text("警告").foregroundStyle(Theme.heat)
        case .critical: Text("严重").foregroundStyle(Theme.alarm)
        case nil: Text("—")
        }
    }
}

private struct GPUCard: View {
    let metrics: SystemMetrics?
    let charts: SystemCharts

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            CardHeader("GPU", symbol: "rectangle.3.group", tint: Theme.gpu)
            Readout(label: String(localized: "GPU 占用"), value: DisplayFormat.percentValue(metrics?.gpuUsagePercent.map { $0 / 100 }), unit: "%", size: 36)
            MetricChart(
                title: String(localized: "GPU 占用历史"),
                lines: [.init(id: "gpu", label: "GPU", color: Theme.gpu, points: charts.points(\.gpuPercent))],
                domain: charts.domain, format: { DisplayFormat.percent($0 / 100) },
                minimumSpan: 10, floor: 0, axisFormat: { DisplayFormat.percent($0 / 100) }, height: 105)
            Text("显示首个可读取 GPU 的设备占用；部分机型可能不可读。")
                .font(.app(.caption)).foregroundStyle(.secondary)
        }
        .padding(20)
        .frame(maxWidth: .infinity, alignment: .leading)
        .instrumentCard()
    }
}

private struct DiskCard: View {
    let metrics: SystemMetrics?
    let charts: SystemCharts

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            CardHeader(String(localized: "磁盘"), symbol: "internaldrive", tint: Theme.disk)
            LabeledContent("启动卷可用 / 总量", value: "\(SystemValue.disk(metrics?.diskAvailableBytes)) / \(SystemValue.disk(metrics?.diskTotalBytes))")
            HStack(spacing: 24) {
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
                minimumSpan: 1024, floor: 0, height: 105)
            Text("容量为启动卷；可用容量取系统报告的「重要用途」值。速率为可读取的磁盘设备合计。")
                .font(.app(.caption)).foregroundStyle(.secondary)
        }
        .padding(20)
        .frame(maxWidth: .infinity, alignment: .leading)
        .instrumentCard()
    }
}

private struct NetworkCard: View {
    let metrics: SystemMetrics?
    let charts: SystemCharts

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            CardHeader(String(localized: "网络"), symbol: "network", tint: Theme.networkDownload)
            LabeledContent("主物理接口", value: metrics?.networkInterfaceName ?? "—")
            HStack(spacing: 24) {
                Readout(label: String(localized: "下载"), value: SystemValue.rate(metrics?.networkDownloadBytesPerSecond))
                Readout(label: String(localized: "上传"), value: SystemValue.rate(metrics?.networkUploadBytesPerSecond))
            }
            MetricChart(
                title: String(localized: "网络速率历史"),
                lines: [
                    .init(id: "download", label: String(localized: "下载"), color: Theme.networkDownload, points: charts.points(\.networkDownloadBytesPerSecond)),
                    .init(id: "upload", label: String(localized: "上传"), color: Theme.networkUpload, points: charts.points(\.networkUploadBytesPerSecond), dash: [4, 3]),
                ],
                domain: charts.domain, format: { SystemValue.rate($0) },
                minimumSpan: 1024, floor: 0, height: 105)
            Text("速率为可读取的物理网卡合计，不包括回环和虚拟接口。")
                .font(.app(.caption)).foregroundStyle(.secondary)
        }
        .padding(20)
        .frame(maxWidth: .infinity, alignment: .leading)
        .instrumentCard()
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

    static func rate(_ value: Double?) -> String {
        guard let value, value.isFinite, value >= 0, value < Double(Int64.max) else {
            return DisplayFormat.unavailable
        }
        return ByteCountFormatter.string(fromByteCount: Int64(value), countStyle: .file) + "/s"
    }

    static func load(_ value: Double?) -> String {
        guard let value, value.isFinite, value >= 0 else { return DisplayFormat.unavailable }
        return DisplayFormat.number(value, fractionDigits: 2)
    }
}
