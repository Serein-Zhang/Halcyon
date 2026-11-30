import AppKit
import HalcyonCore
import HalcyonPlatform
import HalcyonUI
import SwiftUI

struct SweepOverviewCard: View {
    let result: SweepScanResult
    let scope: SweepScope?
    @State private var showsUnreadableExamples = false

    private var coverageIsComplete: Bool {
        result.coverage.permissionDenied == 0
            && result.coverage.otherUnreadable == 0
            && result.coverage.skippedMounts == 0
    }

    var body: some View {
        DesignCard(hoverable: false) {
            CardHeaderRow(String(localized: "扫描概要"), symbol: "externaldrive") {
                StatusCapsule(
                    title: (coverageIsComplete ? String(localized: "覆盖完整") : String(localized: "覆盖不完整")),
                    color: coverageIsComplete
                        ? DesignTokens.Colors.textSecondary : DesignTokens.Colors.statusAttention)
            }
        } content: {
            VStack(alignment: .leading, spacing: DesignTokens.Spacing.x3) {
                HStack(alignment: .top, spacing: DesignTokens.Spacing.x3) {
                    VStack(alignment: .leading, spacing: DesignTokens.Spacing.x1) {
                        Text(result.root.displayName)
                            .font(DesignTokens.TypeSize.cardTitleFont)
                            .foregroundStyle(DesignTokens.Colors.textPrimary)
                            .fixedSize(horizontal: false, vertical: true)
                        Text(scopeDescription)
                            .font(DesignTokens.TypeSize.metadataFont)
                            .foregroundStyle(DesignTokens.Colors.textTertiary)
                            .textSelection(.enabled)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                    Spacer(minLength: DesignTokens.Spacing.x2)
                    VStack(alignment: .trailing, spacing: DesignTokens.Spacing.x1) {
                        Text(String(localized: "分配大小"))
                            .font(DesignTokens.TypeSize.metadataFont)
                            .foregroundStyle(DesignTokens.Colors.textTertiary)
                        Text(SweepFormat.size(result.root.usage, isComplete: result.root.isComplete).text)
                            .font(DesignTokens.TypeSize.cardReadoutFont.monospacedDigit())
                            .foregroundStyle(
                                SweepFormat.size(result.root.usage, isComplete: result.root.isComplete).isUnknown
                                    ? DesignTokens.Colors.textTertiary
                                    : DesignTokens.Colors.textPrimary)
                            .fixedSize(horizontal: true, vertical: false)
                            .accessibilityLabel(
                                SweepFormat.size(result.root.usage, isComplete: result.root.isComplete)
                                    .accessibilityText)
                    }
                }

                HStack(alignment: .top, spacing: DesignTokens.Spacing.x4) {
                    summaryMetric("项目数", value: SweepFormat.count(result.root.itemCount))
                    summaryMetric(
                        "逻辑大小",
                        value: logicalSizeLabel,
                        accessibilityValue: logicalSizeAccessibility)
                }

                if !coverageIsComplete {
                    VStack(alignment: .leading, spacing: DesignTokens.Spacing.x2) {
                        Text(coverageSummary)
                            .font(DesignTokens.TypeSize.metadataFont)
                            .foregroundStyle(DesignTokens.Colors.statusAttention)
                            .fixedSize(horizontal: false, vertical: true)
                        if !result.coverage.unreadableExamples.isEmpty {
                            DisclosureGroup(isExpanded: $showsUnreadableExamples) {
                                VStack(alignment: .leading, spacing: DesignTokens.Spacing.x1) {
                                    ForEach(result.coverage.unreadableExamples, id: \.absoluteString) { url in
                                        Text(url.path)
                                            .font(DesignTokens.TypeSize.metadataFont.monospaced())
                                            .foregroundStyle(DesignTokens.Colors.textSecondary)
                                            .textSelection(.enabled)
                                            .fixedSize(horizontal: false, vertical: true)
                                    }
                                }
                                .padding(.top, DesignTokens.Spacing.x2)
                            } label: {
                                Text(String(localized: "查看不可读路径（\(result.coverage.unreadableExamples.count)）"))
                                    .font(DesignTokens.TypeSize.metadataFont)
                                    .foregroundStyle(DesignTokens.Colors.textSecondary)
                            }
                        }
                    }
                }
            }
        }
    }

    private var scopeDescription: String {
        switch scope {
        case .some(.startupVolume): String(localized: "启动卷 · /System/Volumes/Data")
        case .some(.folder(let url)): String(localized: "文件夹 · \(url.path)")
        case .none: String(localized: "最近一次扫描")
        }
    }

    private var logicalSizeLabel: String {
        guard let logical = result.root.usage?.logical else { return "—" }
        let value = SweepFormat.bytes(logical)
        return result.root.isComplete ? value : "≥ \(value)"
    }

    private var logicalSizeAccessibility: String {
        guard let logical = result.root.usage?.logical else { return String(localized: "未知大小") }
        let value = SweepFormat.bytes(logical)
        return result.root.isComplete ? value : String(localized: "至少 \(value)")
    }

    private var coverageSummary: String { result.coverage.summary }

    private func summaryMetric(
        _ title: LocalizedStringKey, value: String, accessibilityValue: String? = nil
    ) -> some View {
        VStack(alignment: .leading, spacing: DesignTokens.Spacing.x1) {
            Text(title)
                .font(DesignTokens.TypeSize.metadataFont)
                .foregroundStyle(DesignTokens.Colors.textTertiary)
            Text(value)
                .font(DesignTokens.TypeSize.cardTitleFont.monospacedDigit())
                .foregroundStyle(value == "—" ? DesignTokens.Colors.textTertiary : DesignTokens.Colors.textPrimary)
                .accessibilityLabel(accessibilityValue ?? value)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}

struct SweepExplorer: View {
    @ObservedObject var model: SweepViewModel
    let root: SweepNode

    var body: some View {
        DesignCard(hoverable: false) {
            CardHeaderRow(String(localized: "浏览"), symbol: "square.grid.2x2") {
                SweepExplorerModeControl(model: model)
            }
        } content: {
            VStack(alignment: .leading, spacing: DesignTokens.Spacing.x3) {
                if model.explorerMode == .space {
                    SweepBreadcrumbs(root: root, model: model)
                }
                switch model.explorerMode {
                case .space:
                    SweepSpaceExplorer(root: root, model: model)
                case .owner:
                    SweepGroupingExplorer(root: root, model: model, byOwner: true)
                case .category:
                    SweepGroupingExplorer(root: root, model: model, byOwner: false)
                }
            }
        }
    }
}

private struct SweepExplorerModeControl: View {
    @ObservedObject var model: SweepViewModel

    var body: some View {
        SegmentedControl(
            String(localized: "浏览方式"),
            options: [
                .init(String(localized: "空间分布"), value: .space),
                .init(String(localized: "按应用"), value: .owner),
                .init(String(localized: "按类别"), value: .category)
            ],
            selection: $model.explorerMode)
            .fixedSize()
    }
}

private struct SweepBreadcrumbs: View {
    let root: SweepNode
    @ObservedObject var model: SweepViewModel
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        navigation
            .frame(maxWidth: .infinity, alignment: .leading)
    }

    private var navigation: some View {
        HStack(spacing: DesignTokens.Spacing.x1) {
            Button {
                withAnimation(DesignTokens.Motion.animation(for: .standard, reduceMotion: reduceMotion)) {
                    model.goBack()
                }
            } label: {
                Image(systemName: "chevron.left")
                    .frame(width: 24, height: 24)
                    .contentShape(Rectangle())
            }
            .buttonStyle(QuietButtonStyle())
            .disabled(model.path.isEmpty || model.isBusy)
            .help(String(localized: "返回上一级"))
            .accessibilityLabel(String(localized: "返回上一级"))

            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: DesignTokens.Spacing.x1) {
                    breadcrumbButton(root.displayName, depth: -1, isCurrent: model.path.isEmpty)
                    ForEach(Array(model.path.enumerated()), id: \.offset) { entry in
                        Image(systemName: "chevron.right")
                            .font(.system(size: 9, weight: .medium))
                            .foregroundStyle(DesignTokens.Colors.textTertiary)
                            .accessibilityHidden(true)
                        breadcrumbButton(
                            entry.element.displayName,
                            depth: entry.offset,
                            isCurrent: entry.offset == model.path.count - 1)
                    }
                }
                .fixedSize(horizontal: true, vertical: false)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        }
    }

    @ViewBuilder
    private func breadcrumbButton(_ title: String, depth: Int, isCurrent: Bool) -> some View {
        if isCurrent {
            Text(title)
                .font(DesignTokens.TypeSize.metadataFont)
                .foregroundStyle(DesignTokens.Colors.textPrimary)
                .fixedSize(horizontal: true, vertical: false)
                .accessibilityAddTraits(.isHeader)
        } else {
            Button {
                withAnimation(DesignTokens.Motion.animation(for: .standard, reduceMotion: reduceMotion)) {
                    model.go(toDepth: depth)
                }
            } label: {
                Text(title)
                    .font(DesignTokens.TypeSize.metadataFont)
                    .foregroundStyle(DesignTokens.Colors.textSecondary)
                    .fixedSize(horizontal: true, vertical: false)
                    .contentShape(Rectangle())
            }
            .buttonStyle(QuietButtonStyle())
            .disabled(model.isBusy)
            .accessibilityLabel(title)
        }
    }
}

private struct SweepSpaceExplorer: View {
    let root: SweepNode
    @ObservedObject var model: SweepViewModel
    @State private var width: CGFloat = 0
    @State private var hovered: SweepMapHover?

    private var node: SweepNode { model.currentNode ?? root }
    private var mapHeight: CGFloat { width >= 760 ? 380 : 300 }

    var body: some View {
        let level = node
        let hues = SweepMapPalette.hueIndices(
            for: level.children, startingAt: SweepMapPalette.offset(root: root, path: model.path))
        VStack(alignment: .leading, spacing: DesignTokens.Spacing.x2) {
            SweepTreemapView(root: root, model: model, hovered: $hovered)
                .frame(height: mapHeight)

            SweepMapReadout(level: level, hovered: hovered, hues: hues) { model.selectionState(for: $0) == .removed }

            SweepCategoryLegend(level: level)

            VStack(alignment: .leading, spacing: DesignTokens.Spacing.x1) {
                HStack(alignment: .firstTextBaseline) {
                    Text(String(localized: "当前层项目"))
                        .font(DesignTokens.TypeSize.cardTitleFont)
                        .foregroundStyle(DesignTokens.Colors.textSecondary)
                    Spacer(minLength: DesignTokens.Spacing.x2)
                    Text(String(localized: "\(SweepFormat.count(level.children.count)) 项 · 按大小排列"))
                        .font(DesignTokens.TypeSize.metadataFont)
                        .foregroundStyle(DesignTokens.Colors.textTertiary)
                }
                .padding(.horizontal, DesignTokens.Spacing.x2)
                .padding(.bottom, DesignTokens.Spacing.x1)
                ForEach(level.children) { child in
                    SweepNodeRow(
                        node: child, model: model, referenceAllocated: level.allocated,
                        tint: hues[child.id].map(SweepMapPalette.hue) ?? DesignTokens.Colors.textTertiary,
                        isHighlighted: hovered?.node == child.id
                    ) { hovering in
                        if hovering {
                            hovered = SweepMapHover(node: child.id)
                        } else if hovered?.node == child.id {
                            hovered = nil
                        }
                    }
                }
            }
            .padding(.top, DesignTokens.Spacing.x2)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .background {
            GeometryReader { geometry in
                Color.clear
                    .onAppear { width = geometry.size.width }
                    .onChange(of: geometry.size.width) { width = $0 }
            }
        }
    }
}

/// One fixed-height line under the map: what the pointer is over, or how to use the map. Small
/// tiles show no text, so this is where their names and sizes are read.
private struct SweepMapReadout: View {
    let level: SweepNode
    let hovered: SweepMapHover?
    let hues: [SweepNode.ID: Int]
    let isRemoved: (SweepNode) -> Bool

    private var target: (node: SweepNode, parent: SweepNode?)? {
        guard let hovered, let node = level.children.first(where: { $0.id == hovered.node }) else { return nil }
        if let childID = hovered.child, let child = node.children.first(where: { $0.id == childID }) {
            return (child, node)
        }
        return (node, nil)
    }

    var body: some View {
        HStack(spacing: DesignTokens.Spacing.x2) {
            if let target {
                let tileNode = target.parent ?? target.node
                RoundedRectangle(cornerRadius: 2, style: .continuous)
                    .fill(hues[tileNode.id].map(SweepMapPalette.hue) ?? DesignTokens.Colors.textTertiary)
                    .frame(width: 8, height: 8)
                HStack(spacing: DesignTokens.Spacing.x1) {
                    if let parent = target.parent {
                        Text(parent.displayName)
                            .foregroundStyle(DesignTokens.Colors.textTertiary)
                            .lineLimit(1)
                        Image(systemName: "chevron.right")
                            .font(.system(size: 8, weight: .semibold))
                            .foregroundStyle(DesignTokens.Colors.textTertiary)
                    }
                    Text(target.node.displayName)
                        .foregroundStyle(DesignTokens.Colors.textPrimary)
                        .lineLimit(1)
                        .truncationMode(target.node.nameTruncation)
                        .layoutPriority(1)
                }
                Spacer(minLength: DesignTokens.Spacing.x2)
                ViewThatFits(in: .horizontal) {
                    facts(for: target.node, includingKind: true)
                    facts(for: target.node, includingKind: false)
                }
            } else {
                Text(String(localized: "指向方块查看名称与大小；点按文件夹进入，点按其他项目加入清理。"))
                    .foregroundStyle(DesignTokens.Colors.textTertiary)
                    .lineLimit(1)
                    .truncationMode(.tail)
                Spacer(minLength: DesignTokens.Spacing.x2)
                Text(SweepFormat.size(level.usage, isComplete: level.isComplete).text)
                    .font(DesignTokens.TypeSize.metadataFont.monospacedDigit())
                    .foregroundStyle(DesignTokens.Colors.textSecondary)
                    .fixedSize()
            }
        }
        .font(DesignTokens.TypeSize.metadataFont)
        .frame(height: 18)
        .accessibilityHidden(true)
    }

    private func facts(for node: SweepNode, includingKind: Bool) -> some View {
        HStack(spacing: DesignTokens.Spacing.x2) {
            if includingKind {
                Text(kindText(for: node))
                    .foregroundStyle(DesignTokens.Colors.textTertiary)
            }
            Text(SweepFormat.size(node.usage, isComplete: node.isComplete).text)
                .monospacedDigit()
                .foregroundStyle(DesignTokens.Colors.textPrimary)
            if let share = SweepFormat.share(node.allocated, of: level.allocated) {
                Text(String(localized: "占本层 \(share)"))
                    .monospacedDigit()
                    .foregroundStyle(DesignTokens.Colors.textTertiary)
            }
        }
        .fixedSize()
    }

    private func kindText(for node: SweepNode) -> String {
        var parts: [String] = []
        if let owner = node.owner { parts.append(owner.name) }
        if node.category != .other { parts.append(node.category.title) }
        parts.append(isRemoved(node) ? String(localized: "已移除") : node.safetyStyle.title)
        return parts.joined(separator: " · ")
    }
}

/// Categories are named only where the scanner recognised one, with glyphs rather than colours so
/// they never compete with the map hues.
private struct SweepCategoryLegend: View {
    let level: SweepNode

    var body: some View {
        let breakdown = SweepGrouping.categoryBreakdown(of: level).filter { $0.category != .other }
        if !breakdown.isEmpty {
            SweepFlowLayout(spacing: DesignTokens.Spacing.x3, lineSpacing: DesignTokens.Spacing.x1) {
                Text(String(localized: "已识别"))
                    .font(DesignTokens.TypeSize.metadataFont)
                    .foregroundStyle(DesignTokens.Colors.textTertiary)
                    .fixedSize()
                ForEach(breakdown.indices, id: \.self) { index in
                    let item = breakdown[index]
                    HStack(spacing: DesignTokens.Spacing.x1) {
                        Image(systemName: item.category.symbol)
                            .font(.system(size: 9, weight: .semibold))
                            .foregroundStyle(DesignTokens.Colors.textTertiary)
                        Text(item.category.title)
                            .foregroundStyle(DesignTokens.Colors.textSecondary)
                        Text(SweepFormat.bytes(item.allocated))
                            .monospacedDigit()
                            .foregroundStyle(DesignTokens.Colors.textPrimary)
                    }
                    .font(DesignTokens.TypeSize.metadataFont)
                    .fixedSize()
                    .accessibilityElement(children: .combine)
                }
            }
        }
    }
}

private struct SweepGroupingExplorer: View {
    let root: SweepNode
    @ObservedObject var model: SweepViewModel
    let byOwner: Bool
    @State private var expanded: Set<SweepGroup.Key> = []
    @State private var hovered: SweepGroup.Key?
    @State private var width: CGFloat = 0

    private var groups: [SweepGroup] {
        byOwner ? SweepGrouping.byOwner(root) : SweepGrouping.byCategory(root)
    }

    var body: some View {
        let groups = groups
        VStack(alignment: .leading, spacing: DesignTokens.Spacing.x2) {
            if groups.isEmpty {
                Text((byOwner ? String(localized: "没有可归属的应用项目。") : String(localized: "没有可归类的项目。")))
                    .font(DesignTokens.TypeSize.bodyFont)
                    .foregroundStyle(DesignTokens.Colors.textSecondary)
                    .fixedSize(horizontal: false, vertical: true)
            } else {
                if groups.contains(where: { $0.allocated > 0 }) {
                    SweepGroupMap(groups: groups, expanded: $expanded, hovered: $hovered)
                        .frame(height: width >= 760 ? 240 : 200)
                    SweepGroupReadout(groups: groups, hovered: hovered, total: root.allocated, byOwner: byOwner)
                        .padding(.bottom, DesignTokens.Spacing.x2)
                }
                ForEach(Array(groups.enumerated()), id: \.element.id) { entry in
                    let group = entry.element
                    SweepGroupRow(
                        group: group, model: model, referenceAllocated: root.allocated,
                        isExpanded: Binding(
                            get: { expanded.contains(group.id) },
                            set: { isExpanded in
                                if isExpanded {
                                    expanded.insert(group.id)
                                } else {
                                    expanded.remove(group.id)
                                }
                            }),
                        tint: SweepGroupMap.rowTint(in: groups, at: entry.offset),
                        isHighlighted: hovered == group.id
                    ) { hovering in
                        if hovering {
                            hovered = group.id
                        } else if hovered == group.id {
                            hovered = nil
                        }
                    }
                }
            }
            Text(String(localized: "只汇总展示树中可见的最大归属节点；归入「其余项目」的部分不计入。"))
                .font(DesignTokens.TypeSize.metadataFont)
                .foregroundStyle(DesignTokens.Colors.textTertiary)
                .fixedSize(horizontal: false, vertical: true)
                .padding(.top, DesignTokens.Spacing.x2)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .background {
            GeometryReader { geometry in
                Color.clear
                    .onAppear { width = geometry.size.width }
                    .onChange(of: geometry.size.width) { width = $0 }
            }
        }
    }
}

private struct SweepGroupRow: View {
    let group: SweepGroup
    @ObservedObject var model: SweepViewModel
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    let referenceAllocated: Int64?
    @Binding var isExpanded: Bool
    let tint: Color
    let isHighlighted: Bool
    let onHoverChange: (Bool) -> Void
    @State private var isHovering = false

    private var selectableNodes: [SweepNode] {
        group.nodes.filter {
            switch model.selectionState(for: $0) {
            case .selectable, .selected: true
            case .coveredByAncestor, .removed, .limitReached, .unavailable: false
            }
        }
    }

    private var selectedCount: Int {
        selectableNodes.filter { if case .selected = model.selectionState(for: $0) { true } else { false } }.count
    }

    private var allSelected: Bool { !selectableNodes.isEmpty && selectedCount == selectableNodes.count }
    private var partiallySelected: Bool { selectedCount > 0 && !allSelected }

    var body: some View {
        VStack(spacing: DesignTokens.Spacing.x1) {
            HStack(alignment: .center, spacing: DesignTokens.Spacing.x2) {
                Button {
                    model.setSelected(!allSelected, nodes: group.nodes)
                } label: {
                    SweepSelectionMark(isSelected: allSelected, isPartial: partiallySelected)
                }
                .buttonStyle(.plain)
                .disabled(selectableNodes.isEmpty || model.isBusy)
                .help((allSelected ? String(localized: "移出清理选择") : String(localized: "全选可清理项")))
                .accessibilityLabel((allSelected ? String(localized: "移出清理选择") : String(localized: "全选可清理项")))

                Button {
                    withAnimation(DesignTokens.Motion.animation(for: .standard, reduceMotion: reduceMotion)) { isExpanded.toggle() }
                } label: {
                    HStack(spacing: DesignTokens.Spacing.x2) {
                        groupIcon
                        VStack(alignment: .leading, spacing: DesignTokens.Spacing.x1) {
                            Text(group.title)
                                .font(DesignTokens.TypeSize.bodyFont.weight(.medium))
                                .foregroundStyle(DesignTokens.Colors.textPrimary)
                                .fixedSize(horizontal: false, vertical: true)
                            Text(String(localized: "\(SweepFormat.count(group.nodes.count)) 处位置"))
                                .font(DesignTokens.TypeSize.metadataFont)
                                .foregroundStyle(DesignTokens.Colors.textTertiary)
                        }
                        Spacer(minLength: DesignTokens.Spacing.x2)
                        if let groupSafety {
                            SweepSafetyBadge(safety: groupSafety)
                        }
                        VStack(alignment: .trailing, spacing: DesignTokens.Spacing.x2) {
                            HStack(spacing: 6) {
                                SweepSwatch(color: tint)
                                Text(groupSizeLabel)
                                    .font(DesignTokens.TypeSize.bodyFont.monospacedDigit())
                                    .foregroundStyle(groupSizeLabel == "—" ? DesignTokens.Colors.textTertiary : DesignTokens.Colors.textPrimary)
                                    .fixedSize(horizontal: true, vertical: false)
                                    .accessibilityLabel(groupSizeAccessibility)
                            }
                            SweepAllocationBar(
                                value: group.allocated, total: referenceAllocated,
                                tint: tint,
                                height: 3, width: 72)
                        }
                        Image(systemName: isExpanded ? "chevron.down" : "chevron.right")
                            .font(.system(size: 10, weight: .semibold))
                            .foregroundStyle(DesignTokens.Colors.textTertiary)
                            .accessibilityHidden(true)
                    }
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel(String(localized: "\(group.title)，\(SweepFormat.count(group.nodes.count)) 处位置，\(groupSizeAccessibility)"))
                .accessibilityHint((isExpanded ? String(localized: "收起位置") : String(localized: "展开位置")))
            }
            .padding(.horizontal, DesignTokens.Spacing.x2)
            .padding(.vertical, DesignTokens.Spacing.x2)
            .onHover { hovering in
                withAnimation(DesignTokens.Motion.animation(
                    for: hovering ? .hoverIn : .hoverOut, reduceMotion: reduceMotion)) {
                    isHovering = hovering
                }
                onHoverChange(hovering)
            }
            .background(
                isHovering || isHighlighted ? DesignTokens.Colors.hoverFill : Color.clear,
                in: RoundedRectangle(cornerRadius: DesignTokens.Corner.control, style: .continuous))

            if isExpanded {
                VStack(spacing: DesignTokens.Spacing.x1) {
                    ForEach(group.nodes) { node in
                        SweepNodeRow(node: node, model: model, referenceAllocated: referenceAllocated)
                    }
                }
                .padding(.leading, 28)
                .transition(reduceMotion ? .opacity : .opacity.combined(with: .scale(scale: 0.98, anchor: .top)))
            }
        }
    }

    @ViewBuilder
    private var groupIcon: some View {
        if let owner = group.owner {
            SweepOwnerIcon(owner: owner, size: 20)
        } else if let category = group.category {
            Image(systemName: category.symbol)
                .font(.system(size: 14, weight: .medium))
                .foregroundStyle(DesignTokens.Colors.textSecondary)
                .frame(width: 20, height: 20)
        } else {
            Image(systemName: "app.dashed")
                .font(.system(size: 16))
                .foregroundStyle(DesignTokens.Colors.textTertiary)
                .frame(width: 20, height: 20)
        }
    }

    /// The group row shows its riskiest member, so a reset or read-only location is visible collapsed.
    private var groupSafety: SweepSafetyStyle? {
        let nodes = group.nodes.filter { $0.url != nil }
        if let risky = nodes.first(where: { $0.safety == .resetsApplicationState }) {
            return risky.safetyStyle
        }
        if let first = nodes.first, nodes.allSatisfy({ $0.safety == .protectedReadOnly }) {
            return first.safetyStyle
        }
        return nil
    }

    private var groupSizeLabel: String {
        guard group.allocated > 0 || group.unknownCount == 0 else { return "—" }
        let value = SweepFormat.bytes(group.allocated)
        return group.isLowerBound ? "≥ \(value)" : value
    }

    private var groupSizeAccessibility: String {
        guard group.allocated > 0 || group.unknownCount == 0 else { return String(localized: "未知大小") }
        let value = SweepFormat.bytes(group.allocated)
        return group.isLowerBound ? String(localized: "至少 \(value)") : value
    }
}

private struct SweepNodeRow: View {
    let node: SweepNode
    @ObservedObject var model: SweepViewModel
    let referenceAllocated: Int64?
    /// The colour this item wears on the map, so a row and its tile read as one thing.
    var tint: Color?
    var isHighlighted = false
    var onHoverChange: ((Bool) -> Void)?
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var isHovering = false

    private var selectionState: SweepViewModel.NodeSelectionState { model.selectionState(for: node) }
    private var sizeLabel: SweepSizeLabel { SweepFormat.size(node.usage, isComplete: node.isComplete) }

    var body: some View {
        HStack(alignment: .top, spacing: DesignTokens.Spacing.x2) {
            selectionControl
                .frame(width: 18, height: 20, alignment: .top)
                .padding(.top, 2)

            nodeIcon
                .frame(width: 18, height: 20, alignment: .top)
                .padding(.top, 2)

            Button(action: activateRow) {
                HStack(alignment: .top, spacing: DesignTokens.Spacing.x2) {
                    VStack(alignment: .leading, spacing: DesignTokens.Spacing.x1) {
                        HStack(alignment: .firstTextBaseline, spacing: DesignTokens.Spacing.x1) {
                            Text(node.displayName)
                                .font(DesignTokens.TypeSize.bodyFont)
                                .foregroundStyle(isRemoved ? DesignTokens.Colors.textTertiary : DesignTokens.Colors.textPrimary)
                                .strikethrough(isRemoved)
                                .fixedSize(horizontal: false, vertical: true)
                            if isRemoved {
                                Text(String(localized: "已移除"))
                                    .font(DesignTokens.TypeSize.metadataFont)
                                    .foregroundStyle(DesignTokens.Colors.textTertiary)
                                    .fixedSize(horizontal: true, vertical: false)
                            }
                        }
                        HStack(spacing: DesignTokens.Spacing.x1) {
                            if let owner = node.owner {
                                Text(owner.name)
                                    .fixedSize(horizontal: false, vertical: true)
                                Text("·")
                                    .accessibilityHidden(true)
                            }
                            Text(node.category.title)
                                .fixedSize(horizontal: false, vertical: true)
                        }
                        .font(DesignTokens.TypeSize.metadataFont)
                        .foregroundStyle(DesignTokens.Colors.textTertiary)
                        .fixedSize(horizontal: false, vertical: true)
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)

                    SweepSafetyBadge(safety: node.safetyStyle)

                    VStack(alignment: .trailing, spacing: DesignTokens.Spacing.x2) {
                        HStack(spacing: 6) {
                            if let tint {
                                SweepSwatch(color: tint)
                            }
                            Text(sizeLabel.text)
                                .font(DesignTokens.TypeSize.bodyFont.monospacedDigit())
                                .foregroundStyle(sizeLabel.isUnknown ? DesignTokens.Colors.textTertiary : DesignTokens.Colors.textPrimary)
                                .fixedSize(horizontal: true, vertical: false)
                                .accessibilityLabel(sizeLabel.accessibilityText)
                        }
                        SweepAllocationBar(
                            value: node.usage?.allocated, total: referenceAllocated,
                            tint: tint ?? node.category.color, height: 3, width: 72)
                    }
                    .frame(minWidth: 84, alignment: .trailing)

                    Image(systemName: "chevron.right")
                        .font(.system(size: 10, weight: .semibold))
                        .foregroundStyle(DesignTokens.Colors.textTertiary)
                        .frame(width: 10, height: 16)
                        .padding(.top, 2)
                        .opacity(node.isDrillable ? 1 : 0)
                        .accessibilityHidden(true)
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel(node.displayName)
            .accessibilityValue(sizeLabel.accessibilityText)
            .accessibilityHint(Text(rowHint))
        }
        .padding(.horizontal, DesignTokens.Spacing.x2)
        .padding(.vertical, DesignTokens.Spacing.x2)
        .background(
            isHovering || isHighlighted ? DesignTokens.Colors.hoverFill : Color.clear,
            in: RoundedRectangle(cornerRadius: DesignTokens.Corner.control, style: .continuous))
        .onHover { hovering in
            withAnimation(DesignTokens.Motion.animation(
                for: hovering ? .hoverIn : .hoverOut, reduceMotion: reduceMotion)) {
                isHovering = hovering
            }
            onHoverChange?(hovering)
        }
        .contextMenu {
            if node.isDrillable {
                Button {
                    activateRow()
                } label: {
                    Label(String(localized: "进入"), systemImage: "folder")
                }
                .disabled(model.isBusy)
            }
            switch selectionState {
            case .selectable, .selected:
                Button {
                    model.setSelected(!isSelected, node: node)
                } label: {
                    Label(
                        (isSelected ? String(localized: "移出清理") : String(localized: "加入清理")),
                        systemImage: isSelected ? "checkmark.circle" : "plus.circle")
                }
                .disabled(model.isBusy)
            default:
                EmptyView()
            }
            if let url = node.url {
                Button {
                    NSWorkspace.shared.activateFileViewerSelecting([url])
                } label: {
                    Label(String(localized: "在访达中显示"), systemImage: "arrow.up.forward.app")
                }
            }
        }
    }

    @ViewBuilder
    private var selectionControl: some View {
        switch selectionState {
        case .selectable:
            Button { model.setSelected(true, node: node) } label: {
                SweepSelectionMark(isSelected: false)
            }
            .buttonStyle(.plain)
            .disabled(model.isBusy)
            .help(String(localized: "加入清理"))
            .accessibilityLabel(String(localized: "加入清理"))
        case .selected:
            Button { model.setSelected(false, node: node) } label: {
                SweepSelectionMark(isSelected: true)
            }
            .buttonStyle(.plain)
            .disabled(model.isBusy)
            .help(String(localized: "移出清理"))
            .accessibilityLabel(String(localized: "移出清理"))
        case .coveredByAncestor:
            SweepSelectionMark(isSelected: true, isCovered: true)
                .help(String(localized: "已包含在上级选择中"))
                .accessibilityLabel(String(localized: "已包含在上级选择中"))
        case .removed:
            Image(systemName: "checkmark.circle.fill")
                .font(.system(size: 16))
                .foregroundStyle(DesignTokens.Colors.textTertiary)
                .help(String(localized: "已移除"))
                .accessibilityLabel(String(localized: "已移除"))
        case .limitReached:
            Image(systemName: "circle")
                .font(.system(size: 16))
                .foregroundStyle(DesignTokens.Colors.textTertiary)
                .help(String(localized: "一次最多可选择 1024 项"))
                .accessibilityLabel(String(localized: "已达到选择上限"))
        case .unavailable(.aggregate):
            Color.clear
                .help(unavailabilityHelp(.aggregate))
                .accessibilityLabel(unavailabilityHelp(.aggregate))
        case .unavailable(let reason):
            Image(systemName: "lock.fill")
                .font(.system(size: 13, weight: .medium))
                .foregroundStyle(DesignTokens.Colors.textTertiary)
                .help(unavailabilityHelp(reason))
                .accessibilityLabel(unavailabilityHelp(reason))
        }
    }

    @ViewBuilder
    private var nodeIcon: some View {
        if let owner = node.owner {
            SweepOwnerIcon(owner: owner, size: 18)
        } else {
            Image(systemName: node.kindSymbol)
                .font(.system(size: 14, weight: .medium))
                .foregroundStyle(tint == nil ? node.category.color : DesignTokens.Colors.textSecondary)
        }
    }

    private var isSelected: Bool {
        if case .selected = selectionState { true } else { false }
    }

    private var isRemoved: Bool {
        if case .removed = selectionState { true } else { false }
    }

    private var rowHint: String {
        node.isDrillable ? String(localized: "进入此文件夹") : (isSelected ? String(localized: "取消清理选择") : String(localized: "切换清理选择"))
    }

    private func unavailabilityHelp(_ reason: SweepViewModel.Unavailability) -> String {
        switch reason {
        case .aggregate: String(localized: "聚合项目不可单独选择。")
        case .incomplete: String(localized: "大小或内容不完整的项目不可清理。")
        case .protected: String(localized: "受保护项目只读。")
        }
    }

    private func activateRow() {
        guard !model.isBusy else { return }
        let animation = DesignTokens.Motion.animation(for: .standard, reduceMotion: reduceMotion)
        if node.isDrillable {
            withAnimation(animation) { model.drill(into: node) }
            return
        }
        withAnimation(animation) {
            switch selectionState {
            case .selectable: model.setSelected(true, node: node)
            case .selected: model.setSelected(false, node: node)
            default: break
            }
        }
    }
}

private struct SweepSafetyBadge: View {
    let safety: SweepSafetyStyle

    var body: some View {
        ViewThatFits(in: .horizontal) {
            HStack(spacing: DesignTokens.Spacing.x1) {
                Image(systemName: safety.symbol)
                Text(safety.title)
                    .fixedSize(horizontal: true, vertical: false)
            }
            .font(DesignTokens.TypeSize.metadataFont)
            .foregroundStyle(safety.tint)

            Image(systemName: safety.symbol)
                .font(DesignTokens.TypeSize.metadataFont)
                .foregroundStyle(safety.tint)
        }
        .help(safety.title)
        .accessibilityLabel(safety.title)
    }
}

struct SweepSelectionMark: View {
    let isSelected: Bool
    var isCovered = false
    var isPartial = false

    var body: some View {
        ZStack {
            Circle()
                .fill(fillColor)
                .overlay {
                    Circle()
                        .strokeBorder(isSelected || isPartial ? Color.clear : DesignTokens.Colors.textTertiary, lineWidth: 1)
                }
            if isSelected || isPartial {
                Image(systemName: isPartial ? "minus" : "checkmark")
                    .font(.system(size: 10, weight: .bold))
                    .foregroundStyle(isPartial ? DesignTokens.Colors.accentText : DesignTokens.Colors.primaryButtonForeground)
            }
        }
        .frame(width: 18, height: 18)
        .opacity(isCovered ? 0.56 : 1)
        .accessibilityHidden(true)
    }

    private var fillColor: Color {
        if isSelected { return DesignTokens.Colors.accentFill }
        if isPartial { return DesignTokens.Colors.accentSurface }
        return Color.clear
    }
}

private struct SweepAllocationBar: View {
    let value: Int64?
    let total: Int64?
    let tint: Color
    let height: CGFloat
    let width: CGFloat

    var body: some View {
        GeometryReader { geometry in
            ZStack(alignment: .leading) {
                Capsule().fill(DesignTokens.Colors.hoverFill)
                if let fraction, fraction > 0 {
                    Capsule()
                        .fill(tint)
                        .frame(width: geometry.size.width * fraction)
                }
            }
        }
        .frame(width: width, height: height)
        .accessibilityHidden(true)
    }

    private var fraction: CGFloat? {
        guard let value, let total, total > 0, value > 0 else { return nil }
        return CGFloat(min(max(Double(value) / Double(total), 0), 1))
    }
}

@MainActor
struct SweepOwnerIcon: View {
    let owner: SweepOwner
    let size: CGFloat
    /// Map tiles show only a resolved icon; a dashed placeholder there reads as a broken item.
    var showsPlaceholder = true
    /// Space after the icon, dropped with it when nothing is drawn.
    var trailingGap: CGFloat = 0
    @State private var icon: NSImage?

    var body: some View {
        Group {
            if let icon {
                Image(nsImage: icon)
                    .resizable()
                    .aspectRatio(contentMode: .fit)
                    .frame(width: size, height: size)
                    .padding(.trailing, trailingGap)
            } else if showsPlaceholder {
                Image(systemName: "app.dashed")
                    .resizable()
                    .aspectRatio(contentMode: .fit)
                    .foregroundStyle(DesignTokens.Colors.textTertiary)
                    .frame(width: size, height: size)
                    .padding(.trailing, trailingGap)
            } else {
                Color.clear.frame(width: 0, height: size)
            }
        }
        .onAppear {
            if icon == nil { icon = SweepApplications.icon(for: owner) }
        }
        .accessibilityHidden(true)
    }
}

/// Wraps fixed-size legend items onto as many lines as the width needs.
private struct SweepFlowLayout: Layout {
    var spacing: CGFloat
    var lineSpacing: CGFloat

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        let rows = arrange(subviews, width: proposal.width ?? .infinity)
        let width = rows.map(\.width).max() ?? 0
        let height = rows.map(\.height).reduce(0, +) + lineSpacing * CGFloat(max(0, rows.count - 1))
        return CGSize(width: proposal.width ?? width, height: height)
    }

    func placeSubviews(
        in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()
    ) {
        var y = bounds.minY
        for row in arrange(subviews, width: bounds.width) {
            var x = bounds.minX
            for index in row.indices {
                let size = subviews[index].sizeThatFits(.unspecified)
                subviews[index].place(
                    at: CGPoint(x: x, y: y + (row.height - size.height) / 2),
                    proposal: ProposedViewSize(size))
                x += size.width + spacing
            }
            y += row.height + lineSpacing
        }
    }

    private func arrange(_ subviews: Subviews, width: CGFloat) -> [(indices: [Int], width: CGFloat, height: CGFloat)] {
        var rows: [(indices: [Int], width: CGFloat, height: CGFloat)] = []
        for index in subviews.indices {
            let size = subviews[index].sizeThatFits(.unspecified)
            if let last = rows.last, last.width + spacing + size.width <= width {
                rows[rows.count - 1].indices.append(index)
                rows[rows.count - 1].width += spacing + size.width
                rows[rows.count - 1].height = max(last.height, size.height)
            } else {
                rows.append(([index], size.width, size.height))
            }
        }
        return rows
    }
}

/// The map colour an item wears, repeated beside its size so a row and its tile read as one.
private struct SweepSwatch: View {
    let color: Color

    var body: some View {
        RoundedRectangle(cornerRadius: 2, style: .continuous)
            .fill(color)
            .frame(width: 8, height: 8)
            .accessibilityHidden(true)
    }
}
