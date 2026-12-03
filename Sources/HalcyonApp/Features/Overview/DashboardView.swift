import HalcyonCore
import HalcyonPlatform
import HalcyonUI
import SwiftUI

struct DashboardView: View {
    @AppStorage(SettingsKey.temperatureUnit) private var unit = AppSettings.standard.temperatureUnit
    @AppStorage(OverviewLayoutConfiguration.defaultsKey) private var storedLayout = ""
    @State private var trend = OverviewTrend.temperature
    @State private var showingCustomizer = false

    private var layout: OverviewLayoutConfiguration {
        OverviewLayoutConfiguration.decode(storedLayout) ?? .standard
    }

    private var layoutBinding: Binding<OverviewLayoutConfiguration> {
        Binding(
            get: { layout },
            set: { storedLayout = $0.encode() })
    }

    var body: some View {
        OverviewDashboardPage(
            layout: layoutBinding, trend: $trend, showingCustomizer: $showingCustomizer,
            unit: unit)
    }
}

private struct OverviewDashboardPage: View {
    @EnvironmentObject private var state: PanelState
    @EnvironmentObject private var model: AppModel

    @Binding var layout: OverviewLayoutConfiguration
    @Binding var trend: OverviewTrend
    @Binding var showingCustomizer: Bool
    let unit: TemperatureUnit

    private var enabledModules: Set<AppModule> {
        Set(AppModule.allCases.filter { model.isEnabled($0) })
    }

    var body: some View {
        let enabled = enabledModules
        let visibleMetrics = layout.visibleMetrics(enabledModules: enabled)
        let visibleSummaries = layout.visibleSummaries(enabledModules: enabled)
        let snapshotUpdates = state.snapshotUpdates
        let historyUpdates = model.historyUpdates

        ScrollView {
            OverviewPageScaffold(
                title: String(localized: "概览"),
                subtitle: {
                    OverviewPageSubtitle(snapshotUpdates: snapshotUpdates)
                },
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
                            layout: $layout, enabledModules: enabled)
                    }
                    .accessibilityLabel("自定义概览")
                }
            ) {
                VStack(alignment: .leading, spacing: DesignTokens.Spacing.cardGap) {
                    OverviewDailyToolsNotice(isModuleEnabled: model.isEnabled(.dailyTools)) {
                        OverviewHero(
                            statusAssessmentUpdates: model.statusAssessmentUpdates,
                            snapshotUpdates: snapshotUpdates, historyUpdates: historyUpdates,
                            unit: unit)
                    }
                    if model.isEnabled(.fanControl), state.status != .automatic {
                        ControlBanner()
                    }
                    if !visibleMetrics.isEmpty {
                        OverviewMetricTiles(
                            metrics: visibleMetrics, snapshotUpdates: snapshotUpdates,
                            historyUpdates: historyUpdates, unit: unit,
                            actionFor: metricAction)
                    }
                    OverviewTrendChart(
                        trend: $trend, snapshotUpdates: snapshotUpdates,
                        historyUpdates: historyUpdates, unit: unit)
                    OverviewSummaryCards(
                        snapshotUpdates: snapshotUpdates, historyUpdates: historyUpdates,
                        summaries: visibleSummaries, enabledModules: enabled,
                        unit: unit, onSelect: { model.selection = $0 })
                }
            }
        }
    }

    private func metricAction(for kind: OverviewMetricKind) -> (() -> Void)? {
        let page: SidebarPage
        switch kind.module {
        case .performance: page = .performance
        case .sensors: page = .sensors
        case .fanControl: page = .fanControl
        case .batteryPower: page = .batteryPower
        case .sweep: page = .sweep
        case .dailyTools: page = .dailyTools
        }
        return model.isVisible(page) ? { model.selection = page } : nil
    }
}

private struct OverviewPageSubtitle: View {
    let snapshotUpdates: SampledValue<HardwareSnapshot?>

    var body: some View {
        SampledProjection(source: snapshotUpdates, project: { snapshot in
            snapshot.map {
                String(
                    localized:
                        "\($0.model) · 更新于 \($0.sampledAt.formatted(date: .omitted, time: .standard))")
            } ?? String(localized: "正在读取传感器…")
        }) { subtitle in
            Text(subtitle)
                .font(DesignTokens.TypeSize.bodyFont)
                .foregroundStyle(DesignTokens.Colors.textSecondary)
                .fixedSize(horizontal: false, vertical: true)
        }
    }
}

private struct OverviewPageScaffold<Subtitle: View, Actions: View, Content: View>: View {
    let title: String
    let subtitle: Subtitle
    let actions: Actions
    let content: Content

    init(
        title: String,
        @ViewBuilder subtitle: () -> Subtitle,
        @ViewBuilder actions: () -> Actions,
        @ViewBuilder content: () -> Content
    ) {
        self.title = title
        self.subtitle = subtitle()
        self.actions = actions()
        self.content = content()
    }

    var body: some View {
        VStack(alignment: .leading, spacing: DesignTokens.Spacing.x4) {
            ViewThatFits(in: .horizontal) {
                HStack(alignment: .top, spacing: DesignTokens.Spacing.x4) {
                    heading
                        .fixedSize(horizontal: true, vertical: false)
                    Spacer(minLength: DesignTokens.Spacing.x3)
                    actions
                }
                VStack(alignment: .leading, spacing: DesignTokens.Spacing.x3) {
                    heading
                    actions
                        .frame(maxWidth: .infinity, alignment: .leading)
                }
            }
            content
        }
        .frame(maxWidth: DesignTokens.Layout.pageMaxWidth, alignment: .leading)
        .padding(DesignTokens.Spacing.pagePadding)
        .frame(maxWidth: .infinity, alignment: .center)
    }

    private var heading: some View {
        VStack(alignment: .leading, spacing: DesignTokens.Spacing.x1) {
            Text(title)
                .font(DesignTokens.TypeSize.pageTitleFont)
                .foregroundStyle(DesignTokens.Colors.textPrimary)
                .accessibilityAddTraits(.isHeader)
            subtitle
        }
    }
}
