import HalcyonCore
import HalcyonUI
import SwiftUI

/// Asks once before installing the resident helper; presented by the main window.
struct HelperInstallSheet: View {
    @EnvironmentObject private var state: PanelState
    @EnvironmentObject private var draft: FanControlDraft
    @EnvironmentObject private var launchAtLogin: LaunchAtLoginController
    @State private var openAtLogin = true

    private let tint = SidebarPage.fanControl.tint

    var body: some View {
        let installing = state.helper == .installing
        VStack(alignment: .leading, spacing: 0) {
            VStack(alignment: .leading, spacing: 20) {
                HStack(spacing: 14) {
                    IconTile("lock.shield.fill", tint: tint, size: 44)
                    Text("安装后台助手")
                        .font(.app(.title2).weight(.semibold))
                        .accessibilityAddTraits(.isHeader)
                }
                VStack(alignment: .leading, spacing: 14) {
                    point(
                        "清晏会以管理员身份安装一个后台助手，由它切换风扇模式。安装时输入一次密码，之后开机和切换都不再需要。",
                        symbol: "person.badge.key")
                    point(
                        "退出清晏、Mac 睡眠或芯片温度过高时，后台助手会把风扇交回系统自动。",
                        symbol: "arrow.uturn.backward.circle")
                    point("随时可以在「设置 › 后台助手」中卸载。", symbol: "gearshape")
                }
                HStack(spacing: 12) {
                    Text("登录时自动打开清晏")
                        .font(.app(.body))
                        .accessibilityHidden(true)
                    Spacer(minLength: 8)
                    Toggle("登录时自动打开清晏", isOn: $openAtLogin)
                        .labelsHidden()
                        .toggleStyle(.switch)
                        .controlSize(.small)
                }
                .padding(.horizontal, 14)
                .padding(.vertical, 10)
                .background(
                    RoundedRectangle(cornerRadius: 10, style: .continuous)
                        .fill(Color.primary.opacity(0.045))
                )
                .disabled(installing)
            }
            .padding(24)
            Divider()
            HStack(spacing: 10) {
                if installing {
                    ProgressView().controlSize(.small)
                    Text("正在安装…")
                        .font(.app(.caption))
                        .foregroundStyle(.secondary)
                }
                Spacer()
                Button("取消") { state.installRequest = nil }
                    .buttonStyle(SoftButtonStyle())
                    .keyboardShortcut(.cancelAction)
                    .disabled(installing)
                Button("安装…") {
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
        .frame(width: 460)
        .interactiveDismissDisabled(installing)
    }

    private func point(_ text: LocalizedStringKey, symbol: String) -> some View {
        HStack(alignment: .top, spacing: 12) {
            Image(systemName: symbol)
                .font(.system(size: 13 + Theme.fontIncrease, weight: .medium))
                .foregroundStyle(tint)
                .frame(width: 22)
                .accessibilityHidden(true)
            Text(text)
                .font(.app(.callout))
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
        }
    }
}
