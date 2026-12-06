import Foundation
import HalcyonCore
import HalcyonUI
import SwiftUI

private let releasesURL = URL(string: "https://github.com/Serein-Zhang/Halcyon/releases")!

struct ProSection: View {
    @EnvironmentObject private var access: ProAccess
    @State private var showingLicense = false
    @State private var errorMessage: String?

    var body: some View {
        ProCard(
            state: access.state,
            errorMessage: errorMessage,
            enterLicense: { showingLicense = true },
            deactivate: {
                do {
                    try access.deactivate()
                    errorMessage = nil
                } catch {
                    errorMessage = String(localized: "无法停用许可证：\(error.localizedDescription)")
                }
            })
            .onAppear { access.refresh() }
            .sheet(isPresented: $showingLicense) { ProLicenseSheet() }
    }
}

struct ProCard: View {
    private let state: ProState
    private let errorMessage: String?
    private let enterLicense: () -> Void
    private let deactivate: () -> Void
    @State private var confirmingDeactivation = false

    init(
        state: ProState, errorMessage: String?,
        enterLicense: @escaping () -> Void,
        deactivate: @escaping () -> Void
    ) {
        self.state = state
        self.errorMessage = errorMessage
        self.enterLicense = enterLicense
        self.deactivate = deactivate
    }

    var body: some View {
        SettingsCard(
            String(localized: "清晏 Pro"), symbol: "key",
            note: String(localized: "监测免费；风扇控制属于 Pro，试用期为 14 天，自首次选择非自动风扇模式时起算。许可证在本机离线验证。")
        ) {
            ProStatePill(state: state)
        } content: {
            SettingsRow(String(localized: "许可证"), detail: licenseDetail) {
                licenseActions
                    .controlSize(.small)
                    .fixedSize()
            }
            if let errorMessage, !errorMessage.isEmpty {
                SettingsMessage(errorMessage)
            }
        }
        .confirmationDialog(
            "停用此 Mac 上的许可证？", isPresented: $confirmingDeactivation, titleVisibility: .visible
        ) {
            Button("停用许可证", role: .destructive, action: deactivate)
        } message: {
            Text("停用后将恢复剩余试用状态；如试用已结束，风扇控制将不可用。")
        }
    }

    private var licenseDetail: String {
        switch state {
        case .trial: String(localized: "粘贴收到的许可证文本即可激活。")
        case .expired: String(localized: "风扇控制需要许可证；监测仍然免费。")
        case .unavailable:
            String(
                localized:
                    "钥匙串暂时不允许清晏读取许可证，风扇控制已暂停。重新打开清晏后会再次读取；也可以重新粘贴许可证。")
        case .licensed: String(localized: "已在这台 Mac 上激活。")
        }
    }

    @ViewBuilder
    private var licenseActions: some View {
        switch state {
        case .trial:
            Button("输入许可证…", action: enterLicense)
                .buttonStyle(SoftButtonStyle())
        case .expired, .unavailable:
            Button("输入许可证…", action: enterLicense)
                .buttonStyle(PrimaryButtonStyle())
        case .licensed:
            HStack(spacing: 8) {
                Button("输入新许可证…", action: enterLicense)
                    .buttonStyle(SoftButtonStyle())
                Button("停用…", role: .destructive) { confirmingDeactivation = true }
                    .buttonStyle(SoftButtonStyle(tint: DesignTokens.Colors.statusCritical))
            }
        }
    }
}

struct UpdateSection: View {
    @EnvironmentObject private var updater: Updater

    var body: some View {
        UpdateCard(
            status: .init(
                isConfigured: updater.isConfigured,
                channel: updater.channel,
                automaticallyChecks: updater.automaticallyChecksForUpdates,
                automaticallyDownloads: updater.automaticallyDownloadsUpdates,
                allowsAutomaticUpdates: updater.allowsAutomaticUpdates,
                canCheck: updater.canCheckForUpdates,
                isChecking: updater.isCheckingForUpdates,
                lastCheck: updater.lastUpdateCheckDate),
            setAutomaticallyChecks: { updater.setAutomaticallyChecksForUpdates($0) },
            setAutomaticallyDownloads: { updater.setAutomaticallyDownloadsUpdates($0) },
            checkNow: { updater.checkForUpdates() })
    }
}

struct UpdateCard: View {
    struct Status: Equatable {
        var isConfigured: Bool
        var channel: UpdateChannel
        var automaticallyChecks: Bool
        var automaticallyDownloads: Bool
        var allowsAutomaticUpdates: Bool
        var canCheck: Bool
        var isChecking: Bool
        var lastCheck: Date?
    }

    private let status: Status
    private let setAutomaticallyChecks: (Bool) -> Void
    private let setAutomaticallyDownloads: (Bool) -> Void
    private let checkNow: () -> Void

    init(
        status: Status,
        setAutomaticallyChecks: @escaping (Bool) -> Void,
        setAutomaticallyDownloads: @escaping (Bool) -> Void,
        checkNow: @escaping () -> Void
    ) {
        self.status = status
        self.setAutomaticallyChecks = setAutomaticallyChecks
        self.setAutomaticallyDownloads = setAutomaticallyDownloads
        self.checkNow = checkNow
    }

    var body: some View {
        SettingsCard(
            String(localized: "更新"), symbol: "arrow.triangle.2.circlepath",
            note: note,
            details: status.isConfigured
                ? String(localized: "检查更新时只请求版本信息，不发送这台 Mac 的系统概况。")
                : nil
        ) {
            if status.isConfigured {
                SettingsRow(
                    String(localized: "自动检查更新"),
                    detail: String(localized: "开启后定期在后台检查新版本。")
                ) {
                    Toggle(
                        "自动检查更新",
                        isOn: Binding(
                            get: { status.automaticallyChecks },
                            set: setAutomaticallyChecks))
                        .settingsSwitch()
                }
                SettingsDivider()
                SettingsRow(String(localized: "自动下载更新"), detail: automaticDownloadDetail) {
                    Toggle(
                        "自动下载更新",
                        isOn: Binding(
                            get: { status.automaticallyDownloads },
                            set: setAutomaticallyDownloads))
                        .settingsSwitch()
                        .disabled(!status.allowsAutomaticUpdates || !status.automaticallyChecks)
                }
                SettingsDivider()
                SettingsRow(
                    String(localized: "检查更新"),
                    detail: status.isChecking
                        ? String(localized: "正在检查更新")
                        : lastCheckDetail
                ) {
                    HStack(spacing: 8) {
                        if status.isChecking {
                            BusyIndicator(label: String(localized: "正在检查更新"))
                        }
                        Button("立即检查", action: checkNow)
                            .buttonStyle(SoftButtonStyle())
                            .controlSize(.small)
                            .disabled(!status.canCheck || status.isChecking)
                    }
                    .fixedSize()
                }
            } else {
                SettingsRow(
                    String(localized: "手动更新"),
                    detail: String(localized: "在 GitHub 发布页下载新版本。")
                ) {
                    Link("打开发布页", destination: releasesURL)
                        .buttonStyle(SoftButtonStyle())
                        .controlSize(.small)
                        .fixedSize()
                }
            }
        }
    }

    private var note: String {
        guard status.isConfigured else {
            return String(localized: "此构建没有配置更新源，不会自动检查更新。")
        }
        switch status.channel {
        case .stable: return String(localized: "稳定版通道：只接收正式版本。")
        case .beta: return String(localized: "测试版通道：同时接收正式版与测试版。")
        }
    }

    private var automaticDownloadDetail: String {
        if !status.allowsAutomaticUpdates {
            return String(localized: "此构建不支持自动下载更新。")
        }
        if !status.automaticallyChecks {
            return String(localized: "先开启自动检查更新。")
        }
        return String(localized: "在后台下载新版本，不会为此强制退出清晏。")
    }

    private var lastCheckDetail: String {
        guard let date = status.lastCheck else { return String(localized: "尚未检查") }
        return String(localized: "上次检查：\(date.formatted(date: .abbreviated, time: .shortened))")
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
        case .unavailable:
            notice(tint: DesignTokens.Colors.statusAttention) {
                Text(
                    String(
                        localized:
                            "钥匙串暂时不允许清晏读取许可证，风扇控制已暂停。重新打开清晏后会再次读取；也可以重新粘贴许可证。"))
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
                ? String(localized: "试用可用 1 天")
                : String(localized: "试用可用 \(String(daysLeft)) 天")
        case .expired: String(localized: "试用已结束")
        case .unavailable: String(localized: "暂时无法读取许可证")
        }
    }

    private var color: Color {
        switch state {
        case .licensed: DesignTokens.Colors.textSecondary
        case .trial: DesignTokens.Colors.accent
        case .expired, .unavailable: DesignTokens.Colors.statusAttention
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
                    editorFocused ? DesignTokens.Focus.ring : DesignTokens.Colors.hairline,
                    lineWidth: editorFocused ? DesignTokens.Focus.ringWidth : 1)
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
