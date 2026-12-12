import CoreGraphics
import Foundation
import HalcyonPlatform

/// Immutable geometry shared by the map, its nested previews, hit-testing and the adjacent list.
/// `make` is deliberately pure so performance tests can exercise the exact production snapshot path.
struct SweepMapSnapshot: Equatable, Sendable {
    enum Source: Equatable, Sendable {
        case result(Int)
        case preview(Int)
        case standalone
    }

    struct Key: Equatable, Sendable {
        let rootID: SweepNode.ID
        let levelID: SweepNode.ID
        let path: [SweepNode.ID]
        let size: CGSize
        let source: Source
    }

    struct Preview: Equatable, Sendable {
        /// The rectangle inside the parent tile's visual frame.
        let rect: CGRect
        let tiles: [SweepMapTile]
        /// One additional level only; these previews never contain further nested previews.
        let nested: [SweepNode.ID: Preview]
    }

    struct CategorySummary: Equatable, Sendable {
        let category: SweepCategory
        let allocated: Int64?
        let hasUnknownSize: Bool
        let isLowerBound: Bool
    }

    let key: Key
    let levelLayout: SweepLevelLayout
    let tiles: [SweepMapTile]
    let hues: [SweepNode.ID: Int]
    let previews: [SweepNode.ID: Preview]
    let categoryBreakdown: [CategorySummary]
    let largestVisibleShare: Double?
    let navigation: SweepMapNavigationSnapshot
    private let tileIndex: [SweepNode.ID: Int]

    static func make(
        root: SweepNode,
        level: SweepNode,
        size: CGSize,
        path: [SweepNode] = [],
        source: Source = .standalone
    ) -> Self {
        let levelLayout = SweepMapCompaction.layout(for: level, in: size)
        let tiles = SweepTileGeometry.layout(
            ordered: levelLayout.mapItems, in: CGRect(origin: .zero, size: size))
        let startingHue = SweepMapPalette.offset(root: root, path: path)
        let hues = SweepMapPalette.hueIndices(for: level.children, startingAt: startingHue)
        var previews: [SweepNode.ID: Preview] = [:]
        for tile in tiles where tile.node.isDrillable {
            let frame = SweepTileGeometry.visualFrame(of: tile.rect)
            guard let rect = SweepTileGeometry.previewRect(in: frame.size) else { continue }
            let previewTiles = SweepTileGeometry.previewTiles(for: tile.node, in: rect.size)
            var nested: [SweepNode.ID: Preview] = [:]
            for childTile in previewTiles
            where childTile.node.isDrillable && !childTile.node.children.isEmpty {
                let childFrame = SweepTileGeometry.visualFrame(of: childTile.rect)
                guard let nestedRect = nestedPreviewRect(in: childFrame.size) else { continue }
                let nestedTiles = SweepTileGeometry.previewTiles(for: childTile.node, in: nestedRect.size)
                guard !nestedTiles.isEmpty else { continue }
                nested[childTile.id] = Preview(rect: nestedRect, tiles: nestedTiles, nested: [:])
            }
            previews[tile.id] = Preview(rect: rect, tiles: previewTiles, nested: nested)
        }
        let categoryBreakdown = Self.makeCategoryBreakdown(for: level)
        let largestVisibleShare = Self.largestVisibleShare(
            in: levelLayout.mapItems, referenceAllocated: level.allocated)

        var tileIndex: [SweepNode.ID: Int] = [:]
        var rects: [SweepNode.ID: CGRect] = [:]
        tileIndex.reserveCapacity(tiles.count)
        rects.reserveCapacity(tiles.count)
        for (index, tile) in tiles.enumerated() {
            tileIndex[tile.id] = index
            rects[tile.id] = tile.rect
        }
        let rest = levelLayout.rest
        let navigation = SweepMapNavigationSnapshot(
            rootID: root.id, source: source, levelID: level.id,
            rects: rects, restID: rest?.id, restChildIDs: Set(rest?.children.map(\.id) ?? []))

        return Self(
            key: Key(
                rootID: root.id, levelID: level.id, path: path.map(\.id), size: size, source: source),
            levelLayout: levelLayout, tiles: tiles, hues: hues, previews: previews,
            categoryBreakdown: categoryBreakdown, largestVisibleShare: largestVisibleShare,
            navigation: navigation, tileIndex: tileIndex)
    }
    private static func makeCategoryBreakdown(for level: SweepNode) -> [CategorySummary] {
        var categoriesWithUnknownSize: Set<SweepCategory> = []
        var incompleteCategories: Set<SweepCategory> = []
        for child in level.children where child.kind != .aggregate {
            if child.usage == nil {
                categoriesWithUnknownSize.insert(child.category)
            }
            if !child.isComplete {
                incompleteCategories.insert(child.category)
            }
        }
        return SweepGrouping.categoryBreakdown(of: level).map { item in
            let hasUnknownSize = categoriesWithUnknownSize.contains(item.category)
            return CategorySummary(
                category: item.category, allocated: item.allocated,
                hasUnknownSize: hasUnknownSize,
                isLowerBound: hasUnknownSize || incompleteCategories.contains(item.category))
        }
    }

    private static func largestVisibleShare(
        in nodes: [SweepNode], referenceAllocated: Int64?
    ) -> Double? {
        var largest: Double?
        for node in nodes {
            guard let share = SweepRowMetrics.share(of: node.allocated, in: referenceAllocated) else {
                continue
            }
            largest = max(largest ?? share, share)
        }
        return largest
    }

    /// A compact one-line header leaves enough room for a useful second-level map.
    static func nestedPreviewRect(in size: CGSize) -> CGRect? {
        guard size.width >= SweepTileGeometry.nestedPreviewMinimumTileWidth,
              size.height >= SweepTileGeometry.nestedPreviewMinimumTileHeight
        else { return nil }
        let header = SweepTileLabel.nameLineHeight + 4
        let rect = CGRect(x: 4, y: header, width: size.width - 8, height: size.height - header - 4)
        guard rect.width >= SweepTileGeometry.nestedPreviewMinimumContentWidth,
              rect.height >= SweepTileGeometry.nestedPreviewMinimumContentHeight
        else { return nil }
        return rect
    }

    func preview(for id: SweepNode.ID) -> Preview? { previews[id] }

    func tile(for id: SweepNode.ID) -> SweepMapTile? {
        guard let index = tileIndex[id], tiles.indices.contains(index) else { return nil }
        return tiles[index]
    }
}

/// A small navigation-only record retained while drilling, without retaining nested preview geometry.
struct SweepMapNavigationSnapshot: Equatable, Sendable {
    let rootID: SweepNode.ID
    let source: SweepMapSnapshot.Source
    let levelID: SweepNode.ID
    let rects: [SweepNode.ID: CGRect]
    let restID: SweepNode.ID?
    let restChildIDs: Set<SweepNode.ID>

    func rect(for id: SweepNode.ID) -> CGRect? {
        rects[id] ?? (restChildIDs.contains(id) ? restID.flatMap { rects[$0] } : nil)
    }

    func pointer(for id: SweepNode.ID, source pointerSource: SweepMapPointer.Source) -> SweepMapPointer? {
        if rects[id] != nil { return SweepMapPointer(node: id, source: pointerSource) }
        guard restChildIDs.contains(id), let restID else { return nil }
        return SweepMapPointer(node: restID, child: id, source: pointerSource)
    }
}
