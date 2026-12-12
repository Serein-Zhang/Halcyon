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
    enum NameDisplay: Equatable {
        case complete(String)
        case truncated(String)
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

    static func tileName(for node: SweepNode) -> String {
        let name = node.displayName
        guard node.kind == .package,
              (name as NSString).pathExtension.lowercased() == "app"
        else { return name }
        return (name as NSString).deletingPathExtension
    }

    /// Uses grapheme clusters for the minimum prefix and the same measured font as the label.
    static func nameDisplay(for name: String, width: CGFloat, font: NSFont) -> NameDisplay {
        guard width > 0, !name.isEmpty else { return .none }
        if (name as NSString).size(withAttributes: [.font: font]).width <= width {
            return .complete(name)
        }

        let characters = Array(name)
        let minimumPrefixCount = min(8, characters.count)
        guard characters.count > minimumPrefixCount else { return .none }
        for count in stride(from: characters.count - 1, through: minimumPrefixCount, by: -1) {
            let candidate = String(characters[..<count]) + "…"
            if (candidate as NSString).size(withAttributes: [.font: font]).width <= width {
                return .truncated(candidate)
            }
        }
        return .none
    }

    private static func namePointSize(_ prominence: Prominence) -> CGFloat {
        switch prominence {
        case .standard: 12
        case .large: 14
        case .hero: 17
        }
    }

    private static func nameLineWidth(
        for size: CGSize, reservesBadge: Bool, prominence: Prominence, hasOwner: Bool
    ) -> CGFloat {
        let inset = prominence == .standard ? padding : 10
        let available = max(0, size.width - inset * 2 - (reservesBadge ? badgeReserve : 0))
        return max(0, available - (hasOwner && available >= 64 ? 19 : 0))
    }

    private static func canDisplayName(_ name: String?, width: CGFloat, font: NSFont) -> Bool {
        nameDisplay(for: name ?? "abcdefgh", width: width, font: font) != .none
    }

    static func layout(
        for size: CGSize, reservesBadge: Bool, name: String? = nil, hasOwner: Bool = false
    ) -> Self {
        layout(
            for: size, reservesBadge: reservesBadge, name: name, hasOwner: hasOwner,
            prominence: prominence(for: size))
    }

    private static func layout(
        for size: CGSize, reservesBadge: Bool, name: String?, hasOwner: Bool, prominence: Prominence
    ) -> Self {
        let clearance: Clearance = reservesBadge ? .trailing : .none
        let pairFont = NSFont.systemFont(ofSize: namePointSize(prominence), weight: .semibold)
        let pairWidth = nameLineWidth(
            for: size, reservesBadge: reservesBadge, prominence: prominence, hasOwner: hasOwner)
        if size.height >= twoLineHeight, canDisplayName(name, width: pairWidth, font: pairFont) {
            return Self(content: .nameAndSize, clearance: clearance)
        }

        let belowBadge = size.height - (reservesBadge ? badgeHeight : 0)
        let belowPairWidth = nameLineWidth(
            for: size, reservesBadge: false, prominence: prominence, hasOwner: hasOwner)
        if reservesBadge, belowBadge >= twoLineHeight,
           canDisplayName(name, width: belowPairWidth, font: pairFont) {
            return Self(content: .nameAndSize, clearance: .top)
        }

        let nameFont = NSFont.systemFont(ofSize: 11, weight: .semibold)
        let sideNameWidth = nameLineWidth(
            for: size, reservesBadge: reservesBadge, prominence: .standard, hasOwner: false)
        if size.height >= oneLineHeight, canDisplayName(name, width: sideNameWidth, font: nameFont) {
            return Self(content: .name, clearance: clearance)
        }

        let sideSizeWidth = max(0, size.width - padding * 2 - (reservesBadge ? badgeReserve : 0))
        if sideSizeWidth >= sizeWidth, size.height >= oneLineHeight {
            return Self(content: .size, clearance: clearance)
        }
        let belowSizeWidth = max(0, size.width - padding * 2)
        if reservesBadge, belowSizeWidth >= sizeWidth, belowBadge >= oneLineHeight {
            return Self(content: .size, clearance: .top)
        }
        return Self(content: .none, clearance: .none)
    }

    /// A warning mark always stays in the corner. When it would push the name off a narrow tile,
    /// the text drops below the marks instead of losing a readable name.
    static func layout(
        for size: CGSize, selectionMark: Bool, warningMark: Bool,
        name: String? = nil, hasOwner: Bool = false
    ) -> Self {
        var label = markedLayout(
            for: size, selectionMark: selectionMark, warningMark: warningMark,
            name: name, hasOwner: hasOwner)
        if label.content == .nameAndSize { label.prominence = prominence(for: size) }
        return label
    }

    private static func markedLayout(
        for size: CGSize, selectionMark: Bool, warningMark: Bool, name: String?, hasOwner: Bool
    ) -> Self {
        let extra = selectionMark && warningMark ? badgeReserve : 0
        let tileProminence = prominence(for: size)
        let beside = layout(
            for: CGSize(width: max(0, size.width - extra), height: size.height),
            reservesBadge: selectionMark || warningMark, name: name, hasOwner: hasOwner,
            prominence: tileProminence)
        guard warningMark else { return beside }
        let below = layout(
            for: CGSize(width: size.width, height: max(0, size.height - badgeHeight)),
            reservesBadge: false, name: name, hasOwner: hasOwner, prominence: tileProminence)
        if beside.content != .nameAndSize, below.content == .nameAndSize {
            return Self(content: .nameAndSize, clearance: .top)
        }
        if beside.content == .size || beside.content == .none, below.content == .name {
            return Self(content: .name, clearance: .top)
        }
        return beside
    }

    /// Nested previews use smaller type and the same minimum-readable-name rule as full tiles.
    static func previewContent(
        for size: CGSize, name: String, reservesSelection: Bool = false
    ) -> Content {
        let width = max(0, size.width - 10 - (reservesSelection ? 14 : 0))
        let font = NSFont.systemFont(ofSize: 11, weight: .semibold)
        let showsName = nameDisplay(for: name, width: width, font: font) != .none
        if showsName, size.height >= 34 { return .nameAndSize }
        if size.height >= 18, showsName || width >= sizeWidth { return .name }
        return .none
    }
}

enum SweepTileGeometry {
    static let gap: CGFloat = 2
    static let nestedPreviewMinimumTileWidth: CGFloat = 96
    static let nestedPreviewMinimumTileHeight: CGFloat = 64
    static let nestedPreviewMinimumContentWidth: CGFloat = 64
    static let nestedPreviewMinimumContentHeight: CGFloat = 40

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
    /// Increased contrast strengthens the fills while retaining readable primary and metadata text.
    private static func contrastIncrease(_ scheme: ColorScheme, _ contrast: ColorSchemeContrast) -> Double {
        guard contrast == .increased else { return 0 }
        return scheme == .dark ? 0.04 : 0.14
    }

    static func fill(_ scheme: ColorScheme, contrast: ColorSchemeContrast = .standard) -> Double {
        (scheme == .dark ? 0.22 : 0.32) + contrastIncrease(scheme, contrast)
    }

    static func hoverFill(_ scheme: ColorScheme, contrast: ColorSchemeContrast = .standard) -> Double {
        (scheme == .dark ? 0.28 : 0.38) + contrastIncrease(scheme, contrast)
    }

    /// Fill while a tile is pressed; deeper than hover.
    static func pressedFill(_ scheme: ColorScheme, contrast: ColorSchemeContrast = .standard) -> Double {
        (scheme == .dark ? 0.29 : 0.44) + contrastIncrease(scheme, contrast)
    }

    static func frameFill(_ scheme: ColorScheme, contrast: ColorSchemeContrast = .standard) -> Double {
        (scheme == .dark ? 0.20 : 0.20) + contrastIncrease(scheme, contrast)
    }

    /// Opacity of the 1 pt top-edge highlight; 0 in light appearance.
    static func topEdge(_ scheme: ColorScheme, contrast: ColorSchemeContrast = .standard) -> Double {
        guard scheme == .dark else { return 0 }
        return contrast == .increased ? 0.12 : 0.10
    }

    static func removedFill(_ scheme: ColorScheme, contrast: ColorSchemeContrast = .standard) -> Double {
        0.10 + contrastIncrease(scheme, contrast)
    }

    /// Preview tints leave room for the pointed fill and retain readable labels.
    static func previewFill(_ index: Int, _ scheme: ColorScheme, contrast: ColorSchemeContrast = .standard) -> Double {
        let steps = scheme == .dark ? (0.27, 0.23, 0.25) : (0.42, 0.35, 0.39)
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
    static func hoverAnimation(reduceMotion: Bool) -> Animation? {
        reduceMotion ? nil : DesignTokens.Motion.animation(for: .hoverIn, reduceMotion: false)
    }

    static func drillAnimation(reduceMotion: Bool) -> Animation? {
        reduceMotion ? nil : .easeInOut(duration: 0.42)
    }

    static func hoverTransition(reduceMotion: Bool) -> AnyTransition {
        guard !reduceMotion else { return .identity }
        return .asymmetric(
            insertion: .opacity.animation(DesignTokens.Motion.animation(for: .hoverIn, reduceMotion: false)),
            removal: .opacity.animation(DesignTokens.Motion.animation(for: .hoverOut, reduceMotion: false)))
    }
}
