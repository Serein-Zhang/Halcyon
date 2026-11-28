import Brand
import HalcyonCore
import HalcyonUI
import MistCore
import SwiftUI

struct MainWindowView: View {
    @EnvironmentObject private var model: AppModel
    @EnvironmentObject private var state: PanelState
    @EnvironmentObject private var draft: FanControlDraft
    @EnvironmentObject private var launchAtLogin: LaunchAtLoginController
    @AppStorage("halcyon.onboarding.completed.v1") private var onboardingCompleted = false
    @AppStorage(SettingsKey.samplingInterval) private var samplingInterval = AppSettings.standard
        .samplingInterval

    var body: some View {
        NavigationSplitView {
            List(
                selection: Binding<SidebarPage?>(
                    get: { model.selection },
                    set: { if let page = $0 { model.selection = page } })
            ) {
                ForEach(SidebarSection.allCases) { section in
                    let pages = section.pages.filter { model.isVisible($0) }
                    if !pages.isEmpty {
                        if let title = section.title {
                            Section {
                                SidebarRows(pages: pages, selection: model.selection)
                            } header: {
                                Text(title)
                            }
                        } else {
                            Section {
                                SidebarRows(pages: pages, selection: model.selection)
                            }
                        }
                    }
                }
            }
            .listStyle(.sidebar)
            .safeAreaInset(edge: .top, spacing: 0) {
                SidebarBrand()
            }
            .navigationSplitViewColumnWidth(min: 190, ideal: 210, max: 260)
            .safeAreaInset(edge: .bottom, spacing: 0) {
                SidebarFooter()
            }
        } detail: {
            PageHost(selection: model.selection)
                .frame(minWidth: 540, maxWidth: .infinity, maxHeight: .infinity)
        }
        .frame(minWidth: 760, minHeight: 520)
        .tint(Theme.accent)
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

    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        ZStack {
            page
                .id(selection)
                .transition(Motion.pageTransition(reduceMotion: reduceMotion))
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
        .background(PageBackdrop())
        .animation(reduceMotion ? Motion.fade : Motion.page, value: selection)
    }

    @ViewBuilder private var page: some View {
        switch selection {
        case .overview: DashboardView()
        case .performance: PerformanceView()
        case .sensors: SensorsView()
        case .batteryPower: BatteryPowerView()
        case .fanControl: FanControlView()
        case .spaceLens:
            ModulePlaceholderView(
                page: .spaceLens,
                summary: String(localized: "扫描所选磁盘或文件夹，用矩形树图展示占用并可逐层查看；删除一律移入废纸篓，系统保护目录只读显示。"))
        case .dailyTools:
            ModulePlaceholderView(
                page: .dailyTools,
                summary: String(
                    localized: "保持唤醒（可定时）、临时隐藏桌面图标、显示或隐藏隐藏文件；每个工具都有到期时间或一键恢复，清晏退出时恢复原状。"))
        case .settings: SettingsView()
        case .help: HelpView()
        }
    }
}

private struct SidebarRows: View {
    let pages: [SidebarPage]
    let selection: SidebarPage
    @State private var hoveredPage: SidebarPage?

    var body: some View {
        ForEach(pages) { page in
            Label {
                Text(page.title).font(.app(.body))
            } icon: {
                Image(systemName: page.symbol)
                    .symbolRenderingMode(.monochrome)
                    .foregroundStyle(.secondary)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .contentShape(Rectangle())
            .background {
                RoundedRectangle(cornerRadius: Theme.controlRadius, style: .continuous)
                    .fill(
                        Color.primary.opacity(
                            selection != page && hoveredPage == page ? 0.055 : 0
                        )
                    )
                    .padding(.horizontal, -8)
                    .animation(Motion.hover, value: hoveredPage == page)
            }
            .onHover { hovered in
                hoveredPage = hovered ? page : nil
            }
            .tag(page)
        }
    }
}

private struct SidebarBrand: View {
    var body: some View {
        HStack(spacing: 10) {
            BrandPaperTile(size: 34)
            VStack(alignment: .leading, spacing: 0) {
                Text("清晏").font(.system(size: 15 + Theme.fontIncrease, weight: .bold))
                Text(verbatim: "Halcyon")
                    .font(.app(.caption))
                    .foregroundStyle(.secondary)
            }
            Spacer(minLength: 0)
        }
        .padding(.horizontal, 18)
        .padding(.top, 4)
        .padding(.bottom, 10)
        .accessibilityElement(children: .combine)
        .accessibilityLabel(Text("清晏 · Halcyon"))
    }
}

/// The brand mark on its paper tile, as at the top of the sidebar.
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

/// Who holds the fans, always in view: a dot and the mode, the detail beneath, and the way back
/// to automatic while 清晏 is controlling.
private struct SidebarFooter: View {
    @EnvironmentObject private var model: AppModel
    @EnvironmentObject private var state: PanelState
    @EnvironmentObject private var draft: FanControlDraft
    @Environment(\.appActions) private var actions

    var body: some View {
        let status = state.status
        VStack(alignment: .leading, spacing: 8) {
            if model.isEnabled(.fanControl) {
                VStack(alignment: .leading, spacing: 8) {
                    HStack(spacing: 8) {
                        Circle()
                            .fill(
                                status.isFanfoldControlling ? Theme.accent : Theme.normalTemperature
                            )
                            .frame(width: 7, height: 7)
                            .accessibilityHidden(true)
                        Text(status.title(presets: draft.presets, curves: state.curves))
                            .font(.app(.callout).weight(.semibold))
                            .foregroundStyle(
                                status.isFanfoldControlling ? Theme.accent : Color.primary
                            )
                            .lineLimit(1)
                    }
                    Text(status.detail(presets: draft.presets, curves: state.curves))
                        .font(.app(.caption))
                        .foregroundStyle(.secondary)
                        .lineLimit(2)
                        .fixedSize(horizontal: false, vertical: true)
                    if status.isFanfoldControlling {
                        Button("切回自动") {
                            Task { await state.select(.automatic, presets: draft.presets) }
                        }
                        .buttonStyle(SoftButtonStyle(tint: Theme.accent))
                        .disabled(state.isBusy)
                        .controlSize(.small)
                    }
                }
                .padding(12)
                .frame(maxWidth: .infinity, alignment: .leading)
                .background(
                    RoundedRectangle(cornerRadius: 12, style: .continuous)
                        .fill(Color.primary.opacity(0.045))
                )
                .motion(Motion.status, value: status, moves: false)
                .accessibilityElement(children: .contain)
            }
            Button {
                actions.quit()
            } label: {
                Label("退出清晏", systemImage: "power")
            }
            .buttonStyle(QuietButtonStyle())
            .foregroundStyle(.secondary)
            .controlSize(.small)
            .padding(.leading, 4)
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 12)
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}
