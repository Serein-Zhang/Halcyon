import HalcyonCore
import HalcyonUI
import SwiftUI

struct OnboardingView: View {
    let finish: () -> Void

    @EnvironmentObject private var launchAtLogin: LaunchAtLoginController
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var step: Int

    private static let stepCount = 4

    init(initialStep: Int = 0, finish: @escaping () -> Void) {
        _step = State(initialValue: initialStep)
        self.finish = finish
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: DesignTokens.Spacing.x3) {
                BrandGlyph()
                    .fill(DesignTokens.Colors.accent)
                    .frame(width: 28, height: 28)
                    .accessibilityHidden(true)
                Text("清晏 · Halcyon")
                    .font(DesignTokens.TypeSize.cardTitleFont)
                Spacer()
                Text("第 \(step + 1) 步，共 \(Self.stepCount) 步")
                    .font(DesignTokens.TypeSize.metadataFont.monospacedDigit())
                    .foregroundStyle(DesignTokens.Colors.textSecondary)
                    .accessibilityLabel("引导进度")
                    .accessibilityValue(Text("第 \(step + 1) 步，共 \(Self.stepCount) 步"))
            }
            .padding(DesignTokens.Spacing.pagePadding)
            HairlineDivider()
            ScrollView {
                ZStack(alignment: .topLeading) {
                    content
                        .id(step)
                        .transition(DesignTokens.Motion.pageTransition(reduceMotion: reduceMotion))
                }
                .padding(.horizontal, DesignTokens.Spacing.pagePadding)
                .padding(.vertical, 28)
                .frame(maxWidth: .infinity, alignment: .topLeading)
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
            HairlineDivider()
            footer
        }
        .frame(width: 700, height: 540)
        .font(DesignTokens.TypeSize.bodyFont)
        .foregroundStyle(DesignTokens.Colors.textPrimary)
        .background(DesignTokens.Colors.canvas)
        .tint(DesignTokens.Colors.accent)
        .animation(DesignTokens.Motion.animation(for: .page, reduceMotion: reduceMotion), value: step)
        .onAppear { launchAtLogin.refresh() }
    }

    private var footer: some View {
        HStack(spacing: 10) {
            Button("跳过引导", action: finish)
                .buttonStyle(QuietButtonStyle())
                .foregroundStyle(DesignTokens.Colors.textSecondary)
            HStack(spacing: DesignTokens.Spacing.x2) {
                ForEach(0..<Self.stepCount, id: \.self) { index in
                    Capsule()
                        .fill(index == step ? DesignTokens.Colors.accent : DesignTokens.Colors.hairline)
                        .frame(width: index == step ? 20 : 6, height: 6)
                }
            }
            .padding(.leading, DesignTokens.Spacing.x3)
            .accessibilityHidden(true)
            Spacer()
            if step > 0 {
                Button("上一步") { step -= 1 }
                    .buttonStyle(SoftButtonStyle())
            }
            if step < Self.stepCount - 1 {
                Button("继续") { step += 1 }
                    .buttonStyle(PrimaryButtonStyle())
                    .keyboardShortcut(.defaultAction)
            } else {
                Button("开始使用", action: finish)
                    .buttonStyle(PrimaryButtonStyle())
                    .keyboardShortcut(.defaultAction)
            }
        }
        .controlSize(.large)
        .padding(.horizontal, DesignTokens.Spacing.pagePadding)
        .padding(.vertical, 14)
    }

    @ViewBuilder private var content: some View {
        VStack(alignment: .leading, spacing: DesignTokens.Spacing.x4) {
            switch step {
            case 0:
                heading(title(of: 0), symbol: "waveform.path")
                Text("在一个地方查看温度、风扇、功耗与系统状态。无法读取的数据会显示为「—」，不会假装是零。")
                    .font(DesignTokens.TypeSize.bodyFont)
                Text("应用内历史曲线保存在本机内存中；退出后清除。配置小组件共享容器时会保留少量最近读数。")
                    .font(DesignTokens.TypeSize.bodyFont)
                    .foregroundStyle(DesignTokens.Colors.textSecondary)
                LazyVGrid(
                    columns: [
                        GridItem(.flexible(), spacing: 8), GridItem(.flexible(), spacing: 8),
                    ],
                    alignment: .leading, spacing: 8
                ) {
                    ForEach(AppModule.allCases.map(\.page)) { page in
                        HStack(spacing: 9) {
                            Image(systemName: page.symbol)
                                .foregroundStyle(DesignTokens.Colors.textSecondary)
                                .frame(width: 20)
                                .accessibilityHidden(true)
                            Text(page.title)
                                .font(DesignTokens.TypeSize.bodyFont.weight(.medium))
                                .fixedSize(horizontal: false, vertical: true)
                            Spacer(minLength: 0)
                        }
                        .padding(.vertical, DesignTokens.Spacing.x2)
                    }
                }
                .accessibilityElement(children: .combine)
            case 1:
                heading(title(of: 1), symbol: "fan")
                Text("清晏可在支持的 Apple 芯片 Mac 上切换风扇模式；首次安装后台助手时需要管理员授权。")
                    .font(DesignTokens.TypeSize.bodyFont)
                Text("监测永久免费。首次使用风扇控制时开始 14 天试用，试用结束后需要清晏 Pro 许可证。")
                    .font(DesignTokens.TypeSize.bodyFont)
                note("除 Mac17,9 外的机型为测试版；后台助手会在异常情况下尝试交回系统自动控制。", symbol: "info.circle")
            case 2:
                heading(title(of: 2), symbol: "menubar.rectangle")
                Text("清晏可在菜单栏显示读数；显示项目和快捷键可在设置中调整。")
                    .font(DesignTokens.TypeSize.bodyFont)
                launchAtLoginCard
            default:
                heading(title(of: 3), symbol: "hand.raised")
                Text("清晏不收集或上传你的硬件读数、许可证或个人数据。")
                    .font(DesignTokens.TypeSize.bodyFont)
                note("若当前应用包配置了有效 HTTPS 更新源，清晏会通过 Sparkle 检查更新；未配置时不会启动更新器或发出更新请求。启用自动下载后会下载更新安装包。网络服务可看到请求所需的连接信息；自动检查可在设置中关闭。", symbol: "network")
                note("完整的本地存储与联网说明在「帮助」和「设置 › 关于」中都能找到。", symbol: "doc.text")
            }
        }
        .lineSpacing(4)
        .fixedSize(horizontal: false, vertical: true)
    }

    /// The switch for opening at login, with the state macOS reports beneath it.
    private var launchAtLoginCard: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 12) {
                Text("登录时自动打开清晏")
                    .font(DesignTokens.TypeSize.bodyFont)
                    .accessibilityHidden(true)
                Spacer(minLength: 8)
                Toggle(
                    "登录时自动打开清晏",
                    isOn: Binding(
                        get: { launchAtLogin.isEnabled },
                        set: { launchAtLogin.setEnabled($0) })
                )
                .labelsHidden()
                .toggleStyle(.switch)
                .controlSize(.small)
            }
            Text(launchAtLogin.statusText)
                .font(DesignTokens.TypeSize.metadataFont)
                .foregroundStyle(DesignTokens.Colors.textSecondary)
                .fixedSize(horizontal: false, vertical: true)
            if launchAtLogin.status == .requiresApproval {
                Button("打开登录项设置…") { launchAtLogin.openLoginItemsSettings() }
                    .buttonStyle(SoftButtonStyle())
                    .controlSize(.small)
                    .padding(.top, 2)
            }
            if let message = launchAtLogin.errorMessage {
                Text(message)
                    .font(DesignTokens.TypeSize.metadataFont)
                    .foregroundStyle(DesignTokens.Colors.statusCritical)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
        .padding(DesignTokens.Spacing.cardPadding)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(
            DesignTokens.Colors.surface,
            in: RoundedRectangle(cornerRadius: DesignTokens.Corner.card, style: .continuous))
    }

    private func heading(_ title: String, symbol: String) -> some View {
        VStack(alignment: .leading, spacing: DesignTokens.Spacing.x4) {
            Image(systemName: symbol)
                .font(.system(size: 28, weight: .light))
                .foregroundStyle(DesignTokens.Colors.accent)
                .frame(height: 32)
                .accessibilityHidden(true)
            Text(title)
                .font(DesignTokens.TypeSize.pageTitleFont)
                .accessibilityAddTraits(.isHeader)
        }
    }

    private func note(_ text: LocalizedStringKey, symbol: String) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 8) {
            Image(systemName: symbol)
                .foregroundStyle(DesignTokens.Colors.textSecondary)
                .accessibilityHidden(true)
            Text(text)
                .foregroundStyle(DesignTokens.Colors.textSecondary)
                .fixedSize(horizontal: false, vertical: true)
        }
        .font(DesignTokens.TypeSize.bodyFont)
    }

    private func title(of step: Int) -> String {
        switch step {
        case 0: String(localized: "欢迎使用清晏")
        case 1: String(localized: "风扇控制")
        case 2: String(localized: "菜单栏与登录启动")
        default: String(localized: "隐私")
        }
    }
}

