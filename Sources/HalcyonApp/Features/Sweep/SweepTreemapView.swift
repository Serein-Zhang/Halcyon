import HalcyonCore
import HalcyonUI
import SwiftUI

struct SweepTreemapView: View {
    let node: SweepNode
    @ObservedObject var model: SweepViewModel
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    private var knownNodes: [SweepNode] {
        node.children.filter { ($0.allocated ?? 0) > 0 }
    }

    var body: some View {
        Group {
            if knownNodes.isEmpty {
                Text(String(localized: "没有可计量大小的项目；未知大小仍保留在下方列表。"))
                    .font(DesignTokens.TypeSize.bodyFont)
                    .foregroundStyle(DesignTokens.Colors.textSecondary)
                    .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .leading)
                    .accessibilityLabel(String(localized: "当前层没有可计量大小的项目"))
            } else {
                GeometryReader { geometry in
                    let children = knownNodes
                    let rectangles = SweepTreemapLayout.squarify(
                        children.map { Double($0.allocated ?? 0) },
                        in: CGRect(origin: .zero, size: geometry.size))
                    ZStack(alignment: .topLeading) {
                        ForEach(Array(children.enumerated()), id: \.element.id) { entry in
                            let rectangle = rectangles[entry.offset]
                            SweepTreemapTile(node: entry.element, model: model)
                                .frame(
                                    width: max(0.5, rectangle.width - 2),
                                    height: max(0.5, rectangle.height - 2))
                                .position(x: rectangle.midX, y: rectangle.midY)
                                .transition(tileTransition)
                        }
                    }
                    .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
                    .animation(
                        DesignTokens.Motion.animation(for: .standard, reduceMotion: reduceMotion),
                        value: node.id)
                    .accessibilityElement(children: .contain)
                    .accessibilityLabel(String(localized: "空间分布图"))
                }
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    private var tileTransition: AnyTransition {
        reduceMotion ? .opacity : .opacity.combined(with: .scale(scale: 0.98))
    }
}

private struct SweepTreemapTile: View {
    let node: SweepNode
    @ObservedObject var model: SweepViewModel
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var isHovering = false

    private var selectionState: SweepViewModel.NodeSelectionState { model.selectionState(for: node) }
    private var sizeLabel: SweepSizeLabel { SweepFormat.size(node.usage, isComplete: node.isComplete) }

    var body: some View {
        Button(action: activate) {
            GeometryReader { geometry in
                let size = geometry.size
                ZStack(alignment: .topLeading) {
                    RoundedRectangle(cornerRadius: 6, style: .continuous)
                        .fill(fillColor)

                    if node.isDrillable && size.width >= 140 && size.height >= 84 {
                        SweepTreemapPreview(children: node.children)
                            .padding(4)
                            .allowsHitTesting(false)
                            .accessibilityHidden(true)
                    }

                    if size.width >= 72 && size.height >= 40 {
                        tileLabels()
                            .padding(8)
                    } else if case .aggregate = node.kind, size.width >= 70, size.height >= 24 {
                        Text(node.displayName)
                            .font(DesignTokens.TypeSize.metadataFont)
                            .foregroundStyle(DesignTokens.Colors.textSecondary)
                            .padding(8)
                    }

                    if isRemoved {
                        Text(String(localized: "已移除"))
                            .font(DesignTokens.TypeSize.metadataFont)
                            .foregroundStyle(DesignTokens.Colors.textTertiary)
                            .padding(8)
                            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .bottomLeading)
                    }

                    tileIndicator
                        .padding(7)
                        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topTrailing)
                }
                .clipShape(RoundedRectangle(cornerRadius: 6, style: .continuous))
                .overlay {
                    RoundedRectangle(cornerRadius: 6, style: .continuous)
                        .strokeBorder(
                            DesignTokens.Colors.textSecondary.opacity(node.isComplete ? 0.16 : 0.78),
                            style: StrokeStyle(lineWidth: 1, dash: node.isComplete ? [] : [4, 3]))
                }
                .overlay {
                    RoundedRectangle(cornerRadius: 6, style: .continuous)
                        .fill(DesignTokens.Colors.hoverFill.opacity(isHovering ? 0.22 : 0))
                        .allowsHitTesting(false)
                }
                .contentShape(RoundedRectangle(cornerRadius: 6, style: .continuous))
            }
        }
        .buttonStyle(.plain)
        .focusable()
        .help(helpText)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(accessibilityLabel)
        .accessibilityValue(sizeLabel.accessibilityText)
        .accessibilityHint(accessibilityHint)
        .onHover { hovering in
            withAnimation(DesignTokens.Motion.animation(
                for: hovering ? .hoverIn : .hoverOut, reduceMotion: reduceMotion)) {
                isHovering = hovering
            }
        }
    }

    @ViewBuilder
    private func tileLabels() -> some View {
        ViewThatFits(in: .vertical) {
            VStack(alignment: .leading, spacing: DesignTokens.Spacing.x1) {
                Text(node.displayName)
                    .font(.system(size: 12, weight: .semibold))
                    .foregroundStyle(DesignTokens.Colors.textPrimary)
                    .fixedSize(horizontal: false, vertical: true)
                Text(sizeLabel.text)
                    .font(DesignTokens.TypeSize.metadataFont.monospacedDigit())
                    .foregroundStyle(DesignTokens.Colors.textPrimary)
                    .fixedSize(horizontal: true, vertical: false)
            }
            .fixedSize(horizontal: false, vertical: true)

            Text(node.displayName)
                .font(.system(size: 12, weight: .semibold))
                .foregroundStyle(DesignTokens.Colors.textPrimary)
                .fixedSize(horizontal: false, vertical: true)

            Color.clear.frame(width: 0, height: 0)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .accessibilityHidden(true)
    }

    @ViewBuilder
    private var tileIndicator: some View {
        switch selectionState {
        case .selected:
            selectionBadge(isSelected: true)
        case .coveredByAncestor:
            selectionBadge(isSelected: true)
                .opacity(0.56)
                .help(String(localized: "已包含在上级选择中"))
        case .selectable where isHovering:
            selectionBadge(isSelected: false)
        case .selectable where node.safety == .resetsApplicationState:
            Image(systemName: node.safety.symbol)
                .font(.system(size: 11, weight: .semibold))
                .foregroundStyle(node.safety.tint)
                .frame(width: 18, height: 18)
                .background(DesignTokens.Colors.surface.opacity(0.85), in: Circle())
                .help(node.safety.title)
        case .unavailable(.protected), .unavailable(.incomplete):
            Image(systemName: "lock.fill")
                .font(.system(size: 10, weight: .semibold))
                .foregroundStyle(DesignTokens.Colors.textTertiary)
                .frame(width: 18, height: 18)
        default:
            EmptyView()
        }
    }

    private func selectionBadge(isSelected: Bool) -> some View {
        Circle()
            .fill(isSelected ? DesignTokens.Colors.accentFill : DesignTokens.Colors.surface.opacity(0.78))
            .overlay {
                Circle()
                    .strokeBorder(isSelected ? Color.clear : DesignTokens.Colors.textSecondary, lineWidth: 1)
            }
            .overlay {
                if isSelected {
                    Image(systemName: "checkmark")
                        .font(.system(size: 9, weight: .bold))
                        .foregroundStyle(DesignTokens.Colors.primaryButtonForeground)
                }
            }
            .frame(width: 18, height: 18)
    }

    private var fillColor: Color {
        if isRemoved { return node.category.color.opacity(0.24) }
        if case .aggregate = node.kind { return DesignTokens.Colors.hoverFill }
        if case .protectedReadOnly = node.safety { return DesignTokens.Colors.hoverFill }
        return node.category.color.opacity(0.42)
    }

    private var isRemoved: Bool {
        if case .removed = selectionState { true } else { false }
    }

    private var accessibilityLabel: String {
        "\(node.displayName)，\(sizeLabel.accessibilityText)，\(node.safety.title)"
    }

    private var accessibilityHint: String {
        guard !node.isDrillable else { return String(localized: "按下进入此文件夹") }
        return switch selectionState {
        case .selectable: String(localized: "按下加入清理选择")
        case .selected: String(localized: "按下移出清理选择")
        case .coveredByAncestor: String(localized: "已包含在上级选择中")
        case .removed: String(localized: "此项目已移除")
        case .limitReached: String(localized: "已达到选择上限")
        case .unavailable: String(localized: "此项目不可清理")
        }
    }

    private var helpText: String {
        let action: String
        if node.isDrillable {
            action = String(localized: "点按进入")
        } else {
            switch selectionState {
            case .selectable: action = String(localized: "点按选择")
            case .selected: action = String(localized: "点按移出清理")
            case .coveredByAncestor: action = String(localized: "已包含在上级选择中")
            case .removed: action = String(localized: "此项目已移除")
            case .limitReached: action = String(localized: "已达到选择上限")
            case .unavailable(.aggregate): action = String(localized: "聚合项目不可单独选择")
            case .unavailable(.incomplete): action = String(localized: "不完整项目不可清理")
            case .unavailable(.protected): action = String(localized: "受保护项目只读")
            }
        }
        return String(localized: "\(node.displayName) · \(sizeLabel.accessibilityText) · \(node.safety.title) · \(action)")
    }

    private func activate() {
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

private struct SweepTreemapPreview: View {
    let children: [SweepNode]

    private var knownChildren: [SweepNode] {
        children.filter { ($0.allocated ?? 0) > 0 }
    }

    var body: some View {
        GeometryReader { geometry in
            let nodes = knownChildren
            let rectangles = SweepTreemapLayout.squarify(
                nodes.map { Double($0.allocated ?? 0) },
                in: CGRect(origin: .zero, size: geometry.size))
            ZStack(alignment: .topLeading) {
                ForEach(Array(nodes.enumerated()), id: \.element.id) { entry in
                    let rectangle = rectangles[entry.offset]
                    RoundedRectangle(cornerRadius: DesignTokens.Corner.chartBar, style: .continuous)
                        .fill(previewColor(for: entry.element).opacity(0.20))
                        .overlay {
                            RoundedRectangle(cornerRadius: DesignTokens.Corner.chartBar, style: .continuous)
                                .strokeBorder(DesignTokens.Colors.surface.opacity(0.36), lineWidth: 0.5)
                        }
                        .frame(
                            width: max(0, rectangle.width - 2),
                            height: max(0, rectangle.height - 2))
                        .position(x: rectangle.midX, y: rectangle.midY)
                }
            }
        }
    }
    private func previewColor(for node: SweepNode) -> Color {
        if case .aggregate = node.kind { return DesignTokens.Colors.hoverFill }
        if case .protectedReadOnly = node.safety { return DesignTokens.Colors.hoverFill }
        return node.category.color
    }
}
