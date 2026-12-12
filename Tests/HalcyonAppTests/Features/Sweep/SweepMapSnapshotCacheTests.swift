import Foundation
import Testing

@testable import HalcyonCore
@testable import HalcyonPlatform
@testable import HalcyonApp

@Suite struct SweepMapSnapshotCacheTests {
    @Test func resultSnapshotsUseLRUAndHitsRefreshRecency() {
        let root = SweepFixtures.result().root
        let first = makeSnapshot(root: root, size: CGSize(width: 400, height: 300), source: .result(1))
        let second = makeSnapshot(root: root, size: CGSize(width: 401, height: 300), source: .result(1))
        let third = makeSnapshot(root: root, size: CGSize(width: 402, height: 300), source: .result(1))
        var cache = SweepMapSnapshotCache(capacity: 2)

        cache.insert(first)
        cache.insert(second)
        #expect(cache.snapshot(for: first.key) == first)
        cache.insert(third)

        #expect(cache.snapshot(for: first.key) == first)
        #expect(cache.snapshot(for: second.key) == nil)
    }

    @Test func previewAndStandaloneSnapshotsAreNotCached() {
        let root = SweepFixtures.result().root
        let preview = makeSnapshot(root: root, source: .preview(3))
        let standalone = makeSnapshot(root: root, source: .standalone)
        var cache = SweepMapSnapshotCache()

        cache.insert(preview)
        cache.insert(standalone)

        #expect(cache.snapshot(for: preview.key) == nil)
        #expect(cache.snapshot(for: standalone.key) == nil)
    }

    @Test func orderingAcceptsExactKeysAndMonotonicPreviewBuilds() {
        let root = SweepFixtures.result().root
        let current = makeSnapshot(root: root, source: .preview(5)).key
        let installed = makeSnapshot(root: root, source: .preview(3)).key
        let intermediate = makeSnapshot(root: root, source: .preview(4)).key
        let exactResult = makeSnapshot(root: root, source: .result(5)).key

        #expect(SweepMapSnapshotOrdering.accepts(current, installed: installed, current: current))
        #expect(SweepMapSnapshotOrdering.accepts(intermediate, installed: installed, current: current))
        #expect(SweepMapSnapshotOrdering.accepts(exactResult, installed: nil, current: exactResult))
    }

    @Test func orderingRejectsOlderInstalledAndFuturePreviewBuilds() {
        let root = SweepFixtures.result().root
        let current = makeSnapshot(root: root, source: .preview(5)).key
        let installed = makeSnapshot(root: root, source: .preview(4)).key
        let older = makeSnapshot(root: root, source: .preview(3)).key
        let future = makeSnapshot(root: root, source: .preview(6)).key

        #expect(!SweepMapSnapshotOrdering.accepts(older, installed: installed, current: current))
        #expect(!SweepMapSnapshotOrdering.accepts(future, installed: nil, current: current))
    }

    @Test func orderingRejectsPreviewBuildsAcrossRootLevelPathSizeAndSource() throws {
        let root = SweepFixtures.result().root
        let users = try #require(SweepFixtures.node("Users/serein", in: root))
        let library = try #require(SweepFixtures.node("Users/serein/Library", in: root))
        let current = makeSnapshot(
            root: root, level: library, path: [users], size: CGSize(width: 400, height: 300),
            source: .preview(5)).key

        let otherRoot = SweepFixtures.emptyFolderResult().root
        let differentRoot = makeSnapshot(root: otherRoot, source: .preview(4)).key
        let differentLevel = makeSnapshot(root: root, level: users, source: .preview(4)).key
        let differentPath = makeSnapshot(root: root, level: library, source: .preview(4)).key
        let differentSize = makeSnapshot(
            root: root, level: library, path: [users], size: CGSize(width: 401, height: 300),
            source: .preview(4)).key
        let differentSource = makeSnapshot(
            root: root, level: library, path: [users], source: .result(4)).key

        #expect(!SweepMapSnapshotOrdering.accepts(differentRoot, installed: nil, current: current))
        #expect(!SweepMapSnapshotOrdering.accepts(differentLevel, installed: nil, current: current))
        #expect(!SweepMapSnapshotOrdering.accepts(differentPath, installed: nil, current: current))
        #expect(!SweepMapSnapshotOrdering.accepts(differentSize, installed: nil, current: current))
        #expect(!SweepMapSnapshotOrdering.accepts(differentSource, installed: nil, current: current))
    }

    @Test func orderingRejectsNonExactResultBuilds() {
        let root = SweepFixtures.result().root
        let current = makeSnapshot(root: root, source: .result(5)).key
        let olderResult = makeSnapshot(root: root, source: .result(4)).key

        #expect(!SweepMapSnapshotOrdering.accepts(olderResult, installed: nil, current: current))
    }

    private func makeSnapshot(
        root: SweepNode,
        level: SweepNode? = nil,
        path: [SweepNode] = [],
        size: CGSize = CGSize(width: 400, height: 300),
        source: SweepMapSnapshot.Source = .result(1)
    ) -> SweepMapSnapshot {
        SweepMapSnapshot.make(
            root: root, level: level ?? root, size: size, path: path, source: source)
    }
}
