import HalcyonCore
import HalcyonUI
import SwiftUI

struct SweepDeletionSheet: View {
    let prompt: SweepViewModel.DirectDeletionPrompt
    let onConfirm: () -> Void
    let onCancel: () -> Void

    private var visibleItems: [SweepViewModel.SelectedItem] {
        Array(prompt.items.prefix(5))
    }

    private var allocatedSizeLabel: String {
        guard prompt.items.contains(where: { $0.usage != nil }) else {
            return String(localized: "—")
        }
        let lowerBound = prompt.items.contains { $0.usage == nil || !$0.isComplete }
        let prefix = lowerBound ? "≥ " : ""
        return String(localized: "\(prefix)\(SweepFormat.bytes(prompt.allocatedBytes))")
    }


    var body: some View {
        VStack(alignment: .leading, spacing: DesignTokens.Spacing.x4) {
            VStack(alignment: .leading, spacing: DesignTokens.Spacing.x2) {
                Label {
                    Text("直接删除（不可撤销）")
                        .foregroundStyle(DesignTokens.Colors.textPrimary)
                } icon: {
                    Image(systemName: "exclamationmark.triangle.fill")
                        .foregroundStyle(DesignTokens.Colors.statusCritical)
                }
                .font(.system(size: 15, weight: .semibold))
                .accessibilityAddTraits(.isHeader)
                Text("将永久删除 \(SweepFormat.count(prompt.count)) 项，分配大小共 \(allocatedSizeLabel)。这些项目不会进入废纸篓，删除后无法撤销。")
                    .font(DesignTokens.TypeSize.bodyFont)
                    .foregroundStyle(DesignTokens.Colors.textPrimary)
                    .fixedSize(horizontal: false, vertical: true)
            }

            VStack(alignment: .leading, spacing: DesignTokens.Spacing.x2) {
                ForEach(visibleItems) { item in
                    HStack(spacing: DesignTokens.Spacing.x2) {
                        Text(item.name)
                            .font(DesignTokens.TypeSize.bodyFont)
                            .foregroundStyle(DesignTokens.Colors.textPrimary)
                            .lineLimit(1)
                            .truncationMode(.middle)
                            .frame(maxWidth: .infinity, alignment: .leading)
                        Text(SweepFormat.size(item.usage, isComplete: item.isComplete).text)
                            .font(DesignTokens.TypeSize.metadataFont.monospacedDigit())
                            .foregroundStyle(DesignTokens.Colors.textSecondary)
                    }
                }
                if prompt.count > visibleItems.count {
                    Text("以及另外 \(SweepFormat.count(prompt.count - visibleItems.count)) 项")
                        .font(DesignTokens.TypeSize.metadataFont)
                        .foregroundStyle(DesignTokens.Colors.textTertiary)
                }
            }

            Text("此确认 1 分钟内有效，过期需重新确认。")
                .font(DesignTokens.TypeSize.metadataFont)
                .foregroundStyle(DesignTokens.Colors.textTertiary)
                .fixedSize(horizontal: false, vertical: true)

            HStack(spacing: DesignTokens.Spacing.x2) {
                Spacer(minLength: 0)
                Button("取消", action: onCancel)
                    .buttonStyle(SoftButtonStyle())
                    .keyboardShortcut(.defaultAction)
                Button("永久删除 \(SweepFormat.count(prompt.count)) 项", action: onConfirm)
                    .buttonStyle(PrimaryButtonStyle(tint: DesignTokens.Colors.statusCritical))
            }
        }
        .padding(DesignTokens.Spacing.cardPadding)
        .frame(width: 440, alignment: .leading)
        .fixedSize(horizontal: false, vertical: true)
        .background(DesignTokens.Colors.surface)
        .onExitCommand(perform: onCancel)
    }
}
