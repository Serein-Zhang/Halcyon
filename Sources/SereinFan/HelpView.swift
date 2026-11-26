import SwiftUI

struct HelpView: View {
    @EnvironmentObject private var model: AppModel

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: Theme.sectionSpacing) {
                PageHeader(String(localized: "帮助"), subtitle: String(localized: "读数、风扇控制与隐私"))
                VStack(alignment: .leading, spacing: 16) {
                    CardHeader(String(localized: "常见问题"), symbol: "questionmark.circle")
                    DisclosureGroup("温度、热压力与转速分别是什么意思？") {
                        Text("Apple 芯片机型的主温度来自芯片 die 传感器，Intel 机型使用 TC0P；系统热压力由 macOS 单独报告，并不是温度或风扇转速。风扇实际转速与目标转速也可能不同。不可读取的数据以「—」显示。")
                            .faqAnswer()
                    }
                    DisclosureGroup("自动、均衡、强劲、全速和曲线有何区别？") {
                        Text("系统自动由 macOS 调节。均衡、强劲和全速分别按风扇可用范围的 50%、75% 和 100% 计算固定目标；自定义和预设使用指定转速。曲线依据所选温度传感器计算目标，并对变化做平滑和限速。")
                            .faqAnswer()
                    }
                    DisclosureGroup("何时会交回系统自动？") {
                        VStack(alignment: .leading, spacing: 8) {
                            Text("退出折扇、应用连接中断或 Mac 睡眠时，后台助手会尝试交回；睡眠唤醒后，若原连接仍在，会尝试恢复。")
                            Text("助手每秒检查一次。系统热压力为严重、危急或未知，或芯片温度连续 5 次达到 95 °C 时会交回；当所有目标均达到各自最高转速的 95% 以上时，这两项保护不会降低转速。")
                            Text("连续 3 次读不到风扇状态、20 秒内未达到允许的目标误差、稳定后实际转速连续 5 次低于最低转速的 50%，或一分钟内再次被其他软件改动时也会交回。曲线使用的传感器连续 10 秒不可读时会交回。")
                            Text("芯片温度不可读时不能进行温度保护，助手仍检查系统热压力和风扇状态。若无法确认交回，请重启 Mac。")
                        }
                        .faqAnswer()
                    }
                    DisclosureGroup("哪些 Mac 的控制功能处于测试版？") {
                        Text("风扇控制面向具有一至四台风扇的原生 Apple 芯片 Mac。Mac17,9 已在实机验证；其他符合条件的机型为测试版。Intel Mac 和无风扇机型只提供监测。")
                            .faqAnswer()
                    }
                    DisclosureGroup("如何安装或卸载后台助手？") {
                        Text("官网版首次切换到非自动模式时可安装后台助手，安装需要管理员授权；之后可在「设置 › 后台助手」中更新、重新安装或卸载。卸载前会尝试交回系统自动，并再次请求管理员授权。")
                            .faqAnswer()
                    }
                    DisclosureGroup("官网版与 App Store 版有何区别？") {
                        Text("两个版本均可免费监测。App Store 版只提供监测；官网版提供风扇控制与后台助手，首次使用控制时开始 14 天试用，之后需要折扇 Pro。官网版通过 Sparkle 检查更新，App Store 版由 App Store 更新。")
                            .faqAnswer()
                    }
                    DisclosureGroup("如何反馈问题？") {
                        VStack(alignment: .leading, spacing: 8) {
                            Text("请在 GitHub Issues 描述机型、系统版本和复现步骤。请勿公开许可证或其他敏感信息。")
                            Link("打开 GitHub Issues", destination: URL(string: "https://github.com/Serein-Zhang/SereinFan/issues")!)
                        }
                        .faqAnswer()
                    }
                }
                .padding(20)
                .frame(maxWidth: .infinity, alignment: .leading)
                .instrumentCard()
                Button("重新查看首次启动引导…") { model.showOnboarding = true }
                    .buttonStyle(.bordered)
            }
            .padding(Theme.pagePadding)
        }
    }
}

private extension View {
    func faqAnswer() -> some View {
        self.font(.callout)
            .foregroundStyle(.secondary)
            .fixedSize(horizontal: false, vertical: true)
            .padding(.top, 8)
    }
}

/// The in-app copy mirrors PRIVACY.md; links are opened only on explicit user action.
struct PrivacyDetailsView: View {
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            Text("隐私说明").font(.title2.weight(.semibold))
            ScrollView {
                VStack(alignment: .leading, spacing: 14) {
                    Text("折扇不收集或上传硬件读数、许可证或个人资料，不包含分析或广告跟踪。")
                    Text("本地保存")
                        .font(.headline)
                    Text("温度单位、采样与历史长度、图表范围、菜单栏显示、快捷键、传感器收藏和提醒、引导状态、窗口位置，以及风扇模式、预设、曲线和自动规则保存在本机偏好设置中。官网版的更新检查选择也保存在偏好设置中；登录启动状态由 macOS 管理。")
                    Text("官网版的离线许可证文本（可能包含持有人姓名和邮箱）及试用记录保存在本机钥匙串。诊断和错误可能写入本机系统日志。")
                    Text("采样历史通常只在内存中，退出后清除；配置小组件共享容器后，应用会在本机保存最近的温度、风扇、功耗、模式摘要和短期温度历史。仅在你主动导出时，CSV 才写入你选择的位置。")
                    Text("联网")
                        .font(.headline)
                    #if APP_STORE
                    Text("App Store 版由 App Store 管理更新。点击官网或反馈链接会在浏览器中打开相应网站。")
                    #else
                    Text("官网版仅通过 Sparkle 自动或手动检查更新时访问 GitHub 发布地址及其重定向的下载地址；可在设置中关闭自动检查。网络服务会收到连接所需的信息，例如 IP 地址和请求头。点击官网或反馈链接会在浏览器中打开相应网站。")
                    #endif
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .fixedSize(horizontal: false, vertical: true)
            }
            HStack {
                Spacer()
                Button("完成") { dismiss() }.keyboardShortcut(.defaultAction)
            }
        }
        .padding(24)
        .frame(width: 560, height: 480)
    }
}
