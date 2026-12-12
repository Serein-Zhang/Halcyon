import HalcyonUI
import SwiftUI

/// Sheets the About card can present; one `.sheet(item:)` keeps macOS 13 from dropping either.
private enum AboutSheet: String, Identifiable {
    case privacy, licenses

    var id: Self { self }
}

/// The app's version, author and project links, open-source licenses, reading sources, and
/// privacy details.
struct AboutCard: View {
    @State private var presentedSheet: AboutSheet?

    var body: some View {
        SettingsCard(
            String(localized: "清晏 · Halcyon"), symbol: "info.circle",
            note: String(localized: "版本、作者、开源许可、读数来源与隐私说明。")
        ) {
            SettingsRow(String(localized: "版本")) {
                Text(verbatim: AppVersion.current.display)
                    .font(DesignTokens.TypeSize.bodyFont.monospacedDigit())
                    .foregroundStyle(DesignTokens.Colors.textSecondary)
                    .textSelection(.enabled)
            }
            SettingsDivider()
            SettingsRow(String(localized: "作者")) {
                Link(destination: HelpLinks.author) {
                    HStack(spacing: 3) {
                        Text(verbatim: HelpLinks.authorName)
                        Image(systemName: "arrow.up.right")
                            .font(DesignTokens.TypeSize.metadataFont)
                            .accessibilityHidden(true)
                    }
                }
                .buttonStyle(QuietButtonStyle(isLink: true))
                .help("在浏览器中打开作者的 GitHub 主页")
                .accessibilityLabel(Text("作者 \(HelpLinks.authorName)"))
            }
            SettingsDivider()
            SettingsRow(
                String(localized: "项目主页"),
                detail: String(localized: "开源软件 · MIT 许可证")) {
                Link(destination: HelpLinks.repository) {
                    HStack(spacing: 3) {
                        Text(verbatim: "GitHub")
                        Image(systemName: "arrow.up.right")
                            .font(DesignTokens.TypeSize.metadataFont)
                            .accessibilityHidden(true)
                    }
                }
                .buttonStyle(QuietButtonStyle(isLink: true))
                .help("在浏览器中打开清晏的 GitHub 仓库")
                .accessibilityLabel("项目主页：GitHub")
            }
            SettingsDivider()
            SettingsRow(
                String(localized: "开源许可"),
                detail: String(localized: "清晏 MIT 许可证、第三方声明与 Sparkle 许可原文")) {
                Button("查看许可…") { presentedSheet = .licenses }
                    .buttonStyle(SoftButtonStyle())
                    .controlSize(.small)
                    .help("在应用内查看随附的许可证与第三方声明，不联网")
            }
            SettingsDivider()
            SettingsRow(String(localized: "隐私")) {
                Button("隐私说明…") { presentedSheet = .privacy }
                    .buttonStyle(SoftButtonStyle())
                    .controlSize(.small)
            }
            SettingsDivider()
            VStack(alignment: .leading, spacing: 10) {
                Text("读数来源")
                    .font(.system(size: 11, weight: .medium))
                    .foregroundStyle(DesignTokens.Colors.textTertiary)
                    .accessibilityAddTraits(.isHeader)
                VStack(alignment: .leading, spacing: 10) {
                    note(
                        "温度：IOHID 温度传感器（芯片 die、NAND、电池等，按自身名称归类）；SMC T*** 原始键按原名显示，不推断含义。",
                        symbol: "thermometer.medium")
                    note(
                        "风扇：SMC 实际转速、最低/最高与控制器目标（F#Ac/F#Mn/F#Mx/F#Tg）。功耗：SMC PSTR 与 PDTR。CPU：主机处理器负载统计。",
                        symbol: "fanblades")
                    note(
                        "系统热压力来自 macOS（thermalState），与温度、风扇转速是不同的量。",
                        symbol: "gauge.with.dots.needle.33percent")
                    note("读不到或不可信的值显示为「—」，不会以 0 代替。", symbol: "minus.circle")
                    note(
                        "风扇控制由后台助手执行；支持的 Apple 芯片 Mac 中，仅 Mac17,9 经验证，其他机型为测试版。Intel Mac 只提供监测。",
                        symbol: "lock.shield")
                }
            }
            .padding(.top, 16)
            .padding(.bottom, 12)
        }
        .sheet(item: $presentedSheet) { sheet in
            switch sheet {
            case .privacy: PrivacyDetailsView()
            case .licenses: LicenseNoticesView()
            }
        }
    }

    private func note(_ text: LocalizedStringKey, symbol: String) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 10) {
            Image(systemName: symbol)
                .font(.system(size: 12, weight: .medium))
                .foregroundStyle(DesignTokens.Colors.textTertiary)
                .frame(width: 16)
                .accessibilityHidden(true)
            Text(text)
                .font(.system(size: 12))
                .foregroundStyle(DesignTokens.Colors.textSecondary)
                .lineSpacing(3)
                .fixedSize(horizontal: false, vertical: true)
        }
    }
}
