import Foundation
import HalcyonCore
import HalcyonPlatform
import HalcyonUI
import SwiftUI

/// Map colours carry identity, not meaning: each measurable item on the current level takes its own
/// hue by size rank, and nested previews reuse that hue at other tones. Neutral fills stay reserved
/// for aggregates and items without a readable size; read-only items keep their hue under a hatch,
/// so large protected folders still show where the space is. No hue is amber, orange, red or green,
/// so the map never reads as a status.
enum SweepMapPalette {
    static let hueCount = 7

    static func hue(_ index: Int) -> Color {
        switch ((index % hueCount) + hueCount) % hueCount {
        case 0: DesignTokens.Colors.cpu
        case 1: DesignTokens.Colors.memory
        case 2: DesignTokens.Colors.fan1
        case 3: DesignTokens.Colors.networkUpload
        case 4: DesignTokens.Colors.networkDownload
        case 5: DesignTokens.Colors.power
        default: DesignTokens.Colors.gpu
        }
    }

    static func isNeutral(_ node: SweepNode) -> Bool {
        if case .aggregate = node.kind { return true }
        if node.kind == .unavailable { return true }
        return (node.allocated ?? 0) <= 0
    }

    /// Hue index per item. Ranks follow size so the largest item keeps the level's starting hue,
    /// which is the hue its parent wore one level up.
    static func hueIndices(for nodes: [SweepNode], startingAt offset: Int) -> [SweepNode.ID: Int] {
        var result: [SweepNode.ID: Int] = [:]
        var rank = 0
        for node in SweepMapOrder.bySize(nodes) where !isNeutral(node) {
            result[node.id] = (offset + rank) % hueCount
            rank += 1
        }
        return result
    }

    /// The starting hue for the level shown at the end of `path`.
    static func offset(root: SweepNode, path: [SweepNode]) -> Int {
        var offset = 0
        var parent = root
        for node in path {
            offset = hueIndices(for: parent.children, startingAt: offset)[node.id] ?? offset
            parent = node
        }
        return offset
    }
}

enum SweepMapOrder {
    /// Measurable items, largest first; the layout needs descending weights to keep tiles square.
    static func bySize(_ nodes: [SweepNode]) -> [SweepNode] {
        nodes.filter { ($0.allocated ?? 0) > 0 }.sorted {
            let left = $0.allocated ?? 0
            let right = $1.allocated ?? 0
            return left == right ? $0.name.localizedStandardCompare($1.name) == .orderedAscending : left > right
        }
    }
}

/// What a tile of a given size can say without wrapping inside a word, and where it sits so the
/// corner mark never covers it.
struct SweepTileLabel: Equatable {
    enum Content: Equatable {
        case nameAndSize
        case name
        case size
        case none
    }

    /// Which side of the text gives way to the corner mark.
    enum Clearance: Equatable {
        case none
        case trailing
        case top
    }

    let content: Content
    let clearance: Clearance

    static let padding: CGFloat = 7
    static let badgeReserve: CGFloat = 20
    static let badgeHeight: CGFloat = 22
    private static let nameWidth: CGFloat = 44
    private static let sizeWidth: CGFloat = 34
    private static let twoLineHeight: CGFloat = 42
    private static let oneLineHeight: CGFloat = 22

    static func layout(for size: CGSize, reservesBadge: Bool) -> Self {
        let fullWidth = size.width - padding * 2
        let besideBadge = fullWidth - (reservesBadge ? badgeReserve : 0)
        let belowBadge = size.height - (reservesBadge ? badgeHeight : 0)
        let clearance: Clearance = reservesBadge ? .trailing : .none
        if besideBadge >= nameWidth, size.height >= twoLineHeight {
            return Self(content: .nameAndSize, clearance: clearance)
        }
        if reservesBadge, fullWidth >= nameWidth, belowBadge >= twoLineHeight {
            return Self(content: .nameAndSize, clearance: .top)
        }
        if besideBadge >= nameWidth, size.height >= oneLineHeight {
            return Self(content: .name, clearance: clearance)
        }
        if besideBadge >= sizeWidth, size.height >= oneLineHeight {
            return Self(content: .size, clearance: clearance)
        }
        if reservesBadge, fullWidth >= sizeWidth, belowBadge >= oneLineHeight {
            return Self(content: .size, clearance: .top)
        }
        return Self(content: .none, clearance: .none)
    }

    /// Nested previews use smaller type, carry no corner mark and need less room.
    static func previewContent(for size: CGSize) -> Content {
        let width = size.width - 10
        if width >= 40, size.height >= 34 { return .nameAndSize }
        if width >= 40, size.height >= 18 { return .name }
        return .none
    }
}

enum SweepTileGeometry {
    static let gap: CGFloat = 2

    static func cornerRadius(for size: CGSize) -> CGFloat {
        min(6, max(2, min(size.width, size.height) / 5))
    }

    /// Folders big enough to show their contents keep a header band for their own label.
    static func previewRect(in size: CGSize) -> CGRect? {
        guard size.width >= 128, size.height >= 104 else { return nil }
        let header: CGFloat = 42
        let rect = CGRect(x: 4, y: header, width: size.width - 8, height: size.height - header - 4)
        return rect.height >= 40 ? rect : nil
    }

    /// Lays out measurable items largest first; items without a known size stay in the list only.
    static func layout(_ nodes: [SweepNode], in rect: CGRect) -> [SweepMapTile] {
        let ordered = SweepMapOrder.bySize(nodes)
        let rectangles = SweepTreemapLayout.squarify(ordered.map { Double($0.allocated ?? 0) }, in: rect)
        return zip(ordered, rectangles).map { SweepMapTile(node: $0, rect: $1) }
    }
}

struct SweepMapTile: Identifiable {
    let node: SweepNode
    let rect: CGRect
    var id: SweepNode.ID { node.id }
}

/// The item under the pointer, either a tile on the current level or one drawn inside it.
struct SweepMapHover: Equatable {
    let node: SweepNode.ID
    var child: SweepNode.ID?
}

enum SweepMapTone {
    static func fill(_ scheme: ColorScheme) -> Double { scheme == .dark ? 0.46 : 0.34 }
    static func hoverFill(_ scheme: ColorScheme) -> Double { scheme == .dark ? 0.60 : 0.46 }
    static func frameFill(_ scheme: ColorScheme) -> Double { scheme == .dark ? 0.26 : 0.18 }
    static func removedFill(_ scheme: ColorScheme) -> Double { 0.10 }

    /// Preview tiles step through three tones so neighbours separate without new hues.
    static func previewFill(_ index: Int, _ scheme: ColorScheme) -> Double {
        let steps: [Double] = scheme == .dark ? [0.50, 0.36, 0.43] : [0.40, 0.27, 0.33]
        return steps[index % steps.count]
    }
}

/// Diagonal stripes over read-only items: the map's mark for "look, do not touch".
struct SweepHatch: Shape {
    var spacing: CGFloat = 5

    func path(in rect: CGRect) -> Path {
        var path = Path()
        var x = rect.minX - rect.height
        while x < rect.maxX {
            path.move(to: CGPoint(x: x, y: rect.maxY))
            path.addLine(to: CGPoint(x: x + rect.height, y: rect.minY))
            x += spacing
        }
        return path
    }
}
