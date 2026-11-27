import HalcyonCore
import HalcyonUI
import SwiftUI

/// Asks once before installing the resident helper; presented by the main window.
struct HelperInstallSheet: View {
    @EnvironmentObject private var state: PanelState
    @EnvironmentObject private var draft: FanControlDraft
    @EnvironmentObject private var launchAtLogin: LaunchAtLoginController
    @State private var openAtLogin = true

    var body: some View {
        let installing = state.helper == .installing
        VStack(alignment: .leading, spacing: 16) {
            Text("安装后台助手")
                .font(.app(.headline))
            VStack(alignment: .leading, spacing: 8) {
                Text("清晏会以管理员身份安装一个后台助手，由它切换风扇模式。安装时输入一次密码，之后开机和切换都不再需要。")
                Text("退出清晏、Mac 睡眠或芯片温度过高时，后台助手会把风扇交回系统自动。")
                Text("随时可以在「设置 › 后台助手」中卸载。")
            }
            .font(.app(.callout))
            .foregroundStyle(.secondary)
            .fixedSize(horizontal: false, vertical: true)
            Toggle("登录时自动打开清晏", isOn: $openAtLogin)
                .disabled(installing)
            HStack(spacing: 10) {
                if installing {
                    ProgressView().controlSize(.small)
                }
                Spacer()
                Button("取消") { state.installRequest = nil }
                    .keyboardShortcut(.cancelAction)
                    .disabled(installing)
                Button("安装…") {
                    if openAtLogin, !launchAtLogin.isEnabled { launchAtLogin.setEnabled(true) }
                    Task { await state.confirmInstall(presets: draft.presets) }
                }
                .keyboardShortcut(.defaultAction)
                .disabled(installing || state.isBusy)
            }
        }
        .padding(20)
        .frame(width: 420)
        .interactiveDismissDisabled(installing)
    }
}
