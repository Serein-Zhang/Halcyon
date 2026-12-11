import HalcyonCore
import HalcyonUI
import SwiftUI

struct ExtensionTrustSheet: View {
    let definition: ExtensionDefinition
    let isChange: Bool
    let isApproving: Bool
    let errorMessage: String?
    let isOutdated: Bool
    let onConfirm: () -> Void
    let onRecheck: () -> Void
    let onCancel: () -> Void

    @FocusState private var cancelButtonFocused: Bool

    private var title: Text {
        if isChange {
            return Text(String(localized: "「\(definition.manifest.name)」的内容已改动"))
        }
        return Text(String(localized: "信任并启用「\(definition.manifest.name)」？"))
    }

    private var subtitle: String {
        if isChange {
            return String(localized: "manifest.json 或入口文件与你上次确认时不同，清晏已暂停运行它。确认后恢复原先的启用状态。")
        }
        return String(localized: "确认后清晏会立即运行它一次，之后按运行间隔定时运行。")
    }

    var body: some View {
        VStack(spacing: 0) {
            ScrollView {
                VStack(alignment: .leading, spacing: DesignTokens.Spacing.x4) {
                    VStack(alignment: .leading, spacing: DesignTokens.Spacing.x2) {
                        title
                            .font(.system(size: 18, weight: .semibold))
                            .foregroundStyle(DesignTokens.Colors.textPrimary)
                            .fixedSize(horizontal: false, vertical: true)
                            .accessibilityAddTraits(.isHeader)
                        Text(subtitle)
                            .font(DesignTokens.TypeSize.bodyFont)
                            .foregroundStyle(DesignTokens.Colors.textSecondary)
                            .fixedSize(horizontal: false, vertical: true)
                    }

                    if definition.isQuarantined {
                        SettingsMessage(
                            String(localized: "这个扩展来自互联网下载。只有在你信任它的来源并检查过代码后再继续。"),
                            tint: DesignTokens.Colors.statusAttention,
                            symbol: "exclamationmark.triangle.fill")
                    }

                    VStack(alignment: .leading, spacing: DesignTokens.Spacing.x2) {
                        detailRow(label: String(localized: "名称"), value: definition.manifest.name)
                        detailRow(label: String(localized: "标识符"), value: definition.manifest.id)
                        detailRow(label: String(localized: "版本"), value: definition.manifest.version)
                        detailRow(
                            label: String(localized: "作者"),
                            value: definition.manifest.author ?? String(localized: "未填写"),
                            isTertiary: definition.manifest.author == nil)
                        detailRow(label: String(localized: "文件夹"), value: definition.directory.path, isPath: true)
                        detailRow(label: String(localized: "入口文件"), value: definition.manifest.entry, isPath: true)
                        detailRow(
                            label: String(localized: "运行间隔"),
                            value: ExtensionPresentation.intervalText(seconds: definition.manifest.interval))
                        detailRow(
                            label: String(localized: "接收读数"),
                            value: definition.manifest.readings
                                ? String(localized: "是，会收到温度、风扇、电池等当前读数")
                                : String(localized: "否"))
                        detailRow(
                            label: String(localized: "来源"),
                            value: definition.isQuarantined
                                ? String(localized: "来自互联网下载") : String(localized: "本机文件"))
                    }

                    VStack(alignment: .leading, spacing: DesignTokens.Spacing.x2) {
                        warningRow(
                            String(localized: "扩展以你的用户权限运行，能读写你能访问的文件，也能联网。"),
                            symbol: "person.fill")
                        warningRow(
                            String(localized: "清晏不会让扩展接触风扇控制或后台助手。"),
                            symbol: "fanblades")
                        warningRow(
                            String(localized: "信任只覆盖 manifest.json 和入口文件；入口另外读取或调用的文件改了，清晏不会察觉。"),
                            symbol: "touchid")
                        warningRow(
                            String(localized: "这不是沙盒。只运行你了解并信任的程序。"),
                            symbol: "exclamationmark.shield")
                    }

                    if let errorMessage {
                        Text(errorMessage)
                            .font(DesignTokens.TypeSize.bodyFont)
                            .foregroundStyle(DesignTokens.Colors.statusCritical)
                            .fixedSize(horizontal: false, vertical: true)
                            .textSelection(.enabled)
                    }

                    if isOutdated {
                        VStack(alignment: .leading, spacing: DesignTokens.Spacing.x2) {
                            Text("扩展在你查看期间又有改动。请重新检查后再确认。")
                                .font(DesignTokens.TypeSize.bodyFont)
                                .foregroundStyle(DesignTokens.Colors.statusAttention)
                                .fixedSize(horizontal: false, vertical: true)
                            Button("重新检查", action: onRecheck)
                                .buttonStyle(SoftButtonStyle())
                                .disabled(isApproving)
                        }
                    }
                }
                .padding(24)
                .frame(maxWidth: .infinity, alignment: .leading)
            }
            .frame(maxHeight: 620)

            HairlineDivider()

            HStack(spacing: DesignTokens.Spacing.x2) {
                if isApproving {
                    BusyIndicator(size: 14, label: String(localized: "正在确认"))
                        .accessibilityHidden(true)
                    Text("正在确认…")
                        .font(DesignTokens.TypeSize.metadataFont)
                        .foregroundStyle(DesignTokens.Colors.textSecondary)
                }
                Spacer(minLength: 0)
                Button("取消", action: onCancel)
                    .buttonStyle(SoftButtonStyle())
                    .keyboardShortcut(.cancelAction)
                    .focused($cancelButtonFocused)
                    .disabled(isApproving)
                Button(isChange ? String(localized: "重新信任") : String(localized: "信任并启用"), action: onConfirm)
                    .buttonStyle(PrimaryButtonStyle())
                    .disabled(isApproving || isOutdated)
            }
            .padding(.horizontal, 24)
            .padding(.vertical, 14)
        }
        .frame(width: 520)
        .fixedSize(horizontal: false, vertical: true)
        .foregroundStyle(DesignTokens.Colors.textPrimary)
        .background(DesignTokens.Colors.canvas)
        .tint(DesignTokens.Colors.accent)
        .defaultFocus($cancelButtonFocused, true)
        .onAppear { cancelButtonFocused = true }
        .onExitCommand(perform: onCancel)
    }

    private func detailRow(
        label: String,
        value: String,
        isTertiary: Bool = false,
        isPath: Bool = false
    ) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: DesignTokens.Spacing.x2) {
            Text(label)
                .font(DesignTokens.TypeSize.metadataFont)
                .foregroundStyle(DesignTokens.Colors.textTertiary)
                .frame(width: 78, alignment: .leading)
            Group {
                if isPath {
                    Text(verbatim: value)
                        .font(.system(size: 13).monospaced())
                        .lineLimit(1)
                        .truncationMode(.middle)
                        .help(value)
                        .textSelection(.enabled)
                } else {
                    Text(verbatim: value)
                        .font(DesignTokens.TypeSize.bodyFont)
                        .fixedSize(horizontal: false, vertical: true)
                        .textSelection(.enabled)
                }
            }
            .foregroundStyle(isTertiary ? DesignTokens.Colors.textTertiary : DesignTokens.Colors.textPrimary)
            .frame(maxWidth: .infinity, alignment: .leading)
        }
    }

    private func warningRow(_ text: String, symbol: String) -> some View {
        HStack(alignment: .top, spacing: DesignTokens.Spacing.x2) {
            Image(systemName: symbol)
                .font(.system(size: 11))
                .foregroundStyle(DesignTokens.Colors.textSecondary)
                .frame(width: 14)
                .accessibilityHidden(true)
            Text(text)
                .font(DesignTokens.TypeSize.bodyFont)
                .foregroundStyle(DesignTokens.Colors.textSecondary)
                .fixedSize(horizontal: false, vertical: true)
        }
    }
}
