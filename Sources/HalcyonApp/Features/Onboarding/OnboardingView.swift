import HalcyonCore
import HalcyonUI
import SwiftUI

struct OnboardingView: View {
    let finish: () -> Void

    @EnvironmentObject private var launchAtLogin: LaunchAtLoginController
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var step: Int

    static let stepCount = 5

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
                .padding(.vertical, step == 3 ? 4 : 28)
                .frame(maxWidth: .infinity, alignment: .topLeading)
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
            .scrollIndicators(.visible)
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
                .keyboardShortcut(.cancelAction)
            HStack(spacing: DesignTokens.Spacing.x2) {
                ForEach(0..<Self.stepCount, id: \.self) { index in
                    Capsule()
                        .fill(index == step ? DesignTokens.Colors.accent : DesignTokens.Colors.textTertiary)
                        .frame(width: index == step ? 20 : 6, height: 6)
                }
            }
            .padding(.leading, DesignTokens.Spacing.x3)
            .accessibilityHidden(true)
            if step == 3 {
                HStack(spacing: DesignTokens.Spacing.x1) {
                    Image(systemName: "chevron.down")
                        .font(.system(size: 9, weight: .semibold))
                        .accessibilityHidden(true)
                    Text(String(localized: "向下滚动查看更多"))
                }
                .font(DesignTokens.TypeSize.metadataFont)
                .foregroundStyle(DesignTokens.Colors.textSecondary)
                .accessibilityElement(children: .combine)
            }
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
        VStack(alignment: .leading, spacing: step == 3 ? DesignTokens.Spacing.x2 : DesignTokens.Spacing.x4) {
            switch step {
            case 0:
                heading(title(of: 0), symbol: "waveform.path")
                Text("在概览查看「清晏」「微澜」「风起」与原因，再打开对应模块查看详情。读不到的数据用「—」表示，不会当作 0。")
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
                Text("拂尘用方格图查看磁盘占用；日常工具可保持唤醒、临时隐藏桌面图标和清洁键盘。可在「设置 › 模块」中开关各模块。")
                    .foregroundStyle(DesignTokens.Colors.textSecondary)
            case 1:
                heading(title(of: 1), symbol: "fan")
                Text("在「折扇 › 风扇模式」卡可查看助手状态。支持的 Apple 芯片 Mac 首次安装后台助手时需要管理员授权；监测不需要助手。")
                    .font(DesignTokens.TypeSize.bodyFont)
                Text("监测免费。首次请求非自动风扇模式时开始 14 天试用，试用结束后可在「设置 › 折扇 › 清晏 Pro」输入许可证，以继续使用风扇控制。")
                    .font(DesignTokens.TypeSize.bodyFont)
                note("符合控制条件的机型中，目前仅 Mac17,9 经过实机验证（型号标识符可在「系统信息」中查看），其余为测试版。后台助手在异常情况下会尝试交回系统自动控制。", symbol: "info.circle")
            case 2:
                heading(title(of: 2), symbol: "menubar.rectangle")
                Text("到「设置 › 菜单栏 › 菜单栏项目」选择要显示的读数，到「设置 › 快捷键 › 全局快捷键」录制快捷键。")
                    .font(DesignTokens.TypeSize.bodyFont)
                launchAtLoginCard
            case 3:
                heading(title(of: 3), symbol: "lock.shield")
                Text("以下权限均为可选；不授权也能使用清晏，只会缺少对应功能。清晏不会自行请求权限；需由你在系统设置中明确允许。")
                    .font(DesignTokens.TypeSize.bodyFont)
                SystemPermissionsList()
                    .padding(.horizontal, DesignTokens.Spacing.cardPadding)
                    .padding(.vertical, 2)
                    .background(
                        DesignTokens.Colors.surface,
                        in: RoundedRectangle(cornerRadius: DesignTokens.Corner.card, style: .continuous))
                note("若系统设置列表中没有清晏，可点「+」选择它，或从访达拖入清晏。之后可在「设置 › 权限」查看和更改。", symbol: "info.circle")
            default:
                heading(title(of: 4), symbol: "hand.raised")
                Text("清晏不收集或上传你的硬件读数、许可证或个人数据。")
                    .font(DesignTokens.TypeSize.bodyFont)
                note("清晏只在配置了更新源时使用 Sparkle 检查更新，启用自动下载才会自动下载更新包。可在「设置 › 关于 › 更新」中关闭自动检查。", symbol: "network")
                note("在「帮助」的「反馈与关于」或「设置 › 关于 › 清晏 · Halcyon」中查看隐私说明。", symbol: "doc.text")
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
                .tint(DesignTokens.Colors.accentFill)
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
        VStack(alignment: .leading, spacing: step == 3 ? DesignTokens.Spacing.x2 : DesignTokens.Spacing.x4) {
            Image(systemName: symbol)
                .font(.system(size: step == 3 ? 22 : 28, weight: .light))
                .foregroundStyle(DesignTokens.Colors.accent)
                .frame(height: step == 3 ? 24 : 32)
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
        case 1: SidebarPage.fanControl.title
        case 2: String(localized: "菜单栏与登录启动")
        case 3: String(localized: "可选权限")
        default: String(localized: "隐私")
        }
    }
}

