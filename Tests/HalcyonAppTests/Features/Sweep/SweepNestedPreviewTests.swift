import Foundation
import Testing

@testable import HalcyonPlatform
@testable import HalcyonApp

@Suite struct SweepNestedPreviewTests {
    @Test func largeSubfolderPreviewIncludesItsDrawableChildren() throws {
        let fixture = fixture()
        let snapshot = SweepMapSnapshot.make(
            root: fixture.root, level: fixture.root, size: CGSize(width: 900, height: 700))

        let aPreview = try #require(snapshot.preview(for: fixture.a.id))
        let bPreview = try #require(aPreview.nested[fixture.b.id])
        #expect(!bPreview.tiles.isEmpty)
    }

    @Test func smallSubfolderTileDoesNotGenerateNestedPreview() throws {
        let fixture = fixture()
        let snapshot = SweepMapSnapshot.make(
            root: fixture.root, level: fixture.root, size: CGSize(width: 130, height: 106))

        let aPreview = try #require(snapshot.preview(for: fixture.a.id))
        #expect(!aPreview.tiles.isEmpty)
        #expect(aPreview.nested.isEmpty)
    }

    @Test func nestedPreviewStopsAfterOneAdditionalLevel() throws {
        let fixture = fixture()
        let snapshot = SweepMapSnapshot.make(
            root: fixture.root, level: fixture.root, size: CGSize(width: 900, height: 700))

        let aPreview = try #require(snapshot.preview(for: fixture.a.id))
        let bPreview = try #require(aPreview.nested[fixture.b.id])
        #expect(!bPreview.tiles.isEmpty)
        #expect(bPreview.tiles.contains { $0.id == fixture.c.id })
        #expect(bPreview.nested.isEmpty)
    }

    private func fixture() -> (root: SweepNode, a: SweepNode, b: SweepNode, c: SweepNode) {
        let base = URL(fileURLWithPath: "/nested-preview", isDirectory: true)
        let rootURL = base.appendingPathComponent("root", isDirectory: true)
        let aURL = rootURL.appendingPathComponent("A", isDirectory: true)
        let bURL = aURL.appendingPathComponent("B", isDirectory: true)
        let cLeaf = file("inside-C.txt", in: bURL.appendingPathComponent("C", isDirectory: true), bytes: 8_000)
        let c = folder("C", at: bURL, bytes: 8_000, children: [cLeaf])
        let b = folder("B", at: aURL, bytes: 10_000, children: [
            c,
            file("sibling-one.txt", in: bURL, bytes: 1_000),
            file("sibling-two.txt", in: bURL, bytes: 1_000),
        ])
        let a = folder("A", at: rootURL, bytes: 10_000, children: [b])
        let root = folder("root", at: base, bytes: 10_000, children: [a])
        return (root, a, b, c)
    }

    private func folder(_ name: String, at parent: URL, bytes: Int64, children: [SweepNode]) -> SweepNode {
        let childCount = children.reduce(1) { $0 + $1.itemCount }
        return SweepNode(
            id: .item(parent.appendingPathComponent(name, isDirectory: true)), name: name, kind: .folder,
            usage: SweepUsage(allocated: bytes, logical: bytes), isComplete: true, itemCount: childCount,
            children: children, safety: .safe)
    }

    private func file(_ name: String, in parent: URL, bytes: Int64) -> SweepNode {
        SweepNode(
            id: .item(parent.appendingPathComponent(name)), name: name, kind: .file,
            usage: SweepUsage(allocated: bytes, logical: bytes), isComplete: true, safety: .safe)
    }
}
