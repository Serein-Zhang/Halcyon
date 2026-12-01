import HalcyonUI
import SwiftUI

struct HelpView: View {
    @EnvironmentObject private var model: AppModel
    @State private var showingPrivacy = false
    @State private var firstQuestionExpanded = true

    var body: some View {
        ScrollView {
            PageScaffold(
                title: String(localized: "帮助"),
                subtitle: String(localized: "读数、风扇控制与隐私")
            ) {
                VStack(alignment: .leading, spacing: DesignTokens.Spacing.sectionGap) {
                    VStack(spacing: DesignTokens.Spacing.x1) {
                        onboardingShortcut
                        privacyShortcut
                    }
                    HairlineDivider()
                    questions
                }
                .frame(maxWidth: DesignTokens.Layout.formMaxWidth, alignment: .leading)
            }
        }
        .background(DesignTokens.Colors.canvas)
        .tint(DesignTokens.Colors.accent)
        .sheet(isPresented: $showingPrivacy) {
            PrivacyDetailsView()
        }
    }

    private var onboardingShortcut: some View {
        HelpShortcut(
            title: String(localized: "重新查看首次启动引导…"),
            detail: String(localized: "四个简短步骤：读数、风扇控制、菜单栏与隐私"),
            symbol: "sparkles"
        ) {
            model.showOnboarding = true
        }
    }

    private var privacyShortcut: some View {
        HelpShortcut(
            title: String(localized: "隐私说明…"),
            detail: String(localized: "本机保存的内容，以及清晏何时联网"),
            symbol: "hand.raised"
        ) {
            showingPrivacy = true
        }
    }

    private var questions: some View {
        VStack(alignment: .leading, spacing: 0) {
            Text("常见问题")
                .font(DesignTokens.TypeSize.cardTitleFont)
                .foregroundStyle(DesignTokens.Colors.textSecondary)
                .accessibilityAddTraits(.isHeader)
                .padding(.bottom, DesignTokens.Spacing.x3)
            DisclosureGroup(isExpanded: $firstQuestionExpanded) {
                VStack(alignment: .leading, spacing: DesignTokens.Spacing.x2) {
                    Text("Apple 芯片机型的主温度来自芯片 die 传感器，Intel 机型使用 TC0P；系统热压力由 macOS 单独报告，并不是温度或风扇转速。风扇实际转速与目标转速也可能不同。")
                    Text("不可读取的数据以「—」显示。")
                }
                .faqAnswer()
            } label: {
                question("温度、热压力与转速分别是什么意思？", index: "01")
            }
            HairlineDivider().padding(.leading, FAQLayout.textInset)
            DisclosureGroup {
                Text("系统自动由 macOS 调节。均衡、强劲和全速分别按风扇可用范围的 50%、75% 和 100% 计算固定目标；自定义和预设使用指定转速。曲线依据所选温度传感器计算目标，并对变化做平滑和限速。")
                    .faqAnswer()
            } label: {
                question("自动、均衡、强劲、全速和曲线有何区别？", index: "02")
            }
            HairlineDivider().padding(.leading, FAQLayout.textInset)
            DisclosureGroup {
                VStack(alignment: .leading, spacing: 8) {
                    Text("退出清晏、应用连接中断或 Mac 睡眠时，后台助手会尝试交回；睡眠唤醒后，若原连接仍在，会尝试恢复。")
                    Text("助手每秒检查一次。系统热压力为严重、危急或未知，或芯片温度连续 5 次达到 95 °C 时会交回；当所有目标均达到各自最高转速的 95% 以上时，这两项保护不会降低转速。")
                    Text("连续 3 次读不到风扇状态、20 秒内未达到允许的目标误差、稳定后实际转速连续 5 次低于最低转速的 50%，或一分钟内再次被其他软件改动时也会交回。曲线使用的传感器连续 10 秒不可读时会交回。")
                    Text("芯片温度不可读时不能进行温度保护，助手仍检查系统热压力和风扇状态。若无法确认交回，请重启 Mac。")
                }
                .faqAnswer()
            } label: {
                question("何时会交回系统自动？", index: "03")
            }
            HairlineDivider().padding(.leading, FAQLayout.textInset)
            DisclosureGroup {
                Text("风扇控制面向具有一至四台风扇的原生 Apple 芯片 Mac。Mac17,9 已在实机验证；其他符合条件的机型为测试版。Intel Mac 和无风扇机型只提供监测。")
                    .faqAnswer()
            } label: {
                question("哪些 Mac 的控制功能处于测试版？", index: "04")
            }
            HairlineDivider().padding(.leading, FAQLayout.textInset)
            DisclosureGroup {
                Text("首次切换到非自动模式时可安装后台助手，安装需要管理员授权；之后可在「设置 › 后台助手」中更新、重新安装或卸载。卸载前会尝试交回系统自动，并再次请求管理员授权。")
                    .faqAnswer()
            } label: {
                question("如何安装或卸载后台助手？", index: "05")
            }
            HairlineDivider().padding(.leading, FAQLayout.textInset)
            DisclosureGroup {
                Text("监测免费；首次使用风扇控制时开始 14 天试用，之后需要清晏 Pro。清晏通过 Sparkle 检查更新。")
                    .faqAnswer()
            } label: {
                question("风扇控制如何收费？", index: "06")
            }
            HairlineDivider().padding(.leading, FAQLayout.textInset)
            DisclosureGroup {
                VStack(alignment: .leading, spacing: 10) {
                    Text("请在 GitHub Issues 描述机型、系统版本和复现步骤。请勿公开许可证或其他敏感信息。")
                    Link(destination: URL(string: "https://github.com/Serein-Zhang/Halcyon/issues")!) {
                        HStack(spacing: 4) {
                            Text("打开 GitHub Issues")
                            Image(systemName: "arrow.up.right")
                                .font(DesignTokens.TypeSize.metadataFont)
                                .accessibilityHidden(true)
                        }
                    }
                    .buttonStyle(QuietButtonStyle(isLink: true))
                }
                .faqAnswer()
            } label: {
                question("如何反馈问题？", index: "07")
            }
        }
        .disclosureGroupStyle(FAQDisclosureStyle())
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private func question(_ text: LocalizedStringKey, index: String) -> some View {
        HStack(spacing: FAQLayout.indexSpacing) {
            Text(verbatim: index)
                .font(DesignTokens.TypeSize.metadataFont.monospacedDigit())
                .foregroundStyle(DesignTokens.Colors.textTertiary)
                .frame(width: FAQLayout.indexWidth, alignment: .leading)
                .accessibilityHidden(true)
            Text(text)
                .font(DesignTokens.TypeSize.bodyFont.weight(.medium))
                .foregroundStyle(DesignTokens.Colors.textPrimary)
                .multilineTextAlignment(.leading)
                .fixedSize(horizontal: false, vertical: true)
        }
    }
}

private enum FAQLayout {
    static let indexWidth: CGFloat = 24
    static let indexSpacing: CGFloat = 12
    /// Answers and dividers align with the question text.
    static let textInset = indexWidth + indexSpacing
}

private extension View {
    func faqAnswer() -> some View {
        self.font(DesignTokens.TypeSize.bodyFont)
            .foregroundStyle(DesignTokens.Colors.textSecondary)
            .lineSpacing(5)
            .textSelection(.enabled)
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
                withAnimation(DesignTokens.Motion.animation(for: .standard, reduceMotion: reduceMotion)) {
                    configuration.isExpanded.toggle()
                }
            } label: {
                HStack(spacing: 12) {
                    configuration.label
                    Spacer(minLength: 8)
                    Image(systemName: reduceMotion && expanded ? "chevron.down" : "chevron.right")
                        .font(DesignTokens.TypeSize.metadataFont)
                        .foregroundStyle(DesignTokens.Colors.textTertiary)
                        .rotationEffect(.degrees(reduceMotion ? 0 : expanded ? 90 : 0))
                        .accessibilityHidden(true)
                }
                .padding(.vertical, DesignTokens.Spacing.x2)
                .frame(minHeight: 44)
                .contentShape(Rectangle())
            }
            .buttonStyle(SidebarRowButtonStyle())
            .padding(.horizontal, -DesignTokens.Spacing.x3)
            .accessibilityValue(expanded ? String(localized: "已展开") : String(localized: "已收起"))
            if expanded {
                configuration.content
                    .padding(.leading, FAQLayout.textInset)
                    .padding(.trailing, 28)
                    .padding(.bottom, DesignTokens.Spacing.x4)
                    .transition(.opacity)
            }
        }
    }
}

/// Quiet document links; the row surface appears only during interaction.
private struct HelpShortcut: View {
    let title: String
    let detail: String
    let symbol: String
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            HStack(spacing: DesignTokens.Spacing.x3) {
                Image(systemName: symbol)
                    .font(.system(size: 18, weight: .medium))
                    .foregroundStyle(DesignTokens.Colors.accent)
                    .frame(width: 28)
                    .accessibilityHidden(true)
                VStack(alignment: .leading, spacing: DesignTokens.Spacing.x1) {
                    Text(title)
                        .font(DesignTokens.TypeSize.cardTitleFont)
                        .foregroundStyle(DesignTokens.Colors.textPrimary)
                        .fixedSize(horizontal: false, vertical: true)
                    Text(detail)
                        .font(DesignTokens.TypeSize.bodyFont)
                        .foregroundStyle(DesignTokens.Colors.textSecondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
                Spacer(minLength: DesignTokens.Spacing.x2)
                Image(systemName: "chevron.right")
                    .font(DesignTokens.TypeSize.metadataFont)
                    .foregroundStyle(DesignTokens.Colors.textTertiary)
                    .accessibilityHidden(true)
            }
            .padding(.vertical, DesignTokens.Spacing.x2)
        }
        .buttonStyle(SidebarRowButtonStyle())
        .padding(.horizontal, -DesignTokens.Spacing.x3)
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
                Image(systemName: "hand.raised")
                    .font(.system(size: 22, weight: .medium))
                    .foregroundStyle(DesignTokens.Colors.textSecondary)
                    .accessibilityHidden(true)
                Text("隐私说明")
                    .font(DesignTokens.TypeSize.pageTitleFont)
                    .accessibilityAddTraits(.isHeader)
            }
            .padding(.horizontal, 24)
            .padding(.top, 24)
            .padding(.bottom, 16)
            ScrollView {
                VStack(alignment: .leading, spacing: 18) {
                    Text("清晏不收集或上传硬件读数、许可证或个人资料，不包含分析或广告跟踪。")
                        .font(DesignTokens.TypeSize.bodyFont.weight(.medium))
                    VStack(alignment: .leading, spacing: 8) {
                        Label {
                            Text("本地保存")
                        } icon: {
                            Image(systemName: "internaldrive").foregroundStyle(DesignTokens.Colors.textSecondary)
                        }
                        .font(DesignTokens.TypeSize.cardTitleFont)
                        .accessibilityAddTraits(.isHeader)
                        Group {
                            Text("温度单位、采样与历史长度、图表范围、菜单栏显示、快捷键、传感器收藏和提醒、引导状态、窗口位置，以及风扇模式、预设、曲线和自动规则保存在本机偏好设置中。更新检查选择也保存在偏好设置中；登录启动状态由 macOS 管理。")
                            Text("清晏的离线许可证文本（可能包含持有人姓名和邮箱）及试用记录保存在本机钥匙串。诊断和错误可能写入本机系统日志。")
                            Text("采样历史通常只在内存中，退出后清除；配置小组件共享容器后，应用会在本机保存最近的温度、风扇、功耗、模式摘要和短期温度历史。仅在你主动导出时，CSV 才写入你选择的位置。")
                        }
                        .font(DesignTokens.TypeSize.bodyFont)
                        .foregroundStyle(DesignTokens.Colors.textSecondary)
                    }
                    VStack(alignment: .leading, spacing: 8) {
                        Label {
                            Text("联网")
                        } icon: {
                            Image(systemName: "network").foregroundStyle(DesignTokens.Colors.textSecondary)
                        }
                        .font(DesignTokens.TypeSize.cardTitleFont)
                        .accessibilityAddTraits(.isHeader)
                        Text("清晏仅在当前应用包配置有效 HTTPS 更新源时通过 Sparkle 检查更新；更新源及其重定向的下载地址会收到连接所需的信息，例如 IP 地址和请求头。未配置更新源时不会启动 Sparkle 或发出更新请求。自动检查可在设置中关闭；若启用自动下载，发现更新后还会下载安装包。点击官网或反馈链接会在浏览器中打开相应网站。")
                            .font(DesignTokens.TypeSize.bodyFont)
                            .foregroundStyle(DesignTokens.Colors.textSecondary)
                    }
                }
                .lineSpacing(5)
                .textSelection(.enabled)
                .padding(.horizontal, 24)
                .padding(.bottom, 20)
                .frame(maxWidth: .infinity, alignment: .leading)
                .fixedSize(horizontal: false, vertical: true)
            }
            HairlineDivider()
            HStack {
                Spacer()
                Button("完成") { dismiss() }
                    .buttonStyle(SupportPrimaryButtonStyle())
                    .keyboardShortcut(.defaultAction)
            }
            .padding(.horizontal, 24)
            .padding(.vertical, 14)
        }
        .frame(width: 560, height: 480)
        .foregroundStyle(DesignTokens.Colors.textPrimary)
        .background(DesignTokens.Colors.canvas)
        .tint(DesignTokens.Colors.accent)
    }
}

/// Shared primary action for the help, introduction and permission explanation surfaces.
struct SupportPrimaryButtonStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        SupportPrimaryButton(configuration: configuration)
    }
}

private struct SupportPrimaryButton: View {
    let configuration: ButtonStyleConfiguration
    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.isEnabled) private var isEnabled
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var hovering = false

    var body: some View {
        configuration.label
            .font(DesignTokens.TypeSize.cardTitleFont)
            .foregroundStyle(colorScheme == .dark ? DesignTokens.Colors.canvas : DesignTokens.Colors.surface)
            .padding(.horizontal, DesignTokens.Spacing.x4)
            .padding(.vertical, DesignTokens.Spacing.x2)
            .background(
                DesignTokens.Colors.accent.opacity(configuration.isPressed ? 0.8 : hovering ? 0.9 : 1),
                in: RoundedRectangle(cornerRadius: DesignTokens.Corner.control, style: .continuous))
            .opacity(isEnabled ? 1 : 0.45)
            .scaleEffect(configuration.isPressed && !reduceMotion ? 0.97 : 1)
            .onHover { hovering = $0 }
            .animation(DesignTokens.Motion.animation(for: .quick, reduceMotion: reduceMotion), value: hovering)
            .animation(
                DesignTokens.Motion.animation(for: .quick, reduceMotion: reduceMotion),
                value: configuration.isPressed)
    }
}
