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
    }

    let key: Key
    let levelLayout: SweepLevelLayout
    let tiles: [SweepMapTile]
    let hues: [SweepNode.ID: Int]
    let previews: [SweepNode.ID: Preview]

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
        let startingHue: Int
        if case .preview = source {
            startingHue = 0
        } else {
            startingHue = SweepMapPalette.offset(root: root, path: path)
        }
        let hues = SweepMapPalette.hueIndices(for: level.children, startingAt: startingHue)
        var previews: [SweepNode.ID: Preview] = [:]
        for tile in tiles where tile.node.isDrillable {
            let frame = SweepTileGeometry.visualFrame(of: tile.rect)
            guard let rect = SweepTileGeometry.previewRect(in: frame.size) else { continue }
            previews[tile.id] = Preview(
                rect: rect,
                tiles: SweepTileGeometry.previewTiles(for: tile.node, in: rect.size))
        }
        return Self(
            key: Key(
                rootID: root.id, levelID: level.id, path: path.map(\.id), size: size, source: source),
            levelLayout: levelLayout, tiles: tiles, hues: hues, previews: previews)
    }

    func preview(for id: SweepNode.ID) -> Preview? { previews[id] }

    var navigation: SweepMapNavigationSnapshot {
        let rest = levelLayout.rest
        return SweepMapNavigationSnapshot(
            rootID: key.rootID, source: key.source, levelID: key.levelID,
            rects: Dictionary(uniqueKeysWithValues: tiles.map { ($0.id, $0.rect) }),
            restID: rest?.id, restChildIDs: Set(rest?.children.map(\.id) ?? []))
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
@MainActor
final class SweepMapPreviewSnapshotCache {
    private var key: SweepMapSnapshot.Key?
    private var value: SweepMapSnapshot?

    func snapshot(
        for key: SweepMapSnapshot.Key,
        build: () -> SweepMapSnapshot
    ) -> SweepMapSnapshot {
        if self.key == key, let value { return value }
        let value = build()
        self.key = key
        self.value = value
        return value
    }
}
