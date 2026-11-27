import Brand
import HalcyonCore
import HalcyonUI
import SwiftUI

struct OnboardingView: View {
    let finish: () -> Void

    @EnvironmentObject private var launchAtLogin: LaunchAtLoginController
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var step = 0

    private static let stepCount = 4

    var body: some View {
        HStack(spacing: 0) {
            rail
            Rectangle()
                .fill(Theme.rule)
                .frame(width: 1)
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 0) {
                ScrollView {
                    // One stable container, so the outgoing step fades over the incoming one
                    // instead of stacking above it.
                    ZStack(alignment: .topLeading) {
                        content
                            .id(step)
                            .transition(Motion.pageTransition(reduceMotion: reduceMotion))
                    }
                    .padding(.horizontal, 32)
                    .padding(.top, 32)
                    .padding(.bottom, 20)
                    .frame(maxWidth: .infinity, alignment: .topLeading)
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
                Divider()
                footer
            }
        }
        .frame(width: 700, height: 500)
        .background(PageBackdrop())
        .animation(reduceMotion ? Motion.fade : Motion.page, value: step)
        .onAppear { launchAtLogin.refresh() }
    }

    /// The brand above the four steps, each marked done, current or still ahead.
    private var rail: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: 10) {
                BrandPaperTile(size: 34)
                VStack(alignment: .leading, spacing: 0) {
                    Text("清晏").font(.system(size: 15 + Theme.fontIncrease, weight: .bold))
                    Text(verbatim: "Halcyon")
                        .font(.app(.caption))
                        .foregroundStyle(.secondary)
                }
            }
            .accessibilityElement(children: .combine)
            .accessibilityLabel(Text("清晏 · Halcyon"))
            .padding(.bottom, 30)
            VStack(alignment: .leading, spacing: 0) {
                ForEach(0..<Self.stepCount, id: \.self) { index in
                    StepMarker(
                        number: index + 1, title: title(of: index),
                        state: index < step ? .done : index == step ? .current : .ahead,
                        isLast: index == Self.stepCount - 1)
                }
            }
            .motion(Motion.status, value: step, moves: false)
            .accessibilityElement(children: .ignore)
            .accessibilityLabel("引导进度")
            .accessibilityValue(Text("第 \(step + 1) 步，共 4 步"))
            Spacer(minLength: 0)
        }
        .padding(.horizontal, 22)
        .padding(.top, 26)
        .padding(.bottom, 20)
        .frame(width: 206, alignment: .topLeading)
        .frame(maxHeight: .infinity, alignment: .top)
        .background(Color.primary.opacity(0.025))
    }

    private var footer: some View {
        HStack(spacing: 10) {
            Button("跳过引导", action: finish)
                .buttonStyle(QuietButtonStyle())
                .foregroundStyle(.secondary)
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
        .padding(.horizontal, 24)
        .padding(.vertical, 14)
    }

    @ViewBuilder private var content: some View {
        VStack(alignment: .leading, spacing: 14) {
            Text("第 \(step + 1) 步，共 4 步")
                .font(.app(.caption).weight(.medium))
                .foregroundStyle(Theme.accent)
                .accessibilityHidden(true)
            switch step {
            case 0:
                heading(title(of: 0)) { BrandPaperTile(size: 48) }
                Text("在一个地方查看温度、风扇、功耗与系统状态。无法读取的数据会显示为「—」，不会假装是零。")
                    .font(.app(.body))
                Text("应用内历史曲线保存在本机内存中；退出后清除。配置小组件共享容器时会保留少量最近读数。")
                    .font(.app(.callout))
                    .foregroundStyle(.secondary)
                LazyVGrid(
                    columns: [
                        GridItem(.flexible(), spacing: 8), GridItem(.flexible(), spacing: 8),
                    ],
                    alignment: .leading, spacing: 8
                ) {
                    ForEach([SidebarPage.performance, .sensors, .batteryPower, .fanControl]) {
                        page in
                        HStack(spacing: 9) {
                            IconTile(page.symbol, tint: page.tint, size: 24)
                            Text(page.title)
                                .font(.app(.callout).weight(.medium))
                                .lineLimit(1)
                            Spacer(minLength: 0)
                        }
                        .padding(7)
                        .background(
                            RoundedRectangle(cornerRadius: 10, style: .continuous)
                                .fill(Color.primary.opacity(0.045)))
                    }
                }
                .padding(.top, 6)
                .accessibilityElement(children: .combine)
            case 1:
                heading(title(of: 1)) {
                    IconTile(
                        SidebarPage.fanControl.symbol, tint: SidebarPage.fanControl.tint, size: 48)
                }
                Text("清晏可在支持的 Apple 芯片 Mac 上切换风扇模式；首次安装后台助手时需要管理员授权。")
                    .font(.app(.body))
                Text("监测永久免费。首次使用风扇控制时开始 14 天试用，试用结束后需要清晏 Pro 许可证。")
                    .font(.app(.body))
                note("除 Mac17,9 外的机型为测试版；后台助手会在异常情况下尝试交回系统自动控制。", symbol: "info.circle")
            case 2:
                heading(title(of: 2)) {
                    IconTile("menubar.rectangle", tint: Theme.accentFill, size: 48)
                }
                Text("清晏可在菜单栏显示读数；显示项目和快捷键可在设置中调整。")
                    .font(.app(.body))
                launchAtLoginCard
            default:
                heading(title(of: 3)) {
                    IconTile("hand.raised.fill", tint: Theme.ink, size: 48)
                }
                Text("清晏不收集或上传你的硬件读数、许可证或个人数据。")
                    .font(.app(.body))
                note("清晏检查更新时会访问 GitHub 发布地址；网络服务可看到请求所需的连接信息。可在设置中关闭自动检查。", symbol: "network")
                note("你可以在「设置 › 关于 › 隐私说明」中查看本地存储与联网的完整说明。", symbol: "doc.text")
            }
        }
        .fixedSize(horizontal: false, vertical: true)
    }

    /// The switch for opening at login, with the state macOS reports beneath it.
    private var launchAtLoginCard: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 12) {
                Text("登录时自动打开清晏")
                    .font(.app(.body))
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
                .font(.app(.caption))
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
            if launchAtLogin.status == .requiresApproval {
                Button("打开登录项设置…") { launchAtLogin.openLoginItemsSettings() }
                    .buttonStyle(SoftButtonStyle())
                    .controlSize(.small)
                    .padding(.top, 2)
            }
            if let message = launchAtLogin.errorMessage {
                Text(message)
                    .font(.app(.caption))
                    .foregroundStyle(Theme.alarm)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
        .padding(14)
        .frame(maxWidth: .infinity, alignment: .leading)
        .instrumentCard()
        .padding(.top, 6)
    }

    private func heading<Icon: View>(_ title: String, @ViewBuilder icon: () -> Icon) -> some View {
        VStack(alignment: .leading, spacing: 14) {
            icon()
            Text(title)
                .font(.system(size: 22 + Theme.fontIncrease, weight: .bold))
                .accessibilityAddTraits(.isHeader)
        }
        .padding(.bottom, 2)
    }

    private func note(_ text: LocalizedStringKey, symbol: String) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 8) {
            Image(systemName: symbol)
                .foregroundStyle(Theme.ink)
                .accessibilityHidden(true)
            Text(text)
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
        }
        .font(.app(.callout))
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

/// One step in the rail: a numbered disc joined to the next by a line; done steps show a check.
private struct StepMarker: View {
    enum Progress { case done, current, ahead }

    let number: Int
    let title: String
    let state: Progress
    let isLast: Bool

    private static let disc: CGFloat = 24

    var body: some View {
        HStack(alignment: .top, spacing: 12) {
            VStack(spacing: 4) {
                ZStack {
                    switch state {
                    case .done:
                        Circle().fill(Theme.accent.opacity(0.16))
                        Image(systemName: "checkmark")
                            .font(.system(size: 10 + Theme.fontIncrease, weight: .bold))
                            .foregroundStyle(Theme.accent)
                    case .current:
                        Circle().fill(Theme.accentFill)
                        Text(verbatim: "\(number)")
                            .font(
                                .system(size: 11 + Theme.fontIncrease, weight: .bold)
                                    .monospacedDigit()
                            )
                            .foregroundStyle(.white)
                    case .ahead:
                        Circle().strokeBorder(Theme.rule, lineWidth: 1.5)
                        Text(verbatim: "\(number)")
                            .font(
                                .system(size: 11 + Theme.fontIncrease, weight: .semibold)
                                    .monospacedDigit()
                            )
                            .foregroundStyle(.secondary)
                    }
                }
                .frame(width: Self.disc, height: Self.disc)
                if !isLast {
                    Capsule()
                        .fill(state == .done ? Theme.accent.opacity(0.45) : Theme.rule)
                        .frame(width: 2, height: 18)
                }
            }
            Text(title)
                .font(.app(.callout).weight(state == .current ? .semibold : .regular))
                .foregroundStyle(state == .ahead ? Color.secondary : Color.primary)
                .fixedSize(horizontal: false, vertical: true)
                .padding(.top, 3)
        }
    }
}
