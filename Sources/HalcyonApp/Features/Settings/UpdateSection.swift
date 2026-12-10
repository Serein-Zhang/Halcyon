import Foundation
import HalcyonCore
import HalcyonUI
import SwiftUI

private let releasesURL = URL(string: "https://github.com/Serein-Zhang/Halcyon/releases")!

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

