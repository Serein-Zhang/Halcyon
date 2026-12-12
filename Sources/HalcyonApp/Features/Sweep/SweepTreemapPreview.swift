import AppKit
import HalcyonPlatform
import HalcyonUI
import SwiftUI

/// One visible preview level plus one quieter, non-interactive level inside roomy child tiles.
struct SweepTreemapPreview: View, Equatable {
    let node: SweepNode
    let hue: Color
    let pointedChild: SweepNode.ID?
    let size: CGSize
    let tiles: [SweepMapTile]
    let nested: [SweepNode.ID: SweepMapSnapshot.Preview]
    let states: [SweepNode.ID: SweepViewModel.NodeSelectionState]
    let isNested: Bool
    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.colorSchemeContrast) private var contrast
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    nonisolated static func == (lhs: Self, rhs: Self) -> Bool {
        lhs.node == rhs.node
            && lhs.hue == rhs.hue
            && lhs.pointedChild == rhs.pointedChild
            && lhs.size == rhs.size
            && lhs.tiles == rhs.tiles
            && lhs.nested == rhs.nested
            && lhs.states == rhs.states
            && lhs.isNested == rhs.isNested
    }

    var body: some View {
        ZStack(alignment: .topLeading) {
            ForEach(Array(tiles.enumerated()), id: \.element.id) { entry in
                let tile = entry.element
                let tileSize = SweepTileGeometry.visualFrame(of: tile.rect).size
                let nestedRect = isNested ? nil : SweepMapSnapshot.nestedPreviewRect(in: tileSize)
                let nestedPreview = nested[tile.id]
                let shape = RoundedRectangle(
                    cornerRadius: min(isNested ? 2.5 : 4, SweepTileGeometry.cornerRadius(for: tileSize)),
                    style: .continuous)
                let state = states[tile.id] ?? .unavailable(.preview)
                let selected = state == .selected
                let covered = state == .coveredByAncestor
                let isHovered = pointedChild == tile.id
                ZStack(alignment: .topLeading) {
                    shape.fill(DesignTokens.Colors.surface)
                    shape.fill(fill(for: tile.node, index: entry.offset, state: state))
                    if tile.node.safety == .protectedReadOnly, !SweepMapPalette.isNeutral(tile.node) {
                        SweepHatch().stroke(
                            (contrast == .increased ? DesignTokens.Colors.textPrimary : DesignTokens.Colors.surface)
                                .opacity(SweepMapTone.hatch(colorScheme, contrast: contrast)),
                            lineWidth: 1)
                    }
                    if let nestedPreview {
                        SweepTreemapPreview(
                            node: tile.node, hue: hue, pointedChild: nil,
                            size: nestedPreview.rect.size, tiles: nestedPreview.tiles, nested: [:],
                            states: states, isNested: true)
                            .equatable()
                            .offset(x: nestedPreview.rect.minX, y: nestedPreview.rect.minY)
                            .allowsHitTesting(false)
                            .accessibilityHidden(true)
                    } else if !isNested, tile.node.isDrillable, tile.node.children.isEmpty,
                              let nestedRect {
                        emptyContentsHint(in: nestedRect.size)
                            .frame(width: nestedRect.width, height: nestedRect.height)
                            .offset(x: nestedRect.minX, y: nestedRect.minY)
                            .allowsHitTesting(false)
                            .accessibilityHidden(true)
                    }
                    label(
                        for: tile.node, state: state, size: tileSize, reservesSelection: selected && !isNested,
                        headerHeight: nestedPreview?.rect.minY
                            ?? (tile.node.isDrillable && tile.node.children.isEmpty ? nestedRect?.minY : nil))
                    if selected, !isNested, tileSize.width >= 34, tileSize.height >= 22 {
                        Image(systemName: "checkmark.circle.fill")
                            .font(.system(size: 12, weight: .semibold))
                            .symbolRenderingMode(.palette)
                            .foregroundStyle(DesignTokens.Colors.primaryButtonForeground, DesignTokens.Colors.accentFill)
                            .padding(3)
                            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topTrailing)
                            .transition(SweepMapMotion.selectionMarkTransition(reduceMotion: reduceMotion))
                    }
                }
                .clipShape(shape)
                .overlay {
                    if case .aggregate = tile.node.kind {
                        shape.inset(by: 1).strokeBorder(DesignTokens.Colors.hairline, lineWidth: 1)
                    } else if !tile.node.isComplete, tileSize.width >= 40, tileSize.height >= 28 {
                        shape.inset(by: 1).strokeBorder(
                            contrast == .increased ? DesignTokens.Colors.textPrimary
                                : DesignTokens.Colors.textSecondary.opacity(0.5),
                            style: StrokeStyle(lineWidth: 1, dash: [3, 3]))
                    } else if tile.node.isComplete, contrast == .increased {
                        shape.strokeBorder(DesignTokens.Colors.hairline, lineWidth: 1)
                    }
                }
                .overlay {
                    if isHovered {
                        shape.inset(by: selected || covered ? 3 : 0).strokeBorder(
                            DesignTokens.Colors.textPrimary.opacity(contrast == .increased ? 0.90 : 0.62),
                            lineWidth: 1)
                            .transition(SweepMapMotion.hoverTransition(reduceMotion: reduceMotion))
                    }
                }
                .overlay {
                    if selected {
                        shape.strokeBorder(DesignTokens.Colors.accentFill, lineWidth: 2)
                    } else if covered {
                        shape.strokeBorder(DesignTokens.Colors.accentFill.opacity(0.65), lineWidth: 1)
                    }
                }
                .frame(width: tileSize.width, height: tileSize.height)
                .position(x: tile.rect.midX, y: tile.rect.midY)
                .animation(SweepMapMotion.hoverAnimation(reduceMotion: reduceMotion), value: isHovered)
            }
        }
        .frame(width: size.width, height: size.height, alignment: .topLeading)
    }

    private func fill(
        for node: SweepNode, index: Int, state: SweepViewModel.NodeSelectionState
    ) -> Color {
        let isHovered = pointedChild == node.id
        if SweepMapPalette.isNeutral(node) {
            let base = (isNested ? 0.10 : 0.14) + (contrast == .increased ? 0.14 : 0)
            let fill = isHovered
                ? max(base, SweepMapTone.hoverFill(colorScheme, contrast: contrast))
                : base
            return DesignTokens.Colors.textTertiary.opacity(fill)
        }
        if case .removed = state {
            return hue.opacity(SweepMapTone.removedFill(colorScheme, contrast: contrast))
        }
        let base = SweepMapTone.previewFill(index, colorScheme, contrast: contrast)
            * (isNested ? 0.68 : 1)
        return hue.opacity(isHovered ? max(base, SweepMapTone.hoverFill(colorScheme, contrast: contrast)) : base)
    }

    @ViewBuilder
    private func emptyContentsHint(in size: CGSize) -> some View {
        if size.width >= 24, size.height >= 24 {
            ViewThatFits(in: .horizontal) {
                HStack(spacing: 5) {
                    contentsHintIcon
                    Text(String(localized: "点按查看内容"))
                        .font(.system(size: 11, weight: .medium))
                        .lineLimit(1)
                        .fixedSize()
                }
                .fixedSize()
                contentsHintIcon
            }
            .foregroundStyle(DesignTokens.Colors.textTertiary.opacity(0.82))
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
    }

    private var contentsHintIcon: some View {
        Image(systemName: "arrow.down.forward.and.arrow.up.backward")
            .font(.system(size: 12, weight: .medium))
    }

    @ViewBuilder
    private func label(
        for node: SweepNode, state: SweepViewModel.NodeSelectionState,
        size: CGSize, reservesSelection: Bool, headerHeight: CGFloat?
    ) -> some View {
        let name = SweepTileLabel.tileName(for: node)
        let availableWidth = max(0, size.width - 10 - (reservesSelection ? 14 : 0))
        let isRemoved = state == .removed
        if let headerHeight {
            let font = NSFont.systemFont(ofSize: 11, weight: .semibold)
            if SweepTileLabel.nameDisplay(for: name, width: availableWidth, font: font) != .none {
                SweepNodeName(
                    node: node, fontSize: 11, color: DesignTokens.Colors.textPrimary, strikes: isRemoved,
                    availableWidth: availableWidth, availableHeight: max(0, headerHeight - 6))
                    .frame(maxHeight: headerHeight, alignment: .topLeading)
                    .padding(.horizontal, 5)
                    .padding(.vertical, 3)
            }
        } else {
            let style = SweepTileLabel.previewContent(
                for: size, name: name, reservesSelection: reservesSelection)
            if style != .none {
                VStack(alignment: .leading, spacing: 1) {
                    SweepNodeName(
                        node: node, fontSize: 11, color: DesignTokens.Colors.textPrimary, strikes: isRemoved,
                        fallbackSize: style == .name
                            ? (isRemoved ? String(localized: "已移除") : SweepFormat.size(node.usage, isComplete: node.isComplete).text)
                            : nil,
                        availableWidth: availableWidth,
                        availableHeight: max(0, size.height - 6
                            - (style == .nameAndSize ? SweepTileLabel.sizeLineHeight + 1 : 0)))
                    if style == .nameAndSize {
                        ViewThatFits(in: .horizontal) {
                            Text(isRemoved ? String(localized: "已移除") : SweepFormat.size(node.usage, isComplete: node.isComplete).text)
                                .font(.system(size: 10, weight: .medium).monospacedDigit())
                                .foregroundStyle(DesignTokens.Colors.textSecondary)
                                .fixedSize()
                            Color.clear.frame(width: 0, height: 0)
                        }
                    }
                }
                .padding(.horizontal, 5)
                .padding(.vertical, 3)
            }
        }
    }
}

/// Aggregates never cut their count: they drop to a bare 「其余」 instead.
struct SweepNodeName: View {
    let node: SweepNode
    let fontSize: CGFloat
    let color: Color
    var displayFont: Font? = nil
    var fallbackFont: Font? = nil
    var strikes = false
    var fallbackSize: String? = nil
    var availableWidth: CGFloat = 0
    var availableHeight: CGFloat = 0

    var body: some View {
        if case .aggregate = node.kind {
            ViewThatFits(in: .horizontal) {
                text(node.displayName).fixedSize()
                text(String(localized: "其余")).fixedSize()
                Color.clear.frame(width: 0, height: 0)
            }
        } else {
            SweepWrappedTileName(
                name: SweepTileLabel.tileName(for: node), fontSize: fontSize, color: color,
                strikes: strikes, fallbackSize: fallbackSize,
                availableWidth: availableWidth, availableHeight: availableHeight,
                displayFont: displayFont, fallbackFont: fallbackFont)
        }
    }

    private func text(_ value: String) -> Text {
        Text(value)
            .font(displayFont ?? .system(size: fontSize, weight: .semibold))
            .foregroundColor(color)
            .strikethrough(strikes)
    }
}

/// Explicit word-boundary splitting avoids the system breaking an oversized word across lines.
struct SweepWrappedTileName: View {
    let name: String
    let fontSize: CGFloat
    let color: Color
    var strikes = false
    var fallbackSize: String? = nil
    let availableWidth: CGFloat
    let availableHeight: CGFloat
    var displayFont: Font? = nil
    var fallbackFont: Font? = nil

    var body: some View {
        let font = NSFont.systemFont(ofSize: fontSize, weight: .semibold)
        let wrapped = Self.wrappedLines(
            name, width: availableWidth, height: availableHeight, font: font)
        let singleLine = Self.displayText(
            SweepTileLabel.nameDisplay(for: name, width: availableWidth, font: font))
        ViewThatFits(in: .horizontal) {
            if let wrapped {
                VStack(alignment: .leading, spacing: 0) {
                    text(wrapped.0).fixedSize()
                    text(wrapped.1).fixedSize()
                }
                .fixedSize()
            }
            if let singleLine {
                text(singleLine).lineLimit(1).fixedSize()
            }
            if let fallbackSize {
                Text(fallbackSize)
                    .font(fallbackFont ?? .system(size: fontSize, weight: .medium).monospacedDigit())
                    .foregroundColor(color)
                    .fixedSize()
            }
            Color.clear.frame(width: 0, height: 0)
        }
    }

    static func split(_ name: String, width: CGFloat, font: NSFont) -> (String, String)? {
        guard width > 0, name.contains(where: \.isWhitespace),
              (name as NSString).size(withAttributes: [.font: font]).width > width else { return nil }
        var splitAt: String.Index?
        for index in name.indices where name[index].isWhitespace {
            let first = name[..<index].trimmingCharacters(in: .whitespacesAndNewlines)
            let second = name[name.index(after: index)...].trimmingCharacters(in: .whitespacesAndNewlines)
            guard !first.isEmpty, !second.isEmpty else { continue }
            if (first as NSString).size(withAttributes: [.font: font]).width <= width {
                splitAt = index
            } else {
                splitAt = splitAt ?? index
                break
            }
        }
        guard let splitAt else { return nil }
        return (name[..<splitAt].trimmingCharacters(in: .whitespacesAndNewlines),
                name[name.index(after: splitAt)...].trimmingCharacters(in: .whitespacesAndNewlines))
    }

    private static func wrappedLines(
        _ name: String, width: CGFloat, height: CGFloat, font: NSFont
    ) -> (String, String)? {
        let lineHeight = ceil(font.ascender - font.descender + font.leading)
        guard height >= lineHeight * 2,
              let lines = split(name, width: width, font: font),
              case .complete(let first) = SweepTileLabel.nameDisplay(for: lines.0, width: width, font: font),
              let second = displayText(SweepTileLabel.nameDisplay(for: lines.1, width: width, font: font))
        else { return nil }
        return (first, second)
    }

    private static func displayText(_ presentation: SweepTileLabel.NameDisplay) -> String? {
        switch presentation {
        case let .complete(value), let .truncated(value):
            value
        case .none:
            nil
        }
    }

    private func text(_ value: String) -> Text {
        Text(value)
            .font(displayFont ?? .system(size: fontSize, weight: .semibold))
            .foregroundColor(color)
            .strikethrough(strikes)
    }
}
