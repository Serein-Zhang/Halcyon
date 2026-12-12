import Foundation
import Testing

@testable import HalcyonPlatform
@testable import HalcyonApp

@Suite struct SweepMapSnapshotIndexTests {
    @Test func tileLookupReturnsIndexedTilesAndNilForMissingIDs() {
        let children = [item("first", bytes: 100), item("second", bytes: 50)]
        let root = folder("root", bytes: 150, children: children)
        let snapshot = SweepMapSnapshot.make(
            root: root, level: root, size: CGSize(width: 400, height: 240))

        #expect(snapshot.tiles.count == 2)
        for tile in snapshot.tiles {
            #expect(snapshot.tile(for: tile.id) == tile)
        }
        #expect(snapshot.tile(for: item("missing", bytes: 1).id) == nil)
    }

    @Test func unknownUsageRemainsUndrawnInsteadOfBecomingAZeroSizeTile() {
        let unknown = item("unknown", bytes: nil)
        let root = folder("root", bytes: 0, children: [unknown])
        let snapshot = SweepMapSnapshot.make(
            root: root, level: root, size: CGSize(width: 900, height: 700))

        #expect(snapshot.levelLayout.mapItems.isEmpty)
        #expect(snapshot.levelLayout.undrawn.map(\.id) == [unknown.id])
        #expect(snapshot.tiles.isEmpty)
        #expect(snapshot.tile(for: unknown.id) == nil)
    }

    @Test func aSingleSmallChildStillFillsTheOnlyTile() {
        let child = item("small", bytes: 1)
        let root = folder("root", bytes: 1, children: [child])
        let size = CGSize(width: 20, height: 20)
        let snapshot = SweepMapSnapshot.make(root: root, level: root, size: size)

        #expect(snapshot.tiles.count == 1)
        #expect(snapshot.tiles[0].id == child.id)
        #expect(snapshot.tiles[0].rect == CGRect(origin: .zero, size: size))
        #expect(snapshot.tile(for: child.id) == snapshot.tiles[0])
    }

    @Test func equalMaximumSizesProduceStableBoundedTilesWhenInt64TotalOverflows() {
        let bytes = Int64.max
        let children = [item("gamma", bytes: bytes), item("alpha", bytes: bytes), item("beta", bytes: bytes)]
        let root = folder("root", bytes: bytes, children: children)
        let size = CGSize(width: 900, height: 700)
        let bounds = CGRect(origin: .zero, size: size)
        let first = SweepMapSnapshot.make(root: root, level: root, size: size)
        let second = SweepMapSnapshot.make(root: root, level: root, size: size)

        #expect(first == second)
        #expect(first.levelLayout.mapItems.map(\.name) == ["alpha", "beta", "gamma"])
        #expect(first.tiles.count == children.count)
        #expect(first.tiles.allSatisfy {
            $0.rect.minX.isFinite && $0.rect.minY.isFinite
                && $0.rect.width.isFinite && $0.rect.height.isFinite
                && $0.rect.width >= 0 && $0.rect.height >= 0 && bounds.contains($0.rect)
        })
        for index in first.tiles.indices {
            for other in first.tiles.indices where other > index {
                let intersection = first.tiles[index].rect.intersection(first.tiles[other].rect)
                #expect(
                    intersection.isNull
                        || intersection.width * intersection.height < 0.01)
            }
        }
        let coveredArea = first.tiles.reduce(0.0) {
            $0 + Double($1.rect.width * $1.rect.height)
        }
        #expect(abs(coveredArea - Double(size.width * size.height)) < 1)
    }

    @Test func nestedPreviewRectsStayWithinTheirParentPreviewAndStopAtOneNestedLevel() {
        let leaf = item("leaf", bytes: 8_000)
        let c = folder("C", bytes: 8_000, children: [leaf])
        let b = folder("B", bytes: 10_000, children: [
            c, item("sibling-one", bytes: 1_000), item("sibling-two", bytes: 1_000),
        ])
        let a = folder("A", bytes: 10_000, children: [b])
        let root = folder("root", bytes: 10_000, children: [a])
        let snapshot = SweepMapSnapshot.make(
            root: root, level: root, size: CGSize(width: 900, height: 700))
        var nestedCount = 0

        for (parentID, preview) in snapshot.previews {
            guard let parentTile = snapshot.tile(for: parentID) else {
                Issue.record("预览父项必须对应当前快照中的图块")
                continue
            }
            let parentFrame = SweepTileGeometry.visualFrame(of: parentTile.rect)
            #expect(CGRect(origin: .zero, size: parentFrame.size).contains(preview.rect))
            let previewBounds = CGRect(origin: .zero, size: preview.rect.size)
            #expect(preview.tiles.allSatisfy { previewBounds.contains($0.rect) })
            #expect(preview.nested.values.allSatisfy { $0.nested.isEmpty })

            for (childID, nested) in preview.nested {
                nestedCount += 1
                guard let childTile = preview.tiles.first(where: { $0.id == childID }) else {
                    Issue.record("嵌套预览必须对应父预览中的子图块")
                    continue
                }
                let childFrame = SweepTileGeometry.visualFrame(of: childTile.rect)
                let childBounds = CGRect(origin: .zero, size: childFrame.size)
                #expect(childBounds.contains(nested.rect))
                let nestedInParent = nested.rect.offsetBy(
                    dx: childFrame.minX, dy: childFrame.minY)
                #expect(previewBounds.contains(nestedInParent))

                let nestedBounds = CGRect(origin: .zero, size: nested.rect.size)
                #expect(nested.tiles.allSatisfy { nestedBounds.contains($0.rect) })
                #expect(nested.nested.isEmpty)
            }
        }
        #expect(nestedCount > 0)
    }

    private func item(_ name: String, bytes: Int64?) -> SweepNode {
        let url = URL(fileURLWithPath: "/snapshot-index/\(name)")
        let usage = bytes.map { SweepUsage(allocated: $0, logical: $0) }
        return SweepNode(
            id: .item(url), name: name, kind: .file, usage: usage,
            isComplete: true, category: .other, safety: .safe)
    }

    private func folder(_ name: String, bytes: Int64, children: [SweepNode]) -> SweepNode {
        let url = URL(fileURLWithPath: "/snapshot-index/\(name)", isDirectory: true)
        let itemCount = children.reduce(1) { $0 + $1.itemCount }
        return SweepNode(
            id: .item(url), name: name, kind: .folder,
            usage: SweepUsage(allocated: bytes, logical: bytes), isComplete: true,
            itemCount: itemCount, children: children, category: .other, safety: .safe)
    }
}
