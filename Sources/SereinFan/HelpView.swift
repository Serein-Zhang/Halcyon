import HalcyonUI
import SwiftUI

struct HelpView: View {
    @EnvironmentObject private var model: AppModel
    @State private var showingPrivacy = false

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: Theme.sectionSpacing) {
                PageHeader(
                    String(localized: "帮助"), subtitle: String(localized: "读数、风扇控制与隐私"),
                    symbol: SidebarPage.help.symbol, tint: SidebarPage.help.tint)
                // Side by side while both fit on one line each; stacked in a narrow window.
                ViewThatFits(in: .horizontal) {
                    HStack(alignment: .top, spacing: Theme.gridSpacing) {
                        onboardingShortcut
                        privacyShortcut
                    }
                    .fixedSize(horizontal: false, vertical: true)
                    VStack(spacing: Theme.gridSpacing) {
                        onboardingShortcut
                        privacyShortcut
                    }
                }
                questions
            }
            .padding(Theme.pagePadding)
        }
        .sheet(isPresented: $showingPrivacy) {
            PrivacyDetailsView()
        }
    }

    private var onboardingShortcut: some View {
        HelpShortcut(
            title: String(localized: "重新查看首次启动引导…"),
            detail: String(localized: "四个简短步骤：读数、风扇控制、菜单栏与隐私")
        ) {
            BrandPaperTile(size: 36)
        } action: {
            model.showOnboarding = true
        }
    }

    private var privacyShortcut: some View {
        HelpShortcut(
            title: String(localized: "隐私说明…"),
            detail: String(localized: "本机保存的内容，以及清晏何时联网")
        ) {
            IconTile("hand.raised.fill", tint: Theme.ink, size: 36)
        } action: {
            showingPrivacy = true
        }
    }

    private var questions: some View {
        let fan = SidebarPage.fanControl.tint
        return VStack(alignment: .leading, spacing: 0) {
            CardHeader(String(localized: "常见问题"), symbol: "questionmark.bubble")
                .padding(.bottom, 6)
            DisclosureGroup {
                Text("Apple 芯片机型的主温度来自芯片 die 传感器，Intel 机型使用 TC0P；系统热压力由 macOS 单独报告，并不是温度或风扇转速。风扇实际转速与目标转速也可能不同。不可读取的数据以「—」显示。")
                    .faqAnswer()
            } label: {
                question(
                    "温度、热压力与转速分别是什么意思？", symbol: "thermometer.medium",
                    tint: SidebarPage.sensors.tint)
            }
            SettingsDivider(inset: FAQLayout.textInset)
            DisclosureGroup {
                Text("系统自动由 macOS 调节。均衡、强劲和全速分别按风扇可用范围的 50%、75% 和 100% 计算固定目标；自定义和预设使用指定转速。曲线依据所选温度传感器计算目标，并对变化做平滑和限速。")
                    .faqAnswer()
            } label: {
                question("自动、均衡、强劲、全速和曲线有何区别？", symbol: "fanblades", tint: fan)
            }
            SettingsDivider(inset: FAQLayout.textInset)
            DisclosureGroup {
                VStack(alignment: .leading, spacing: 8) {
                    Text("退出清晏、应用连接中断或 Mac 睡眠时，后台助手会尝试交回；睡眠唤醒后，若原连接仍在，会尝试恢复。")
                    Text("助手每秒检查一次。系统热压力为严重、危急或未知，或芯片温度连续 5 次达到 95 °C 时会交回；当所有目标均达到各自最高转速的 95% 以上时，这两项保护不会降低转速。")
                    Text("连续 3 次读不到风扇状态、20 秒内未达到允许的目标误差、稳定后实际转速连续 5 次低于最低转速的 50%，或一分钟内再次被其他软件改动时也会交回。曲线使用的传感器连续 10 秒不可读时会交回。")
                    Text("芯片温度不可读时不能进行温度保护，助手仍检查系统热压力和风扇状态。若无法确认交回，请重启 Mac。")
                }
                .faqAnswer()
            } label: {
                question("何时会交回系统自动？", symbol: "arrow.uturn.backward", tint: fan)
            }
            SettingsDivider(inset: FAQLayout.textInset)
            DisclosureGroup {
                Text("风扇控制面向具有一至四台风扇的原生 Apple 芯片 Mac。Mac17,9 已在实机验证；其他符合条件的机型为测试版。Intel Mac 和无风扇机型只提供监测。")
                    .faqAnswer()
            } label: {
                question("哪些 Mac 的控制功能处于测试版？", symbol: "laptopcomputer", tint: fan)
            }
            SettingsDivider(inset: FAQLayout.textInset)
            DisclosureGroup {
                Text("首次切换到非自动模式时可安装后台助手，安装需要管理员授权；之后可在「设置 › 后台助手」中更新、重新安装或卸载。卸载前会尝试交回系统自动，并再次请求管理员授权。")
                    .faqAnswer()
            } label: {
                question("如何安装或卸载后台助手？", symbol: "lock.shield", tint: fan)
            }
            SettingsDivider(inset: FAQLayout.textInset)
            DisclosureGroup {
                Text("监测免费；首次使用风扇控制时开始 14 天试用，之后需要清晏 Pro。清晏通过 Sparkle 检查更新。")
                    .faqAnswer()
            } label: {
                question("风扇控制如何收费？", symbol: "key", tint: Theme.accent)
            }
            SettingsDivider(inset: FAQLayout.textInset)
            DisclosureGroup {
                VStack(alignment: .leading, spacing: 10) {
                    Text("请在 GitHub Issues 描述机型、系统版本和复现步骤。请勿公开许可证或其他敏感信息。")
                    Link(destination: URL(string: "https://github.com/Serein-Zhang/Halcyon/issues")!) {
                        HStack(spacing: 4) {
                            Text("打开 GitHub Issues")
                            Image(systemName: "arrow.up.right")
                                .font(.system(size: 10 + Theme.fontIncrease, weight: .semibold))
                                .accessibilityHidden(true)
                        }
                    }
                    .buttonStyle(QuietButtonStyle(isLink: true))
                }
                .faqAnswer()
            } label: {
                question(
                    "如何反馈问题？", symbol: "bubble.left.and.exclamationmark.bubble.right",
                    tint: Theme.ink)
            }
        }
        .disclosureGroupStyle(FAQDisclosureStyle())
        .padding(Theme.cardPadding)
        .frame(maxWidth: .infinity, alignment: .leading)
        .instrumentCard()
    }

    private func question(_ text: LocalizedStringKey, symbol: String, tint: Color) -> some View {
        HStack(spacing: FAQLayout.badgeSpacing) {
            SymbolBadge(symbol, tint: tint, size: FAQLayout.badgeSize)
            Text(text)
                .font(.app(.body))
                .multilineTextAlignment(.leading)
                .fixedSize(horizontal: false, vertical: true)
        }
    }
}

private enum FAQLayout {
    static let badgeSize: CGFloat = 26
    static let badgeSpacing: CGFloat = 12
    /// Answers and dividers line up with the question text, past the badge.
    static let textInset = badgeSize + badgeSpacing
}

private extension View {
    func faqAnswer() -> some View {
        self.font(.app(.callout))
            .foregroundStyle(.secondary)
            .fixedSize(horizontal: false, vertical: true)
    }
}

/// A question row the whole width of the card: it lights up under the pointer, its chevron turns
/// as the answer opens beneath the question text.
private struct FAQDisclosureStyle: DisclosureGroupStyle {
    func makeBody(configuration: Configuration) -> some View {
        FAQDisclosure(configuration: configuration)
    }
}

private struct FAQDisclosure: View {
    let configuration: DisclosureGroupStyleConfiguration

    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        let expanded = configuration.isExpanded
        VStack(alignment: .leading, spacing: 0) {
            Button {
                withAnimation(reduceMotion ? Motion.fade : Motion.disclosure) {
                    configuration.isExpanded.toggle()
                }
            } label: {
                HStack(spacing: 12) {
                    configuration.label
                    Spacer(minLength: 8)
                    Image(systemName: "chevron.right")
                        .font(.system(size: 11 + Theme.fontIncrease, weight: .semibold))
                        .foregroundStyle(expanded ? Color.secondary : Theme.faint)
                        .rotationEffect(.degrees(expanded ? 90 : 0))
                        .accessibilityHidden(true)
                }
                .padding(.vertical, 10)
                .contentShape(Rectangle())
            }
            .buttonStyle(
                RowButtonStyle(
                    highlightInsets: EdgeInsets(top: 0, leading: -8, bottom: 0, trailing: -8)))
            .accessibilityValue(expanded ? String(localized: "已展开") : String(localized: "已收起"))
            if expanded {
                configuration.content
                    .padding(.leading, FAQLayout.textInset)
                    .padding(.trailing, 28)
                    .padding(.bottom, 14)
                    .transition(
                        reduceMotion ? .opacity : .opacity.combined(with: .offset(y: -4)))
            }
        }
    }
}

/// A help action that opens something: a whole card that rises under the pointer.
private struct HelpShortcut<Icon: View>: View {
    let title: String
    let detail: String
    let icon: Icon
    let action: () -> Void

    init(
        title: String, detail: String, @ViewBuilder icon: () -> Icon,
        action: @escaping () -> Void
    ) {
        self.title = title
        self.detail = detail
        self.icon = icon()
        self.action = action
    }

    var body: some View {
        Button(action: action) {
            HStack(spacing: 14) {
                icon
                VStack(alignment: .leading, spacing: 3) {
                    Text(title)
                        .font(.app(.callout).weight(.semibold))
                        .foregroundStyle(.primary)
                    Text(detail)
                        .font(.app(.caption))
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
                Spacer(minLength: 8)
                Image(systemName: "chevron.right")
                    .font(.system(size: 11 + Theme.fontIncrease, weight: .semibold))
                    .foregroundStyle(Theme.faint)
                    .accessibilityHidden(true)
            }
            .padding(16)
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .leading)
            .contentShape(Rectangle())
        }
        .buttonStyle(CardButtonStyle())
        .accessibilityLabel(Text(title))
        .accessibilityHint(Text(detail))
    }
}

/// The in-app copy mirrors PRIVACY.md; links are opened only on explicit user action.
struct PrivacyDetailsView: View {
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: 14) {
                IconTile("hand.raised.fill", tint: Theme.ink, size: 36)
                Text("隐私说明")
                    .font(.app(.title2).weight(.semibold))
                    .accessibilityAddTraits(.isHeader)
            }
            .padding(.horizontal, 24)
            .padding(.top, 24)
            .padding(.bottom, 16)
            ScrollView {
                VStack(alignment: .leading, spacing: 18) {
                    Text("清晏不收集或上传硬件读数、许可证或个人资料，不包含分析或广告跟踪。")
                        .font(.app(.body).weight(.medium))
                    VStack(alignment: .leading, spacing: 8) {
                        Label {
                            Text("本地保存")
                        } icon: {
                            Image(systemName: "internaldrive").foregroundStyle(Theme.ink)
                        }
                        .font(.app(.headline))
                        .accessibilityAddTraits(.isHeader)
                        Group {
                            Text("温度单位、采样与历史长度、图表范围、菜单栏显示、快捷键、传感器收藏和提醒、引导状态、窗口位置，以及风扇模式、预设、曲线和自动规则保存在本机偏好设置中。更新检查选择也保存在偏好设置中；登录启动状态由 macOS 管理。")
                            Text("清晏的离线许可证文本（可能包含持有人姓名和邮箱）及试用记录保存在本机钥匙串。诊断和错误可能写入本机系统日志。")
                            Text("采样历史通常只在内存中，退出后清除；配置小组件共享容器后，应用会在本机保存最近的温度、风扇、功耗、模式摘要和短期温度历史。仅在你主动导出时，CSV 才写入你选择的位置。")
                        }
                        .font(.app(.callout))
                        .foregroundStyle(.secondary)
                    }
                    VStack(alignment: .leading, spacing: 8) {
                        Label {
                            Text("联网")
                        } icon: {
                            Image(systemName: "network").foregroundStyle(Theme.ink)
                        }
                        .font(.app(.headline))
                        .accessibilityAddTraits(.isHeader)
                        Text("清晏仅通过 Sparkle 自动或手动检查更新时访问 GitHub 发布地址及其重定向的下载地址；可在设置中关闭自动检查。网络服务会收到连接所需的信息，例如 IP 地址和请求头。点击官网或反馈链接会在浏览器中打开相应网站。")
                            .font(.app(.callout))
                            .foregroundStyle(.secondary)
                    }
                }
                .padding(.horizontal, 24)
                .padding(.bottom, 20)
                .frame(maxWidth: .infinity, alignment: .leading)
                .fixedSize(horizontal: false, vertical: true)
            }
            Divider()
            HStack {
                Spacer()
                Button("完成") { dismiss() }
                    .buttonStyle(PrimaryButtonStyle())
                    .keyboardShortcut(.defaultAction)
            }
            .padding(.horizontal, 24)
            .padding(.vertical, 14)
        }
        .frame(width: 560, height: 480)
    }
}
