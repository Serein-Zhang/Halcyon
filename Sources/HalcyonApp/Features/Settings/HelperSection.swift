import HalcyonCore
import HalcyonPlatform
import HalcyonUI
import SwiftUI

/// Install state of the resident helper, with install, update and uninstall.
struct HelperSection: View {
    @EnvironmentObject private var state: PanelState
    @EnvironmentObject private var launchAtLogin: LaunchAtLoginController
    @State private var confirmingUninstall = false

    var body: some View {
        let helper = state.helper
        let busy = state.isBusy || helper == .installing
        let primaryTitle = installTitle(helper)
        let uninstallable = helper == .outdated || helper == .unreachable || helper == .ready
        SettingsCard(
            String(localized: "后台助手"), symbol: "lock.shield",
            note: String(localized: "后台助手以管理员身份运行，只负责切换风扇模式。")
        ) {
            SettingsRow(String(localized: "状态")) {
                HStack(spacing: 8) {
                    if helper == .checking || helper == .installing {
                        ProgressView()
                            .controlSize(.small)
                            .accessibilityHidden(true)
                    }
                    if helper == .checking {
                        Text(statusText(helper))
                            .font(.system(size: 13))
                            .foregroundStyle(DesignTokens.Colors.textSecondary)
                    } else {
                        StatusCapsule(title: statusText(helper), color: statusColor(helper))
                    }
                }
                .animation(DesignTokens.Motion.standard, value: helper)
                .accessibilityElement(children: .ignore)
                .accessibilityLabel("状态")
                .accessibilityValue(statusText(helper))
            }
            if primaryTitle != nil || uninstallable {
                HStack(spacing: 8) {
                    if let primaryTitle {
                        installButton(primaryTitle, prominent: helper != .ready)
                            .disabled(busy)
                    }
                    if helper == .unreachable {
                        Button("打开登录项设置") { launchAtLogin.openLoginItemsSettings() }
                            .buttonStyle(SoftButtonStyle())
                    }
                    Spacer(minLength: 8)
                    if uninstallable {
                        Button("卸载…", role: .destructive) { confirmingUninstall = true }
                            .buttonStyle(SoftButtonStyle(tint: DesignTokens.Colors.statusCritical))
                            .disabled(busy)
                    }
                }
                .padding(.top, 4)
                .padding(.bottom, 14)
            }
            if let message = state.message {
                SettingsMessage(message, tint: DesignTokens.Colors.textSecondary)
            }
        }
        .confirmationDialog("卸载后台助手？", isPresented: $confirmingUninstall) {
            Button("卸载…", role: .destructive) {
                Task { await state.uninstallHelper() }
            }
        } message: {
            Text("风扇会交回系统自动；之后切换到非自动模式需要重新安装并输入密码。")
        }
    }

    /// Installing, updating or repairing is what the card is for; reinstalling a working helper
    /// is not, so it stays secondary.
    @ViewBuilder
    private func installButton(_ title: String, prominent: Bool) -> some View {
        let button = Button(title) { state.installRequest = InstallRequest(mode: state.mode) }
        if prominent {
            button.buttonStyle(PrimaryButtonStyle())
        } else {
            button.buttonStyle(SoftButtonStyle())
        }
    }

    private func statusText(_ helper: HelperAvailability) -> String {
        switch helper {
        case .checking: String(localized: "正在检查…")
        case .notInstalled: String(localized: "未安装")
        case .outdated: String(localized: "需要更新（清晏已更新）")
        case .unreachable: String(localized: "已安装，但无法连接")
        case .ready: String(localized: "已安装，正在运行")
        case .installing: String(localized: "正在安装…")
        }
    }

    private func statusColor(_ helper: HelperAvailability) -> Color {
        switch helper {
        case .checking, .notInstalled: DesignTokens.Colors.textTertiary
        case .outdated: DesignTokens.Colors.statusAttention
        case .unreachable: DesignTokens.Colors.statusCritical
        case .ready: DesignTokens.Colors.textSecondary
        case .installing: DesignTokens.Colors.accent
        }
    }

    private func installTitle(_ helper: HelperAvailability) -> String? {
        switch helper {
        case .notInstalled: String(localized: "安装…")
        case .outdated: String(localized: "更新…")
        case .unreachable, .ready: String(localized: "重新安装…")
        case .checking, .installing: nil
        }
    }
}
