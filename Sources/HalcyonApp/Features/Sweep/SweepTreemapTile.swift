import AppKit
import HalcyonPlatform
import HalcyonUI
import SwiftUI

struct SweepTreemapTileValues: Equatable {
    let selectionState: SweepViewModel.NodeSelectionState
    let isPointed: Bool
    let pointedChild: SweepNode.ID?
    let hasKeyboardFocus: Bool
    let isBusy: Bool
    let reduceMotion: Bool
    var previewStates: [SweepNode.ID: SweepViewModel.NodeSelectionState]

    func withPreviewStates(_ previewStates: [SweepNode.ID: SweepViewModel.NodeSelectionState]) -> Self {
        Self(
            selectionState: selectionState, isPointed: isPointed, pointedChild: pointedChild,
            hasKeyboardFocus: hasKeyboardFocus, isBusy: isBusy, reduceMotion: reduceMotion,
            previewStates: previewStates)
    }
}

enum SweepTreemapLevelValues {
    @MainActor
    static func make(
        tiles: [SweepMapTile],
        pointer: SweepMapPointer?,
        keyboardFocused: Bool,
        isBusy: Bool,
        reduceMotion: Bool = false,
        state: (SweepNode) -> SweepViewModel.NodeSelectionState
    ) -> [SweepNode.ID: SweepTreemapTileValues] {
        var values: [SweepNode.ID: SweepTreemapTileValues] = [:]
        for tile in tiles {
            let isPointed = pointer?.highlights(tile.id) == true
            values[tile.id] = SweepTreemapTileValues(
                selectionState: state(tile.node),
                isPointed: isPointed,
                pointedChild: isPointed ? pointer?.child : nil,
                hasKeyboardFocus: isPointed && pointer?.source == .keyboard && keyboardFocused,
                isBusy: isBusy,
                reduceMotion: reduceMotion,
                previewStates: [:])
        }
        return values
    }

    @MainActor
    static func previewStates(
        in preview: SweepMapSnapshot.Preview?,
        state: (SweepNode) -> SweepViewModel.NodeSelectionState
    ) -> [SweepNode.ID: SweepViewModel.NodeSelectionState] {
        guard let preview else { return [:] }
        var states: [SweepNode.ID: SweepViewModel.NodeSelectionState] = [:]

        func collect(_ preview: SweepMapSnapshot.Preview) {
            for tile in preview.tiles {
                states[tile.id] = state(tile.node)
            }
            for nested in preview.nested.values {
                collect(nested)
            }
        }

        collect(preview)
        return states
    }
}

enum SweepTreemapSelectionIndicator: Equatable {
    case selectionCircle
    case checkmark
    case covered
    case lock
    case incomplete
    case none

    static func forTile(
        state: SweepViewModel.NodeSelectionState, isPointed: Bool, showsStatus: Bool
    ) -> Self {
        switch state {
        case .selected:
            .checkmark
        case .coveredByAncestor:
            .covered
        case .selectable where isPointed:
            .selectionCircle
        case .unavailable(.protected) where showsStatus:
            .lock
        case .unavailable(.incomplete) where showsStatus:
            .incomplete
        default:
            .none
        }
    }
}

private struct SweepTreemapPressedKey: EnvironmentKey {
    static let defaultValue = false
}

private struct SweepTreemapPressedFillKey: EnvironmentKey {
    static let defaultValue = 0.0
}

private extension EnvironmentValues {
    var sweepTreemapPressed: Bool {
        get { self[SweepTreemapPressedKey.self] }
        set { self[SweepTreemapPressedKey.self] = newValue }
    }

    var sweepTreemapPressedFill: Double {
        get { self[SweepTreemapPressedFillKey.self] }
        set { self[SweepTreemapPressedFillKey.self] = newValue }
    }
}

private struct SweepTreemapTileButtonStyle: ButtonStyle {
    let pressedFill: Double
    let reduceMotion: Bool

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .environment(\.sweepTreemapPressed, configuration.isPressed)
            .environment(\.sweepTreemapPressedFill, pressedFill)
            .scaleEffect(configuration.isPressed && !reduceMotion ? 0.99 : 1)
            .animation(
                SweepMapMotion.hoverAnimation(reduceMotion: reduceMotion),
                value: configuration.isPressed)
    }
}

struct SweepTreemapLevel: View {
    let tiles: [SweepMapTile]
    let hues: [SweepNode.ID: Int]
    let previews: [SweepNode.ID: SweepMapSnapshot.Preview]
    let level: SweepNode
    let size: CGSize
    @ObservedObject var model: SweepViewModel
    let pointer: SweepMapPointer?
    let keyboardFocused: Bool
    let isPreview: Bool
    let isPreviewSnapshot: Bool
    let allowsNavigation: Bool
    let allowsSelection: Bool
    let activate: (SweepNode) -> Void
    let quickLook: (URL) -> Void
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        let values = SweepTreemapLevelValues.make(
            tiles: tiles, pointer: pointer, keyboardFocused: keyboardFocused,
            isBusy: model.isBusy, reduceMotion: reduceMotion,
            state: { allowsSelection ? model.selectionState(for: $0) : .unavailable(.preview) })
        ZStack(alignment: .topLeading) {
            ForEach(tiles) { tile in
                if let tileValues = values[tile.id] {
                    let preview = previews[tile.id]
                    let previewStates = SweepTreemapLevelValues.previewStates(in: preview) {
                        allowsSelection ? model.selectionState(for: $0) : .unavailable(.preview)
                    }
                    SweepTreemapAnimatedTile(
                        tile: tile, hue: hues[tile.id], referenceAllocated: level.allocated,
                        preview: preview,
                        values: tileValues.withPreviewStates(previewStates),
                        activationIsKeyboard: pointer?.source == .keyboard,
                        isPreview: isPreview, isPreviewSnapshot: isPreviewSnapshot,
                        allowsNavigation: allowsNavigation, allowsSelection: allowsSelection,
                        activate: activate,
                        toggle: { node, selected in
                            guard allowsSelection, !model.isBusy,
                                  let current = model.currentNode, current.id == level.id,
                                  let liveNode = SweepMapLiveTarget.node(for: node.id, in: current)
                            else { return }
                            let state = model.selectionState(for: liveNode)
                            guard (state == .selectable && selected)
                                || (state == .selected && !selected)
                            else { return }
                            withAnimation(DesignTokens.Motion.animation(
                                for: .standard, reduceMotion: reduceMotion)) {
                                model.setSelected(selected, node: liveNode)
                            }
                        },
                        quickLook: quickLook)
                        .equatable()
                }
            }
        }
        .frame(width: size.width, height: size.height, alignment: .topLeading)
    }
}

private struct SweepTreemapAnimatedTile: View, Equatable {
    let tile: SweepMapTile
    let hue: Int?
    let referenceAllocated: Int64?
    let preview: SweepMapSnapshot.Preview?
    let values: SweepTreemapTileValues
    let activationIsKeyboard: Bool
    let isPreview: Bool
    let isPreviewSnapshot: Bool
    let allowsNavigation: Bool
    let allowsSelection: Bool
    let activate: (SweepNode) -> Void
    let toggle: (SweepNode, Bool) -> Void
    let quickLook: (URL) -> Void
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    nonisolated static func == (lhs: Self, rhs: Self) -> Bool {
        lhs.tile == rhs.tile
            && lhs.hue == rhs.hue
            && lhs.referenceAllocated == rhs.referenceAllocated
            && lhs.preview == rhs.preview
            && lhs.values == rhs.values
            && lhs.activationIsKeyboard == rhs.activationIsKeyboard
            && lhs.isPreview == rhs.isPreview
            && lhs.isPreviewSnapshot == rhs.isPreviewSnapshot
            && lhs.allowsNavigation == rhs.allowsNavigation
            && lhs.allowsSelection == rhs.allowsSelection
    }

    var body: some View {
        let frame = SweepTileGeometry.visualFrame(of: tile.rect)
        SweepTreemapTile(
            node: tile.node, hue: hue, referenceAllocated: referenceAllocated,
            preview: preview, values: values,
            activationIsKeyboard: activationIsKeyboard, isPreview: isPreview,
            allowsNavigation: allowsNavigation, allowsSelection: allowsSelection,
            activate: activate, toggle: toggle, quickLook: quickLook)
            .equatable()
            .frame(width: frame.width, height: frame.height)
            .position(x: frame.midX, y: frame.midY)
            .animation(
                isPreviewSnapshot ? nil : SweepMapMotion.geometryAnimation(reduceMotion: reduceMotion),
                value: tile.rect)
            .transition(isPreviewSnapshot
                ? .opacity.animation(DesignTokens.Motion.animation(for: .quick, reduceMotion: reduceMotion))
                : SweepMapMotion.tileTransition(reduceMotion: reduceMotion))
    }
}

private struct SweepTreemapTile: View, Equatable {
    let node: SweepNode
    let hue: Int?
    let referenceAllocated: Int64?
    let preview: SweepMapSnapshot.Preview?
    let values: SweepTreemapTileValues
    let activationIsKeyboard: Bool
    let isPreview: Bool
    let allowsNavigation: Bool
    let allowsSelection: Bool
    let activate: (SweepNode) -> Void
    let toggle: (SweepNode, Bool) -> Void
    let quickLook: (URL) -> Void
    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.colorSchemeContrast) private var contrast
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.sweepTreemapPressed) private var isPressed
    @Environment(\.sweepTreemapPressedFill) private var pressedFill

    private var selectionState: SweepViewModel.NodeSelectionState { values.selectionState }
    private var sizeLabel: SweepSizeLabel { SweepFormat.size(node.usage, isComplete: node.isComplete) }
    private var isPointed: Bool { values.isPointed }
    private var pointedChild: SweepNode.ID? { values.pointedChild }
    private var hasKeyboardFocus: Bool { values.hasKeyboardFocus }

    nonisolated static func == (lhs: Self, rhs: Self) -> Bool {
        lhs.node == rhs.node
            && lhs.hue == rhs.hue
            && lhs.referenceAllocated == rhs.referenceAllocated
            && lhs.preview == rhs.preview
            && lhs.values == rhs.values
            && lhs.activationIsKeyboard == rhs.activationIsKeyboard
            && lhs.isPreview == rhs.isPreview
            && lhs.allowsNavigation == rhs.allowsNavigation
            && lhs.allowsSelection == rhs.allowsSelection
    }

    var body: some View {
        GeometryReader { geometry in
            let size = geometry.size
            let showsBadge = size.width >= 40 && size.height >= 28
            let selectionBadge = showsBadge && reservesBadge
            let warningBadge = showsBadge && riskReserve > 0
            let label = SweepTileLabel.layout(
                for: size, selectionMark: selectionBadge, warningMark: warningBadge,
                name: SweepTileLabel.tileName(for: node), hasOwner: node.owner != nil)
            ZStack(alignment: .topTrailing) {
                Button { activate(node) } label: {
                    tileFace(size: size, preview: preview, label: label)
                }
                .buttonStyle(SweepTreemapTileButtonStyle(
                    pressedFill: SweepMapTone.pressedFill(colorScheme, contrast: contrast),
                    reduceMotion: reduceMotion))
                .disabled(!allowsNavigation && !allowsSelection)
                .focusable(false)
                .modifier(SweepTileAccessibility(
                    node: node, state: selectionState, referenceAllocated: referenceAllocated,
                    isPreview: isPreview, allowsNavigation: allowsNavigation,
                    allowsSelection: allowsSelection,
                    activate: { activate(node) },
                    toggle: { toggle(node, !isSelected) }))

                if showsBadge {
                    indicator(
                        showsStatus: label.content == .nameAndSize || label.content == .name,
                        compact: size.width < 49)
                        .padding(size.width < 49 ? 1 : 5)
                        .accessibilityHidden(true)
                }
            }
        }
        .contextMenu {
            if node.kind != .aggregate, let url = node.url {
                Button {
                    quickLook(url)
                } label: {
                    Label(String(localized: "快速查看"), systemImage: "eye")
                }
            }
        }
    }

    private func tileFace(
        size: CGSize, preview: SweepMapSnapshot.Preview?, label: SweepTileLabel
    ) -> some View {
        let shape = RoundedRectangle(cornerRadius: SweepTileGeometry.cornerRadius(for: size), style: .continuous)
        let labelPadding: CGFloat = label.prominence == .standard ? SweepTileLabel.padding : 10
        return ZStack(alignment: .topLeading) {
            shape.fill(fillColor(framing: preview != nil))
            if node.safety == .protectedReadOnly, hue != nil {
                SweepHatch().stroke(
                    (contrast == .increased ? DesignTokens.Colors.textPrimary : DesignTokens.Colors.surface)
                        .opacity(SweepMapTone.hatch(colorScheme, contrast: contrast)),
                    lineWidth: 1)
            }

            if let preview, let hue {
                SweepTreemapPreview(
                    node: node, hue: SweepMapPalette.hue(hue), pointedChild: pointedChild,
                    size: preview.rect.size, tiles: preview.tiles, nested: preview.nested,
                    states: values.previewStates, isNested: false)
                    .equatable()
                    .offset(x: preview.rect.minX, y: preview.rect.minY)
                    .allowsHitTesting(false)
                    .accessibilityHidden(true)
            }

            let showsBadge = size.width >= 40 && size.height >= 28
            let trailingReserve = label.clearance == .trailing && showsBadge
                ? (reservesBadge ? SweepTileLabel.badgeReserve : 0) + riskReserve : 0
            let besideMark = size.width - labelPadding * 2 - trailingReserve
            let labelWidth = max(0, size.width - labelPadding * 2 - trailingReserve)
            let labelHeight = max(0, (preview?.rect.minY ?? size.height) - labelPadding * 2
                - (label.clearance == .top ? SweepTileLabel.badgeHeight - 4 : 0))
            SweepTileLabels(
                node: node, sizeText: sizeLabel.text, content: label.content, prominence: label.prominence,
                strikes: isRemoved, showsOwnerIcon: besideMark >= 64,
                availableWidth: labelWidth, availableHeight: labelHeight)
                .padding(labelPadding)
                .padding(.trailing, trailingReserve)
                .padding(.top, label.clearance == .top ? SweepTileLabel.badgeHeight - 4 : 0)
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
                .transaction { $0.animation = nil }
                .contentTransition(.identity)

            if isRemoved, size.width >= 56, size.height >= 44 {
                Text(String(localized: "已移除"))
                    .font(DesignTokens.TypeSize.metadataFont)
                    .foregroundStyle(DesignTokens.Colors.textPrimary)
                    .lineLimit(1)
                    .padding(SweepTileLabel.padding)
                    .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .bottomLeading)
            }
        }
        .clipShape(shape)
        .overlay(alignment: .top) {
            let opacity = SweepMapTone.topEdge(colorScheme, contrast: contrast)
            if hue != nil, node.allocated != nil, opacity > 0 {
                Rectangle()
                    .fill(DesignTokens.Colors.edgeHighlight.opacity(opacity))
                    .frame(height: 1)
                    .clipShape(shape)
                    .accessibilityHidden(true)
            }
        }
        .overlay {
            if case .aggregate = node.kind {
                shape.inset(by: 1).strokeBorder(DesignTokens.Colors.hairline, lineWidth: 1)
            } else if !node.isComplete, size.width >= 40, size.height >= 28 {
                shape.inset(by: 1).strokeBorder(
                    contrast == .increased ? DesignTokens.Colors.textPrimary
                        : DesignTokens.Colors.textSecondary.opacity(0.5),
                    style: StrokeStyle(lineWidth: 1, dash: [3, 3]))
            } else if node.isComplete, contrast == .increased {
                shape.strokeBorder(DesignTokens.Colors.hairline, lineWidth: 1)
            }
        }
        .overlay {
            if isPointed, !hasKeyboardFocus,
               (pointedChild == nil || node.kind == .aggregate) {
                shape.inset(by: isSelected ? 3 : 0).strokeBorder(
                    DesignTokens.Colors.textPrimary.opacity(contrast == .increased ? 0.90 : 0.62),
                    lineWidth: 1)
                    .transition(SweepMapMotion.hoverTransition(reduceMotion: reduceMotion))
            }
        }
        .overlay {
            if isSelected {
                shape.inset(by: hasKeyboardFocus ? DesignTokens.Focus.ringWidth + 2 : 0)
                    .strokeBorder(DesignTokens.Colors.accentFill, lineWidth: 2)
                    .transition(SweepMapMotion.selectionMarkTransition(reduceMotion: reduceMotion))
            }
        }
        .overlay {
            if hasKeyboardFocus {
                shape.strokeBorder(DesignTokens.Colors.accentFill, lineWidth: DesignTokens.Focus.ringWidth)
                    .transition(SweepMapMotion.hoverTransition(reduceMotion: reduceMotion))
            }
        }
        .contentShape(shape)
        .animation(SweepMapMotion.hoverAnimation(reduceMotion: reduceMotion), value: isPointed)
        .animation(SweepMapMotion.hoverAnimation(reduceMotion: reduceMotion), value: isPressed)
    }

    private func fillColor(framing: Bool) -> Color {
        guard let hue else {
            let base = (node.kind == .aggregate ? 0.09 : 0.15) + (contrast == .increased ? 0.14 : 0)
            let interaction = isPressed
                ? pressedFill
                : isPointed ? SweepMapTone.hoverFill(colorScheme, contrast: contrast) : base
            return DesignTokens.Colors.textTertiary.opacity(max(base, interaction))
        }
        let color = SweepMapPalette.hue(hue)
        if isRemoved { return color.opacity(SweepMapTone.removedFill(colorScheme, contrast: contrast)) }
        if isPressed { return color.opacity(pressedFill) }
        if framing {
            return color.opacity(isPointed
                ? SweepMapTone.hoverFill(colorScheme, contrast: contrast)
                : SweepMapTone.frameFill(colorScheme, contrast: contrast))
        }
        return color.opacity(isPointed
            ? SweepMapTone.hoverFill(colorScheme, contrast: contrast)
            : SweepMapTone.fill(colorScheme, contrast: contrast))
    }

    private var reservesBadge: Bool {
        switch selectionState {
        case .selectable, .selected, .coveredByAncestor, .unavailable(.protected), .unavailable(.incomplete): true
        case .removed, .limitReached, .unavailable(.aggregate), .unavailable(.preview): false
        }
    }

    private var riskReserve: CGFloat {
        node.safety == .resetsApplicationState ? SweepTileLabel.badgeReserve : 0
    }

    @ViewBuilder
    private func indicator(showsStatus: Bool, compact: Bool) -> some View {
        HStack(spacing: compact ? 1 : 3) {
            if node.safety == .resetsApplicationState {
                Image(systemName: node.safety.symbol)
                    .font(.system(size: 11, weight: .semibold))
                    .foregroundStyle(node.safety.tint)
                    .frame(width: 18, height: 18)
                    .background(DesignTokens.Colors.surface.opacity(0.9), in: Circle())
            }
            switch SweepTreemapSelectionIndicator.forTile(
                state: selectionState, isPointed: isPointed, showsStatus: showsStatus) {
            case .checkmark:
                selectionButton(isSelected: true)
            case .covered:
                SweepSelectionMark(isSelected: true, isCovered: true)
            case .selectionCircle:
                selectionButton(isSelected: false)
            case .lock, .incomplete:
                Image(systemName: SweepTreemapSelectionIndicator.forTile(
                    state: selectionState, isPointed: isPointed, showsStatus: showsStatus) == .incomplete
                    ? "circle.dashed" : "lock.fill")
                    .font(.system(size: 9, weight: .semibold))
                    .foregroundStyle(contrast == .increased
                        ? DesignTokens.Colors.textPrimary : DesignTokens.Colors.textTertiary)
                    .frame(width: 18, height: 18)
            case .none:
                EmptyView()
            }
        }
    }

    private func selectionButton(isSelected: Bool) -> some View {
        Button { toggle(node, !isSelected) } label: {
            SweepSelectionMark(isSelected: isSelected)
                .background(isSelected ? Color.clear : DesignTokens.Colors.surface.opacity(0.9), in: Circle())
                .contentShape(Circle())
        }
        .buttonStyle(.plain)
        .focusable(false)
        .disabled(values.isBusy || !allowsSelection)
        .transition(SweepMapMotion.selectionMarkTransition(reduceMotion: reduceMotion))
    }

    private var isSelected: Bool { selectionState == .selected }
    private var isRemoved: Bool { selectionState == .removed }
}

private struct SweepTileAccessibility: ViewModifier {
    let node: SweepNode
    let state: SweepViewModel.NodeSelectionState
    let referenceAllocated: Int64?
    let isPreview: Bool
    let allowsNavigation: Bool
    let allowsSelection: Bool
    let activate: () -> Void
    let toggle: () -> Void

    @ViewBuilder
    func body(content: Content) -> some View {
        let base = content
            .accessibilityElement(children: .ignore)
            .accessibilityLabel(node.displayName)
            .accessibilityValue(value)
            .accessibilityHint(hint)
        if allowsSelection && (state == .selectable || state == .selected) {
            navigation(base.accessibilityAction(
                named: Text(state == .selected ? String(localized: "移出清理") : String(localized: "加入清理")),
                toggle))
        } else {
            navigation(base)
        }
    }

    @ViewBuilder
    private func navigation<Content: View>(_ content: Content) -> some View {
        if allowsNavigation, node.isDrillable {
            finder(content.accessibilityAction(named: Text(String(localized: "进入")), activate))
        } else if allowsNavigation, node.kind == .aggregate, !node.children.isEmpty {
            finder(content.accessibilityAction(named: Text(String(localized: "在列表中展开")), activate))
        } else {
            finder(content)
        }
    }

    @ViewBuilder
    private func finder<Content: View>(_ content: Content) -> some View {
        if let url = node.url {
            content.accessibilityAction(named: Text(String(localized: "在访达中显示"))) {
                NSWorkspace.shared.activateFileViewerSelecting([url])
            }
        } else {
            content
        }
    }

    private var value: String {
        let size = SweepFormat.size(node.usage, isComplete: node.isComplete).accessibilityText
        let share = SweepFormat.share(node.allocated, of: referenceAllocated) ?? "—"
        var parts = [size, String(localized: "占本层 \(share)")]
        if let locationHint = node.locationHint { parts.append(locationHint) }
        if let reason = SweepSelectionExplanation.reason(for: node, state: state) {
            parts.append(reason.title)
            parts.append(reason.detail)
        } else if node.safety == .resetsApplicationState {
            parts.append(String(localized: "会重置应用状态"))
        }
        return parts.joined(separator: "，")
    }

    private var hint: String {
        if allowsNavigation, node.kind == .aggregate, !node.children.isEmpty {
            return String(localized: "在列表中展开")
        }
        if allowsNavigation, node.isDrillable { return String(localized: "按下进入文件夹") }
        if !allowsSelection && (isPreview || state == .unavailable(.preview)) {
            return String(localized: "只读预览")
        }
        switch state {
        case .selectable: return String(localized: "按下加入清理")
        case .selected: return String(localized: "按下移出清理")
        default: return ""
        }
    }
}

/// Names truncate at the end, and app packages omit .app; every number stays whole.
private struct SweepTileLabels: View {
    let node: SweepNode
    let sizeText: String
    let content: SweepTileLabel.Content
    let prominence: SweepTileLabel.Prominence
    let strikes: Bool
    /// The app icon costs 19 pt of the name line, so narrow tiles keep the name instead.
    let showsOwnerIcon: Bool
    let availableWidth: CGFloat
    let availableHeight: CGFloat

    var body: some View {
        switch content {
        case .nameAndSize:
            VStack(alignment: .leading, spacing: 2) {
                HStack(alignment: .top, spacing: 0) {
                    if showsOwnerIcon, let owner = node.owner {
                        SweepMapOwnerIcon(owner: owner, fallbackSymbol: node.kindSymbol)
                    }
                    name(size: namePointSize, displayFont: nameFont, fallbackFont: sizeFont,
                         reservesSize: true,
                         reservesIcon: showsOwnerIcon && node.owner != nil)
                }
                // A size is never truncated: the category glyph gives way first, then the line.
                ViewThatFits(in: .horizontal) {
                    HStack(spacing: 4) {
                        if node.category != .other {
                            Image(systemName: node.category.symbol)
                                .font(sizeFont)
                        }
                        Text(sizeText)
                            .font(sizeFont)
                    }
                    .fixedSize()
                    Text(sizeText)
                        .font(sizeFont)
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

    private var nameFont: Font { SweepTileLabel.nameFont(prominence) }
    private var sizeFont: Font { SweepTileLabel.sizeFont(prominence) }

    private var namePointSize: CGFloat {
        switch prominence {
        case .standard: 12
        case .large: 14
        case .hero: 17
        }
    }

    private var compactSize: some View {
        Text(sizeText)
            .font(SweepTileLabel.sizeFont(.standard))
            .foregroundStyle(DesignTokens.Colors.textSecondary)
            .fixedSize()
    }

    private func name(
        size: CGFloat, displayFont: Font? = nil, fallbackFont: Font? = nil,
        reservesSize: Bool = false, reservesIcon: Bool = false
    ) -> some View {
        SweepNodeName(
            node: node, fontSize: size, color: DesignTokens.Colors.textPrimary,
            displayFont: displayFont, fallbackFont: fallbackFont,
            strikes: strikes, fallbackSize: content == .name ? sizeText : nil,
            availableWidth: max(0, availableWidth - (reservesIcon ? 19 : 0)),
            availableHeight: max(0, availableHeight - (reservesSize ? SweepTileLabel.sizeLineHeight + 2 : 0)))
    }
}

@MainActor
private struct SweepMapOwnerIcon: View {
    let owner: SweepOwner
    let fallbackSymbol: String
    @State private var icon: NSImage?

    private static var iconCache: [String: NSImage?] = [:]

    private static func cachedIcon(for owner: SweepOwner) -> NSImage? {
        if let cached = iconCache[owner.identifier] { return cached }
        let icon = SweepApplications.icon(for: owner)
        iconCache[owner.identifier] = .some(icon)
        return icon
    }

    var body: some View {
        Group {
            if let icon {
                Image(nsImage: icon)
                    .resizable()
                    .aspectRatio(contentMode: .fit)
            } else {
                Image(systemName: fallbackSymbol)
                    .resizable()
                    .aspectRatio(contentMode: .fit)
                    .foregroundStyle(DesignTokens.Colors.textSecondary)
            }
        }
        .frame(width: 14, height: 14)
        .padding(.trailing, 5)
        .onAppear { icon = Self.cachedIcon(for: owner) }
        .accessibilityHidden(true)
    }
}

