import HalcyonCore
import HalcyonPlatform
import HalcyonUI
import SwiftUI

/// The current level as a squarified map. Drilling in zooms out of the chosen tile; going back
/// zooms the parent out from the tile the user came from.
struct SweepTreemapView: View {
    let root: SweepNode
    @ObservedObject var model: SweepViewModel
    @Binding var hovered: SweepMapHover?
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var shownPath: [SweepNode.ID] = []

    private var node: SweepNode { model.currentNode ?? root }

    var body: some View {
        let level = node
        Group {
            if SweepMapOrder.bySize(level.children).isEmpty {
                Text(String(localized: "没有可计量大小的项目；未知大小仍保留在下方列表。"))
                    .font(DesignTokens.TypeSize.bodyFont)
                    .foregroundStyle(DesignTokens.Colors.textSecondary)
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                    .background(
                        DesignTokens.Colors.hoverFill,
                        in: RoundedRectangle(cornerRadius: DesignTokens.Corner.control, style: .continuous))
                    .accessibilityLabel(String(localized: "当前层没有可计量大小的项目"))
            } else {
                GeometryReader { geometry in
                    let bounds = CGRect(origin: .zero, size: geometry.size)
                    ZStack(alignment: .topLeading) {
                        SweepTreemapLevel(
                            node: level,
                            hueOffset: SweepMapPalette.offset(root: root, path: model.path),
                            size: geometry.size, model: model, hovered: $hovered)
                            .id(level.id)
                            .transition(transition(in: bounds))
                    }
                    .frame(width: geometry.size.width, height: geometry.size.height, alignment: .topLeading)
                    .clipped()
                    .accessibilityElement(children: .contain)
                    .accessibilityLabel(String(localized: "空间分布图"))
                }
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .onAppear { shownPath = model.path.map(\.id) }
        .onChange(of: model.path.map(\.id)) { shownPath = $0 }
    }

    /// Body runs before `shownPath` catches up, so the difference says which way the user moved.
    private func transition(in bounds: CGRect) -> AnyTransition {
        guard !reduceMotion, bounds.width > 0, bounds.height > 0 else { return .opacity }
        let depth = model.path.count
        if depth > shownPath.count, let current = model.path.last {
            let parent = model.path.dropLast().last ?? root
            guard let tile = SweepTileGeometry.layout(parent.children, in: bounds)
                .first(where: { $0.id == current.id })
            else { return .opacity }
            let scale = min(max(max(tile.rect.width / bounds.width, tile.rect.height / bounds.height), 0.3), 0.92)
            return .asymmetric(
                insertion: .scale(scale: scale, anchor: anchor(of: tile.rect, in: bounds)).combined(with: .opacity),
                removal: .opacity.animation(.easeOut(duration: 0.12)))
        }
        if depth < shownPath.count {
            let cameFrom = shownPath[depth]
            guard let tile = SweepTileGeometry.layout(node.children, in: bounds)
                .first(where: { $0.id == cameFrom })
            else { return .opacity }
            let scale = min(max(min(bounds.width / max(tile.rect.width, 1), bounds.height / max(tile.rect.height, 1)), 1.08), 2.4)
            return .asymmetric(
                insertion: .scale(scale: scale, anchor: anchor(of: tile.rect, in: bounds)).combined(with: .opacity),
                removal: .opacity.animation(.easeOut(duration: 0.12)))
        }
        return .opacity
    }

    private func anchor(of rect: CGRect, in bounds: CGRect) -> UnitPoint {
        UnitPoint(x: rect.midX / bounds.width, y: rect.midY / bounds.height)
    }
}

private struct SweepTreemapLevel: View {
    let node: SweepNode
    let hueOffset: Int
    let size: CGSize
    @ObservedObject var model: SweepViewModel
    @Binding var hovered: SweepMapHover?

    var body: some View {
        let hues = SweepMapPalette.hueIndices(for: node.children, startingAt: hueOffset)
        let tiles = SweepTileGeometry.layout(node.children, in: CGRect(origin: .zero, size: size))
        ZStack(alignment: .topLeading) {
            ForEach(tiles) { tile in
                SweepTreemapTile(node: tile.node, hue: hues[tile.id], model: model, hovered: $hovered)
                    .frame(
                        width: max(0.5, tile.rect.width - SweepTileGeometry.gap),
                        height: max(0.5, tile.rect.height - SweepTileGeometry.gap))
                    .position(x: tile.rect.midX, y: tile.rect.midY)
            }
        }
        .frame(width: size.width, height: size.height, alignment: .topLeading)
    }
}

private struct SweepTreemapTile: View {
    let node: SweepNode
    let hue: Int?
    @ObservedObject var model: SweepViewModel
    @Binding var hovered: SweepMapHover?
    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    private var selectionState: SweepViewModel.NodeSelectionState { model.selectionState(for: node) }
    private var sizeLabel: SweepSizeLabel { SweepFormat.size(node.usage, isComplete: node.isComplete) }
    private var isHovered: Bool { hovered?.node == node.id }
    private var hoveredChild: SweepNode.ID? { isHovered ? hovered?.child : nil }

    var body: some View {
        GeometryReader { geometry in
            let size = geometry.size
            let preview = node.isDrillable ? SweepTileGeometry.previewRect(in: size) : nil
            let showsBadge = size.width >= 40 && size.height >= 28
            let label = SweepTileLabel.layout(for: size, reservesBadge: showsBadge && reservesBadge)
            ZStack(alignment: .topTrailing) {
                Button(action: activate) {
                    tileFace(size: size, preview: preview, label: label)
                }
                .buttonStyle(.plain)
                .focusable()
                .help(helpText)
                .accessibilityElement(children: .ignore)
                .accessibilityLabel(accessibilityLabel)
                .accessibilityValue(sizeLabel.accessibilityText)
                .accessibilityHint(accessibilityHint)

                if showsBadge {
                    // Status marks travel with a name; on tiles too small to say what they are, a lone
                    // mark is noise, and the readout line and list still carry it.
                    indicator(showsStatus: label.content == .nameAndSize || label.content == .name)
                        .padding(5)
                }
            }
            .onContinuousHover(coordinateSpace: .local) { phase in
                switch phase {
                case .active(let location):
                    let next = SweepMapHover(node: node.id, child: child(at: location, preview: preview))
                    if hovered != next {
                        withAnimation(DesignTokens.Motion.animation(for: .hoverIn, reduceMotion: reduceMotion)) {
                            hovered = next
                        }
                    }
                case .ended:
                    if isHovered {
                        withAnimation(DesignTokens.Motion.animation(for: .hoverOut, reduceMotion: reduceMotion)) {
                            hovered = nil
                        }
                    }
                }
            }
        }
    }

    private func tileFace(size: CGSize, preview: CGRect?, label: SweepTileLabel) -> some View {
        let shape = RoundedRectangle(cornerRadius: SweepTileGeometry.cornerRadius(for: size), style: .continuous)
        return ZStack(alignment: .topLeading) {
            shape.fill(fillColor(framing: preview != nil))
            if node.safety == .protectedReadOnly, hue != nil {
                SweepHatch().stroke(DesignTokens.Colors.textSecondary.opacity(0.16), lineWidth: 1)
            }

            if let preview, let hue {
                SweepTreemapPreview(
                    children: node.children, hue: SweepMapPalette.hue(hue), hoveredChild: hoveredChild,
                    size: preview.size, model: model)
                    .offset(x: preview.minX, y: preview.minY)
                    .allowsHitTesting(false)
                    .accessibilityHidden(true)
            }

            let besideMark = size.width - SweepTileLabel.padding * 2
                - (label.clearance == .trailing ? SweepTileLabel.badgeReserve : 0)
            SweepTileLabels(
                node: node, sizeText: sizeLabel.text, content: label.content,
                isMuted: isRemoved || hue == nil, strikes: isRemoved, showsOwnerIcon: besideMark >= 64)
                .padding(SweepTileLabel.padding)
                .padding(.trailing, label.clearance == .trailing ? SweepTileLabel.badgeReserve : 0)
                .padding(.top, label.clearance == .top ? SweepTileLabel.badgeHeight - 4 : 0)
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)

            if isRemoved, size.width >= 56, size.height >= 44 {
                Text(String(localized: "已移除"))
                    .font(DesignTokens.TypeSize.metadataFont)
                    .foregroundStyle(DesignTokens.Colors.textTertiary)
                    .lineLimit(1)
                    .padding(SweepTileLabel.padding)
                    .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .bottomLeading)
            }
        }
        .clipShape(shape)
        .overlay {
            if !node.isComplete {
                shape.strokeBorder(
                    DesignTokens.Colors.textSecondary.opacity(0.7),
                    style: StrokeStyle(lineWidth: 1, dash: [4, 3]))
            }
        }
        .overlay {
            if isSelected {
                shape.strokeBorder(DesignTokens.Colors.accentFill, lineWidth: 2)
            } else if isHovered, hoveredChild == nil {
                shape.strokeBorder(strokeColor, lineWidth: 1.5)
            }
        }
        .contentShape(shape)
    }

    private var strokeColor: Color {
        guard let hue, !isRemoved else { return DesignTokens.Colors.textTertiary }
        return SweepMapPalette.hue(hue)
    }

    private func fillColor(framing: Bool) -> Color {
        guard let hue else {
            let base: Double = node.kind == .aggregate ? 0.09 : 0.15
            return DesignTokens.Colors.textTertiary.opacity(isHovered ? base + 0.07 : base)
        }
        let color = SweepMapPalette.hue(hue)
        if isRemoved { return color.opacity(SweepMapTone.removedFill(colorScheme)) }
        if framing {
            return color.opacity(SweepMapTone.frameFill(colorScheme) + (isHovered ? 0.08 : 0))
        }
        return color.opacity(isHovered ? SweepMapTone.hoverFill(colorScheme) : SweepMapTone.fill(colorScheme))
    }

    private func child(at location: CGPoint, preview: CGRect?) -> SweepNode.ID? {
        guard let preview, preview.contains(location) else { return nil }
        let local = CGPoint(x: location.x - preview.minX, y: location.y - preview.minY)
        return SweepTileGeometry.layout(node.children, in: CGRect(origin: .zero, size: preview.size))
            .first { $0.rect.contains(local) }?.id
    }

    /// Room for the corner mark is kept whenever one can appear, so hovering never re-truncates.
    private var reservesBadge: Bool {
        switch selectionState {
        case .selectable, .selected, .coveredByAncestor, .unavailable(.protected), .unavailable(.incomplete): true
        case .removed, .limitReached, .unavailable(.aggregate): false
        }
    }

    @ViewBuilder
    private func indicator(showsStatus: Bool) -> some View {
        switch selectionState {
        case .selected:
            selectionButton(isSelected: true)
        case .coveredByAncestor:
            SweepSelectionMark(isSelected: true, isCovered: true)
                .help(String(localized: "已包含在上级选择中"))
        case .selectable where isHovered:
            selectionButton(isSelected: false)
        case .selectable where showsStatus && node.safety == .resetsApplicationState:
            Image(systemName: node.safety.symbol)
                .font(.system(size: 11, weight: .semibold))
                .foregroundStyle(node.safety.tint)
                .frame(width: 18, height: 18)
                .background(DesignTokens.Colors.surface.opacity(0.9), in: Circle())
                .help(node.safety.title)
                .accessibilityHidden(true)
        case .unavailable(.protected) where showsStatus, .unavailable(.incomplete) where showsStatus:
            Image(systemName: "lock.fill")
                .font(.system(size: 9, weight: .semibold))
                .foregroundStyle(DesignTokens.Colors.textTertiary)
                .frame(width: 18, height: 18)
                .accessibilityHidden(true)
        default:
            EmptyView()
        }
    }

    /// The mark is its own control so folders, which open on click, can still be selected here.
    private func selectionButton(isSelected: Bool) -> some View {
        Button {
            guard !model.isBusy else { return }
            withAnimation(DesignTokens.Motion.animation(for: .standard, reduceMotion: reduceMotion)) {
                model.setSelected(!isSelected, node: node)
            }
        } label: {
            SweepSelectionMark(isSelected: isSelected)
                .background(
                    isSelected ? Color.clear : DesignTokens.Colors.surface.opacity(0.9), in: Circle())
                .contentShape(Circle())
        }
        .buttonStyle(.plain)
        .disabled(model.isBusy)
        .help(isSelected ? String(localized: "移出清理") : String(localized: "加入清理"))
        .accessibilityLabel(isSelected ? String(localized: "移出清理") : String(localized: "加入清理"))
    }

    private var isSelected: Bool {
        if case .selected = selectionState { true } else { false }
    }

    private var isRemoved: Bool {
        if case .removed = selectionState { true } else { false }
    }

    private var accessibilityLabel: String {
        "\(node.displayName)，\(sizeLabel.accessibilityText)，\(node.safetyStyle.title)"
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
        return String(localized: "\(node.displayName) · \(sizeLabel.accessibilityText) · \(node.safetyStyle.title) · \(action)")
    }

    private func activate() {
        guard !model.isBusy else { return }
        let animation = DesignTokens.Motion.animation(for: .standard, reduceMotion: reduceMotion)
        if node.isDrillable {
            withAnimation(animation) {
                hovered = nil
                model.drill(into: node)
            }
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

/// One line per fact and never a wrap inside a word: folder names truncate at the end, file and
/// bundle names in the middle so their extensions stay readable.
private struct SweepTileLabels: View {
    let node: SweepNode
    let sizeText: String
    let content: SweepTileLabel.Content
    let isMuted: Bool
    let strikes: Bool
    /// The app icon costs 19 pt of the name line, so narrow tiles keep the name instead.
    let showsOwnerIcon: Bool

    var body: some View {
        switch content {
        case .nameAndSize:
            VStack(alignment: .leading, spacing: 2) {
                HStack(spacing: 0) {
                    if showsOwnerIcon, let owner = node.owner {
                        SweepOwnerIcon(owner: owner, size: 14, showsPlaceholder: false, trailingGap: 5)
                    }
                    name(size: 12)
                }
                // A size is never truncated: the category glyph gives way first, then the line.
                ViewThatFits(in: .horizontal) {
                    HStack(spacing: 4) {
                        if node.category != .other {
                            Image(systemName: node.category.symbol)
                                .font(.system(size: 9, weight: .semibold))
                        }
                        Text(sizeText)
                            .font(DesignTokens.TypeSize.metadataFont.monospacedDigit())
                    }
                    .fixedSize()
                    Text(sizeText)
                        .font(DesignTokens.TypeSize.metadataFont.monospacedDigit())
                        .fixedSize()
                    Color.clear.frame(width: 0, height: 0)
                }
                .foregroundStyle(DesignTokens.Colors.textSecondary)
            }
            .accessibilityHidden(true)
        case .name:
            name(size: 11)
                .accessibilityHidden(true)
        case .size:
            // Too narrow for a truncated name, but a short name that fits whole still beats a bare size.
            ViewThatFits(in: [.horizontal, .vertical]) {
                VStack(alignment: .leading, spacing: 1) {
                    name(size: 11).fixedSize()
                    compactSize
                }
                name(size: 11).fixedSize()
                compactSize
                Color.clear.frame(width: 0, height: 0)
            }
            .accessibilityHidden(true)
        case .none:
            EmptyView()
        }
    }

    private var compactSize: some View {
        Text(sizeText)
            .font(.system(size: 10, weight: .medium).monospacedDigit())
            .foregroundStyle(DesignTokens.Colors.textSecondary)
            .fixedSize()
    }

    private func name(size: CGFloat) -> some View {
        SweepNodeName(
            node: node, fontSize: size,
            color: isMuted ? DesignTokens.Colors.textSecondary : DesignTokens.Colors.textPrimary,
            strikes: strikes)
    }
}

/// The next level inside a folder tile, in the folder's hue at stepped tones, labelled where it fits.
/// Removed and selected items keep the marks they carry on their own level.
private struct SweepTreemapPreview: View {
    let children: [SweepNode]
    let hue: Color
    let hoveredChild: SweepNode.ID?
    let size: CGSize
    @ObservedObject var model: SweepViewModel
    @Environment(\.colorScheme) private var colorScheme

    var body: some View {
        let tiles = SweepTileGeometry.layout(children, in: CGRect(origin: .zero, size: size))
        ZStack(alignment: .topLeading) {
            ForEach(Array(tiles.enumerated()), id: \.element.id) { entry in
                let tile = entry.element
                let tileSize = CGSize(
                    width: max(0, tile.rect.width - SweepTileGeometry.gap),
                    height: max(0, tile.rect.height - SweepTileGeometry.gap))
                let shape = RoundedRectangle(
                    cornerRadius: min(4, SweepTileGeometry.cornerRadius(for: tileSize)), style: .continuous)
                let selected = isSelected(tile.node)
                ZStack(alignment: .topLeading) {
                    shape.fill(fill(for: tile.node, index: entry.offset))
                    if tile.node.safety == .protectedReadOnly, !SweepMapPalette.isNeutral(tile.node) {
                        SweepHatch().stroke(DesignTokens.Colors.textSecondary.opacity(0.16), lineWidth: 1)
                    }
                    label(for: tile.node, size: tileSize)
                        .padding(.trailing, selected ? 14 : 0)
                    if selected, tileSize.width >= 34, tileSize.height >= 22 {
                        Image(systemName: "checkmark.circle.fill")
                            .font(.system(size: 12, weight: .semibold))
                            .symbolRenderingMode(.palette)
                            .foregroundStyle(DesignTokens.Colors.primaryButtonForeground, DesignTokens.Colors.accentFill)
                            .padding(3)
                            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topTrailing)
                    }
                }
                .overlay {
                    if selected {
                        shape.strokeBorder(DesignTokens.Colors.accentFill, lineWidth: 1.5)
                    } else if hoveredChild == tile.id {
                        shape.strokeBorder(hue, lineWidth: 1.5)
                    }
                }
                .clipShape(shape)
                .frame(width: tileSize.width, height: tileSize.height)
                .position(x: tile.rect.midX, y: tile.rect.midY)
            }
        }
        .frame(width: size.width, height: size.height, alignment: .topLeading)
    }

    private func fill(for node: SweepNode, index: Int) -> Color {
        let hovered = hoveredChild == node.id ? 0.14 : 0
        if SweepMapPalette.isNeutral(node) {
            return DesignTokens.Colors.textTertiary.opacity(0.14 + hovered)
        }
        if case .removed = model.selectionState(for: node) {
            return hue.opacity(SweepMapTone.removedFill(colorScheme))
        }
        return hue.opacity(SweepMapTone.previewFill(index, colorScheme) + hovered)
    }

    private func isSelected(_ node: SweepNode) -> Bool {
        if case .selected = model.selectionState(for: node) { true } else { false }
    }

    @ViewBuilder
    private func label(for node: SweepNode, size: CGSize) -> some View {
        let style = SweepTileLabel.previewContent(for: size)
        let isRemoved = model.selectionState(for: node) == .removed
        if style != .none {
            VStack(alignment: .leading, spacing: 1) {
                SweepNodeName(
                    node: node, fontSize: 10,
                    color: isRemoved ? DesignTokens.Colors.textTertiary : DesignTokens.Colors.textPrimary,
                    strikes: isRemoved)
                if style == .nameAndSize {
                    Text(isRemoved ? String(localized: "已移除") : SweepFormat.size(node.usage, isComplete: node.isComplete).text)
                        .font(.system(size: 10, weight: .medium).monospacedDigit())
                        .foregroundStyle(DesignTokens.Colors.textPrimary.opacity(0.66))
                        .lineLimit(1)
                }
            }
            .padding(.horizontal, 5)
            .padding(.vertical, 3)
        }
    }
}

/// One-line item name. Aggregates never cut their count: they drop to a bare 「其余」 instead.
struct SweepNodeName: View {
    let node: SweepNode
    let fontSize: CGFloat
    let color: Color
    var strikes = false

    var body: some View {
        if case .aggregate = node.kind {
            ViewThatFits(in: .horizontal) {
                text(node.displayName).fixedSize()
                text(String(localized: "其余")).fixedSize()
                Color.clear.frame(width: 0, height: 0)
            }
        } else {
            text(node.displayName)
                .lineLimit(1)
                .truncationMode(node.nameTruncation)
        }
    }

    private func text(_ value: String) -> Text {
        Text(value)
            .font(.system(size: fontSize, weight: .semibold))
            .foregroundColor(color)
            .strikethrough(strikes)
    }
}
