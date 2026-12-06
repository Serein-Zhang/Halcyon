import Foundation
import HalcyonCore
import HalcyonPlatform
import HalcyonUI
import SwiftUI

struct SweepSmartCleanTierSection: View {
    let tier: SweepSmartCleanTier
    @ObservedObject private var model: SweepViewModel
    @ObservedObject var features: SweepFeaturesModel

    init(tier: SweepSmartCleanTier, model: SweepViewModel, features: SweepFeaturesModel) {
        self.tier = tier
        self.model = model
        self.features = features
    }

    private var iconTint: Color {
        switch tier {
        case .safe, .review: DesignTokens.Colors.textSecondary
        case .confirm: DesignTokens.Colors.statusAttention
        }
    }

    var body: some View {
        if let plan = features.smartCleanPlan {
            let suggestions = plan.suggestions(in: tier)
            let mark = plan.mark(for: tier, isRemoved: { model.isRemoved($0) })
            let totals = plan.totals(for: tier, isRemoved: { model.isRemoved($0) })
            let totalSize = SweepSmartCleanTotalSize(totals)
            let hasSelectableNodes = suggestions.contains { suggestion in
                suggestion.nodes.contains { node in
                    guard let url = node.url else { return false }
                    return node.canClean && !model.isRemoved(url)
                }
            }

            DesignCard(hoverable: false) {
                tierHeader(
                    mark: mark, totals: totals, totalSize: totalSize,
                    hasSelectableNodes: hasSelectableNodes)
            } content: {
                if suggestions.isEmpty {
                    Text(String(localized: "当前结果中没有符合该层级的建议。"))
                        .font(DesignTokens.TypeSize.bodyFont)
                        .foregroundStyle(DesignTokens.Colors.textTertiary)
                        .fixedSize(horizontal: false, vertical: true)
                } else {
                    LazyVStack(alignment: .leading, spacing: DesignTokens.Spacing.x1) {
                        ForEach(Array(suggestions.enumerated()), id: \.element.category) { entry in
                            if entry.offset > 0 { HairlineDivider() }
                            SweepSmartCleanCategoryRow(
                                suggestion: entry.element, plan: plan, model: model,
                                features: features)
                        }
                    }
                }
            }
        }
    }
    private func tierHeader(
        mark: SweepSmartCleanPlan.Mark,
        totals: SweepSmartCleanPlan.Totals,
        totalSize: SweepSmartCleanTotalSize,
        hasSelectableNodes: Bool
    ) -> some View {
        let selectionLabel = mark == .all
            ? String(localized: "取消选择")
            : String(localized: "选择本组")
        let title = HStack(alignment: .center, spacing: DesignTokens.Spacing.x2) {
            Image(systemName: tier.symbol)
                .font(.system(size: 13, weight: .medium))
                .foregroundStyle(iconTint)
                .accessibilityHidden(true)
            Text(tier.title)
                .font(.system(size: 13, weight: .semibold))
                .foregroundStyle(DesignTokens.Colors.textPrimary)
                .fixedSize(horizontal: false, vertical: true)
        }
        let totalReadout = HStack(alignment: .firstTextBaseline, spacing: DesignTokens.Spacing.x1) {
            Text(String(localized: "本组"))
            Text(totalSize.text)
            Text(verbatim: "·")
                .accessibilityHidden(true)
            Text(smartCleanItemCount(totals.count))
        }
        .font(.system(size: 13).monospacedDigit())
        .foregroundStyle(DesignTokens.Colors.textSecondary)
        .fixedSize(horizontal: true, vertical: false)
        let groupSelection = SweepSmartCleanCheckbox(
            mark: mark,
            label: selectionLabel,
            isDisabled: model.isBusy || !hasSelectableNodes,
            visibleLabel: selectionLabel
        ) {
            features.setSmartCleanSelected(mark != .all, tier: tier)
        }

        return VStack(alignment: .leading, spacing: DesignTokens.Spacing.x2) {
            ViewThatFits(in: .horizontal) {
                HStack(alignment: .center, spacing: DesignTokens.Spacing.x3) {
                    title
                    Spacer(minLength: DesignTokens.Spacing.x2)
                    VStack(alignment: .trailing, spacing: DesignTokens.Spacing.x1) {
                        totalReadout
                        groupSelection
                    }
                }
                VStack(alignment: .leading, spacing: DesignTokens.Spacing.x1) {
                    title
                    totalReadout
                    groupSelection
                }
            }
            Text(tier.summary)
                .font(.system(size: 13))
                .foregroundStyle(DesignTokens.Colors.textSecondary)
                .frame(maxWidth: .infinity, alignment: .leading)
                .fixedSize(horizontal: false, vertical: true)
        }
        .padding(.horizontal, DesignTokens.Spacing.x2)
        .padding(.vertical, DesignTokens.Spacing.x2)
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}

extension SweepSmartCleanTier {
    var title: String {
        switch self {
        case .safe: String(localized: "可放心清理")
        case .review: String(localized: "建议检查")
        case .confirm: String(localized: "需要确认")
        }
    }

    var symbol: String {
        switch self {
        case .safe: "checkmark.circle"
        case .review: "arrow.clockwise.circle"
        case .confirm: "exclamationmark.triangle"
        }
    }

    var summary: String {
        switch self {
        case .safe: String(localized: "可重新生成的缓存与临时数据；需要时应用可以重新创建。")
        case .review: String(localized: "可重新下载或编译的内容；清理后首次使用可能会更慢。")
        case .confirm: String(localized: "这些项目可能仍有用途；请先检查，再决定是否清理。")
        }
    }
}

private struct SweepSmartCleanCategoryRow: View {
    let suggestion: SweepCleanupSuggestion
    let plan: SweepSmartCleanPlan
    @ObservedObject private var model: SweepViewModel
    @ObservedObject private var features: SweepFeaturesModel
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var isHovered = false
    @State private var isExpanded = false

    init(
        suggestion: SweepCleanupSuggestion, plan: SweepSmartCleanPlan,
        model: SweepViewModel, features: SweepFeaturesModel
    ) {
        self.suggestion = suggestion
        self.plan = plan
        self.model = model
        self.features = features
    }

    private var mark: SweepSmartCleanPlan.Mark {
        plan.mark(for: suggestion.category, isRemoved: { model.isRemoved($0) })
    }

    private var totals: SweepSmartCleanPlan.Totals {
        plan.totals(for: suggestion.category, isRemoved: { model.isRemoved($0) })
    }

    private var totalSize: SweepSmartCleanTotalSize {
        SweepSmartCleanTotalSize(totals)
    }

    private var hasSelectableNodes: Bool {
        suggestion.nodes.contains { node in
            guard let url = node.url else { return false }
            return node.canClean && !model.isRemoved(url)
        }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack(alignment: .top, spacing: DesignTokens.Spacing.x2) {
                SweepSmartCleanCheckbox(
                    mark: mark,
                    label: String(localized: "\(suggestion.category.title) 全部选择"),
                    isDisabled: model.isBusy || !hasSelectableNodes
                ) {
                    features.setSmartCleanSelected(mark != .all, category: suggestion.category)
                }

                Button(action: toggleExpanded) {
                    HStack(alignment: .top, spacing: DesignTokens.Spacing.x2) {
                        VStack(alignment: .leading, spacing: DesignTokens.Spacing.x1) {
                            Text(suggestion.category.title)
                                .font(DesignTokens.TypeSize.cardTitleFont)
                                .foregroundStyle(DesignTokens.Colors.textPrimary)
                                .fixedSize(horizontal: false, vertical: true)
                            Text(suggestion.reason)
                                .font(DesignTokens.TypeSize.bodyFont)
                                .foregroundStyle(DesignTokens.Colors.textSecondary)
                                .fixedSize(horizontal: false, vertical: true)
                        }
                        .frame(maxWidth: .infinity, alignment: .leading)

                        VStack(alignment: .trailing, spacing: DesignTokens.Spacing.x1) {
                            Text(totalSize.text)
                                .font(DesignTokens.TypeSize.metadataFont.monospacedDigit())
                                .foregroundStyle(DesignTokens.Colors.textPrimary)
                                .fixedSize(horizontal: true, vertical: false)
                                .accessibilityLabel(String(localized: "类别占用大小"))
                                .accessibilityValue(totalSize.accessibilityText)
                            Text(smartCleanItemCount(totals.count))
                                .font(DesignTokens.TypeSize.metadataFont)
                                .foregroundStyle(DesignTokens.Colors.textTertiary)
                                .fixedSize(horizontal: true, vertical: false)
                                .accessibilityLabel(String(localized: "项目数"))
                                .accessibilityValue(SweepFormat.count(totals.count))
                        }

                        Image(systemName: isExpanded ? "chevron.down" : "chevron.right")
                            .font(DesignTokens.TypeSize.metadataFont)
                            .foregroundStyle(DesignTokens.Colors.textTertiary)
                            .padding(.top, DesignTokens.Spacing.x1)
                            .accessibilityHidden(true)
                    }
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel(suggestion.category.title)
                .accessibilityValue(
                    isExpanded
                        ? String(localized: "已展开") : String(localized: "已收起")
                )
                .accessibilityHint(String(localized: "查看建议包含的路径"))
            }

            if isExpanded {
                LazyVStack(alignment: .leading, spacing: DesignTokens.Spacing.x1) {
                    ForEach(suggestion.nodes) { node in
                        SweepSmartCleanNodeRow(
                            node: node, plan: plan, model: model, features: features)
                    }
                }
                .padding(.leading, DesignTokens.Spacing.x4)
                .padding(.top, DesignTokens.Spacing.x2)
                .transition(.opacity)
            }
        }
        .padding(.vertical, DesignTokens.Spacing.x3)
        .padding(.horizontal, DesignTokens.Spacing.x2)
        .background {
            RoundedRectangle(cornerRadius: DesignTokens.Corner.control)
                .fill(isHovered ? DesignTokens.Colors.hoverFill : Color.clear)
        }
        .onHover { isHovered = $0 }
        .animation(
            DesignTokens.Motion.animation(
                for: isHovered ? .hoverIn : .hoverOut, reduceMotion: reduceMotion),
            value: isHovered
        )
        .animation(
            DesignTokens.Motion.animation(for: .standard, reduceMotion: reduceMotion),
            value: isExpanded)
    }

    private func toggleExpanded() {
        withAnimation(DesignTokens.Motion.animation(for: .standard, reduceMotion: reduceMotion)) {
            isExpanded.toggle()
        }
    }
}

private struct SweepSmartCleanNodeRow: View {
    let node: SweepNode
    let plan: SweepSmartCleanPlan
    @ObservedObject private var model: SweepViewModel
    @ObservedObject private var features: SweepFeaturesModel

    init(
        node: SweepNode, plan: SweepSmartCleanPlan, model: SweepViewModel,
        features: SweepFeaturesModel
    ) {
        self.node = node
        self.plan = plan
        self.model = model
        self.features = features
    }

    private var url: URL? { node.url }

    private var isRemoved: Bool {
        guard let url else { return false }
        return model.isRemoved(url)
    }

    private var mark: SweepSmartCleanPlan.Mark {
        guard node.canClean, let url, !model.isRemoved(url) else { return .none }
        return plan.isSelected(url) ? .all : .none
    }

    private var unavailableDetail: String? {
        guard !isRemoved, !node.canClean else { return nil }
        return SweepSelectionExplanation.reason(for: node, state: model.selectionState(for: node))?
            .detail
            ?? String(localized: "此项目目前不可清理。")
    }

    private var displayPath: String {
        url.map { SweepFormat.displayPath($0) } ?? node.name
    }

    private var size: SweepSizeLabel {
        SweepFormat.size(node.usage, isComplete: node.isComplete)
    }

    var body: some View {
        HStack(alignment: .top, spacing: DesignTokens.Spacing.x2) {
            SweepSmartCleanCheckbox(
                mark: mark,
                label: String(localized: "\(displayPath) 清理选择"),
                isDisabled: model.isBusy || isRemoved || !node.canClean
            ) {
                guard !isRemoved, node.canClean, let url else { return }
                features.setSmartCleanSelected(!plan.isSelected(url), url: url)
            }

            VStack(alignment: .leading, spacing: DesignTokens.Spacing.x1) {
                Text(displayPath)
                    .font(DesignTokens.TypeSize.metadataFont)
                    .foregroundStyle(
                        node.canClean && !isRemoved
                            ? DesignTokens.Colors.textSecondary : DesignTokens.Colors.textTertiary
                    )
                    .textSelection(.enabled)
                    .fixedSize(horizontal: false, vertical: true)
                if isRemoved {
                    Label(String(localized: "已移入废纸篓"), systemImage: "checkmark.circle")
                        .font(DesignTokens.TypeSize.metadataFont)
                        .foregroundStyle(DesignTokens.Colors.textTertiary)
                } else if let unavailableDetail {
                    Text(unavailableDetail)
                        .font(DesignTokens.TypeSize.metadataFont)
                        .foregroundStyle(DesignTokens.Colors.textTertiary)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)

            Text(size.text)
                .font(DesignTokens.TypeSize.metadataFont.monospacedDigit())
                .foregroundStyle(
                    size.isUnknown
                        ? DesignTokens.Colors.textTertiary : DesignTokens.Colors.textSecondary
                )
                .fixedSize(horizontal: true, vertical: false)
                .accessibilityLabel(String(localized: "大小"))
                .accessibilityValue(size.accessibilityText)
        }
        .padding(.vertical, DesignTokens.Spacing.x1)
    }
}

private struct SweepSmartCleanCheckbox: View {
    let mark: SweepSmartCleanPlan.Mark
    let label: String
    let isDisabled: Bool
    var visibleLabel: String? = nil
    let action: () -> Void
    @Environment(\.colorSchemeContrast) private var contrast
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    private var stateLabel: String {
        switch mark {
        case .none: String(localized: "未选中")
        case .some: String(localized: "部分选中")
        case .all: String(localized: "已选中")
        }
    }

    private var fill: Color {
        switch mark {
        case .none: Color.clear
        case .some: DesignTokens.Colors.accentSurface
        case .all: DesignTokens.Colors.accentFill
        }
    }

    private var foreground: Color {
        switch mark {
        case .none: DesignTokens.Colors.textTertiary
        case .some: DesignTokens.Colors.accentText
        case .all: DesignTokens.Colors.primaryButtonForeground
        }
    }

    var body: some View {
        Button(action: action) {
            HStack(spacing: DesignTokens.Spacing.x1) {
                ZStack {
                    Circle()
                        .fill(fill)
                        .overlay {
                            Circle().strokeBorder(
                                mark == .none ? DesignTokens.Colors.textTertiary : Color.clear,
                                lineWidth: contrast == .increased ? 2 : 1)
                        }
                    if mark != .none {
                        Image(systemName: mark == .some ? "minus" : "checkmark")
                            .font(.system(size: 10, weight: .bold))
                            .foregroundStyle(foreground)
                            .accessibilityHidden(true)
                    }
                }
                .frame(width: 18, height: 18)
                .frame(width: 28, height: 28)
                if let visibleLabel {
                    Text(visibleLabel)
                        .font(DesignTokens.TypeSize.metadataFont)
                        .foregroundStyle(
                            isDisabled ? DesignTokens.Colors.textTertiary
                                : mark == .none ? DesignTokens.Colors.textSecondary
                                    : DesignTokens.Colors.accentText)
                        .fixedSize(horizontal: true, vertical: false)
                }
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .disabled(isDisabled)
        .accessibilityLabel(label)
        .accessibilityValue(stateLabel)
        .animation(
            DesignTokens.Motion.animation(for: .standard, reduceMotion: reduceMotion),
            value: mark)
    }
}

private struct SweepSmartCleanTotalSize {
    let text: String
    let accessibilityText: String

    init(_ totals: SweepSmartCleanPlan.Totals) {
        let bytes = SweepFormat.bytes(totals.allocated)
        if totals.isLowerBound {
            if totals.allocated > 0 {
                text = "≥ \(bytes)"
                accessibilityText = String(localized: "至少 \(bytes)")
            } else {
                text = "—"
                accessibilityText = String(localized: "部分项目大小未知")
            }
        } else {
            text = bytes
            accessibilityText = bytes
        }
    }
}

func smartCleanItemCount(_ count: Int) -> String {
    String(localized: "\(count) 项", locale: SweepFormat.pluralLocale())
}
