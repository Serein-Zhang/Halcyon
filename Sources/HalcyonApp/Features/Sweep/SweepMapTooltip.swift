import HalcyonCore
import HalcyonUI
import SwiftUI

/// A single, non-interactive description shared by mouse, list and keyboard pointing.
struct SweepMapTooltip: View {
    let node: SweepNode
    let color: Color
    let referenceAllocated: Int64?
    let selectionState: SweepViewModel.NodeSelectionState
    var explanation: SweepSelectionExplanation?
    var isPreview = false
    @Environment(\.colorSchemeContrast) private var contrast

    private var reason: SweepSelectionExplanation? {
        explanation ?? SweepSelectionExplanation.reason(for: node, state: selectionState)
    }
    private var secondary: Color {
        contrast == .increased ? DesignTokens.Colors.textPrimary : DesignTokens.Colors.textSecondary
    }

    var body: some View {
        VStack(alignment: .leading, spacing: DesignTokens.Spacing.x1) {
            HStack(spacing: DesignTokens.Spacing.x2) {
                RoundedRectangle(cornerRadius: 2, style: .continuous)
                    .fill(color)
                    .frame(width: 9, height: 9)
                Text(node.displayName)
                    .font(DesignTokens.TypeSize.cardTitleFont)
                    .foregroundStyle(DesignTokens.Colors.textPrimary)
                    .lineLimit(1)
                    .truncationMode(node.nameTruncation)
            }

            if let url = node.url {
                Text(SweepFormat.displayPath(url))
                    .font(DesignTokens.TypeSize.metadataFont)
                    .foregroundStyle(secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            if let locationHint = node.locationHint {
                HStack(spacing: DesignTokens.Spacing.x1) {
                    if let scope = node.locationScopeLabel {
                        Text(scope)
                    }
                    Text(String(localized: "上级目录"))
                    Text(locationHint)
                }
                .font(DesignTokens.TypeSize.metadataFont)
                .foregroundStyle(secondary)
                .fixedSize(horizontal: false, vertical: true)
            }


            ViewThatFits(in: .horizontal) {
                HStack(spacing: DesignTokens.Spacing.x1) {
                    sizeText
                    Text("·")
                    shareText
                }
                .fixedSize()
                VStack(alignment: .leading, spacing: 2) {
                    sizeText
                    shareText
                }
                .fixedSize(horizontal: true, vertical: false)
            }
            .font(DesignTokens.TypeSize.metadataFont.monospacedDigit())
            .foregroundStyle(secondary)

            if !ownerAndCategory.isEmpty {
                Text(ownerAndCategory)
                    .font(DesignTokens.TypeSize.metadataFont)
                    .foregroundStyle(secondary)
                    .lineLimit(2)
            }

            if let reason {
                Text(reason.title)
                    .font(DesignTokens.TypeSize.metadataFont)
                    .foregroundStyle(DesignTokens.Colors.textPrimary)
                Text(reason.detail)
                    .font(DesignTokens.TypeSize.metadataFont)
                    .foregroundStyle(secondary)
                    .fixedSize(horizontal: false, vertical: true)
            } else if node.safety == .resetsApplicationState {
                Text(String(localized: "删除后相关应用可能丢失本地设置或缓存。"))
                    .font(DesignTokens.TypeSize.metadataFont)
                    .foregroundStyle(DesignTokens.Colors.statusAttention)
                    .fixedSize(horizontal: false, vertical: true)
            } else {
                Text(String(localized: "可清理"))
                    .font(DesignTokens.TypeSize.metadataFont)
                    .foregroundStyle(secondary)
            }

            if reason == nil, node.isTrashOnly {
                Label(String(localized: "只能移入废纸篓，不能直接删除"), systemImage: "trash")
                    .font(DesignTokens.TypeSize.metadataFont)
                    .foregroundStyle(secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            if let hint {
                Text(hint)
                    .font(DesignTokens.TypeSize.metadataFont)
                    .foregroundStyle(secondary)
                    .fixedSize(horizontal: false, vertical: true)
                    .padding(.top, DesignTokens.Spacing.x1)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(DesignTokens.Spacing.x3)
        .background(DesignTokens.Colors.floatingSurface, in: shape)
        .overlay { shape.strokeBorder(DesignTokens.Colors.hairline, lineWidth: 1) }
        .shadow(color: DesignTokens.Colors.floatingShadow, radius: 12, x: 0, y: 5)
    }

    private var shape: RoundedRectangle {
        RoundedRectangle(cornerRadius: DesignTokens.Corner.control, style: .continuous)
    }
    private var sizeText: some View {
        Text(SweepFormat.size(node.usage, isComplete: node.isComplete).text)
            .foregroundStyle(DesignTokens.Colors.textPrimary)
            .fixedSize()
    }
    private var shareText: some View {
        let share = SweepFormat.share(node.allocated, of: referenceAllocated) ?? "—"
        return Text(String(localized: "占本层 \(share)"))
            .fixedSize()
    }
    private var ownerAndCategory: String {
        var parts: [String] = []
        if let owner = node.owner { parts.append(owner.name) }
        if node.category != .other { parts.append(node.category.title) }
        return parts.joined(separator: " · ")
    }
    private var hint: String? {
        if isPreview {
            guard reason == nil else { return nil }
            if #available(macOS 14.0, *) {
                return selectionState == .selected
                    ? String(localized: "点按进入文件夹 · 空格移出清理")
                    : String(localized: "点按进入文件夹 · 空格加入清理")
            }
            return String(localized: "点按进入文件夹")
        }
        if node.kind == .aggregate, !node.children.isEmpty { return String(localized: "点按在列表中展开") }
        guard reason == nil else { return nil }
        if node.isDrillable {
            if #available(macOS 14.0, *) {
                return selectionState == .selected
                    ? String(localized: "点按进入 · 空格移出清理")
                    : String(localized: "点按进入 · 空格加入清理")
            }
            return String(localized: "点按进入")
        }
        return selectionState == .selected ? String(localized: "点按移出清理") : String(localized: "点按加入清理")
    }
}
