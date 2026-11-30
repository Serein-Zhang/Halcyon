import HalcyonCore
import HalcyonUI
import SwiftUI

/// Who or what holds the space, as one map: each tile is an app or a category, sized by what it
/// holds across the scan. Clicking a tile opens its locations in the list below.
struct SweepGroupMap: View {
    let groups: [SweepGroup]
    @Binding var expanded: Set<SweepGroup.Key>
    @Binding var hovered: SweepGroup.Key?
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    static let tileLimit = 12

    /// Tiles in size order; past the limit the tail merges into one neutral tile, which takes its
    /// place by size so the layout stays square. Each group keeps its list rank for its colour.
    private var entries: [Entry] {
        let measured = groups.enumerated().filter { $0.element.allocated > 0 }
        guard measured.count > Self.tileLimit else { return measured.map { .group($0.element, rank: $0.offset) } }
        let shown = measured.prefix(Self.tileLimit - 1)
        let rest = measured.dropFirst(Self.tileLimit - 1)
        let total = rest.reduce(Int64(0)) { sum, entry in
            let (next, overflow) = sum.addingReportingOverflow(entry.element.allocated)
            return overflow ? .max : next
        }
        let tiles = shown.map { Entry.group($0.element, rank: $0.offset) } + [.rest(count: rest.count, allocated: total)]
        return tiles.sorted { $0.allocated > $1.allocated }
    }

    var body: some View {
        GeometryReader { geometry in
            let items = entries
            let rectangles = SweepTreemapLayout.squarify(
                items.map { Double($0.allocated) }, in: CGRect(origin: .zero, size: geometry.size))
            ZStack(alignment: .topLeading) {
                ForEach(Array(items.enumerated()), id: \.element.id) { entry in
                    let rect = rectangles[entry.offset]
                    tile(entry.element)
                        .frame(
                            width: max(0.5, rect.width - SweepTileGeometry.gap),
                            height: max(0.5, rect.height - SweepTileGeometry.gap))
                        .position(x: rect.midX, y: rect.midY)
                }
            }
            .frame(width: geometry.size.width, height: geometry.size.height, alignment: .topLeading)
            .accessibilityElement(children: .contain)
        }
    }

    @ViewBuilder
    private func tile(_ entry: Entry) -> some View {
        switch entry {
        case .group(let group, let rank):
            SweepGroupTile(
                group: group, tint: Self.tint(for: group, rank: rank),
                isExpanded: expanded.contains(group.id), isHovered: hovered == group.id
            ) {
                withAnimation(DesignTokens.Motion.animation(for: .standard, reduceMotion: reduceMotion)) {
                    if expanded.contains(group.id) {
                        expanded.remove(group.id)
                    } else {
                        expanded.insert(group.id)
                    }
                }
            } onHover: { hovering in
                withAnimation(DesignTokens.Motion.animation(
                    for: hovering ? .hoverIn : .hoverOut, reduceMotion: reduceMotion)) {
                    if hovering {
                        hovered = group.id
                    } else if hovered == group.id {
                        hovered = nil
                    }
                }
            }
        case .rest(let count, let allocated):
            SweepGroupRestTile(count: count, allocated: allocated, byOwner: groups.first?.owner != nil)
        }
    }

    /// Apps have no meaning beyond identity, so they take map hues by rank; categories keep the
    /// category colours they wear everywhere else.
    static func tint(for group: SweepGroup, rank: Int) -> Color {
        if let category = group.category { return category.color }
        return SweepMapPalette.hue(rank)
    }

    /// The colour a group's row and readout wear: its tile's, or neutral when it has no tile of
    /// its own (unmeasured, or merged into the rest tile).
    static func rowTint(in groups: [SweepGroup], at rank: Int) -> Color {
        let group = groups[rank]
        let measured = groups.lazy.filter { $0.allocated > 0 }.count
        guard group.allocated > 0, measured <= tileLimit || rank < tileLimit - 1 else {
            return DesignTokens.Colors.textTertiary
        }
        return tint(for: group, rank: rank)
    }

    private enum Entry: Identifiable {
        case group(SweepGroup, rank: Int)
        case rest(count: Int, allocated: Int64)

        var id: String {
            switch self {
            case .group(let group, _):
                switch group.id {
                case .owner(let identifier): "owner:\(identifier)"
                case .category(let category): "category:\(category.rawValue)"
                }
            case .rest: "rest"
            }
        }

        var allocated: Int64 {
            switch self {
            case .group(let group, _): group.allocated
            case .rest(_, let allocated): allocated
            }
        }
    }
}

private struct SweepGroupTile: View {
    let group: SweepGroup
    let tint: Color
    let isExpanded: Bool
    let isHovered: Bool
    let onActivate: () -> Void
    let onHover: (Bool) -> Void
    @Environment(\.colorScheme) private var colorScheme

    private var sizeText: String {
        let value = SweepFormat.bytes(group.allocated)
        return group.isLowerBound ? "≥ \(value)" : value
    }

    var body: some View {
        GeometryReader { geometry in
            let size = geometry.size
            let shape = RoundedRectangle(
                cornerRadius: SweepTileGeometry.cornerRadius(for: size), style: .continuous)
            Button(action: onActivate) {
                ZStack(alignment: .topLeading) {
                    shape.fill(tint.opacity(
                        isHovered ? SweepMapTone.hoverFill(colorScheme) : SweepMapTone.fill(colorScheme)))
                    labels(
                        SweepTileLabel.layout(for: size, reservesBadge: false).content,
                        showsIcon: size.width - SweepTileLabel.padding * 2 >= 64)
                        .padding(SweepTileLabel.padding)
                        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
                }
                .clipShape(shape)
                .overlay {
                    if isExpanded || isHovered {
                        shape.strokeBorder(tint, lineWidth: isExpanded ? 2 : 1.5)
                    }
                }
                .contentShape(shape)
            }
            .buttonStyle(.plain)
            .focusable()
            .onHover(perform: onHover)
            .help(String(localized: "\(group.title) · \(sizeText) · \(SweepFormat.count(group.nodes.count)) 处位置"))
            .accessibilityElement(children: .ignore)
            .accessibilityLabel(String(localized: "\(group.title)，\(SweepFormat.count(group.nodes.count)) 处位置"))
            .accessibilityValue(sizeText)
            .accessibilityHint(isExpanded ? String(localized: "收起位置") : String(localized: "展开位置"))
        }
    }

    @ViewBuilder
    private func labels(_ content: SweepTileLabel.Content, showsIcon: Bool) -> some View {
        switch content {
        case .nameAndSize:
            VStack(alignment: .leading, spacing: 2) {
                HStack(spacing: 0) {
                    if showsIcon, let owner = group.owner {
                        SweepOwnerIcon(owner: owner, size: 14, showsPlaceholder: false, trailingGap: 5)
                    } else if let category = group.category {
                        Image(systemName: category.symbol)
                            .font(.system(size: 10, weight: .semibold))
                            .foregroundStyle(DesignTokens.Colors.textSecondary)
                            .padding(.trailing, 5)
                    }
                    title(size: 12)
                }
                ViewThatFits(in: .horizontal) {
                    Text(sizeText)
                        .font(DesignTokens.TypeSize.metadataFont.monospacedDigit())
                        .foregroundStyle(DesignTokens.Colors.textSecondary)
                        .fixedSize()
                    Color.clear.frame(width: 0, height: 0)
                }
            }
        case .name:
            title(size: 11)
        case .size:
            ViewThatFits(in: .horizontal) {
                Text(sizeText)
                    .font(.system(size: 10, weight: .medium).monospacedDigit())
                    .foregroundStyle(DesignTokens.Colors.textSecondary)
                    .fixedSize()
                Color.clear.frame(width: 0, height: 0)
            }
        case .none:
            EmptyView()
        }
    }

    private func title(size: CGFloat) -> some View {
        Text(group.title)
            .font(.system(size: size, weight: .semibold))
            .foregroundStyle(DesignTokens.Colors.textPrimary)
            .lineLimit(1)
            .truncationMode(.tail)
    }
}

private struct SweepGroupRestTile: View {
    let count: Int
    let allocated: Int64
    let byOwner: Bool

    private var title: String {
        byOwner
            ? String(localized: "其余 \(SweepFormat.count(count)) 个应用")
            : String(localized: "其余 \(SweepFormat.count(count)) 类")
    }

    var body: some View {
        GeometryReader { geometry in
            let size = geometry.size
            let shape = RoundedRectangle(
                cornerRadius: SweepTileGeometry.cornerRadius(for: size), style: .continuous)
            ZStack(alignment: .topLeading) {
                shape.fill(DesignTokens.Colors.textTertiary.opacity(0.09))
                if SweepTileLabel.layout(for: size, reservesBadge: false).content == .nameAndSize {
                    VStack(alignment: .leading, spacing: 2) {
                        Text(title)
                            .font(.system(size: 12, weight: .semibold))
                            .foregroundStyle(DesignTokens.Colors.textSecondary)
                            .lineLimit(1)
                        Text(SweepFormat.bytes(allocated))
                            .font(DesignTokens.TypeSize.metadataFont.monospacedDigit())
                            .foregroundStyle(DesignTokens.Colors.textTertiary)
                            .lineLimit(1)
                    }
                    .padding(SweepTileLabel.padding)
                }
            }
            .help(String(localized: "\(title) · \(SweepFormat.bytes(allocated))；见下方列表"))
            .accessibilityElement(children: .ignore)
            .accessibilityLabel(title)
            .accessibilityValue(SweepFormat.bytes(allocated))
        }
    }
}

/// The fixed line under the group map, naming the tile under the pointer.
struct SweepGroupReadout: View {
    let groups: [SweepGroup]
    let hovered: SweepGroup.Key?
    let total: Int64?
    let byOwner: Bool

    var body: some View {
        HStack(spacing: DesignTokens.Spacing.x2) {
            if let hovered, let rank = groups.firstIndex(where: { $0.id == hovered }) {
                let group = groups[rank]
                RoundedRectangle(cornerRadius: 2, style: .continuous)
                    .fill(SweepGroupMap.rowTint(in: groups, at: rank))
                    .frame(width: 8, height: 8)
                Text(group.title)
                    .foregroundStyle(DesignTokens.Colors.textPrimary)
                    .lineLimit(1)
                Spacer(minLength: DesignTokens.Spacing.x2)
                Text(String(localized: "\(SweepFormat.count(group.nodes.count)) 处位置"))
                    .foregroundStyle(DesignTokens.Colors.textTertiary)
                    .fixedSize()
                Text(SweepFormat.bytes(group.allocated))
                    .monospacedDigit()
                    .foregroundStyle(DesignTokens.Colors.textPrimary)
                    .fixedSize()
                if let share = SweepFormat.share(group.allocated, of: total) {
                    Text(String(localized: "占扫描 \(share)"))
                        .monospacedDigit()
                        .foregroundStyle(DesignTokens.Colors.textTertiary)
                        .fixedSize()
                }
            } else {
                Text(byOwner
                    ? String(localized: "指向方块查看应用占用；点按方块展开它在磁盘上的位置。")
                    : String(localized: "指向方块查看类别占用；点按方块展开它在磁盘上的位置。"))
                    .foregroundStyle(DesignTokens.Colors.textTertiary)
                    .lineLimit(1)
                Spacer(minLength: 0)
            }
        }
        .font(DesignTokens.TypeSize.metadataFont)
        .frame(height: 18)
        .accessibilityHidden(true)
    }
}
