import HalcyonCore
import HalcyonUI
import SwiftUI

/// Asks once before installing the resident helper; presented by the main window.
struct HelperInstallSheet: View {
    @EnvironmentObject private var state: PanelState
    @EnvironmentObject private var draft: FanControlDraft
    @EnvironmentObject private var launchAtLogin: LaunchAtLoginController
    @State private var openAtLogin = true
    @State private var initialHelper: HelperAvailability?

    private var helper: HelperAvailability { initialHelper ?? state.helper }

    private var title: String {
        switch helper {
        case .outdated: String(localized: "更新后台助手")
        case .unreachable: String(localized: "重新安装后台助手")
        default: String(localized: "安装后台助手")
        }
    }

    private var actionTitle: String {
        switch helper {
        case .outdated: String(localized: "更新…")
        case .unreachable: String(localized: "重新安装…")
        default: String(localized: "安装…")
        }
    }
    var body: some View {
        let installing = state.helper == .installing
        VStack(alignment: .leading, spacing: 0) {
            VStack(alignment: .leading, spacing: 20) {
                HStack(spacing: 14) {
                    Image(systemName: "lock.shield")
                        .font(.system(size: 28, weight: .light))
                        .foregroundStyle(DesignTokens.Colors.textSecondary)
                        .accessibilityHidden(true)
                    Text(title)
                        .font(DesignTokens.TypeSize.pageTitleFont)
                }
                VStack(alignment: .leading, spacing: 14) {
                    if helper == .outdated {
                        point("清晏已更新，后台助手需要随之更新。", symbol: "arrow.triangle.2.circlepath")
                    } else if helper == .unreachable {
                        point("清晏连不上后台助手，重新安装通常可以修复。", symbol: "bolt.horizontal.circle")
                    }
                    point(
                        "只有切换风扇模式需要系统级权限。清晏会安装一个后台助手，首次安装时由 macOS 请求一次管理员授权；日常监测无需授权，之后切换风扇模式也无需重复输入密码。",
                        symbol: "person.badge.key")
                    point(
                        "退出清晏、Mac 睡眠或芯片温度过高时，后台助手会把风扇交回系统自动。",
                        symbol: "arrow.uturn.backward.circle")
                    point("随时可以在「设置 › 后台助手」中卸载。", symbol: "gearshape")
                }
                HStack(spacing: 12) {
                    Text("登录时自动打开清晏")
                        .font(DesignTokens.TypeSize.bodyFont)
                        .accessibilityHidden(true)
                    Spacer(minLength: 8)
                    Toggle("登录时自动打开清晏", isOn: $openAtLogin)
                        .labelsHidden()
                        .toggleStyle(.switch)
                        .controlSize(.small)
                }
                .padding(DesignTokens.Spacing.compactCardPadding)
                .background(
                    DesignTokens.Colors.surface,
                    in: RoundedRectangle(cornerRadius: DesignTokens.Corner.control, style: .continuous))
                .disabled(installing)
            }
            .padding(24)
            HairlineDivider()
            HStack(spacing: 10) {
                if installing {
                    BusyIndicator(size: 14).accessibilityHidden(true)
                    Text("正在安装…")
                        .font(DesignTokens.TypeSize.metadataFont)
                        .foregroundStyle(DesignTokens.Colors.textSecondary)
                }
                Spacer()
                Button("取消") { state.installRequest = nil }
                    .buttonStyle(SoftButtonStyle())
                    .keyboardShortcut(.cancelAction)
                    .disabled(installing)
                Button(actionTitle) {
                    if openAtLogin, !launchAtLogin.isEnabled { launchAtLogin.setEnabled(true) }
                    Task { await state.confirmInstall(presets: draft.presets) }
                }
                .buttonStyle(PrimaryButtonStyle())
                .keyboardShortcut(.defaultAction)
                .disabled(installing || state.isBusy)
            }
            .padding(.horizontal, 24)
            .padding(.vertical, 14)
        }
        .frame(width: 520)
        .foregroundStyle(DesignTokens.Colors.textPrimary)
        .background(DesignTokens.Colors.canvas)
        .tint(DesignTokens.Colors.accent)
        .onAppear { if initialHelper == nil { initialHelper = state.helper } }
        .interactiveDismissDisabled(installing)
    }

    private func point(_ text: LocalizedStringKey, symbol: String) -> some View {
        HStack(alignment: .top, spacing: 12) {
            Image(systemName: symbol)
                .font(DesignTokens.TypeSize.bodyFont.weight(.medium))
                .foregroundStyle(DesignTokens.Colors.textSecondary)
                .frame(width: 22)
                .accessibilityHidden(true)
            Text(text)
                .font(DesignTokens.TypeSize.bodyFont)
                .foregroundStyle(DesignTokens.Colors.textSecondary)
                .lineSpacing(4)
                .fixedSize(horizontal: false, vertical: true)
        }
    }
}
