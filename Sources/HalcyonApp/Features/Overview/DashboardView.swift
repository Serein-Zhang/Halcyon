import HalcyonCore
import HalcyonPlatform
import HalcyonUI
import SwiftUI

struct DashboardView: View {
    @EnvironmentObject private var state: PanelState
    @EnvironmentObject private var model: AppModel
    @AppStorage(SettingsKey.temperatureUnit) private var unit = AppSettings.standard.temperatureUnit
    @AppStorage(OverviewLayoutConfiguration.defaultsKey) private var storedLayout = ""
    @State private var trend = OverviewTrend.temperature
    @State private var showingCustomizer = false

    private var layout: OverviewLayoutConfiguration {
        OverviewLayoutConfiguration.decode(storedLayout) ?? .standard
    }

    private var enabledModules: Set<AppModule> {
        Set(AppModule.allCases.filter { model.isEnabled($0) })
    }

    var body: some View {
        let snapshot = state.snapshot
        let history = model.history
        let end = history.latest?.date ?? Date()
        let domain = end.addingTimeInterval(-60)...end
        let samples = history.samples(since: domain.lowerBound)
        let gap = max(history.intervalSeconds * 2, 4)
        let power = OverviewPowerMetric(power: snapshot?.power, samples: samples, maximumGap: gap)
        let visibleMetrics = layout.visibleMetrics(enabledModules: enabledModules)
        let visibleSummaries = layout.visibleSummaries(enabledModules: enabledModules)

        ScrollView {
            PageScaffold(
                title: String(localized: "概览"),
                subtitle: subtitle(snapshot),
                actions: {
                    Button {
                        showingCustomizer.toggle()
                    } label: {
                        Label("自定义", systemImage: "slider.horizontal.3")
                    }
                    .buttonStyle(SoftButtonStyle())
                    .controlSize(.small)
                    .popover(isPresented: $showingCustomizer, arrowEdge: .bottom) {
                        OverviewCustomizePopover(
                            layout: layoutBinding,
                            enabledModules: enabledModules)
                    }
                    .accessibilityLabel("自定义概览")
                }
            ) {
                VStack(alignment: .leading, spacing: DesignTokens.Spacing.cardGap) {
                    OverviewDailyToolsNotice(isModuleEnabled: model.isEnabled(.dailyTools)) {
                        OverviewHero(
                            snapshot: snapshot,
                            temperature: snapshot?.temperature.flatMap {
                                $0.celsius.isFinite ? $0.celsius : nil
                            },
                            statistics: history.temperatureStatistics,
                            unit: unit)
                    }
                    if model.isEnabled(.fanControl), state.status != .automatic {
                        ControlBanner()
                    }
                    if !visibleMetrics.isEmpty {
                        OverviewMetricTiles(
                            metrics: visibleMetrics, snapshot: snapshot, history: history,
                            samples: samples, domain: domain, maximumGap: gap, power: power)
                    }
                    OverviewTrendChart(
                        trend: $trend, snapshot: snapshot, samples: samples,
                        domain: domain, maximumGap: gap, unit: unit)
                    OverviewSummaryCards(
                        snapshot: snapshot, power: power, summaries: visibleSummaries,
                        enabledModules: enabledModules)
                }
            }
        }
    }

    private var layoutBinding: Binding<OverviewLayoutConfiguration> {
        Binding(
            get: { layout },
            set: { storedLayout = $0.encode() })
    }

    private func subtitle(_ snapshot: HardwareSnapshot?) -> String {
        guard let snapshot else { return String(localized: "正在读取传感器…") }
        return String(
            localized:
                "\(snapshot.model) · 更新于 \(snapshot.sampledAt.formatted(date: .omitted, time: .standard))"
        )
    }
}
