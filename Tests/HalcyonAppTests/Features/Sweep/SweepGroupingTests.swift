import Testing

@testable import HalcyonCore
@testable import HalcyonPlatform
@testable import HalcyonApp

@Suite struct SweepGroupingTests {
    @Test func ownerGroupsUseLargestOwnedNodesAndIgnoreAggregateDescendants() {
        let root = SweepFixtures.result().root
        let groups = SweepGrouping.byOwner(root)
        let xcode = groups.first { $0.owner?.identifier == "com.apple.dt.Xcode" }
        #expect(xcode?.nodes.count == 1)
        #expect(xcode?.nodes.first?.name == "DerivedData")
        #expect(xcode?.allocated == 18_400_000_000)
        #expect(groups.allSatisfy { !$0.nodes.contains(where: { if case .aggregate = $0.id { true } else { false } }) })
    }

    @Test func categoryGroupingExcludesOtherAndUnknownIsLowerBound() {
        let groups = SweepGrouping.byCategory(SweepFixtures.result().root)
        #expect(groups.allSatisfy { $0.category != .other })
        #expect(groups.first { $0.category == .developerArtifact }?.allocated == 18_400_000_000)
        #expect(groups.contains { $0.unknownCount > 0 && $0.isLowerBound })
    }

    @Test func categoryBreakdownCountsOnlyImmediateChildren() throws {
        let root = SweepFixtures.result().root
        let library = try #require(SweepFixtures.node("Users/serein/Library", in: root))
        let breakdown = SweepGrouping.categoryBreakdown(of: library)
        #expect(breakdown.first?.category == .applicationData)
        #expect(breakdown.first?.allocated == 31_900_000_000)
        #expect(!breakdown.contains { $0.category == .other })
    }

    @Test @MainActor func fastReturnToOwnerDoesNotPublishCancelledCategory() async throws {
        let result = SweepFixtures.result()
        let cache = SweepGroupingCache()
        let first = cache.request(root: result.root, scanID: result.id, revision: 1, mode: .owner)
        let middle = cache.request(root: result.root, scanID: result.id, revision: 1, mode: .category)
        let last = cache.request(root: result.root, scanID: result.id, revision: 1, mode: .owner)
        await first?.value
        await middle?.value
        await last?.value

        let key = SweepGroupingCache.Key(scanID: result.id, revision: 1, mode: .owner)
        let owners = try #require(cache.result(for: key))
        #expect(owners.groups.contains { $0.owner?.identifier == "com.apple.dt.Xcode" })
        #expect(cache.result(for: .init(scanID: result.id, revision: 1, mode: .category)) == nil)

        cache.invalidate()
        #expect(cache.result(for: key) == nil)
    }
}
