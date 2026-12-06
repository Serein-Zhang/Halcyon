import HalcyonCore
import HalcyonUI
import HalcyonPlatform
import SwiftUI

/// Live power and battery measurements; an unavailable reading remains an em dash.
struct BatteryPowerView: View {
    @EnvironmentObject private var state: PanelState
    @EnvironmentObject private var model: AppModel
    @AppStorage(SettingsKey.temperatureUnit) private var unit = AppSettings.standard.temperatureUnit
    @AppStorage(SettingsKey.historyLength) private var historyLength = AppSettings.standard.historyLength
    @AppStorage(SettingsKey.chartRange) private var chartRange = ChartRange.fifteenMinutes
    private let lowPowerModeOverride: Bool?
    @State private var lowPowerMode: Bool

    init(lowPowerModeOverride: Bool? = nil) {
        self.lowPowerModeOverride = lowPowerModeOverride
        _lowPowerMode = State(
            initialValue: lowPowerModeOverride ?? ProcessInfo.processInfo.isLowPowerModeEnabled)
    }

    var body: some View {
        BatteryPowerSnapshotContent(
            snapshotUpdates: state.snapshotUpdates,
            historyUpdates: model.historyUpdates,
            unit: unit,
            historyLength: historyLength,
            chartRange: $chartRange,
            lowPowerMode: lowPowerModeOverride ?? lowPowerMode
        )
        .onReceive(
            NotificationCenter.default.publisher(for: .NSProcessInfoPowerStateDidChange)
                .receive(on: RunLoop.main)
        ) { _ in
            guard lowPowerModeOverride == nil else { return }
            lowPowerMode = ProcessInfo.processInfo.isLowPowerModeEnabled
        }
    }
}

private struct BatteryPowerSnapshotContent: View {
    @ObservedObject var snapshotUpdates: SampledValue<HardwareSnapshot?>
    let historyUpdates: SampledValue<TelemetryHistory>
    let unit: TemperatureUnit
    let historyLength: HistoryLength
    @Binding var chartRange: ChartRange
    let lowPowerMode: Bool
    @StateObject private var historyWindowCache: MonitoringHistoryWindowCache

    init(
        snapshotUpdates: SampledValue<HardwareSnapshot?>,
        historyUpdates: SampledValue<TelemetryHistory>,
        unit: TemperatureUnit,
        historyLength: HistoryLength,
        chartRange: Binding<ChartRange>,
        lowPowerMode: Bool
    ) {
        _snapshotUpdates = ObservedObject(wrappedValue: snapshotUpdates)
        self.historyUpdates = historyUpdates
        self.unit = unit
        self.historyLength = historyLength
        _chartRange = chartRange
        self.lowPowerMode = lowPowerMode
        _historyWindowCache = StateObject(
            wrappedValue: MonitoringHistoryWindowCache())
    }

    var body: some View {
        let snapshot = snapshotUpdates.value
        ScrollView {
            PageScaffold(
                title: String(localized: "电源"),
                subtitle: snapshot?.model ?? String(localized: "正在读取电源信息…")
            ) {
                SegmentedControl(
                    String(localized: "时间范围"),
                    options: ChartRange.allCases.map {
                        SegmentedControl<ChartRange>.Option($0.title, value: $0)
                    },
                    selection: $chartRange
                )
                .fixedSize()
            } content: {
                VStack(alignment: .leading, spacing: DesignTokens.Spacing.cardGap) {
                    if chartRange.rawValue > historyLength.rawValue {
                        HistoryLimitNote(historyLength: historyLength)
                    }
                    SampledProjection(
                        source: snapshotUpdates,
                        key: PowerPageInputs(
                            chartRange: chartRange,
                            historyLength: historyLength,
                            unit: unit,
                            lowPowerMode: lowPowerMode),
                        project: PowerPageLayoutState.init
                    ) { layout in
                        if layout.isLoading {
                            DesignCard(hoverable: false) {
                                CardHeaderRow(
                                    String(localized: "电源"),
                                    symbol: "powerplug",
                                    tint: DesignTokens.Colors.textTertiary)
                            } content: {
                                EmptyStateView(
                                    symbol: "powerplug",
                                    title: String(localized: "正在读取电源信息…"),
                                    message: String(localized: "首次采样完成后显示电源信息。"))
                            }
                        } else {
                            VStack(
                                alignment: .leading,
                                spacing: DesignTokens.Spacing.cardGap)
                            {
                                PowerHeroCard(
                                    snapshotUpdates: snapshotUpdates, lowPowerMode: lowPowerMode)
                                PowerHistoryCard(
                                    historyUpdates: historyUpdates,
                                    historyWindowCache: historyWindowCache,
                                    hasBattery: layout.hasBattery,
                                    historyLength: historyLength,
                                    chartRange: chartRange)
                                if layout.hasBattery || layout.hasElectricalDetails {
                                    PowerDetailColumns {
                                        if layout.hasBattery {
                                            BatteryHealthCard(
                                                snapshotUpdates: snapshotUpdates, unit: unit)
                                                .frame(
                                                    maxWidth: .infinity, alignment: .topLeading)
                                        }
                                        if layout.hasElectricalDetails {
                                            PowerElectricalCard(snapshotUpdates: snapshotUpdates)
                                                .frame(
                                                    maxWidth: .infinity, alignment: .topLeading)
                                        }
                                    }
                                }
                            }
                        }
                    }
                }
            }
        }
        .background(DesignTokens.Colors.canvas)
    }
}

private struct PowerPageInputs: Hashable {
    let chartRange: Int
    let historyLength: Int
    let unit: String
    let lowPowerMode: Bool

    init(
        chartRange: ChartRange,
        historyLength: HistoryLength,
        unit: TemperatureUnit,
        lowPowerMode: Bool
    ) {
        self.chartRange = chartRange.rawValue
        self.historyLength = historyLength.rawValue
        self.unit = unit.rawValue
        self.lowPowerMode = lowPowerMode
    }
}

private struct PowerDetailColumns: Layout {
    var spacing: CGFloat = DesignTokens.Spacing.cardGap

    private var twoColumnMinimumWidth: CGFloat { 2 * 280 + spacing }

    private func usesTwoColumns(width: CGFloat, subviewCount: Int) -> Bool {
        subviewCount == 2 && width >= twoColumnMinimumWidth
    }

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        guard !subviews.isEmpty else { return .zero }
        let width = proposal.width ?? 640
        guard usesTwoColumns(width: width, subviewCount: subviews.count) else {
            let cardProposal = ProposedViewSize(width: width, height: nil)
            let cardHeights = subviews.map { $0.sizeThatFits(cardProposal).height }
            let totalHeight = cardHeights.reduce(0, +)
                + CGFloat(max(0, subviews.count - 1)) * spacing
            return CGSize(width: width, height: totalHeight)
        }

        let cardWidth = (width - spacing) / 2
        let cardProposal = ProposedViewSize(width: cardWidth, height: nil)
        let cardHeight = subviews.map { $0.sizeThatFits(cardProposal).height }.max() ?? 0
        return CGSize(width: width, height: cardHeight)
    }

    func placeSubviews(
        in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()
    ) {
        guard !subviews.isEmpty else { return }
        guard usesTwoColumns(width: bounds.width, subviewCount: subviews.count) else {
            let cardProposal = ProposedViewSize(width: bounds.width, height: nil)
            var y = bounds.minY
            for card in subviews {
                card.place(
                    at: CGPoint(x: bounds.minX, y: y),
                    anchor: .topLeading,
                    proposal: cardProposal)
                y += card.sizeThatFits(cardProposal).height + spacing
            }
            return
        }

        let cardWidth = (bounds.width - spacing) / 2
        let idealHeights = subviews.map {
            $0.sizeThatFits(ProposedViewSize(width: cardWidth, height: nil)).height
        }
        let cardHeight = idealHeights.max() ?? 0
        let cardProposal = ProposedViewSize(width: cardWidth, height: cardHeight)
        for (index, card) in subviews.enumerated() {
            card.place(
                at: CGPoint(
                    x: bounds.minX + CGFloat(index) * (cardWidth + spacing),
                    y: bounds.minY),
                anchor: .topLeading,
                proposal: cardProposal)
        }
    }
}
