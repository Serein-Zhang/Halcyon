import Foundation
import HalcyonCore
import HalcyonUI
import SwiftUI

private let proPurchaseURL = URL(string: "https://github.com/Serein-Zhang/Halcyon/releases/latest")!

struct ProSection: View {
    @ObservedObject private var access = ProAccess.shared
    @State private var showingLicense = false
    @State private var confirmingDeactivation = false
    @State private var errorMessage: String?

    var body: some View {
        Section {
            LabeledContent("状态") { ProStateText(state: access.state) }
            HStack {
                Button("输入许可证…") { showingLicense = true }
                Link("购买…", destination: proPurchaseURL)
                if case .licensed = access.state {
                    Button("停用许可证", role: .destructive) { confirmingDeactivation = true }
                }
            }
            if let errorMessage {
                Text(errorMessage).font(.app(.caption)).foregroundStyle(Theme.alarm)
            }
        } header: {
            Text("清晏 Pro")
        } footer: {
            Text("监测免费；首次使用风扇控制时开始 14 天试用。许可证在本机离线验证。")
                .font(.app(.caption)).foregroundStyle(.secondary)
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

    var body: some View {
        Section {
            Toggle(
                "自动检查更新",
                isOn: Binding(
                    get: { updater.automaticallyChecksForUpdates },
                    set: { updater.automaticallyChecksForUpdates = $0 }))
            Button("现在检查") { updater.checkForUpdates() }
                .disabled(!updater.canCheckForUpdates)
        } header: {
            Text("更新")
        } footer: {
            Text("检查更新时会访问 GitHub 发布地址。")
                .font(.app(.caption)).foregroundStyle(.secondary)
        }
    }
}

/// Shows the remaining trial as well as the blocked state, without starting the trial.
struct ProControlNotice: View {
    @ObservedObject private var access = ProAccess.shared
    @State private var showingLicense = false

    var body: some View {
        switch access.state {
        case .trial(let daysLeft):
            notice {
                Text(daysLeft == 1
                    ? String(localized: "试用可用：剩余 1 天。首次使用风扇控制时开始计时。")
                    : String(localized: "试用可用：剩余 \(String(daysLeft)) 天。首次使用风扇控制时开始计时。"))
            }
        case .expired:
            notice {
                Text("试用已结束。监测仍然免费；风扇控制需要清晏 Pro。")
            }
        case .licensed:
            EmptyView()
        }
    }

    private func notice<Message: View>(@ViewBuilder message: () -> Message) -> some View {
        VStack(alignment: .leading, spacing: 12) {
            CardHeader(String(localized: "清晏 Pro"), symbol: "key")
            message().foregroundStyle(.secondary)
            HStack {
                Button("输入许可证…") { showingLicense = true }
                Link("购买…", destination: proPurchaseURL)
            }
        }
        .padding(20)
        .frame(maxWidth: .infinity, alignment: .leading)
        .instrumentCard()
        .sheet(isPresented: $showingLicense) { ProLicenseSheet() }
    }
}

private struct ProStateText: View {
    let state: ProState

    var body: some View {
        switch state {
        case .licensed(let owner): Text("已授权给 \(owner)")
        case .trial(let daysLeft):
            Text(daysLeft == 1
                ? String(localized: "试用剩余 1 天")
                : String(localized: "试用剩余 \(String(daysLeft)) 天"))
        case .expired: Text("试用已结束")
        }
    }
}

private struct ProLicenseSheet: View {
    @Environment(\.dismiss) private var dismiss
    @ObservedObject private var access = ProAccess.shared
    @State private var licenseText = ""
    @State private var errorMessage: String?

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            Text("输入许可证").font(.app(.title2).weight(.semibold))
            Text("粘贴完整的清晏 Pro 许可证。验证在本机完成，不会上传许可证。")
                .foregroundStyle(.secondary)
            TextEditor(text: $licenseText)
                .font(.app(.body).monospaced())
                .frame(minHeight: 120)
                .overlay(RoundedRectangle(cornerRadius: 6).stroke(Theme.rule))
                .accessibilityLabel("许可证文本")
            if let errorMessage {
                Text(errorMessage).font(.app(.caption)).foregroundStyle(Theme.alarm)
            }
            HStack {
                Spacer()
                Button("取消") { dismiss() }
                Button("激活") {
                    do {
                        try access.activate(licenseText: licenseText)
                        dismiss()
                    } catch {
                        errorMessage = error.localizedDescription
                    }
                }
                .buttonStyle(.borderedProminent)
                .disabled(licenseText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
            }
        }
        .padding(24)
        .frame(width: 500)
    }
}
