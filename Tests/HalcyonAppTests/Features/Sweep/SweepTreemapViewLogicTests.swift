import Foundation
import Testing

@testable import HalcyonCore
@testable import HalcyonPlatform
@testable import HalcyonApp

@Suite struct SweepTreemapViewLogicTests {
    @Test func snapshotInteractionRequiresMatchingLevelPathSizeAndSource() {
        let level = folder("Users", children: [item("Users/file.dat")])
        let root = folder("root", children: [level])
        let size = CGSize(width: 420, height: 280)
        let source = SweepMapSnapshot.Source.preview(7)
        let current = makeSnapshot(root: root, level: level, path: [level], size: size, source: source)

        #expect(SweepTreemapViewLogic.snapshotAllowsInteraction(
            current, rootID: root.id, levelID: level.id, path: [level.id], size: size,
            expectedSource: source))

        let differentLevel = makeSnapshot(
            root: root, level: root, path: [level], size: size, source: source)
        #expect(!SweepTreemapViewLogic.snapshotAllowsInteraction(
            differentLevel, rootID: root.id, levelID: level.id, path: [level.id], size: size,
            expectedSource: source))

        let differentPath = makeSnapshot(root: root, level: level, size: size, source: source)
        #expect(!SweepTreemapViewLogic.snapshotAllowsInteraction(
            differentPath, rootID: root.id, levelID: level.id, path: [level.id], size: size,
            expectedSource: source))

        let differentSize = makeSnapshot(
            root: root, level: level, path: [level], size: CGSize(width: 421, height: 280), source: source)
        #expect(!SweepTreemapViewLogic.snapshotAllowsInteraction(
            differentSize, rootID: root.id, levelID: level.id, path: [level.id], size: size,
            expectedSource: source))

        let resultSnapshot = makeSnapshot(
            root: root, level: level, path: [level], size: size, source: .result(7))
        #expect(!SweepTreemapViewLogic.snapshotAllowsInteraction(
            resultSnapshot, rootID: root.id, levelID: level.id, path: [level.id], size: size,
            expectedSource: source))
    }

    @Test func standaloneSnapshotAllowsInteractionForTheCurrentPath() {
        let level = folder("Users", children: [item("Users/file.dat")])
        let root = folder("root", children: [level])
        let size = CGSize(width: 420, height: 280)
        let standalone = makeSnapshot(
            root: root, level: level, path: [level], size: size, source: .standalone)

        #expect(SweepTreemapViewLogic.snapshotAllowsInteraction(
            standalone, rootID: root.id, levelID: level.id, path: [level.id], size: size,
            expectedSource: .preview(7)))
    }

    @Test func pendingPointerResolvesVisibleChildFoldedChildAndMissingChild() {
        let rootID = item("root").id
        let levelID = item("level").id
        let visibleID = item("visible").id
        let restID = item("rest").id
        let foldedID = item("folded").id
        let navigation = SweepMapNavigationSnapshot(
            rootID: rootID, source: .standalone, levelID: levelID,
            rects: [
                visibleID: CGRect(x: 0, y: 0, width: 20, height: 20),
                restID: CGRect(x: 20, y: 0, width: 20, height: 20),
            ],
            restID: restID, restChildIDs: [foldedID])

        #expect(SweepTreemapViewLogic.pointer(for: visibleID, using: navigation)
            == SweepMapPointer(node: visibleID, source: .pointer))
        #expect(SweepTreemapViewLogic.pointer(for: foldedID, using: navigation)
            == SweepMapPointer(node: restID, child: foldedID, source: .pointer))
        #expect(SweepTreemapViewLogic.pointer(for: item("missing").id, using: navigation) == nil)
    }

    @Test
    @MainActor
    func tooltipCacheInvalidatesWhenItsKeyChanges() {
        let root = folder("root", children: [item("root/file.dat")])
        let size = CGSize(width: 420, height: 280)
        let snapshot = makeSnapshot(root: root, size: size, source: .standalone)
        let firstPointer = SweepMapPointer(node: snapshot.tiles[0].id, source: .pointer)
        let cache = SweepTreemapTooltipCache()
        let firstKey = SweepTreemapTooltipCacheKey(
            snapshotKey: snapshot.key, pointerNode: firstPointer.node, pointerChild: firstPointer.child)
        var calculations = 0

        let first = cache.neighborTitleBands(for: firstKey) {
            calculations += 1
            return [CGRect(x: 1, y: 2, width: 3, height: 4)]
        }
        let hit = cache.neighborTitleBands(for: firstKey) {
            calculations += 1
            return []
        }
        #expect(first == hit)
        #expect(calculations == 1)

        let changedPointerKey = SweepTreemapTooltipCacheKey(
            snapshotKey: snapshot.key, pointerNode: firstPointer.node,
            pointerChild: item("root/preview-child").id)
        let changed = cache.neighborTitleBands(for: changedPointerKey) {
            calculations += 1
            return [CGRect(x: 5, y: 6, width: 7, height: 8)]
        }
        #expect(changed == [CGRect(x: 5, y: 6, width: 7, height: 8)])
        #expect(calculations == 2)

        let differentSnapshot = makeSnapshot(root: root, size: size, source: .preview(2))
        let changedSnapshotKey = SweepTreemapTooltipCacheKey(
            snapshotKey: differentSnapshot.key, pointerNode: firstPointer.node,
            pointerChild: firstPointer.child)
        let changedSnapshotBands = cache.neighborTitleBands(for: changedSnapshotKey) {
            calculations += 1
            return [CGRect(x: 9, y: 10, width: 11, height: 12)]
        }
        #expect(changedSnapshotBands == [CGRect(x: 9, y: 10, width: 11, height: 12)])
        #expect(calculations == 3)
    }

    @Test func navigationSnapshotPruningKeepsOnlyRootCurrentAndSourcePathLevels() {
        let ids = (0..<5).map { item("level-\($0)").id }
        let snapshots = Dictionary(uniqueKeysWithValues: ids.map { id in
            (id, navigationSnapshot(levelID: id))
        })
        let retained = SweepTreemapViewLogic.prunedNavigationSnapshots(
            snapshots, rootID: ids[0], path: [ids[1], ids[2]], sourcePath: [ids[1], ids[3]])

        #expect(Set(retained.keys) == Set([ids[0], ids[1], ids[2], ids[3]]))
        #expect(retained[ids[4]] == nil)
    }

    private func makeSnapshot(
        root: SweepNode,
        level: SweepNode? = nil,
        path: [SweepNode] = [],
        size: CGSize,
        source: SweepMapSnapshot.Source
    ) -> SweepMapSnapshot {
        SweepMapSnapshot.make(root: root, level: level ?? root, size: size, path: path, source: source)
    }

    private func navigationSnapshot(levelID: SweepNode.ID) -> SweepMapNavigationSnapshot {
        SweepMapNavigationSnapshot(
            rootID: levelID, source: .standalone, levelID: levelID,
            rects: [:], restID: nil, restChildIDs: [])
    }

    private func item(_ path: String) -> SweepNode {
        let url = URL(fileURLWithPath: "/treemap-logic/\(path)")
        return SweepNode(
            id: .item(url), name: url.lastPathComponent, kind: .file,
            usage: SweepUsage(allocated: 100, logical: 100), isComplete: true,
            category: .other, safety: .safe)
    }

    private func folder(_ path: String, children: [SweepNode] = []) -> SweepNode {
        let url = URL(fileURLWithPath: "/treemap-logic/\(path)", isDirectory: true)
        return SweepNode(
            id: .item(url), name: url.lastPathComponent, kind: .folder,
            usage: SweepUsage(allocated: 1_000, logical: 1_000), isComplete: true,
            itemCount: children.reduce(1) { $0 + $1.itemCount }, children: children,
            category: .other, safety: .safe)
    }
}
