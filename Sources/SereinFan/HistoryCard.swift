import HalcyonCore
import HalcyonUI
import MistCore
import SwiftUI

/// The recent history of one page's main reading: the range to show, then the chart on an
/// inset ground that frames the plot apart from the card's own header.
struct HistoryCard: View {
    enum Metric {
        case temperature, fanSpeed
    }

    let metric: Metric
    @EnvironmentObject private var model: AppModel
    @EnvironmentObject private var state: PanelState
    @AppStorage(SettingsKey.temperatureUnit) private var unit = AppSettings.standard.temperatureUnit
    @AppStorage(SettingsKey.historyLength) private var historyLength = AppSettings.standard.historyLength
    @AppStorage(SettingsKey.chartRange) private var range = ChartRange.fifteenMinutes

    private static let maximumPoints = 240

    var body: some View {
        let history = model.history
        let end = history.latest?.date ?? Date()
        let start = end.addingTimeInterval(-range.seconds(limitedBy: historyLength))
        let samples = history.samples(since: start)
        let gap = max(history.intervalSeconds * 3, 6)
        let unit = unit
        VStack(alignment: .leading, spacing: 12) {
            CardHeader(String(localized: "历史"), symbol: "chart.xyaxis.line", tint: tint) {
                SegmentedChoice(
                    String(localized: "时间范围"),
                    options: ChartRange.allCases.map {
                        SegmentedChoice<ChartRange>.Option($0, title: $0.title)
                    },
                    selection: Binding(
                        get: { range },
                        set: { if let value = $0 { range = value } }),
                    fills: false
                )
                .controlSize(.small)
                .fixedSize()
            }
            if range.rawValue > historyLength.rawValue {
                HStack(alignment: .firstTextBaseline, spacing: 6) {
                    Image(systemName: "info.circle")
                        .accessibilityHidden(true)
                    Text("历史长度设置为 \(historyLength.title)，图表最多显示这么长。")
                }
                .font(.app(.caption))
                .foregroundStyle(.secondary)
            }
            Group {
                switch metric {
                case .temperature:
                    MetricChart(
                        title: String(localized: "温度"),
                        lines: [
                            .init(
                                id: "temperature", label: String(localized: "主温度"),
                                color: TemperatureScale.valueColor(history.latest?.temperature),
                                points: points(samples, gap: gap) {
                                    $0.temperature.map(unit.value(fromCelsius:))
                                })
                        ],
                        domain: start...end,
                        format: { "\(DisplayFormat.number($0, fractionDigits: 1)) \(unit.symbol)" },
                        minimumSpan: unit == .celsius ? 6 : 10, height: 132)
                case .fanSpeed:
                    MetricChart(
                        title: String(localized: "风扇转速"),
                        lines: (state.snapshot?.fanList ?? []).map { fan in
                            .init(
                                id: "fan\(fan.id)", label: String(localized: "风扇 \(fan.id + 1)"),
                                color: Theme.fanColor(fan.id),
                                points: points(samples, gap: gap) { $0.fanRPM[fan.id] },
                                dash: fan.id == 1 ? [4, 3] : [])
                        },
                        domain: start...end,
                        format: { "\(DisplayFormat.rpm(Int($0.rounded()))) RPM" },
                        minimumSpan: 400, floor: 0, height: 132)
                }
            }
            .padding(.horizontal, 14)
            .padding(.top, 12)
            .padding(.bottom, 10)
            .background(
                RoundedRectangle(cornerRadius: 12, style: .continuous).fill(Theme.panel)
            )
        }
        .padding(Theme.cardPadding)
        .instrumentCard()
    }

    /// The badge takes the color of the module the chart belongs to.
    private var tint: Color {
        switch metric {
        case .temperature: SidebarPage.sensors.tint
        case .fanSpeed: SidebarPage.fanControl.tint
        }
    }

    private func points(
        _ samples: [TelemetrySample], gap: TimeInterval, value: (TelemetrySample) -> Double?
    ) -> [SeriesPoint] {
        TelemetryHistory.downsample(
            TelemetryHistory.series(samples, maximumGap: gap, value: value),
            maximumCount: Self.maximumPoints)
    }
}
