import Foundation
import Combine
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

private struct PerformancePageContent: View {
    @ObservedObject var snapshotUpdates: SampledValue<HardwareSnapshot?>
    let historyUpdates: SampledValue<TelemetryHistory>
    let historyLength: HistoryLength
    @Binding var chartRange: ChartRange
    @StateObject private var historyWindowCache: MonitoringHistoryWindowCache

    init(
        snapshotUpdates: SampledValue<HardwareSnapshot?>,
        historyUpdates: SampledValue<TelemetryHistory>,
        historyLength: HistoryLength,
        chartRange: Binding<ChartRange>
    ) {
        _snapshotUpdates = ObservedObject(wrappedValue: snapshotUpdates)
        self.historyUpdates = historyUpdates
        self.historyLength = historyLength
        _chartRange = chartRange
        _historyWindowCache = StateObject(
            wrappedValue: MonitoringHistoryWindowCache(historyUpdates: historyUpdates))
    }

    var body: some View {
        let snapshot = snapshotUpdates.value
        ScrollView {
            PageScaffold(
                title: String(localized: "性能"),
                subtitle: snapshot?.model ?? String(localized: "正在读取性能信息…"),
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
                        HistoryLimitNote(historyLength: historyLength)
                    }
                    CPUCard(
                        snapshotUpdates: snapshotUpdates, historyUpdates: historyUpdates,
                        historyWindowCache: historyWindowCache,
                        chartRange: chartRange, historyLength: historyLength)
                    PerformanceCardsLayout(minimumColumnWidth: 260) {
                        MemoryCard(
                            snapshotUpdates: snapshotUpdates, historyUpdates: historyUpdates,
                            historyWindowCache: historyWindowCache,
                            chartRange: chartRange, historyLength: historyLength)
                        GPUCard(
                            snapshotUpdates: snapshotUpdates, historyUpdates: historyUpdates,
                            historyWindowCache: historyWindowCache,
                            chartRange: chartRange, historyLength: historyLength)
                        DiskCard(
                            snapshotUpdates: snapshotUpdates, historyUpdates: historyUpdates,
                            historyWindowCache: historyWindowCache,
                            chartRange: chartRange, historyLength: historyLength)
                        NetworkCard(
                            snapshotUpdates: snapshotUpdates, historyUpdates: historyUpdates,
                            historyWindowCache: historyWindowCache,
                            chartRange: chartRange, historyLength: historyLength)
                        MemoryCardCompactHeaderProbe()
                    }
                }
            }
        }
        .background(DesignTokens.Colors.canvas)
    }
}

struct SystemCharts {
    let samples: [TelemetrySample]
    let domain: ClosedRange<Date>
    let startLabel: String
    let gap: TimeInterval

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
/// Caches only the currently requested chart window and clears before each history mutation.
@MainActor
final class MonitoringHistoryWindowCache: ObservableObject {
    private var observation: AnyCancellable?
    private var cachedDomain: ClosedRange<Date>?
    private var cachedSamples: [TelemetrySample] = []

    init(historyUpdates: SampledValue<TelemetryHistory>) {
        observation = historyUpdates.objectWillChange.sink { [weak self] _ in
            MainActor.assumeIsolated {
                self?.cachedDomain = nil
                self?.cachedSamples = []
            }
        }
    }

    func samples(
        in history: TelemetryHistory, for window: MonitoringChartWindow
    ) -> [TelemetrySample] {
        if cachedDomain != window.domain {
            cachedSamples = history.samples(since: window.start)
            cachedDomain = window.domain
        }
        return cachedSamples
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
        let charts = SystemCharts(
            samples: historyWindowCache.samples(in: history, for: window),
            domain: window.domain,
            startLabel: window.startLabel, gap: history.intervalSeconds * 2)
        content(charts)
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
