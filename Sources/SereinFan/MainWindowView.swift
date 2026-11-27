import Brand
import MistCore
import SwiftUI

struct MainWindowView: View {
    @EnvironmentObject private var model: AppModel
    @EnvironmentObject private var state: PanelState
    @EnvironmentObject private var draft: FanControlDraft
    @EnvironmentObject private var launchAtLogin: LaunchAtLoginController
    @AppStorage("halcyon.onboarding.completed.v1") private var onboardingCompleted = false

    var body: some View {
        NavigationSplitView {
            List(
                selection: Binding<SidebarPage?>(
                    get: { model.selection },
                    set: { if let page = $0 { model.selection = page } })
            ) {
                ForEach(SidebarPage.allCases) { page in
                    Label {
                        Text(page.title).font(.app(.body))
                    } icon: {
                        Image(systemName: page.symbol)
                            .symbolRenderingMode(.monochrome)
                            .foregroundStyle(.secondary)
                    }
                    .tag(page)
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
        .tint(.accentColor)
        .environment(\.surfaceIsActive, model.mainWindowVisible)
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
        .animation(reduceMotion ? Motion.fade : Motion.page, value: selection)
    }

    @ViewBuilder private var page: some View {
        switch selection {
        case .overview: DashboardView()
        case .sensors: SensorsView()
        case .power: PowerView()
        case .system: SystemView()
        case .fanControl: FanControlView()
        case .settings: SettingsView()
        case .help: HelpView()
        }
    }
}

private struct SidebarBrand: View {
    var body: some View {
        HStack(spacing: 10) {
            BrandGlyph()
                .foregroundStyle(Color(cgColor: BrandMark.ink))
                .frame(width: 24, height: 15)
                .frame(width: 36, height: 36)
                .background(Color(cgColor: BrandMark.paper), in: RoundedRectangle(cornerRadius: 8))
                .accessibilityHidden(true)
            Text("清晏 · Halcyon").font(.app(.headline))
            Spacer(minLength: 0)
        }
        .padding(.horizontal, 18)
        .padding(.top, 4)
        .padding(.bottom, 8)
        .accessibilityElement(children: .combine)
    }
}

private struct SidebarFooter: View {
    @EnvironmentObject private var state: PanelState
    @EnvironmentObject private var draft: FanControlDraft
    @Environment(\.appActions) private var actions

    var body: some View {
        let status = state.status
        VStack(alignment: .leading, spacing: 10) {
            VStack(alignment: .leading, spacing: 1) {
                Text(status.title(presets: draft.presets, curves: state.curves))
                    .font(.app(.callout).weight(.medium))
                    .foregroundStyle(
                        status.isFanfoldControlling ? Color.accentColor : Color.secondary)
                Text(status.detail(presets: draft.presets, curves: state.curves))
                    .font(.app(.caption))
                    .foregroundStyle(.secondary)
                    .lineLimit(2)
            }
            .motion(Motion.status, value: status, moves: false)
            .accessibilityElement(children: .combine)
            if status.isFanfoldControlling {
                Button("切回自动") {
                    Task { await state.select(.automatic, presets: draft.presets) }
                }
                .buttonStyle(QuietButtonStyle())
                .disabled(state.isBusy)
                .controlSize(.small)
            }
            Button {
                actions.quit()
            } label: {
                Label("退出清晏", systemImage: "power")
            }
            .buttonStyle(QuietButtonStyle())
            .foregroundStyle(.secondary)
            .controlSize(.small)
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 12)
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}
