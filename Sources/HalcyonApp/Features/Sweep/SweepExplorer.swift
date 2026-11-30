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

    private var currentNode: SweepNode { model.currentNode ?? root }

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
                    SweepSpaceExplorer(node: currentNode, model: model)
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
    let node: SweepNode
    @ObservedObject var model: SweepViewModel
    @State private var width: CGFloat = 0

    private var mapHeight: CGFloat { width >= 760 ? 360 : 280 }

    var body: some View {
        VStack(alignment: .leading, spacing: DesignTokens.Spacing.x3) {
            SweepTreemapView(node: node, model: model)
                .frame(height: mapHeight)

            let breakdown = SweepGrouping.categoryBreakdown(of: node)
            if !breakdown.isEmpty {
                SweepFlowLayout(spacing: DesignTokens.Spacing.x4, lineSpacing: DesignTokens.Spacing.x2) {
                    ForEach(breakdown.indices, id: \.self) { index in
                        let item = breakdown[index]
                        HStack(spacing: 6) {
                            Circle().fill(item.category.color).frame(width: 7, height: 7)
                            Text(item.category.title)
                                .font(DesignTokens.TypeSize.metadataFont)
                                .foregroundStyle(DesignTokens.Colors.textSecondary)
                            Text(SweepFormat.bytes(item.allocated))
                                .font(DesignTokens.TypeSize.metadataFont.monospacedDigit())
                                .foregroundStyle(DesignTokens.Colors.textPrimary)
                        }
                        .fixedSize()
                        .accessibilityElement(children: .combine)
                    }
                }
            }

            VStack(alignment: .leading, spacing: DesignTokens.Spacing.x1) {
                Text(String(localized: "当前层项目"))
                    .font(DesignTokens.TypeSize.cardTitleFont)
                    .foregroundStyle(DesignTokens.Colors.textSecondary)
                    .padding(.bottom, DesignTokens.Spacing.x1)
                ForEach(node.children) { child in
                    SweepNodeRow(node: child, model: model, referenceAllocated: node.allocated)
                }
            }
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

private struct SweepGroupingExplorer: View {
    let root: SweepNode
    @ObservedObject var model: SweepViewModel
    let byOwner: Bool

    private var groups: [SweepGroup] {
        byOwner ? SweepGrouping.byOwner(root) : SweepGrouping.byCategory(root)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: DesignTokens.Spacing.x2) {
            if groups.isEmpty {
                Text((byOwner ? String(localized: "没有可归属的应用项目。") : String(localized: "没有可归类的项目。")))
                    .font(DesignTokens.TypeSize.bodyFont)
                    .foregroundStyle(DesignTokens.Colors.textSecondary)
                    .fixedSize(horizontal: false, vertical: true)
            } else {
                ForEach(groups) { group in
                    SweepGroupRow(group: group, model: model, referenceAllocated: root.allocated)
                }
            }
            Text(String(localized: "只汇总展示树中可见的最大归属节点；归入「其余项目」的部分不计入。"))
                .font(DesignTokens.TypeSize.metadataFont)
                .foregroundStyle(DesignTokens.Colors.textTertiary)
                .fixedSize(horizontal: false, vertical: true)
                .padding(.top, DesignTokens.Spacing.x2)
        }
    }
}

private struct SweepGroupRow: View {
    let group: SweepGroup
    @ObservedObject var model: SweepViewModel
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    let referenceAllocated: Int64?
    @State private var isExpanded = false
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
                            Text(groupSizeLabel)
                                .font(DesignTokens.TypeSize.bodyFont.monospacedDigit())
                                .foregroundStyle(groupSizeLabel == "—" ? DesignTokens.Colors.textTertiary : DesignTokens.Colors.textPrimary)
                                .fixedSize(horizontal: true, vertical: false)
                                .accessibilityLabel(groupSizeAccessibility)
                            SweepAllocationBar(
                                value: group.allocated, total: referenceAllocated,
                                tint: group.category?.color ?? DesignTokens.Colors.textSecondary,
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
            }
            .background(
                isHovering ? DesignTokens.Colors.hoverFill : Color.clear,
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
            Circle().fill(category.color).frame(width: 8, height: 8)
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
                        Text(sizeLabel.text)
                            .font(DesignTokens.TypeSize.bodyFont.monospacedDigit())
                            .foregroundStyle(sizeLabel.isUnknown ? DesignTokens.Colors.textTertiary : DesignTokens.Colors.textPrimary)
                            .fixedSize(horizontal: true, vertical: false)
                            .accessibilityLabel(sizeLabel.accessibilityText)
                        SweepAllocationBar(
                            value: node.usage?.allocated, total: referenceAllocated,
                            tint: node.category.color, height: 3, width: 72)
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
            isHovering ? DesignTokens.Colors.hoverFill : Color.clear,
            in: RoundedRectangle(cornerRadius: DesignTokens.Corner.control, style: .continuous))
        .onHover { hovering in
            withAnimation(DesignTokens.Motion.animation(
                for: hovering ? .hoverIn : .hoverOut, reduceMotion: reduceMotion)) {
                isHovering = hovering
            }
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
                .foregroundStyle(node.category.color)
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
private struct SweepOwnerIcon: View {
    let owner: SweepOwner
    let size: CGFloat
    @State private var icon: NSImage?

    var body: some View {
        Group {
            if let icon {
                Image(nsImage: icon)
                    .resizable()
                    .aspectRatio(contentMode: .fit)
            } else {
                Image(systemName: "app.dashed")
                    .resizable()
                    .aspectRatio(contentMode: .fit)
                    .foregroundStyle(DesignTokens.Colors.textTertiary)
            }
        }
        .frame(width: size, height: size)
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
