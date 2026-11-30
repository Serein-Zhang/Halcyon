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

struct SystemCharts {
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
