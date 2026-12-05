import AppKit
import Foundation
import HalcyonCore
import HalcyonPlatform
import HalcyonUI
import SwiftUI

/// Map colours carry identity, not meaning: each measurable item on the current level takes its own
/// hue by stable name order, and nested previews reuse that hue at other tones. Neutral fills stay
/// reserved for aggregates and items without a readable size; read-only items keep their hue under
/// a hatch, so large protected folders still show where the space is. No hue is amber, orange, red
/// or green, so the map never reads as a status.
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

    /// Hue index per item. Stable name order keeps a tile's hue when its size changes, and nested
    /// levels start at their parent's hue so drilling still reads as one place.
    static func hueIndices(for nodes: [SweepNode], startingAt offset: Int) -> [SweepNode.ID: Int] {
        let ordered = nodes.filter { !isNeutral($0) }.sorted { left, right in
            guard left.name == right.name else { return left.name < right.name }
            switch (left.id, right.id) {
            case let (.item(leftURL), .item(rightURL)),
                 let (.aggregate(leftURL), .aggregate(rightURL)):
                return leftURL.absoluteString < rightURL.absoluteString
            case (.item, .aggregate):
                return true
            case (.aggregate, .item):
                return false
            }
        }
        var result: [SweepNode.ID: Int] = [:]
        for (rank, node) in ordered.enumerated() {
            result[node.id] = (offset + rank) % hueCount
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
    /// How loud the label reads. Only a name-and-size label on a roomy tile grows, so the
    /// biggest items are read first and small tiles keep the compact type.
    var prominence: Prominence = .standard

    enum Prominence: Equatable, Comparable {
        case standard
        case large
        case hero
    }

    static func prominence(for size: CGSize) -> Prominence {
        if size.width >= 220, size.height >= 150 { return .hero }
        if size.width >= 140, size.height >= 88 { return .large }
        return .standard
    }

    static func nameFont(_ prominence: Prominence) -> Font {
        switch prominence {
        case .standard: .system(size: 12, weight: .semibold)
        case .large: .system(size: 14, weight: .semibold)
        case .hero: .system(size: 17, weight: .semibold)
        }
    }

    static func sizeFont(_ prominence: Prominence) -> Font {
        switch prominence {
        case .standard: .system(size: 11, weight: .medium).monospacedDigit()
        case .large: .system(size: 12, weight: .medium).monospacedDigit()
        case .hero: .system(size: 15, weight: .medium).monospacedDigit()
        }
    }

    static let padding: CGFloat = 7
    static let badgeReserve: CGFloat = 20
    static let badgeHeight: CGFloat = 22
    private static let nameWidth: CGFloat = 44
    private static let sizeWidth: CGFloat = 34
    private static let twoLineHeight: CGFloat = 42
    private static let oneLineHeight: CGFloat = 22

    /// The same system fonts used by the tile labels, including their actual line heights.
    static let nameLineHeight: CGFloat = {
        let font = NSFont.systemFont(ofSize: 12, weight: .semibold)
        return ceil(font.ascender - font.descender + font.leading)
    }()
    static let sizeLineHeight: CGFloat = {
        let font = NSFont.systemFont(ofSize: 11, weight: .medium)
        return ceil(font.ascender - font.descender + font.leading)
    }()
    static let previewHeaderHeight = max(42, padding * 2 + nameLineHeight * 2 + 2 + sizeLineHeight)

    /// The same label with its prominence set from the tile size (name-and-size labels only).
    func scaled(to size: CGSize) -> Self {
        var label = self
        if label.content == .nameAndSize { label.prominence = Self.prominence(for: size) }
        return label
    }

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

    /// A warning mark always stays in the corner. When it would push the name off a narrow tile,
    /// the text drops below the marks instead of beside them.
    static func layout(for size: CGSize, selectionMark: Bool, warningMark: Bool) -> Self {
        var label = markedLayout(for: size, selectionMark: selectionMark, warningMark: warningMark)
        if label.content == .nameAndSize { label.prominence = prominence(for: size) }
        return label
    }

    private static func markedLayout(for size: CGSize, selectionMark: Bool, warningMark: Bool) -> Self {
        let extra = selectionMark && warningMark ? badgeReserve : 0
        let beside = layout(
            for: CGSize(width: max(0, size.width - extra), height: size.height),
            reservesBadge: selectionMark || warningMark)
        guard warningMark else { return beside }
        let below = layout(
            for: CGSize(width: size.width, height: max(0, size.height - badgeHeight)), reservesBadge: false)
        if beside.content != .nameAndSize, below.content == .nameAndSize {
            return Self(content: .nameAndSize, clearance: .top)
        }
        if beside.content == .size || beside.content == .none, below.content == .name {
            return Self(content: .name, clearance: .top)
        }
        return beside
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
        let header = SweepTileLabel.previewHeaderHeight
        let rect = CGRect(x: 4, y: header, width: size.width - 8, height: size.height - header - 4)
        return rect.height >= 40 ? rect : nil
    }

    /// Compaction supplies descending weights; zero-byte rest nodes stay in the list only.
    static func layout(ordered nodes: [SweepNode], in rect: CGRect) -> [SweepMapTile] {
        let measured = nodes.prefix { ($0.allocated ?? 0) > 0 }
        let rectangles = SweepTreemapLayout.squarify(measured.map { Double($0.allocated ?? 0) }, in: rect)
        return zip(measured, rectangles).map { SweepMapTile(node: $0, rect: $1) }
    }
}

struct SweepMapTile: Identifiable, Equatable, Sendable {
    let node: SweepNode
    let rect: CGRect
    var id: SweepNode.ID { node.id }
}


enum SweepMapTone {
    /// Increased contrast strengthens the fills while keeping primary labels above 4.5:1.
    private static func contrastIncrease(_ scheme: ColorScheme, _ contrast: ColorSchemeContrast) -> Double {
        guard contrast == .increased else { return 0 }
        return scheme == .dark ? 0.04 : 0.14
    }

    static func fill(_ scheme: ColorScheme, contrast: ColorSchemeContrast = .standard) -> Double {
        (scheme == .dark ? 0.40 : 0.42) + contrastIncrease(scheme, contrast)
    }

    static func hoverFill(_ scheme: ColorScheme, contrast: ColorSchemeContrast = .standard) -> Double {
        (scheme == .dark ? 0.41 : 0.54) + contrastIncrease(scheme, contrast)
    }

    static func frameFill(_ scheme: ColorScheme, contrast: ColorSchemeContrast = .standard) -> Double {
        (scheme == .dark ? 0.24 : 0.20) + contrastIncrease(scheme, contrast)
    }

    static func removedFill(_ scheme: ColorScheme, contrast: ColorSchemeContrast = .standard) -> Double {
        0.10 + contrastIncrease(scheme, contrast)
    }

    /// Preview tints leave room for the caller's hover overlay and retain readable labels.
    static func previewFill(_ index: Int, _ scheme: ColorScheme, contrast: ColorSchemeContrast = .standard) -> Double {
        let steps = scheme == .dark ? (0.35, 0.27, 0.31) : (0.48, 0.36, 0.42)
        let base: Double = switch ((index % 3) + 3) % 3 {
        case 0: steps.0
        case 1: steps.1
        default: steps.2
        }
        return base + contrastIncrease(scheme, contrast)
    }

    static func hatch(_ scheme: ColorScheme, contrast: ColorSchemeContrast = .standard) -> Double {
        contrast == .increased ? 0.40 : (scheme == .dark ? 0.16 : 0.22)
    }
}

/// Diagonal stripes over read-only items: the map's mark for "look, do not touch".
struct SweepHatch: Shape {
    var spacing: CGFloat = 6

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

enum SweepMapMotion {
    static func geometryAnimation(reduceMotion: Bool) -> Animation? {
        reduceMotion ? nil : DesignTokens.Motion.animation(for: .standard, reduceMotion: false)
    }

    static func tileTransition(reduceMotion: Bool) -> AnyTransition {
        let animation = DesignTokens.Motion.animation(for: .standard, reduceMotion: reduceMotion)
        let insertion: AnyTransition = reduceMotion
            ? .opacity
            : .opacity.combined(with: .scale(scale: 0.94, anchor: .center))
        return .asymmetric(
            insertion: insertion.animation(animation),
            removal: .opacity.animation(animation))
    }

    static func selectionMarkTransition(reduceMotion: Bool) -> AnyTransition {
        let animation = DesignTokens.Motion.animation(for: .standard, reduceMotion: reduceMotion)
        let insertion: AnyTransition = reduceMotion
            ? .opacity
            : .opacity.combined(with: .scale(scale: 0.76, anchor: .center))
        return .asymmetric(
            insertion: insertion.animation(animation),
            removal: .opacity.animation(animation))
    }
    static func hoverTransition(reduceMotion: Bool) -> AnyTransition {
        .asymmetric(
            insertion: .opacity.animation(DesignTokens.Motion.animation(for: .hoverIn, reduceMotion: reduceMotion)),
            removal: .opacity.animation(DesignTokens.Motion.animation(for: .hoverOut, reduceMotion: reduceMotion)))
    }
}
