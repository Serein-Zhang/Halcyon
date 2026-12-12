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
                                || (pointer?.target == .rest && folded.contains(group.id)),
                            isPreview: model.isScanning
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
                    value: result.groupIDs)
            }
            Text(String(localized: "只汇总展示树中可见的最大归属节点；归入「其余项目」的部分不计入。"))
                .font(DesignTokens.TypeSize.metadataFont)
                .foregroundStyle(DesignTokens.Colors.textTertiary)
                .fixedSize(horizontal: false, vertical: true)
                .padding(.top, DesignTokens.Spacing.x3)
        }
    }
}
struct SweepGroupRowSelectionSummary {
    let selectableCount: Int
    let selectedCount: Int
    let firstUnavailable: (node: SweepNode, state: SweepViewModel.NodeSelectionState)?

    var hasSelectable: Bool { selectableCount > 0 }
    var hasSelected: Bool { selectedCount > 0 }

    @MainActor
    static func summarize(
        nodes: [SweepNode],
        stateFor: @MainActor (SweepNode) -> SweepViewModel.NodeSelectionState
    ) -> Self {
        var selectableCount = 0
        var selectedCount = 0
        var firstUnavailable: (node: SweepNode, state: SweepViewModel.NodeSelectionState)?

        for node in nodes {
            let state = stateFor(node)
            switch state {
            case .selectable:
                selectableCount += 1
            case .selected:
                selectedCount += 1
            case .coveredByAncestor, .removed, .limitReached, .unavailable:
                if firstUnavailable == nil { firstUnavailable = (node, state) }
            }
        }

        return Self(
            selectableCount: selectableCount, selectedCount: selectedCount,
            firstUnavailable: firstUnavailable)
    }
}

enum SweepGroupSelectionPolicy {
    static func allowsBatchAction(isPreview: Bool, selectableCount: Int, selectedCount: Int) -> Bool {
        !isPreview && (selectableCount > 0 || selectedCount > 0)
    }
}

@MainActor
final class SweepGroupRowSelectionSummaryCache: ObservableObject {
    private struct InputKey: Equatable {
        let groupID: SweepGroup.Key
        let scanID: UUID?
        let resultTreeRevision: Int
        let selectedPaths: Set<URL>
        let removedPaths: Set<URL>
    }

    @Published private(set) var summary: SweepGroupRowSelectionSummary
    private var inputKey: InputKey

    init(group: SweepGroup, model: SweepViewModel) {
        inputKey = Self.inputKey(group: group, model: model)
        summary = Self.makeSummary(group: group, model: model)
    }

    func refresh(group: SweepGroup, model: SweepViewModel) {
        let nextKey = Self.inputKey(group: group, model: model)
        guard nextKey != inputKey else { return }
        inputKey = nextKey
        summary = Self.makeSummary(group: group, model: model)
    }

    private static func inputKey(group: SweepGroup, model: SweepViewModel) -> InputKey {
        InputKey(
            groupID: group.id, scanID: model.scanResult?.id,
            resultTreeRevision: model.resultTreeRevision,
            selectedPaths: model.selectedPaths, removedPaths: model.removedPaths)
    }

    private static func makeSummary(
        group: SweepGroup, model: SweepViewModel
    ) -> SweepGroupRowSelectionSummary {
        SweepGroupRowSelectionSummary.summarize(nodes: group.nodes) { node in
            model.selectionState(for: node)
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
    let isPreview: Bool
    let onHoverChange: (Bool) -> Void
    @State private var isHovering = false

    @StateObject private var selectionSummaryCache: SweepGroupRowSelectionSummaryCache

    init(
        group: SweepGroup, model: SweepViewModel, referenceAllocated: Int64?, largestShare: Double?,
        isExpanded: Binding<Bool>, tint: Color, isHighlighted: Bool, isPreview: Bool = false,
        onHoverChange: @escaping (Bool) -> Void
    ) {
        self.group = group
        self.model = model
        self.referenceAllocated = referenceAllocated
        self.largestShare = largestShare
        _isExpanded = isExpanded
        self.tint = tint
        self.isHighlighted = isHighlighted
        self.isPreview = isPreview
        self.onHoverChange = onHoverChange
        _selectionSummaryCache = StateObject(
            wrappedValue: SweepGroupRowSelectionSummaryCache(group: group, model: model))
    }
    var body: some View {
        let selection = selectionSummaryCache.summary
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
        let groupMetadata = [
            String(localized: "\(group.nodes.count) 处位置", locale: SweepFormat.pluralLocale()),
            String(localized: "\(selection.selectableCount) 可选"),
            String(localized: "\(selection.selectedCount) 已选"),
            groupUnavailableTitle
        ].compactMap { $0 }.joined(separator: " · ")
        let previewExplanation = String(localized: "扫描完成后才能选择和清理")
        let selectionControlTitle = isPreview
            ? previewExplanation
            : groupUnavailableTitle
                ?? (allSelected ? String(localized: "移出清理选择") : String(localized: "全选可清理项"))
        let allowsBatchAction = SweepGroupSelectionPolicy.allowsBatchAction(
            isPreview: isPreview, selectableCount: selection.selectableCount,
            selectedCount: selection.selectedCount)
        VStack(spacing: DesignTokens.Spacing.x1) {
            HStack(alignment: .center, spacing: DesignTokens.Spacing.x2) {
                Button(action: toggleGroupSelection) {
                    if isPreview {
                        Image(systemName: "hourglass")
                            .font(.system(size: 12, weight: .semibold))
                            .foregroundStyle(
                                contrast == .increased
                                    ? DesignTokens.Colors.textSecondary : DesignTokens.Colors.textTertiary)
                            .frame(width: 18, height: 18)
                            .accessibilityHidden(true)
                    } else if groupUnavailableTitle != nil {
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
                .disabled(!allowsBatchAction || model.isBusy)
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
                            Text(groupMetadata)
                                .font(DesignTokens.TypeSize.metadataFont)
                                .foregroundStyle(DesignTokens.Colors.textSecondary)
                                .lineLimit(1)
                        }
                        .frame(maxWidth: .infinity, alignment: .leading)

                        if let groupSafety,
                           !(group.isProtectedReadOnly && groupUnavailableTitle != nil) {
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
                                ? DesignTokens.Colors.textSecondary : DesignTokens.Colors.textPrimary)
                            .lineLimit(1)
                            .minimumScaleFactor(0.85)
                            .frame(width: SweepRowMetrics.sizeColumnWidth, alignment: .trailing)
                            .accessibilityLabel(groupSizeAccessibility)

                        VStack(alignment: .trailing, spacing: DesignTokens.Spacing.x1) {
                            Text(groupShareLabel ?? "—")
                                .font(SweepRowMetrics.shareFont)
                                .foregroundStyle(DesignTokens.Colors.textSecondary)
                            SweepShareBar(share: groupShare, largest: largestShare, tint: tint)
                        }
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
                .accessibilityLabel(String(
                    localized: "\(group.title)，\(group.nodes.count) 处位置，\(groupSizeAccessibility)，可选 \(selection.selectableCount)，已选 \(selection.selectedCount)",
                    locale: SweepFormat.pluralLocale()))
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
                RoundedRectangle(cornerRadius: DesignTokens.Corner.control, style: .continuous)
                    .fill(isHovering || isHighlighted
                        ? (contrast == .increased
                            ? DesignTokens.Colors.pressFill
                            : DesignTokens.Colors.hoverFill)
                        : Color.clear)
                    .overlay(alignment: .leading) {
                        if isHighlighted {
                            Capsule()
                                .fill(tint)
                                .frame(width: 2, height: 18)
                                .padding(.leading, DesignTokens.Spacing.x1)
                                .accessibilityHidden(true)
                        }
                    }
            }
            if isExpanded {
                LazyVStack(spacing: DesignTokens.Spacing.x1) {
                    ForEach(group.nodes) { node in
                        SweepNodeRow(
                            node: node, model: model, referenceAllocated: referenceAllocated,
                            onHoverChange: onHoverChange, isPreview: isPreview,
                            allowsSelection: !isPreview,
                            showsLocationHint: group.duplicateNames.contains(node.displayName))
                    }
                }
                .padding(.leading, 14)
                .transition(reduceMotion ? .identity : .opacity.combined(with: .move(edge: .top)))
            }
        }
        .onChange(of: model.selectedPaths) { _ in
            selectionSummaryCache.refresh(group: group, model: model)
        }
        .onChange(of: model.removedPaths) { _ in
            selectionSummaryCache.refresh(group: group, model: model)
        }
        .onChange(of: model.resultTreeRevision) { _ in
            selectionSummaryCache.refresh(group: group, model: model)
        }
        .onChange(of: model.scanResult?.id) { _ in
            selectionSummaryCache.refresh(group: group, model: model)
        }
    }

    private func toggleGroupSelection() {
        let selection = selectionSummaryCache.summary
        let select = !(selection.hasSelected && !selection.hasSelectable)
        guard !model.isBusy,
              SweepGroupSelectionPolicy.allowsBatchAction(
                isPreview: isPreview, selectableCount: selection.selectableCount,
                selectedCount: selection.selectedCount)
        else { return }

        let targetState: SweepViewModel.NodeSelectionState = select ? .selectable : .selected
        let targets = group.nodes.filter { model.selectionState(for: $0) == targetState }
        guard !targets.isEmpty else { return }

        withAnimation(DesignTokens.Motion.animation(for: .standard, reduceMotion: reduceMotion)) {
            model.setSelected(select, nodes: targets)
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

