import Foundation
import HalcyonCore
import HalcyonUI
import SwiftUI

private let proPurchaseURL = URL(string: "https://github.com/Serein-Zhang/Halcyon/releases/latest")!
private let releasesURL = URL(string: "https://github.com/Serein-Zhang/Halcyon/releases")!

struct ProSection: View {
    @EnvironmentObject private var access: ProAccess
    @State private var showingLicense = false
    @State private var confirmingDeactivation = false
    @State private var errorMessage: String?

    var body: some View {
        let state = access.state
        let licensed: Bool = {
            if case .licensed = state { return true }
            return false
        }()
        SettingsCard(
            String(localized: "清晏 Pro"), symbol: "key",
            note: String(localized: "监测免费；首次使用风扇控制时开始 14 天试用。许可证在本机离线验证。")
        ) {
            ProStatePill(state: state)
        } content: {
            SettingsRow(String(localized: "许可证")) {
                HStack(spacing: 10) {
                    Button("输入许可证…") { showingLicense = true }
                        .buttonStyle(PrimaryButtonStyle())
                    Link("购买…", destination: proPurchaseURL)
                        .buttonStyle(QuietButtonStyle(isLink: true))
                }
                .controlSize(.small)
            }
            if licensed {
                SettingsDivider()
                SettingsRow(String(localized: "许可证")) {
                    Button("停用许可证", role: .destructive) { confirmingDeactivation = true }
                        .buttonStyle(SoftButtonStyle(tint: DesignTokens.Colors.statusCritical))
                }
            }
            if let errorMessage {
                SettingsMessage(errorMessage)
            }
        }
        .onAppear { access.refresh() }
        .sheet(isPresented: $showingLicense) { ProLicenseSheet() }
        .confirmationDialog("停用此 Mac 上的许可证？", isPresented: $confirmingDeactivation) {
            Button("停用许可证", role: .destructive) {
                do {
                    try access.deactivate()
                    errorMessage = nil
                } catch {
                    errorMessage = error.localizedDescription
                }
            }
        } message: {
            Text("停用后将恢复剩余试用状态；如试用已结束，风扇控制将不可用。")
        }
    }
}

struct UpdateSection: View {
    @EnvironmentObject private var updater: Updater

    private var channelDescription: String {
        switch updater.channel {
        case .stable:
            return String(localized: "稳定版通道；只检查默认 Sparkle 更新频道。")
        case .beta:
            return String(localized: "Beta 通道；同时检查默认与 Beta 更新频道。")
        }
    }

    private var automaticDownloadDescription: String {
        String(localized: "自动下载仅在开启后进行；安装时机遵循 Sparkle 策略，不会为更新强制退出清晏。")
    }

    private var lastCheckDescription: String? {
        guard let date = updater.lastUpdateCheckDate else { return String(localized: "尚未检查") }
        return String(localized: "上次检查：\(date.formatted(date: .abbreviated, time: .shortened))")
    }

    var body: some View {
        SettingsCard(
            String(localized: "更新"), symbol: "arrow.triangle.2.circlepath",
            note: updater.isConfigured
                ? channelDescription
                : String(localized: "此构建不自动检查更新。你可以在 GitHub 发布页下载新版。"),
            details: updater.isConfigured ? automaticDownloadDescription : nil
        ) {
            if updater.isConfigured {
                SettingsRow(String(localized: "自动检查更新")) {
                    Toggle(
                        "自动检查更新",
                        isOn: Binding(
                            get: { updater.automaticallyChecksForUpdates },
                            set: { updater.setAutomaticallyChecksForUpdates($0) })
                    )
                    .settingsSwitch()
                }
                SettingsDivider()
                SettingsRow(String(localized: "自动下载更新")) {
                    Toggle(
                        "自动下载更新",
                        isOn: Binding(
                            get: { updater.automaticallyDownloadsUpdates },
                            set: { updater.setAutomaticallyDownloadsUpdates($0) })
                    )
                    .settingsSwitch()
                    .disabled(!updater.allowsAutomaticUpdates)
                }
                SettingsDivider()
                SettingsRow(String(localized: "立即检查"), detail: lastCheckDescription) {
                    HStack(spacing: 8) {
                        if updater.isCheckingForUpdates {
                            ProgressView()
                                .controlSize(.small)
                                .accessibilityHidden(true)
                        }
                        Button("现在检查") { updater.checkForUpdates() }
                            .buttonStyle(SoftButtonStyle())
                            .controlSize(.small)
                            .disabled(!updater.canCheckForUpdates || updater.isCheckingForUpdates)
                    }
                }
            } else {
                SettingsRow(String(localized: "手动更新")) {
                    Link("打开 GitHub 发布页", destination: releasesURL)
                        .buttonStyle(SoftButtonStyle())
                        .controlSize(.small)
                }
            }
        }
    }
}
/// Shows the remaining trial as well as the blocked state, without starting the trial: one calm
/// line on the fan page, with the way to a license at its end.
struct ProControlNotice: View {
    @EnvironmentObject private var access: ProAccess
    @State private var showingLicense = false

    var body: some View {
        switch access.state {
        case .trial(let daysLeft):
            notice(tint: DesignTokens.Colors.accent) {
                Text(
                    daysLeft == 1
                        ? String(localized: "试用可用：剩余 1 天。首次使用风扇控制时开始计时。")
                        : String(localized: "试用可用：剩余 \(String(daysLeft)) 天。首次使用风扇控制时开始计时。"))
            }
        case .expired:
            notice(tint: DesignTokens.Colors.statusAttention) {
                Text("试用已结束。监测仍然免费；风扇控制需要清晏 Pro。")
            }
        case .licensed:
            EmptyView()
        }
    }

    private func notice<Message: View>(tint: Color, @ViewBuilder message: () -> Message)
        -> some View
    {
        let text = message()
        let summary = HStack(spacing: 12) {
            Image(systemName: "key")
                .font(.system(size: 15))
                .foregroundStyle(tint)
                .frame(width: 28)
            VStack(alignment: .leading, spacing: 2) {
                Text("清晏 Pro")
                    .font(DesignTokens.TypeSize.cardTitleFont)
                text
                    .font(DesignTokens.TypeSize.metadataFont)
                    .foregroundStyle(DesignTokens.Colors.textSecondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
        let actions = HStack(spacing: 10) {
            Link("购买…", destination: proPurchaseURL)
                .buttonStyle(QuietButtonStyle(isLink: true))
            Button("输入许可证…") { showingLicense = true }
                .buttonStyle(SoftButtonStyle())
        }
        .controlSize(.small)
        return ViewThatFits(in: .horizontal) {
            HStack(spacing: 16) {
                summary
                Spacer(minLength: 8)
                actions
            }
            VStack(alignment: .leading, spacing: 10) {
                summary
                actions.padding(.leading, 40)
            }
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 11)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(
            tint.opacity(0.07), in: RoundedRectangle(cornerRadius: DesignTokens.Corner.control)
        )
        .accessibilityElement(children: .contain)
        .sheet(isPresented: $showingLicense) { ProLicenseSheet() }
    }
}
private struct ProStatePill: View {
    let state: ProState

    var body: some View {
        let text = title
        StatusCapsule(title: text, color: color)
            .animation(DesignTokens.Motion.standard, value: state)
            .accessibilityElement(children: .ignore)
            .accessibilityLabel("状态")
            .accessibilityValue(text)
    }

    private var title: String {
        switch state {
        case .licensed(let owner): String(localized: "已授权给 \(owner)")
        case .trial(let daysLeft):
            daysLeft == 1
                ? String(localized: "试用剩余 1 天")
                : String(localized: "试用剩余 \(String(daysLeft)) 天")
        case .expired: String(localized: "试用已结束")
        }
    }

    private var color: Color {
        switch state {
        case .licensed: DesignTokens.Colors.textSecondary
        case .trial: DesignTokens.Colors.accent
        case .expired: DesignTokens.Colors.statusAttention
        }
    }
}
private struct ProLicenseSheet: View {
    @Environment(\.dismiss) private var dismiss
    @EnvironmentObject private var access: ProAccess
    @State private var licenseText = ""
    @State private var errorMessage: String?
    @FocusState private var editorFocused: Bool

    var body: some View {
        let empty = licenseText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
        let field = RoundedRectangle(cornerRadius: 10, style: .continuous)
        VStack(alignment: .leading, spacing: 18) {
            HStack(alignment: .top, spacing: 14) {
                Image(systemName: "key")
                    .font(.system(size: 24))
                    .foregroundStyle(DesignTokens.Colors.accent)
                    .frame(width: 40, height: 40)
                VStack(alignment: .leading, spacing: 4) {
                    Text("输入许可证").font(DesignTokens.TypeSize.pageTitleFont)
                    Text("粘贴完整的清晏 Pro 许可证。验证在本机完成，不会上传许可证。")
                        .font(DesignTokens.TypeSize.bodyFont)
                        .foregroundStyle(DesignTokens.Colors.textSecondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
            ZStack(alignment: .topLeading) {
                TextEditor(text: $licenseText)
                    .font(DesignTokens.TypeSize.bodyFont.monospaced())
                    .scrollContentBackground(.hidden)
                    .focused($editorFocused)
                    .padding(.horizontal, 6)
                    .padding(.vertical, 8)
                    .accessibilityLabel("许可证文本")
                if licenseText.isEmpty {
                    // The licence format, as a hint; it is never read or submitted.
                    Text(verbatim: "HALCYON1-…")
                        .font(DesignTokens.TypeSize.bodyFont.monospaced())
                        .foregroundStyle(DesignTokens.Colors.textTertiary)
                        .padding(.horizontal, 11)
                        .padding(.vertical, 8)
                        .allowsHitTesting(false)
                        .accessibilityHidden(true)
                }
            }
            .frame(minHeight: 136)
            .background(field.fill(DesignTokens.Colors.surface))
            .overlay(
                field.strokeBorder(
                    editorFocused
                        ? DesignTokens.Colors.accent.opacity(0.7) : DesignTokens.Colors.hairline,
                    lineWidth: editorFocused ? 2 : 1)
            )
            .animation(DesignTokens.Motion.quick, value: editorFocused)
            if let errorMessage {
                Label {
                    Text(errorMessage).fixedSize(horizontal: false, vertical: true)
                } icon: {
                    Image(systemName: "exclamationmark.triangle.fill")
                }
                .font(DesignTokens.TypeSize.metadataFont)
                .foregroundStyle(DesignTokens.Colors.statusCritical)
            }
            HStack(spacing: 10) {
                Spacer()
                Button("取消") { dismiss() }
                    .buttonStyle(SoftButtonStyle())
                    .keyboardShortcut(.cancelAction)
                Button("激活") {
                    do {
                        try access.activate(licenseText: licenseText)
                        dismiss()
                    } catch {
                        errorMessage = error.localizedDescription
                    }
                }
                .buttonStyle(PrimaryButtonStyle())
                .disabled(empty)
            }
        }
        .padding(24)
        .background(DesignTokens.Colors.canvas)
        .frame(width: 520)
        .onAppear { editorFocused = true }
    }
}
