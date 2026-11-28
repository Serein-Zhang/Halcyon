import Foundation
import HalcyonCore
import HalcyonUI
import SwiftUI

private let proPurchaseURL = URL(string: "https://github.com/Serein-Zhang/Halcyon/releases/latest")!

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
            disclosureID: SettingsDisclosureID.pro,
            note: String(localized: "监测免费；首次使用风扇控制时开始 14 天试用。许可证在本机离线验证。")
        ) {
            ProStatePill(state: state)
        } content: {
            HStack(spacing: 10) {
                enterLicenseButton(prominent: !licensed)
                Link("购买…", destination: proPurchaseURL)
                    .buttonStyle(QuietButtonStyle(isLink: true))
                Spacer(minLength: 8)
                if licensed {
                    Button("停用许可证", role: .destructive) { confirmingDeactivation = true }
                        .buttonStyle(SoftButtonStyle(tint: Theme.alarm))
                }
            }
            .padding(.top, 8)
            .padding(.bottom, 2)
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

    /// Entering a license is what the card is for until there is one.
    @ViewBuilder
    private func enterLicenseButton(prominent: Bool) -> some View {
        let button = Button("输入许可证…") { showingLicense = true }
        if prominent {
            button.buttonStyle(PrimaryButtonStyle())
        } else {
            button.buttonStyle(SoftButtonStyle())
        }
    }
}

struct UpdateSection: View {
    @EnvironmentObject private var updater: Updater

    var body: some View {
        SettingsCard(
            String(localized: "更新"), symbol: "arrow.triangle.2.circlepath",
            disclosureID: SettingsDisclosureID.updates
        ) {
            Button("现在检查") { updater.checkForUpdates() }
                .buttonStyle(SoftButtonStyle())
                .controlSize(.small)
                .disabled(!updater.canCheckForUpdates)
        } content: {
            SettingsRow(
                String(localized: "自动检查更新"),
                detail: String(localized: "检查更新时会访问 GitHub 发布地址。")
            ) {
                Toggle(
                    "自动检查更新",
                    isOn: Binding(
                        get: { updater.automaticallyChecksForUpdates },
                        set: { updater.automaticallyChecksForUpdates = $0 })
                )
                .settingsSwitch()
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
            notice(tint: Theme.accent) {
                Text(
                    daysLeft == 1
                        ? String(localized: "试用可用：剩余 1 天。首次使用风扇控制时开始计时。")
                        : String(localized: "试用可用：剩余 \(String(daysLeft)) 天。首次使用风扇控制时开始计时。"))
            }
        case .expired:
            notice(tint: Theme.power) {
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
        let shape = RoundedRectangle(cornerRadius: 12, style: .continuous)
        let summary = HStack(spacing: 12) {
            SymbolBadge("key.fill", tint: tint, size: 28)
            VStack(alignment: .leading, spacing: 2) {
                Text("清晏 Pro")
                    .font(.app(.callout).weight(.semibold))
                text
                    .font(.app(.caption))
                    .foregroundStyle(.secondary)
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
        .background(shape.fill(tint.opacity(0.07)))
        .overlay(shape.strokeBorder(tint.opacity(0.2), lineWidth: 0.5))
        .accessibilityElement(children: .contain)
        .sheet(isPresented: $showingLicense) { ProLicenseSheet() }
    }
}

/// The license state in a word or two: green once licensed, the accent during the trial, amber
/// after it has ended.
private struct ProStatePill: View {
    let state: ProState

    var body: some View {
        let text = title
        StatusPill(title: text, color: color)
            .motion(Motion.status, value: state, moves: false)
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
        case .licensed: Theme.normalTemperature
        case .trial: Theme.accent
        case .expired: Theme.power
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
                IconTile("key.fill", tint: Theme.accentFill, size: 40)
                VStack(alignment: .leading, spacing: 4) {
                    Text("输入许可证").font(.app(.title2).weight(.semibold))
                    Text("粘贴完整的清晏 Pro 许可证。验证在本机完成，不会上传许可证。")
                        .font(.app(.callout))
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
            ZStack(alignment: .topLeading) {
                TextEditor(text: $licenseText)
                    .font(.app(.body).monospaced())
                    .scrollContentBackground(.hidden)
                    .focused($editorFocused)
                    .padding(.horizontal, 6)
                    .padding(.vertical, 8)
                    .accessibilityLabel("许可证文本")
                if licenseText.isEmpty {
                    // The licence format, as a hint; it is never read or submitted.
                    Text(verbatim: "HALCYON1-…")
                        .font(.app(.body).monospaced())
                        .foregroundStyle(.tertiary)
                        .padding(.horizontal, 11)
                        .padding(.vertical, 8)
                        .allowsHitTesting(false)
                        .accessibilityHidden(true)
                }
            }
            .frame(minHeight: 136)
            .background(field.fill(Color(nsColor: .textBackgroundColor)))
            .overlay(
                field.strokeBorder(
                    editorFocused ? Theme.accent.opacity(0.7) : Theme.rule,
                    lineWidth: editorFocused ? 2 : 1)
            )
            .animation(.easeOut(duration: 0.15), value: editorFocused)
            if let errorMessage {
                Label {
                    Text(errorMessage).fixedSize(horizontal: false, vertical: true)
                } icon: {
                    Image(systemName: "exclamationmark.triangle.fill")
                }
                .font(.app(.caption))
                .foregroundStyle(Theme.alarm)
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
        .frame(width: 520)
        .onAppear { editorFocused = true }
    }
}
