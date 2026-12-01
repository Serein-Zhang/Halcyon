import HalcyonCore
import HalcyonUI
import SwiftUI

struct SweepDeletionSheet: View {
    let prompt: SweepViewModel.DirectDeletionPrompt
    let onConfirm: () -> Void
    let onCancel: () -> Void

    /// Conditions of an irreversible action read as body text, never as faint metadata.
    private var metadataTint: Color { DesignTokens.Colors.textSecondary }

    private var allocatedSizeLabel: String {
        guard prompt.isSizeKnown else { return String(localized: "—") }
        let prefix = prompt.isSizeLowerBound ? "≥ " : ""
        return String(localized: "\(prefix)\(SweepFormat.bytes(prompt.allocatedBytes))")
    }

    var body: some View {
        VStack(alignment: .leading, spacing: DesignTokens.Spacing.x4) {
            VStack(alignment: .leading, spacing: DesignTokens.Spacing.x2) {
                Label {
                    Text(String(localized: "直接删除（不可撤销）"))
                        .foregroundStyle(DesignTokens.Colors.textPrimary)
                } icon: {
                    Image(systemName: "exclamationmark.triangle.fill")
                        .foregroundStyle(DesignTokens.Colors.statusCritical)
                }
                .font(.system(size: 15, weight: .semibold))
                .accessibilityAddTraits(.isHeader)
                Text(String(localized: "将永久删除 \(prompt.count) 项，分配大小共 \(allocatedSizeLabel)。这些项目不会进入废纸篓，删除后无法撤销。", locale: SweepFormat.pluralLocale()))
                    .monospacedDigit()
                    .font(DesignTokens.TypeSize.bodyFont)
                    .foregroundStyle(DesignTokens.Colors.textPrimary)
                    .fixedSize(horizontal: false, vertical: true)
                Text(String(localized: "删除的是所选文件夹及其当前全部内容（含扫描后新加入的内容），数量与大小以确认时的统计为准。"))
                    .font(DesignTokens.TypeSize.bodyFont)
                    .foregroundStyle(DesignTokens.Colors.textSecondary)
                    .fixedSize(horizontal: false, vertical: true)
            }

            VStack(alignment: .leading, spacing: DesignTokens.Spacing.x2) {
                ForEach(prompt.listedItems) { item in
                    deletionRow(for: item)
                }
                if prompt.unlistedRootCount > 0 {
                    Text(String(localized: "以及另外 \(prompt.unlistedRootCount) 个所选项目", locale: SweepFormat.pluralLocale()))
                        .font(DesignTokens.TypeSize.metadataFont)
                        .foregroundStyle(metadataTint)
                }
            }

            HairlineDivider()

            Text(String(localized: "此确认 1 分钟内有效，过期需重新确认。"))
                .font(DesignTokens.TypeSize.metadataFont)
                .foregroundStyle(metadataTint)
                .fixedSize(horizontal: false, vertical: true)

            HStack(spacing: DesignTokens.Spacing.x2) {
                Spacer(minLength: 0)
                Button("取消", action: onCancel)
                    .buttonStyle(SoftButtonStyle())
                    .keyboardShortcut(.defaultAction)
                Button(String(localized: "永久删除 \(prompt.count) 项", locale: SweepFormat.pluralLocale()), role: .destructive, action: onConfirm)
                    .buttonStyle(PrimaryButtonStyle(tint: DesignTokens.Colors.statusCritical))
            }
        }
        .padding(DesignTokens.Spacing.cardPadding)
        .frame(width: 440, alignment: .leading)
        .fixedSize(horizontal: false, vertical: true)
        .background(DesignTokens.Colors.surface)
        .onExitCommand(perform: onCancel)
    }

    private func deletionRow(for item: SweepViewModel.SelectedItem) -> some View {
        let parent = SweepFormat.displayPath(item.id.deletingLastPathComponent())
        let size = SweepFormat.size(item.usage, isComplete: item.isComplete)
        let symbol = item.category == .other
            ? (item.id.hasDirectoryPath ? "folder.fill" : "doc.fill") : item.category.symbol
        return HStack(alignment: .firstTextBaseline, spacing: DesignTokens.Spacing.x2) {
            Image(systemName: symbol)
                .font(DesignTokens.TypeSize.bodyFont)
                .foregroundStyle(DesignTokens.Colors.textSecondary)
                .frame(width: 16)
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: DesignTokens.Spacing.x1) {
                Text(item.name)
                    .font(DesignTokens.TypeSize.bodyFont)
                    .foregroundStyle(DesignTokens.Colors.textPrimary)
                    .lineLimit(1)
                    .truncationMode(.middle)
                Text(parent)
                    .font(DesignTokens.TypeSize.metadataFont)
                    .foregroundStyle(metadataTint)
                    .lineLimit(1)
                    .truncationMode(.middle)
                    .help(parent)
                if item.safety == .resetsApplicationState {
                    Label(item.safety.title, systemImage: item.safety.symbol)
                        .font(DesignTokens.TypeSize.metadataFont)
                        .foregroundStyle(DesignTokens.Colors.statusAttention)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            Text(size.text)
                .font(DesignTokens.TypeSize.metadataFont.monospacedDigit())
                .foregroundStyle(DesignTokens.Colors.textSecondary)
                .fixedSize(horizontal: true, vertical: false)
                .accessibilityLabel(size.accessibilityText)
        }
        .accessibilityElement(children: .combine)
    }
}
