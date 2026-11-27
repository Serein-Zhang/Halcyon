import HalcyonCore
import HalcyonUI
import SwiftUI

struct OnboardingView: View {
    let finish: () -> Void

    @EnvironmentObject private var launchAtLogin: LaunchAtLoginController
    @State private var step = 0

    var body: some View {
        VStack(alignment: .leading, spacing: 22) {
            HStack {
                BrandGlyph().frame(width: 42, height: 27).accessibilityHidden(true)
                Text("清晏 · Halcyon").font(.app(.headline))
                Spacer()
                Text("第 \(step + 1) 步，共 4 步")
                    .font(.app(.caption)).foregroundStyle(.secondary)
            }
            ProgressView(value: Double(step + 1), total: 4)
                .tint(.accentColor)
                .accessibilityLabel("引导进度")
            ScrollView {
                content.frame(maxWidth: .infinity, alignment: .topLeading)
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
            HStack {
                Button("跳过引导", action: finish)
                    .buttonStyle(.borderless)
                Spacer()
                if step > 0 {
                    Button("上一步") { step -= 1 }
                }
                if step < 3 {
                    Button("继续") { step += 1 }
                        .buttonStyle(.borderedProminent)
                } else {
                    Button("开始使用", action: finish)
                        .buttonStyle(.borderedProminent)
                }
            }
        }
        .padding(28)
        .frame(width: 644, height: 472)
        .onAppear { launchAtLogin.refresh() }
    }

    @ViewBuilder private var content: some View {
        VStack(alignment: .leading, spacing: 14) {
            switch step {
            case 0:
                Text("欢迎使用清晏")
                    .font(.app(.title2).weight(.semibold))
                Text("在一个地方查看温度、风扇、功耗与系统状态。无法读取的数据会显示为「—」，不会假装是零。")
                Text("应用内历史曲线保存在本机内存中；退出后清除。配置小组件共享容器时会保留少量最近读数。")
                    .foregroundStyle(.secondary)
            case 1:
                Text("风扇控制")
                    .font(.app(.title2).weight(.semibold))
                Text("清晏可在支持的 Apple 芯片 Mac 上切换风扇模式；首次安装后台助手时需要管理员授权。")
                Text("监测永久免费。首次使用风扇控制时开始 14 天试用，试用结束后需要清晏 Pro 许可证。")
                Text("除 Mac17,9 外的机型为测试版；后台助手会在异常情况下尝试交回系统自动控制。")
                    .foregroundStyle(.secondary)
            case 2:
                Text("菜单栏与登录启动")
                    .font(.app(.title2).weight(.semibold))
                Text("清晏可在菜单栏显示读数；显示项目和快捷键可在设置中调整。")
                Toggle(
                    "登录时自动打开清晏",
                    isOn: Binding(
                        get: { launchAtLogin.isEnabled },
                        set: { launchAtLogin.setEnabled($0) }))
                Text(launchAtLogin.statusText)
                    .font(.app(.caption)).foregroundStyle(.secondary)
                if launchAtLogin.status == .requiresApproval {
                    Button("打开登录项设置…") { launchAtLogin.openLoginItemsSettings() }
                }
                if let message = launchAtLogin.errorMessage {
                    Text(message).font(.app(.caption)).foregroundStyle(Theme.alarm)
                }
            default:
                Text("隐私")
                    .font(.app(.title2).weight(.semibold))
                Text("清晏不收集或上传你的硬件读数、许可证或个人数据。")
                Text("清晏检查更新时会访问 GitHub 发布地址；网络服务可看到请求所需的连接信息。可在设置中关闭自动检查。")
                    .foregroundStyle(.secondary)
                Text("你可以在「设置 › 关于 › 隐私说明」中查看本地存储与联网的完整说明。")
                    .foregroundStyle(.secondary)
            }
        }
        .fixedSize(horizontal: false, vertical: true)
    }
}
