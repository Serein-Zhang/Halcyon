import Foundation
import HalcyonCore
import HalcyonUI
import HalcyonPlatform
import SwiftUI

/// System values are sampled locally; an unavailable measurement is never displayed as zero.
struct PerformanceView: View {
    @EnvironmentObject private var state: PanelState
    @EnvironmentObject private var model: AppModel
    @AppStorage(SettingsKey.historyLength) private var historyLength = AppSettings.standard.historyLength
    @AppStorage(SettingsKey.chartRange) private var chartRange = ChartRange.fifteenMinutes

    var body: some View {
        PerformancePageContent(
            snapshotUpdates: state.snapshotUpdates,
            historyUpdates: model.historyUpdates,
            historyLength: historyLength,
            chartRange: $chartRange)
    }
}

private enum PerformancePageSection: Hashable {
    case metrics
    case processes
}

private struct PerformancePageContent: View {
    let snapshotUpdates: SampledValue<HardwareSnapshot?>
    let historyUpdates: SampledValue<TelemetryHistory>
    let historyLength: HistoryLength
    @Binding var chartRange: ChartRange
    @State private var section: PerformancePageSection = .metrics
    @StateObject private var historyWindowCache: MonitoringHistoryWindowCache

    init(
        snapshotUpdates: SampledValue<HardwareSnapshot?>,
        historyUpdates: SampledValue<TelemetryHistory>,
        historyLength: HistoryLength,
        chartRange: Binding<ChartRange>
    ) {
        self.snapshotUpdates = snapshotUpdates
        self.historyUpdates = historyUpdates
        self.historyLength = historyLength
        _chartRange = chartRange
        _historyWindowCache = StateObject(
            wrappedValue: MonitoringHistoryWindowCache())
    }

    var body: some View {
        Group {
            if section == .metrics {
                ScrollView {
                    pageScaffold(fillsAvailableHeight: false) {
                        VStack(alignment: .leading, spacing: DesignTokens.Spacing.cardGap) {
                            if chartRange.rawValue > historyLength.rawValue {
                                HistoryLimitNote(historyLength: historyLength)
                            }
                            CPUCard(
                                snapshotUpdates: snapshotUpdates, historyUpdates: historyUpdates,
                                historyWindowCache: historyWindowCache,
                                chartRange: chartRange, historyLength: historyLength)
                            PerformanceCardsLayout(minimumColumnWidth: 260) {
                                MemoryCard(
                                    snapshotUpdates: snapshotUpdates,
                                    historyUpdates: historyUpdates,
                                    historyWindowCache: historyWindowCache,
                                    chartRange: chartRange, historyLength: historyLength)
                                GPUCard(
                                    snapshotUpdates: snapshotUpdates,
                                    historyUpdates: historyUpdates,
                                    historyWindowCache: historyWindowCache,
                                    chartRange: chartRange, historyLength: historyLength)
                                DiskCard(
                                    snapshotUpdates: snapshotUpdates,
                                    historyUpdates: historyUpdates,
                                    historyWindowCache: historyWindowCache,
                                    chartRange: chartRange, historyLength: historyLength)
                                NetworkCard(
                                    snapshotUpdates: snapshotUpdates,
                                    historyUpdates: historyUpdates,
                                    historyWindowCache: historyWindowCache,
                                    chartRange: chartRange, historyLength: historyLength)
                                MemoryCardCompactHeaderProbe()
                            }
                        }
                    }
                }
            } else {
                pageScaffold(fillsAvailableHeight: true) {
                    ProcessListView()
                        .frame(maxWidth: .infinity, maxHeight: .infinity)
                }
            }
        }
        .background(DesignTokens.Colors.canvas)
    }

    private func pageScaffold<Content: View>(
        fillsAvailableHeight: Bool,
        @ViewBuilder content: () -> Content
    ) -> some View {
        PerformancePageScaffold(
            snapshotUpdates: snapshotUpdates,
            section: $section,
            chartRange: $chartRange,
            fillsAvailableHeight: fillsAvailableHeight,
            content: content())
    }
}

/// The subtitle observes snapshots independently; the process panel does not inherit their cadence.
private struct PerformancePageScaffold<Content: View>: View {
    @ObservedObject var snapshotUpdates: SampledValue<HardwareSnapshot?>
    @Binding var section: PerformancePageSection
    @Binding var chartRange: ChartRange
    let fillsAvailableHeight: Bool
    let content: Content

    init(
        snapshotUpdates: SampledValue<HardwareSnapshot?>,
        section: Binding<PerformancePageSection>,
        chartRange: Binding<ChartRange>,
        fillsAvailableHeight: Bool,
        content: Content
    ) {
        self.snapshotUpdates = snapshotUpdates
        _section = section
        _chartRange = chartRange
        self.fillsAvailableHeight = fillsAvailableHeight
        self.content = content
    }

    var body: some View {
        PageScaffold(
            title: String(localized: "性能"),
            subtitle: snapshotUpdates.value?.model ?? String(localized: "正在读取性能信息…"),
            actions: { actions },
            content: { content }
        )
        .frame(maxHeight: fillsAvailableHeight ? .infinity : nil)
    }

    @ViewBuilder
    private var actions: some View {
        if section == .metrics {
            ViewThatFits(in: .horizontal) {
                HStack(spacing: DesignTokens.Spacing.x2) {
                    sectionControl
                    chartRangeControl
                }
                VStack(alignment: .leading, spacing: DesignTokens.Spacing.x2) {
                    sectionControl
                    chartRangeControl
                }
            }
        } else {
            sectionControl
        }
    }

    private var sectionControl: some View {
        SegmentedControl(
            String(localized: "性能视图"),
            options: [
                .init(String(localized: "指标趋势"), value: .metrics),
                .init(String(localized: "进程"), value: .processes),
            ],
            selection: $section)
        .frame(width: 176)
    }

    private var chartRangeControl: some View {
        SegmentedControl(
            String(localized: "时间范围"),
            options: ChartRange.allCases.map {
                SegmentedControl<ChartRange>.Option($0.title, value: $0)
            },
            selection: $chartRange)
        .fixedSize()
    }
}

@MainActor
struct SystemCharts {
    let samples: [TelemetrySample]
    let window: MonitoringChartWindow
    let startLabel: String
    let gap: TimeInterval
    let maximumPixels: Int
    let historyWindowCache: MonitoringHistoryWindowCache

    var domain: ClosedRange<Date> { window.domain }

    func points(
        _ id: String, _ value: KeyPath<TelemetrySample, Double?>, multiplier: Double = 1
    ) -> [SeriesPoint] {
        historyWindowCache.seriesPoints(
            key: id, samples: samples, window: window, gap: gap,
            maximumPixels: maximumPixels
        ) { sample in
            sample[keyPath: value].flatMap { value in
                guard value.isFinite, value >= 0 else { return nil }
                return value * multiplier
            }
        }
    }
}

/// Shares the selected sample slice and extends each converted series only with new samples.
@MainActor
final class MonitoringHistoryWindowCache: ObservableObject {
    private var cachedMinutes: Int?
    private var cachedHistoryMinutes: Int?
    private var cachedInterval: TimeInterval?
    private var cachedLatestDate: Date?
    private var cachedSampleCount: Int?
    private var cachedOldestSample: TelemetrySample?
    private var cachedLatestSample: TelemetrySample?
    private var cachedSamples: [TelemetrySample] = []
    private var cachedSeries: [String: MonitoringCachedSeries] = [:]

    func samples(
        in history: TelemetryHistory, for window: MonitoringChartWindow
    ) -> [TelemetrySample] {
        let latestSample = history.latest
        let latestDate = latestSample?.date
        let sampleCount = history.samples.count
        let oldestSample = history.samples.first
        let configurationChanged =
            cachedHistoryMinutes != history.historyMinutes
            || cachedInterval != history.intervalSeconds
        let dateMovedBackwards = cachedLatestDate.map { cachedDate in
            latestDate.map { $0 < cachedDate } ?? true
        } ?? false
        let historyWasReplaced =
            (cachedSampleCount.map { sampleCount < $0 } ?? false)
            || dateMovedBackwards
            || (cachedLatestDate == latestDate && cachedSampleCount != nil
                && (cachedSampleCount != sampleCount || cachedOldestSample != oldestSample
                    || cachedLatestSample != latestSample))

        if configurationChanged || historyWasReplaced {
            cachedSeries.removeAll(keepingCapacity: true)
        }
        if configurationChanged || historyWasReplaced || cachedMinutes != window.minutes
            || cachedLatestDate != latestDate
        {
            cachedSamples = history.samples(since: window.start)
            cachedMinutes = window.minutes
            cachedHistoryMinutes = history.historyMinutes
            cachedInterval = history.intervalSeconds
            cachedLatestDate = latestDate
            cachedSampleCount = sampleCount
            cachedOldestSample = oldestSample
            cachedLatestSample = latestSample
        }
        return cachedSamples
    }

    func seriesPoints(
        key: String,
        samples: [TelemetrySample],
        window: MonitoringChartWindow,
        gap: TimeInterval,
        maximumPixels: Int,
        value: (TelemetrySample) -> Double?
    ) -> [SeriesPoint] {
        let series = cachedSeries[key, default: MonitoringCachedSeries()]
        if series.minutes != window.minutes || series.gap != gap
            || series.lastSampleDate.map({ $0 < window.start }) == true
            || (samples.last?.date).map({ latest in
                series.lastSampleDate.map { latest < $0 } ?? false
            }) == true
            || (samples.isEmpty && series.lastSampleDate != nil)
        {
            series.reset(minutes: window.minutes, gap: gap)
        }

        let firstNewSample: Int
        if let lastSampleDate = series.lastSampleDate {
            var low = 0
            var high = samples.count
            while low < high {
                let middle = (low + high) / 2
                if samples[middle].date <= lastSampleDate {
                    low = middle + 1
                } else {
                    high = middle
                }
            }
            firstNewSample = low
        } else {
            firstNewSample = 0
        }
        for sample in samples[firstNewSample...] {
            series.append(sample, gap: gap, value: value)
        }
        series.removeSamples(before: window.start)
        cachedSeries[key] = series
        var points = MonitoringSeriesDecimator.points(
            series.points, domain: window.domain, maximumPixels: maximumPixels)
        if let latestSample = series.latestSample, let lastIndex = points.indices.last {
            points[lastIndex] = points[lastIndex].withLatestSample(latestSample)
        }
        return points
    }
}

@MainActor
private final class MonitoringCachedSeries {
    private(set) var points: [SeriesPoint] = []
    private(set) var minutes: Int?
    private(set) var gap: TimeInterval?
    private(set) var lastSampleDate: Date?
    private var previousSampleDate: Date?
    private var previousHadValue = false
    private var segment = 0
    private(set) var latestSample: SeriesLatestSample?

    func reset(minutes: Int, gap: TimeInterval) {
        points.removeAll(keepingCapacity: true)
        self.minutes = minutes
        self.gap = gap
        lastSampleDate = nil
        previousSampleDate = nil
        previousHadValue = false
        segment = 0
        latestSample = nil
    }

    func append(
        _ sample: TelemetrySample, gap: TimeInterval,
        value: (TelemetrySample) -> Double?
    ) {
        let paused = previousSampleDate.map {
            sample.date.timeIntervalSince($0) > gap
        } ?? true
        defer {
            previousSampleDate = sample.date
            lastSampleDate = sample.date
        }
        let sampleValue = value(sample)
        latestSample = SeriesLatestSample(date: sample.date, value: sampleValue)
        guard let value = sampleValue, value.isFinite else {
            previousHadValue = false
            return
        }
        if !points.isEmpty, !previousHadValue || paused {
            segment += 1
        }
        points.append(SeriesPoint(date: sample.date, value: value, segment: segment))
        previousHadValue = true
    }

    func removeSamples(before date: Date) {
        let expiredCount = points.prefix { $0.date < date }.count
        guard expiredCount > 0 else { return }
        points.removeFirst(expiredCount)

        guard let firstPoint = points.first else {
            segment = 0
            return
        }
        let segmentOffset = firstPoint.segment
        guard segmentOffset > 0 else { return }
        for index in points.indices {
            let point = points[index]
            points[index] = SeriesPoint(
                date: point.date, value: point.value, segment: point.segment - segmentOffset)
        }
        segment -= segmentOffset
    }
}

enum MonitoringSeriesDecimator {
    /// Upper bound for cached history handed to a chart. The playback layer buckets again by its
    /// real pixel width; a size-reading wrapper here would pin the chart's height and clip its axis.
    static let maximumChartBuckets = 1_600

    static func points(
        _ points: [SeriesPoint], domain: ClosedRange<Date>, maximumPixels: Int
    ) -> [SeriesPoint] {
        let pixelCount = max(1, maximumPixels)
        guard points.count > pixelCount * 2,
            domain.upperBound > domain.lowerBound
        else { return points }

        let duration = domain.upperBound.timeIntervalSince(domain.lowerBound)
        func pixel(for point: SeriesPoint) -> Int {
            let fraction =
                point.date.timeIntervalSince(domain.lowerBound) / duration
            return min(max(Int(fraction * Double(pixelCount)), 0), pixelCount - 1)
        }

        var result: [SeriesPoint] = []
        result.reserveCapacity(min(points.count, pixelCount * 2 + 16))
        var segmentStart = 0
        while segmentStart < points.count {
            let segment = points[segmentStart].segment
            var segmentEnd = segmentStart + 1
            while segmentEnd < points.count, points[segmentEnd].segment == segment {
                segmentEnd += 1
            }
            append(points[segmentStart], to: &result)
            var bucketStart = segmentStart
            while bucketStart < segmentEnd {
                let bucket = pixel(for: points[bucketStart])
                var bucketEnd = bucketStart + 1
                var minimumIndex = bucketStart
                var maximumIndex = bucketStart
                while bucketEnd < segmentEnd, pixel(for: points[bucketEnd]) == bucket {
                    if points[bucketEnd].value < points[minimumIndex].value {
                        minimumIndex = bucketEnd
                    }
                    if points[bucketEnd].value > points[maximumIndex].value {
                        maximumIndex = bucketEnd
                    }
                    bucketEnd += 1
                }
                if minimumIndex < maximumIndex {
                    append(points[minimumIndex], to: &result)
                    append(points[maximumIndex], to: &result)
                } else if maximumIndex < minimumIndex {
                    append(points[maximumIndex], to: &result)
                    append(points[minimumIndex], to: &result)
                } else {
                    append(points[minimumIndex], to: &result)
                }
                bucketStart = bucketEnd
            }
            append(points[segmentEnd - 1], to: &result)
            segmentStart = segmentEnd
        }
        return result
    }

    private static func append(_ point: SeriesPoint, to points: inout [SeriesPoint]) {
        if points.last != point {
            points.append(point)
        }
    }
}

/// Only chart content observes retained history; page and readout views receive the stable source.
struct SystemHistoryChart<Content: View>: View {
    @ObservedObject var historyUpdates: SampledValue<TelemetryHistory>
    let historyWindowCache: MonitoringHistoryWindowCache
    let chartRange: ChartRange
    let historyLength: HistoryLength
    @ViewBuilder var content: (SystemCharts) -> Content

    var body: some View {
        let history = historyUpdates.value
        let window = MonitoringChartWindow(
            history: history, range: chartRange, historyLength: historyLength)
        let samples = historyWindowCache.samples(in: history, for: window)
        content(
            SystemCharts(
                samples: samples, window: window, startLabel: window.startLabel,
                gap: history.intervalSeconds * 2,
                maximumPixels: MonitoringSeriesDecimator.maximumChartBuckets,
                historyWindowCache: historyWindowCache
            )
        )
        .environment(\.readingInterval, history.intervalSeconds)
    }
}


/// Each column follows its own content height; a short GPU card never inherits memory's gaps.
private struct PerformanceCardsLayout: Layout {
    var minimumColumnWidth: CGFloat
    var spacing: CGFloat = DesignTokens.Spacing.cardGap

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        let width = proposal.width ?? minimumColumnWidth
        let columns = columnCount(width: width, subviews: subviews)
        let cellWidth = (width - CGFloat(columns - 1) * spacing) / CGFloat(columns)
        let cellProposal = ProposedViewSize(width: cellWidth, height: nil)
        var leading: CGFloat = 0
        var trailing: CGFloat = 0
        for (index, card) in subviews.dropLast().enumerated() {
            let height = card.sizeThatFits(cellProposal).height + spacing
            if index % columns == 0 { leading += height } else { trailing += height }
        }
        return CGSize(width: width, height: max(0, max(leading, trailing) - spacing))
    }

    func placeSubviews(
        in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()
    ) {
        let columns = columnCount(width: bounds.width, subviews: subviews)
        let width = (bounds.width - CGFloat(columns - 1) * spacing) / CGFloat(columns)
        let cellProposal = ProposedViewSize(width: width, height: nil)
        var leading = bounds.minY
        var trailing = bounds.minY
        for (index, card) in subviews.dropLast().enumerated() {
            let isLeading = index % columns == 0
            card.place(
                at: CGPoint(
                    x: bounds.minX + (isLeading ? 0 : width + spacing),
                    y: isLeading ? leading : trailing),
                anchor: .topLeading, proposal: cellProposal)
            let height = card.sizeThatFits(cellProposal).height + spacing
            if isLeading { leading += height } else { trailing += height }
        }
    }

    private func columnCount(width: CGFloat, subviews: Subviews) -> Int {
        // Two columns are possible only when every compact pressure header fits on one line.
        // A narrower card can then wrap its header without misaligning a neighbouring card.
        let headerWidth = subviews.last?.sizeThatFits(.unspecified).width ?? 0
        let minimumWidth = max(minimumColumnWidth, headerWidth + 2 * DesignTokens.Spacing.cardPadding)
        return width >= minimumWidth * 2 + spacing ? 2 : 1
    }
}
