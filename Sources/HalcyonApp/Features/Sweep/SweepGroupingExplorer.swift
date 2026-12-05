import AppKit
import HalcyonCore
import HalcyonPlatform
import HalcyonUI
import SwiftUI

struct SweepGroupingExplorer: View {
    let root: SweepNode
    @ObservedObject var model: SweepViewModel
    let byOwner: Bool
    @ObservedObject private var groupingCache: SweepGroupingCache
    @State private var expanded: Set<SweepGroup.Key> = []
    @State private var pointer: SweepGroupPointer?
    @State private var width: CGFloat = 0
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    init(root: SweepNode, model: SweepViewModel, byOwner: Bool) {
        self.root = root
        self.model = model
        self.byOwner = byOwner
        _groupingCache = ObservedObject(wrappedValue: model.groupingCache)
    }

    private var groupingMode: SweepGroupingMode { byOwner ? .owner : .category }

    private var groupCacheKey: SweepGroupingCache.Key? {
        guard let result = model.scanResult else { return nil }
        return SweepGroupingCache.Key(
            scanID: result.id, revision: model.resultTreeRevision, mode: groupingMode)
    }

    private func requestGrouping() {
        guard let result = model.scanResult else { return }
        model.groupingCache.request(
            root: root, scanID: result.id, revision: model.resultTreeRevision, mode: groupingMode)
    }


    var body: some View {
        let key = groupCacheKey
        VStack(alignment: .leading, spacing: DesignTokens.Spacing.x2) {
            if let key, let result = groupingCache.result(for: key) {
                groupedContent(result, key: key)
            } else if key != nil {
                BusyIndicator(size: 14)
                    .frame(maxWidth: .infinity, minHeight: 80)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .onAppear(perform: requestGrouping)
        .onChange(of: groupCacheKey) { _ in requestGrouping() }
        .onChange(of: byOwner) { _ in pointer = nil }
        .background {
            GeometryReader { geometry in
                Color.clear
                    .onAppear { width = geometry.size.width }
                    .onChange(of: geometry.size.width) { width = $0 }
            }
        }
    }

    private func groupedContent(_ result: SweepGroupingResult, key: SweepGroupingCache.Key) -> some View {
        let groups = result.groups
        let largestGroupShare = groups.first.flatMap { group in
            SweepRowMetrics.share(
                of: (group.allocated > 0 || group.unknownCount == 0) ? group.allocated : nil,
                in: root.allocated)
        }
        let folded = result.map.foldedIDs
        return VStack(alignment: .leading, spacing: 0) {
            if groups.isEmpty {
                Text(byOwner ? String(localized: "没有可归属的应用项目。") : String(localized: "没有可归类的项目。"))
                    .font(DesignTokens.TypeSize.bodyFont)
                    .foregroundStyle(DesignTokens.Colors.textSecondary)
                    .fixedSize(horizontal: false, vertical: true)
            } else {
                if result.map.measuredCount > 0 {
                    VStack(alignment: .leading, spacing: DesignTokens.Spacing.x2) {
                        SweepGroupMap(
                            result: result, cacheKey: key, model: model, expanded: $expanded, pointer: $pointer)
                            .frame(height: width >= 760 ? 240 : 200)
                        SweepGroupReadout(result: result, pointer: pointer, total: root.allocated, byOwner: byOwner)
                    }
                    .padding(.bottom, DesignTokens.Spacing.x2)
                }
                LazyVStack(alignment: .leading, spacing: 2) {
                    ForEach(result.groups) { group in
                        let rank = result.map.groupIndexByID[group.id] ?? 0
                        SweepGroupRow(
                            group: group, model: model, referenceAllocated: root.allocated,
                            largestShare: largestGroupShare,
                            isExpanded: Binding(
                                get: { expanded.contains(group.id) },
                                set: { isExpanded in
                                    if isExpanded {
                                        expanded.insert(group.id)
                                    } else {
                                        expanded.remove(group.id)
                                    }
                                }),
                            tint: group.allocated > 0 && !folded.contains(group.id)
                                ? SweepGroupMap.tint(for: group, rank: rank)
                                : DesignTokens.Colors.textTertiary,
                            isHighlighted: pointer?.target == .group(group.id)
                                || (pointer?.target == .rest && folded.contains(group.id))
                        ) { hovering in
                            if hovering {
                                pointer = SweepGroupPointer(target: .group(group.id), source: .list)
                            } else if pointer?.source == .list && pointer?.target == .group(group.id) {
                                pointer = nil
                            }
                        }
                    }
                }
                .animation(
                    reduceMotion
                        ? nil
                        : DesignTokens.Motion.animation(for: .standard, reduceMotion: false),
                    value: result.groups.map(\.id))
            }
            Text(String(localized: "只汇总展示树中可见的最大归属节点；归入「其余项目」的部分不计入。"))
                .font(DesignTokens.TypeSize.metadataFont)
                .foregroundStyle(DesignTokens.Colors.textTertiary)
                .fixedSize(horizontal: false, vertical: true)
                .padding(.top, DesignTokens.Spacing.x3)
        }
    }
}
struct SweepGroupRow: View {
    let group: SweepGroup
    @ObservedObject var model: SweepViewModel
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.colorSchemeContrast) private var contrast
    let referenceAllocated: Int64?
    let largestShare: Double?
    @Binding var isExpanded: Bool
    let tint: Color
    let isHighlighted: Bool
    let onHoverChange: (Bool) -> Void
    @State private var isHovering = false

    private var selectionSummary: (
        hasSelectable: Bool,
        hasSelected: Bool,
        firstUnavailable: (node: SweepNode, state: SweepViewModel.NodeSelectionState)?
    ) {
        let hasBasketItems = !model.selectedPaths.isEmpty
        var hasSelectable = false
        var hasSelected = false
        var firstUnavailable: (node: SweepNode, state: SweepViewModel.NodeSelectionState)?
        for node in group.nodes {
            let state = model.selectionState(for: node)
            switch state {
            case .selectable:
                hasSelectable = true
                if hasSelected || !hasBasketItems { return (true, hasSelected, nil) }
            case .selected:
                hasSelected = true
                if hasSelectable { return (true, true, nil) }
            case .coveredByAncestor, .removed, .limitReached, .unavailable:
                if firstUnavailable == nil { firstUnavailable = (node, state) }
            }
        }
        return (hasSelectable, hasSelected, firstUnavailable)
    }

    private var duplicateNames: Set<String> {
        var seen: Set<String> = []
        var duplicates: Set<String> = []
        for node in group.nodes where !seen.insert(node.displayName).inserted {
            duplicates.insert(node.displayName)
        }
        return duplicates
    }
    var body: some View {
        let selection = selectionSummary
        let allSelected = selection.hasSelected && !selection.hasSelectable
        let partiallySelected = selection.hasSelected && selection.hasSelectable
        let groupUnavailableTitle = !selection.hasSelectable && !selection.hasSelected
            ? selection.firstUnavailable.flatMap {
                SweepSelectionExplanation.reason(for: $0.node, state: $0.state)?.title
            }
            : nil
        let formattedSize = (group.allocated > 0 || group.unknownCount == 0)
            ? SweepFormat.bytes(group.allocated)
            : nil
        let groupSizeLabel = formattedSize.map { value in
            group.isLowerBound ? "≥ \(value)" : value
        } ?? "—"
        let groupSizeAccessibility = formattedSize.map { value in
            group.isLowerBound ? String(localized: "至少 \(value)") : value
        } ?? String(localized: "未知大小")
        let groupShare = SweepRowMetrics.share(
            of: formattedSize == nil ? nil : group.allocated,
            in: referenceAllocated)
        let groupShareLabel = SweepRowMetrics.shareText(groupShare)
        let selectionControlTitle = groupUnavailableTitle
            ?? (allSelected ? String(localized: "移出清理选择") : String(localized: "全选可清理项"))
        VStack(spacing: DesignTokens.Spacing.x1) {
            HStack(alignment: .center, spacing: DesignTokens.Spacing.x2) {
                Button {
                    withAnimation(
                        reduceMotion ? nil : DesignTokens.Motion.animation(for: .standard, reduceMotion: false)
                    ) {
                        model.setSelected(!allSelected, nodes: group.nodes)
                    }
                } label: {
                    if groupUnavailableTitle != nil {
                        Image(systemName: "lock.fill")
                            .font(.system(size: 12, weight: .semibold))
                            .foregroundStyle(
                                contrast == .increased
                                    ? DesignTokens.Colors.textSecondary : DesignTokens.Colors.textTertiary)
                            .frame(width: 18, height: 18)
                            .accessibilityHidden(true)
                    } else {
                        SweepSelectionMark(isSelected: allSelected, isPartial: partiallySelected)
                    }
                }
                .buttonStyle(.plain)
                .frame(width: 18, height: 20)
                .disabled(groupUnavailableTitle != nil || model.isBusy)
                .help(selectionControlTitle)
                .accessibilityLabel(selectionControlTitle)

                Button {
                    withAnimation(
                        reduceMotion ? nil : DesignTokens.Motion.animation(for: .standard, reduceMotion: false)
                    ) {
                        isExpanded.toggle()
                    }
                } label: {
                    HStack(spacing: DesignTokens.Spacing.x2) {
                        groupIcon
                            .frame(width: 20, height: 20)
                        VStack(alignment: .leading, spacing: DesignTokens.Spacing.x1) {
                            Text(group.title)
                                .font(DesignTokens.TypeSize.bodyFont.weight(.semibold))
                                .foregroundStyle(DesignTokens.Colors.textPrimary)
                                .lineLimit(1)
                                .truncationMode(.tail)
                            Text(String(localized: "\(group.nodes.count) 处位置", locale: SweepFormat.pluralLocale()))
                                .font(DesignTokens.TypeSize.metadataFont)
                                .foregroundStyle(DesignTokens.Colors.textTertiary)
                                .lineLimit(1)
                        }
                        .frame(maxWidth: .infinity, alignment: .leading)

                        if let groupSafety {
                            SweepSafetyBadge(safety: groupSafety, isCompact: true)
                                .frame(width: 18)
                        } else {
                            Color.clear
                                .frame(width: 18, height: 18)
                                .accessibilityHidden(true)
                        }

                        Text(groupSizeLabel)
                            .font(SweepRowMetrics.sizeFont)
                            .foregroundStyle(groupSizeLabel == "—"
                                ? (contrast == .increased
                                    ? DesignTokens.Colors.textSecondary : DesignTokens.Colors.textTertiary)
                                : DesignTokens.Colors.textPrimary)
                            .lineLimit(1)
                            .minimumScaleFactor(0.85)
                            .frame(width: SweepRowMetrics.sizeColumnWidth, alignment: .trailing)
                            .accessibilityLabel(groupSizeAccessibility)

                        Text(groupShareLabel ?? "—")
                            .font(SweepRowMetrics.shareFont)
                            .foregroundStyle(groupShareLabel == nil
                                ? DesignTokens.Colors.textTertiary : DesignTokens.Colors.textSecondary)
                            .frame(width: SweepRowMetrics.shareColumnWidth, alignment: .trailing)
                            .accessibilityHidden(true)

                        Image(systemName: "chevron.right")
                            .font(.system(size: 10, weight: .semibold))
                            .foregroundStyle(DesignTokens.Colors.textTertiary)
                            .frame(width: SweepRowMetrics.chevronWidth)
                            .rotationEffect(.degrees(isExpanded ? 90 : 0))
                            .animation(
                                DesignTokens.Motion.animation(for: .standard, reduceMotion: reduceMotion),
                                value: isExpanded)
                            .accessibilityHidden(true)
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel(String(localized: "\(group.title)，\(group.nodes.count) 处位置，\(groupSizeAccessibility)", locale: SweepFormat.pluralLocale()))
                .accessibilityValue(Text(groupShareLabel ?? "—"))
                .accessibilityHint(isExpanded ? String(localized: "收起位置") : String(localized: "展开位置"))
            }
            .padding(.horizontal, DesignTokens.Spacing.x2)
            .frame(height: SweepRowMetrics.regularHeight)
            .onHover { hovering in
                withAnimation(DesignTokens.Motion.animation(
                    for: hovering ? .hoverIn : .hoverOut, reduceMotion: reduceMotion)) {
                    isHovering = hovering
                }
                onHoverChange(hovering)
            }
            .background {
                ZStack(alignment: .leading) {
                    RoundedRectangle(cornerRadius: DesignTokens.Corner.control, style: .continuous)
                        .fill(
                            isHovering || isHighlighted
                                ? (contrast == .increased ? DesignTokens.Colors.pressFill : DesignTokens.Colors.hoverFill)
                                : Color.clear)
                    SweepShareWash(
                        share: groupShare, largest: largestShare, tint: tint,
                        isEmphasized: isHovering || isHighlighted)
                }
                .clipShape(RoundedRectangle(cornerRadius: DesignTokens.Corner.control, style: .continuous))
            }

            if isExpanded {
                LazyVStack(spacing: DesignTokens.Spacing.x1) {
                    ForEach(group.nodes) { node in
                        SweepNodeRow(
                            node: node, model: model, referenceAllocated: referenceAllocated,
                            onHoverChange: onHoverChange,
                            showsLocationHint: duplicateNames.contains(node.displayName))
                    }
                }
                .padding(.leading, 14)
                .transition(reduceMotion ? .opacity : .opacity.combined(with: .move(edge: .top)))
            }
        }
    }

    @ViewBuilder
    private var groupIcon: some View {
        if let owner = group.owner {
            SweepOwnerIcon(
                owner: owner, size: 20, fallbackSymbol: group.nodes.first?.kindSymbol ?? "folder.fill")
        } else if let category = group.category {
            Image(systemName: category.symbol)
                .font(.system(size: 14, weight: .medium))
                .foregroundStyle(DesignTokens.Colors.textSecondary)
                .frame(width: 20, height: 20)
        } else {
            Image(systemName: "app")
                .font(.system(size: 16))
                .foregroundStyle(DesignTokens.Colors.textTertiary)
                .frame(width: 20, height: 20)
        }
    }

    /// The group row shows its riskiest member, so a reset or read-only location is visible collapsed.
    private var groupSafety: SweepSafetyStyle? {
        if group.hasResetApplicationState {
            let safety = SweepSafety.resetsApplicationState
            return SweepSafetyStyle(title: safety.title, symbol: safety.symbol, tint: safety.tint)
        }
        if group.hasIncompleteNodes {
            return SweepSafetyStyle(
                title: String(localized: "内容不完整"), symbol: "circle.dashed",
                tint: DesignTokens.Colors.textTertiary)
        }
        if group.isProtectedReadOnly, let first = group.nodes.first {
            return first.safetyStyle
        }
        return nil
    }

}

