import AppKit
import Brand
import HalcyonCore
import HalcyonUI
import HalcyonPlatform
import SwiftUI

struct MainWindowView: View {
    @EnvironmentObject private var model: AppModel
    @EnvironmentObject private var state: PanelState
    @EnvironmentObject private var draft: FanControlDraft
    @EnvironmentObject private var launchAtLogin: LaunchAtLoginController
    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @FocusState private var focusedPage: SidebarPage?
    @AppStorage("halcyon.onboarding.completed.v1") private var onboardingCompleted = false
    @AppStorage(SettingsKey.samplingInterval) private var samplingInterval = AppSettings.standard
        .samplingInterval

    @State private var initialSidebarWidth: CGFloat
    private let sidebarWidthOverride: CGFloat?

    init(sidebarInitialWidth: CGFloat? = nil) {
        let overriddenWidth = sidebarInitialWidth.map(SidebarWidthPreferences.normalized)
        sidebarWidthOverride = overriddenWidth
        _initialSidebarWidth = State(
            initialValue: overriddenWidth ?? SidebarWidthPreferences().width)
    }

    @MainActor
    static func configureWindow(_ window: NSWindow) {
        window.styleMask.insert(.fullSizeContentView)
        window.title = String(localized: "清晏 · Halcyon")
        window.titleVisibility = .hidden
        window.toolbarStyle = .unifiedCompact
        window.titlebarAppearsTransparent = true
        window.titlebarSeparatorStyle = .none
        window.backgroundColor = DesignTokens.Colors.canvasNSColor
    }

    var body: some View {
        NavigationSplitView {
            VStack(spacing: 0) {
                SidebarBrand(updates: model.statusAssessmentUpdates)
                    .fixedSize(horizontal: false, vertical: true)
                ScrollViewReader { proxy in
                    ScrollView(.vertical) {
                        LazyVStack(alignment: .leading, spacing: DesignTokens.Spacing.x1) {
                            ForEach(SidebarSection.allCases) { section in
                                let pages = section.pages.filter { model.isVisible($0) }
                                if !pages.isEmpty {
                                    if let title = section.title {
                                        VStack(alignment: .leading, spacing: 0) {
                                            Text(title)
                                                .font(DesignTokens.TypeSize.metadataFont)
                                                .foregroundStyle(DesignTokens.Colors.textTertiary)
                                                .padding(.horizontal, DesignTokens.Spacing.x6)
                                            SidebarRows(
                                                pages: pages, focusedPage: $focusedPage)
                                        }
                                    } else {
                                        SidebarRows(pages: pages, focusedPage: $focusedPage)
                                    }
                                }
                            }
                        }
                        .padding(.vertical, DesignTokens.Spacing.x1)
                    }
                    .scrollIndicators(.hidden)
                    .frame(minHeight: 0, maxHeight: .infinity)
                    .clipped()
                    .onAppear {
                        let scrollToSelection: @MainActor @Sendable () -> Void = {
                            proxy.scrollTo(model.selection, anchor: .center)
                        }
                        RunLoop.main.perform {
                            MainActor.assumeIsolated { scrollToSelection() }
                        }
                    }
                    .onChange(of: model.selection) { page in
                        // Minimal scroll: a row that is already visible stays under the pointer;
                        // arrow keys still bring an off-screen row into view.
                        withAnimation(reduceMotion ? nil : DesignTokens.Motion.standard) {
                            proxy.scrollTo(page)
                        }
                    }
                }
                .layoutPriority(-1)
                SidebarFooter(focusedPage: $focusedPage)
                    .fixedSize(horizontal: false, vertical: true)
            }
            .frame(minHeight: 0, maxHeight: .infinity)
            .background {
                // An opaque panel in the canvas hue family; no system grey material.
                DesignTokens.Colors.sidebar
                    .ignoresSafeArea()
            }
            .background {
                SidebarWidthObserver(
                    initialWidth: initialSidebarWidth,
                    persistsChanges: sidebarWidthOverride == nil
                )
                .frame(width: 0, height: 0)
                .accessibilityHidden(true)
            }
            .navigationSplitViewColumnWidth(
                min: SidebarWidthPreferences.minimum,
                ideal: initialSidebarWidth,
                max: SidebarWidthPreferences.maximum)
            .onMoveCommand { direction in
                let pages = SidebarPage.allCases.filter { model.isVisible($0) }
                let startingPage = focusedPage ?? model.selection
                guard let index = pages.firstIndex(of: startingPage) else { return }
                let next: Int
                switch direction {
                case .up: next = max(pages.startIndex, index - 1)
                case .down: next = min(pages.endIndex - 1, index + 1)
                default: return
                }
                model.selection = pages[next]
                focusedPage = pages[next]
            }
        } detail: {
            Group {
                // 关闭的窗口不保留详情页：页面会订阅每次采样，图表与读数仍会重算和布局。
                if model.mainWindowIsOpen {
                    PageHost(selection: model.selection, sweepModel: model.sweepModel)
                } else {
                    Color.clear
                }
            }
            .frame(
                minWidth: SidebarWidthPreferences.detailMinimum,
                maxWidth: .infinity, maxHeight: .infinity)
        }
        .toolbarColorScheme(colorScheme, for: .windowToolbar)
        .tint(DesignTokens.Colors.accent)
        .environment(\.surfaceIsActive, model.mainWindowVisible)
        .environment(\.readingInterval, samplingInterval.seconds)
        .sheet(item: $state.installRequest) { _ in
            HelperInstallSheet()
                .environmentObject(state)
                .environmentObject(draft)
                .environmentObject(launchAtLogin)
        }
        .sheet(isPresented: $model.showOnboarding) {
            OnboardingView {
                onboardingCompleted = true
                model.showOnboarding = false
            }
            .environmentObject(launchAtLogin)
            .interactiveDismissDisabled()
        }
        .onAppear {
            if !onboardingCompleted { model.showOnboarding = true }
        }
    }
}

/// The detail column. The ZStack keeps one stable identity while its page changes, so the
/// switch animates inside the split view: the new page rises in as the old one fades out.
private struct PageHost: View {
    let selection: SidebarPage
    let sweepModel: SweepViewModel

    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        ZStack {
            page
                .id(selection)
                .transition(DesignTokens.Motion.pageTransition(reduceMotion: reduceMotion))
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
        .background(DesignTokens.Colors.canvas.ignoresSafeArea(edges: .top))
        .animation(
            DesignTokens.Motion.animation(for: .page, reduceMotion: reduceMotion),
            value: selection)
    }

    @ViewBuilder private var page: some View {
        switch selection {
        case .overview: DashboardView()
        case .performance: PerformanceView()
        case .sensors: SensorsView()
        case .batteryPower: BatteryPowerView()
        case .fanControl: FanControlView()
        case .sweep: SweepView(model: sweepModel)
        case .dailyTools: DailyToolsView()
        case .extensions: ExtensionsView()
        case .settings: SettingsView()
        case .help: HelpView()
        }
    }
}

private struct SidebarRows: View {
    let pages: [SidebarPage]
    @EnvironmentObject private var model: AppModel
    @FocusState.Binding var focusedPage: SidebarPage?

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            ForEach(pages) { page in
                Button {
                    model.selection = page
                    focusedPage = page
                } label: {
                    HStack(spacing: DesignTokens.Spacing.x2) {
                        Image(systemName: page.symbol)
                            .symbolRenderingMode(.monochrome)
                            .frame(width: 20)
                            .accessibilityHidden(true)
                        Text(page.title)
                    }
                    .font(DesignTokens.TypeSize.bodyFont)
                }
                .id(page)
                .buttonStyle(
                    SidebarRowButtonStyle(
                        selected: model.selection == page, selectionFollowsFocus: true))
                .padding(.horizontal, DesignTokens.Spacing.x3)
                .focused($focusedPage, equals: page)
                .accessibilityAddTraits(model.selection == page ? .isSelected : [])
                .accessibilityLabel(page.title)
            }
        }
    }
}

private struct SidebarBrand: View {
    @ObservedObject var updates: SampledValue<StatusWordAssessment?>
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    private func statusColor(_ level: StatusWord.Level?) -> Color {
        switch level {
        case .clear: DesignTokens.Colors.accent
        case .attention: DesignTokens.Colors.statusAttention
        case .elevated: DesignTokens.Colors.statusElevated
        case .critical: DesignTokens.Colors.statusCritical
        case nil: DesignTokens.Colors.textTertiary
        }
    }

    var body: some View {
        let assessment = updates.value
        let level = assessment?.level
        let color = statusColor(level)
        let title = assessment?.title ?? String(localized: "等待采样")
        let statusLabel = String(localized: "状态：\(title)")
        let statusHelp = statusLabel + "\n" + (assessment?.reason ?? String(localized: "等待首次有效采样"))
        let showsWord = level != .clear
        let brandName = String(localized: "清晏")
        let showsSubtitle = brandName.caseInsensitiveCompare("HALCYON") != .orderedSame
        let subtitle = Text(verbatim: "HALCYON")
            .font(.system(size: 10, weight: .medium))
            .tracking(1.6)
            .foregroundStyle(DesignTokens.Colors.textTertiary)
        let badge = HStack(spacing: DesignTokens.Spacing.x1) {
            Circle()
                .fill(color)
                .frame(width: 6, height: 6)
                .accessibilityHidden(true)
            if showsWord {
                Text(title)
                    .font(DesignTokens.TypeSize.metadataFont)
                    .foregroundStyle(color)
                    .lineLimit(1)
                    .fixedSize(horizontal: true, vertical: false)
            }
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(statusLabel)
        .help(statusHelp)

        VStack(alignment: .leading, spacing: DesignTokens.Spacing.x2) {
            // Brand-only sizes: the wordmark is not a page title or a readout.
            Text(verbatim: brandName)
                .font(.system(size: 22, weight: .semibold))
                .foregroundStyle(DesignTokens.Colors.textPrimary)
                .lineLimit(1)
                .fixedSize(horizontal: true, vertical: false)
            if showsSubtitle {
                ViewThatFits(in: .horizontal) {
                    HStack(spacing: DesignTokens.Spacing.x3) {
                        subtitle
                        badge
                    }
                    .fixedSize(horizontal: true, vertical: false)
                    VStack(alignment: .leading, spacing: DesignTokens.Spacing.x1) {
                        subtitle
                        badge
                    }
                }
            } else if showsWord {
                badge
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(.horizontal, DesignTokens.Spacing.x6)
        .padding(.top, DesignTokens.Spacing.pagePadding)
        .padding(.bottom, DesignTokens.Spacing.x3)
        .animation(
            DesignTokens.Motion.animation(for: .ambient, reduceMotion: reduceMotion),
            value: level
        )
        .accessibilityElement(children: .contain)
        .accessibilityLabel(Text("清晏 · Halcyon"))
        .accessibilityValue(Text(statusLabel))
        .help(statusHelp)
    }
}

/// Shared brand artwork used by onboarding, help and settings.
struct BrandPaperTile: View {
    var size: CGFloat = 34

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: size * 0.265, style: .continuous)
        BrandGlyph()
            .foregroundStyle(Color(cgColor: BrandMark.ink))
            .frame(width: size * 0.65, height: size * 0.41)
            .frame(width: size, height: size)
            .background(
                shape.fill(Color(cgColor: BrandMark.paper))
                    .shadow(color: .black.opacity(0.12), radius: size * 0.045, y: size * 0.015)
            )
            .overlay(shape.strokeBorder(Color(cgColor: BrandMark.edge), lineWidth: 0.5))
            .accessibilityHidden(true)
    }
}

/// App destinations are anchored above the control status, independent of the scrollable navigation.
private struct SidebarFooter: View {
    @EnvironmentObject private var model: AppModel
    @EnvironmentObject private var state: PanelState
    @EnvironmentObject private var draft: FanControlDraft
    @EnvironmentObject private var themeManager: ThemeManager
    @Environment(\.appActions) private var actions
    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @FocusState.Binding var focusedPage: SidebarPage?

    var body: some View {
        let status = state.status
        VStack(alignment: .leading, spacing: DesignTokens.Spacing.x1) {
            VStack(spacing: DesignTokens.Spacing.x1) {
                ForEach([SidebarPage.settings, .help]) { page in
                    Button {
                        model.selection = page
                        focusedPage = page
                    } label: {
                        HStack(spacing: DesignTokens.Spacing.x2) {
                            Image(systemName: page.symbol)
                                .symbolRenderingMode(.monochrome)
                                .frame(width: 20)
                                .accessibilityHidden(true)
                            Text(page.title)
                        }
                        .font(DesignTokens.TypeSize.bodyFont)
                    }
                    .buttonStyle(
                        SidebarRowButtonStyle(
                            selected: model.selection == page, selectionFollowsFocus: true))
                    .padding(.horizontal, DesignTokens.Spacing.x3)
                    .focused($focusedPage, equals: page)
                    .accessibilityAddTraits(model.selection == page ? .isSelected : [])
                    .accessibilityLabel(page.title)
                }
            }
            HairlineDivider()
                .padding(.horizontal, DesignTokens.Spacing.x6)
                .padding(.vertical, DesignTokens.Spacing.x2)
            if model.isEnabled(.fanControl) {
                // Same icon column and text edge as the navigation rows above.
                HStack(alignment: .firstTextBaseline, spacing: DesignTokens.Spacing.x2) {
                    Image(systemName: "fanblades")
                        .font(.system(size: 12, weight: .medium))
                        .foregroundStyle(
                            status.isHalcyonControlling
                                ? DesignTokens.Colors.accent : DesignTokens.Colors.textTertiary
                        )
                        .frame(width: 20)
                        .accessibilityHidden(true)
                    VStack(alignment: .leading, spacing: 2) {
                        Text(status.title(presets: draft.presets, curves: state.curves))
                            .font(DesignTokens.TypeSize.cardTitleFont)
                            .foregroundStyle(DesignTokens.Colors.textPrimary)
                            .fixedSize(horizontal: false, vertical: true)
                        Text(status.detail(presets: draft.presets, curves: state.curves))
                            .font(DesignTokens.TypeSize.metadataFont)
                            .foregroundStyle(DesignTokens.Colors.textTertiary)
                            .fixedSize(horizontal: false, vertical: true)
                        if status.isHalcyonControlling {
                            Button("切回自动") {
                                Task { await state.select(.automatic, presets: draft.presets) }
                            }
                            .font(DesignTokens.TypeSize.metadataFont)
                            .foregroundStyle(DesignTokens.Colors.accent)
                            .buttonStyle(QuietButtonStyle(isLink: true))
                            .disabled(state.isBusy)
                            .padding(.top, 2)
                        }
                    }
                }
                .padding(.horizontal, DesignTokens.Spacing.x6)
                .padding(.bottom, DesignTokens.Spacing.x2)
                .animation(
                    DesignTokens.Motion.animation(for: .standard, reduceMotion: reduceMotion),
                    value: status
                )
                .accessibilityElement(children: .contain)
            }
            HStack(spacing: DesignTokens.Spacing.x1) {
                Button {
                    actions.quit()
                } label: {
                    HStack(spacing: DesignTokens.Spacing.x2) {
                        Image(systemName: "power")
                            .frame(width: 20)
                            .accessibilityHidden(true)
                        Text("退出清晏")
                    }
                    .font(DesignTokens.TypeSize.metadataFont)
                }
                .buttonStyle(SidebarRowButtonStyle())
                Button {
                    themeManager.toggleDayNight(currentIsDark: colorScheme == .dark)
                } label: {
                    Image(systemName: colorScheme == .dark ? "sun.max" : "moon.stars")
                        .font(.system(size: 12, weight: .medium))
                        .foregroundStyle(DesignTokens.Colors.textSecondary)
                        .frame(width: 24, height: 24)
                }
                .buttonStyle(QuietButtonStyle())
                .help(
                    colorScheme == .dark
                        ? String(localized: "切换到日间主题 (⇧⌘D)")
                        : String(localized: "切换到夜间主题 (⇧⌘D)")
                )
                .accessibilityLabel(String(localized: "切换日间或夜间主题"))
                .accessibilityValue(
                    colorScheme == .dark
                        ? String(localized: "夜间")
                        : String(localized: "日间"))
            }
            .padding(.horizontal, DesignTokens.Spacing.x3)
        }
        .padding(.bottom, DesignTokens.Spacing.x3)
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}
