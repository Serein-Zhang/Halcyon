import AppKit
import HalcyonCore
import HalcyonPlatform
import HalcyonUI
import SwiftUI

struct SweepNodeRow: View {
    static let safetyColumnWidth: CGFloat = 64
    static let compactSafetyColumnWidth: CGFloat = 18
    let node: SweepNode
    @ObservedObject var model: SweepViewModel
    let referenceAllocated: Int64?
    var tint: Color?
    var largestShare: Double? = nil
    var isHighlighted = false
    var isCompact = false
    var isRestExpanded: Bool?
    var onRevealRest: (() -> Void)?
    var onHoverChange: ((Bool) -> Void)?
    var isPreview = false
    var allowsNavigation = true
    var allowsSelection = true
    var showsLocationHint = false
    @Environment(\.sweepService) private var service
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.colorSchemeContrast) private var contrast
    @State private var isHovering = false
    @State private var quickLookURL: URL?
    @FocusState private var isKeyboardFocused: Bool

    private var selectionState: SweepViewModel.NodeSelectionState {
        allowsSelection ? model.selectionState(for: node) : .unavailable(.preview)
    }

    private var rowTint: Color {
        tint ?? DesignTokens.Colors.textTertiary
    }

    var body: some View {
        let selectionState = self.selectionState
        let explanation = SweepSelectionExplanation.reason(for: node, state: selectionState)
        let explanationText = explanation.map {
            String(localized: "\($0.title)。\($0.detail)")
        } ?? ""
        let sizeLabel = SweepFormat.size(node.usage, isComplete: node.isComplete)
        let isSelected = selectionState == .selected
        let isRemoved = selectionState == .removed
        let aggregateContentsDescription = node.aggregateContentsDescription
        let metadata = makeMetadata(
            explanation: explanation, aggregateContentsDescription: aggregateContentsDescription)
        let locationMetadata = showsLocationHint
            ? [node.locationScopeLabel, node.locationHint].compactMap { $0 }.joined(separator: " · ")
            : ""
        let metadataLine = isCompact
            ? [aggregateContentsDescription, locationMetadata]
                .compactMap { $0 }.filter { !$0.isEmpty }.joined(separator: " · ")
            : (locationMetadata.isEmpty ? metadata : "\(metadata) · \(locationMetadata)")
        let share = SweepRowMetrics.share(of: node.allocated, in: referenceAllocated)
        let shareText = SweepRowMetrics.shareText(share) ?? "—"
        let canShowChevron = canNavigateNow && node.isDrillable
        let accessibilityValue = makeAccessibilityValue(
            sizeLabel: sizeLabel, shareText: share == nil ? nil : shareText,
            aggregateContentsDescription: aggregateContentsDescription,
            explanation: explanation, explanationText: explanationText)
        let rowHint = makeRowHint(
            isSelected: isSelected, explanation: explanation, explanationText: explanationText)

        HStack(alignment: .center, spacing: DesignTokens.Spacing.x1) {
            selectionControl(
                state: selectionState, isSelected: isSelected, explanation: explanation,
                explanationText: explanationText)
                .frame(width: 18, height: 18)

            Button(action: activateRow) {
                HStack(alignment: .center, spacing: DesignTokens.Spacing.x1) {
                    rowIcon
                        .frame(width: 18, height: 18)

                    VStack(alignment: .leading, spacing: 1) {
                        HStack(spacing: DesignTokens.Spacing.x1) {
                            rowName
                                .font(DesignTokens.TypeSize.bodyFont)
                                .foregroundStyle(
                                    isRemoved
                                        ? DesignTokens.Colors.textTertiary
                                        : (node.kind == .aggregate
                                            ? DesignTokens.Colors.textSecondary
                                            : DesignTokens.Colors.textPrimary))
                                .strikethrough(isRemoved)
                            if isRemoved {
                                Text(String(localized: "已移除"))
                                    .font(DesignTokens.TypeSize.metadataFont)
                                    .foregroundStyle(DesignTokens.Colors.textTertiary)
                                    .fixedSize()
                            }
                        }
                        if !metadataLine.isEmpty {
                            Text(metadataLine)
                                .font(DesignTokens.TypeSize.metadataFont)
                                .foregroundStyle(DesignTokens.Colors.textSecondary)
                                .lineLimit(1)
                                .truncationMode(.middle)
                        }
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)

                    if node.safety == .resetsApplicationState {
                        SweepSafetyBadge(safety: node.safetyStyle, isCompact: isCompact)
                            .frame(
                                width: isCompact ? Self.compactSafetyColumnWidth : Self.safetyColumnWidth,
                                alignment: .leading)
                    } else {
                        Color.clear
                            .frame(
                                width: isCompact ? Self.compactSafetyColumnWidth : Self.safetyColumnWidth,
                                height: 18)
                            .accessibilityHidden(true)
                    }

                    Text(sizeLabel.text)
                        .font(SweepRowMetrics.sizeFont)
                        .foregroundStyle(sizeLabel.isUnknown
                            ? DesignTokens.Colors.textSecondary
                            : DesignTokens.Colors.textPrimary)
                        .fixedSize(horizontal: true, vertical: false)
                        .frame(width: SweepRowMetrics.sizeColumnWidth, alignment: .trailing)
                        .accessibilityLabel(sizeLabel.accessibilityText)

                    VStack(alignment: .trailing, spacing: DesignTokens.Spacing.x1) {
                        Text(shareText)
                            .font(SweepRowMetrics.shareFont)
                            .foregroundStyle(DesignTokens.Colors.textSecondary)
                        SweepShareBar(share: share, largest: largestShare, tint: rowTint)
                    }
                    .frame(width: SweepRowMetrics.shareColumnWidth, alignment: .trailing)
                    .accessibilityHidden(true)
                    Image(systemName: "chevron.right")
                        .font(.system(size: 10, weight: .semibold))
                        .foregroundStyle(DesignTokens.Colors.textTertiary)
                        .frame(width: SweepRowMetrics.chevronWidth)
                        .opacity(canShowChevron ? 1 : 0)
                        .offset(x: isHovering && canShowChevron && !reduceMotion ? 2 : 0)
                        .accessibilityHidden(true)
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .contentShape(Rectangle())
            }
            .buttonStyle(SweepNodeRowButtonStyle())
            .frame(maxWidth: .infinity)
            .focused($isKeyboardFocused)
            .disabled(!canActivateRow)
            .accessibilityLabel(node.displayName)
            .accessibilityValue(accessibilityValue)
            .accessibilityHint(Text(rowHint))
            .help(rowHelp(explanation: explanation, explanationText: explanationText))
        }
        .padding(.horizontal, DesignTokens.Spacing.x1)
        .frame(maxWidth: .infinity)
        .frame(minHeight: isCompact ? SweepRowMetrics.compactHeight : SweepRowMetrics.regularHeight)
        .background {
            RoundedRectangle(cornerRadius: DesignTokens.Corner.control, style: .continuous)
                .fill(isHovering || isHighlighted
                    ? (contrast == .increased
                        ? DesignTokens.Colors.pressFill
                        : DesignTokens.Colors.hoverFill)
                    : Color.clear)
        }
        .clipShape(RoundedRectangle(cornerRadius: DesignTokens.Corner.control, style: .continuous))
        .onHover { hovering in
            withAnimation(DesignTokens.Motion.animation(
                for: hovering ? .hoverIn : .hoverOut, reduceMotion: reduceMotion)) {
                isHovering = hovering
            }
            onHoverChange?(hovering || isKeyboardFocused)
        }
        .onChange(of: isKeyboardFocused) { focused in
            onHoverChange?(focused || isHovering)
        }
        .contextMenu {
            let menuState = self.selectionState
            if node.isDrillable && allowsNavigation {
                Button {
                    activateRow()
                } label: {
                    Label(String(localized: "进入"), systemImage: "folder")
                }
                .disabled(!canNavigateNow)
            }
            switch menuState {
            case .selectable, .selected:
                let isSelected = menuState == .selected
                Button {
                    withAnimation(DesignTokens.Motion.animation(for: .standard, reduceMotion: reduceMotion)) {
                        model.setSelected(self.selectionState != .selected, node: node)
                    }
                } label: {
                    Label(
                        isSelected ? String(localized: "移出清理") : String(localized: "加入清理"),
                        systemImage: isSelected ? "checkmark.circle" : "plus.circle")
                }
                .disabled(model.isBusy || !allowsSelection)
            default:
                EmptyView()
            }
            if node.kind != .aggregate, let url = node.url {
                Button {
                    quickLookURL = url
                } label: {
                    Label(String(localized: "快速查看"), systemImage: "eye")
                }
            }
            if allowsNavigation, let url = node.url {
                Button {
                    NSWorkspace.shared.activateFileViewerSelecting([url])
                } label: {
                    Label(String(localized: "在访达中显示"), systemImage: "arrow.up.forward.app")
                }
            }
        }
        .modifier(SweepQuickLookPreviewModifier(
            activeURL: $quickLookURL, targetURL: quickLookTargetURL))
    }


    @ViewBuilder
    private func selectionControl(
        state: SweepViewModel.NodeSelectionState,
        isSelected: Bool,
        explanation: SweepSelectionExplanation?,
        explanationText: String
    ) -> some View {
        switch state {
        case .selectable, .selected:
            Button {
                withAnimation(DesignTokens.Motion.animation(for: .standard, reduceMotion: reduceMotion)) {
                    model.setSelected(self.selectionState != .selected, node: node)
                }
            } label: {
                SweepSelectionMark(isSelected: isSelected)
            }
            .buttonStyle(.plain)
            .animation(DesignTokens.Motion.animation(for: .standard, reduceMotion: reduceMotion), value: isSelected)
            .disabled(model.isBusy || !allowsSelection)
            .help(isSelected ? String(localized: "移出清理") : String(localized: "加入清理"))
            .accessibilityLabel(isSelected ? String(localized: "移出清理") : String(localized: "加入清理"))
        case .coveredByAncestor:
            SweepSelectionMark(isSelected: true, isCovered: true)
                .accessibilityHidden(false)
                .help(explanationText)
                .accessibilityLabel(explanation?.title ?? "")
                .accessibilityValue(explanationText)
        case .unavailable(.aggregate):
            if let isRestExpanded, let onRevealRest {
                Button {
                    withAnimation(DesignTokens.Motion.animation(for: .standard, reduceMotion: reduceMotion)) {
                        onRevealRest()
                    }
                } label: {
                    Image(systemName: isRestExpanded ? "chevron.down" : "chevron.right")
                        .font(.system(size: 10, weight: .semibold))
                        .foregroundStyle(DesignTokens.Colors.textSecondary)
                }
                .buttonStyle(.plain)
                .disabled(!canNavigateNow)
                .help(explanationText)
                .accessibilityLabel(isRestExpanded ? String(localized: "收起其余项目") : String(localized: "展开其余项目"))
                .accessibilityValue(explanationText)
            } else {
                Color.clear.accessibilityHidden(true)
            }
        case .unavailable(.preview):
            Color.clear.accessibilityHidden(true)
        default:
            Image(systemName: explanation?.symbol ?? "circle")
                .font(.system(size: 13, weight: .medium))
                .foregroundStyle(contrast == .increased ? DesignTokens.Colors.textSecondary : DesignTokens.Colors.textTertiary)
                .help(explanationText)
                .accessibilityLabel(explanation?.title ?? "")
                .accessibilityValue(explanationText)
        }
    }

    @ViewBuilder
    private var nodeIcon: some View {
        if let owner = node.owner {
            SweepOwnerIcon(
                owner: owner, size: 18, fallbackSymbol: node.kindSymbol,
                fallbackTint: tint == nil ? node.category.color : DesignTokens.Colors.textSecondary)
        } else {
            Image(systemName: node.kindSymbol)
                .font(.system(size: 14, weight: .medium))
                .foregroundStyle(tint == nil ? node.category.color : DesignTokens.Colors.textSecondary)
                .accessibilityHidden(true)
        }
    }

    @ViewBuilder
    private var rowIcon: some View {
        nodeIcon
            .frame(width: 18, height: 18)
    }

    @ViewBuilder
    private var rowName: some View {
        if node.kind == .aggregate {
            ViewThatFits(in: .horizontal) {
                Text(node.displayName).fixedSize()
                Text(String(localized: "其余")).fixedSize()
            }
        } else {
            Text(node.displayName)
                .lineLimit(2)
                .truncationMode(node.nameTruncation)
        }
    }

    private func makeMetadata(
        explanation: SweepSelectionExplanation?,
        aggregateContentsDescription: String?
    ) -> String {
        var parts: [String] = []
        if let explanation, explanation.kind != .scanPreview {
            parts.append(explanation.title)
        } else {
            if let owner = node.owner { parts.append(owner.name) }
            parts.append(node.category.title)
        }
        if let aggregateContentsDescription { parts.append(aggregateContentsDescription) }
        return parts.joined(separator: " · ")
    }

    private func makeAccessibilityValue(
        sizeLabel: SweepSizeLabel,
        shareText: String?,
        aggregateContentsDescription: String?,
        explanation: SweepSelectionExplanation?,
        explanationText: String
    ) -> String {
        var parts = [sizeLabel.accessibilityText]
        if let shareText { parts.append("\(String(localized: "占比")) \(shareText)") }
        if let aggregateContentsDescription { parts.append(aggregateContentsDescription) }
        if node.safety == .resetsApplicationState { parts.append(String(localized: "会重置应用状态")) }
        if explanation == nil, node.isTrashOnly { parts.append(String(localized: "只能移入废纸篓，不能直接删除")) }
        if explanation != nil { parts.append(explanationText) }
        return parts.joined(separator: "。")
    }

    private func makeRowHint(
        isSelected: Bool,
        explanation: SweepSelectionExplanation?,
        explanationText: String
    ) -> String {
        if isPreview, !allowsSelection {
            return node.isDrillable && allowsNavigation
                ? String(localized: "扫描中可点按进入文件夹")
                : String(localized: "扫描完成后才能选择和清理")
        }
        if let isRestExpanded {
            return isRestExpanded ? String(localized: "收起其余项目") : String(localized: "展开其余项目")
        }
        if node.isDrillable, allowsNavigation { return String(localized: "进入此文件夹") }
        if explanation != nil { return explanationText }
        return isSelected ? String(localized: "取消清理选择") : String(localized: "切换清理选择")
    }
    private var quickLookTargetURL: URL? {
        guard isHovering || isKeyboardFocused, node.kind != .aggregate else { return nil }
        return node.url
    }

    /// 悬停提示写完整路径（名称可能被截断）；不可选时先写原因。
    private func rowHelp(explanation: SweepSelectionExplanation?, explanationText: String) -> String {
        guard let path = node.url?.path else { return explanationText }
        return explanation == nil ? path : "\(explanationText)\n\(path)"
    }

    private var canNavigateNow: Bool {
        allowsNavigation && (!model.isBusy || isPreview)
    }

    private var canActivateRow: Bool {
        if canNavigateNow && (node.isDrillable || onRevealRest != nil) { return true }
        guard !model.isBusy, allowsSelection else { return false }
        switch selectionState {
        case .selectable, .selected: return true
        default: return false
        }
    }

    private func activateRow() {
        guard canNavigateNow || (!model.isBusy && allowsSelection) else { return }
        let animation = DesignTokens.Motion.animation(for: .standard, reduceMotion: reduceMotion)
        if canNavigateNow, let onRevealRest {
            withAnimation(animation) { onRevealRest() }
        } else if canNavigateNow, node.isDrillable {
            withAnimation(animation) {
                _ = model.drill(into: node, using: service)
            }
        } else if !model.isBusy, allowsSelection {
            withAnimation(animation) {
                switch selectionState {
                case .selectable: model.setSelected(true, node: node)
                case .selected: model.setSelected(false, node: node)
                default: break
                }
            }
        }
    }
}
