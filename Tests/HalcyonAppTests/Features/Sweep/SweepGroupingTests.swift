import Foundation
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

    @Test func locationHintsAndGroupingDeduplicateByURLWithoutCollapsingNames() throws {
        let systemURL = URL(fileURLWithPath: "/Library/Application Support", isDirectory: true)
        let userURL = FileManager.default.homeDirectoryForCurrentUser
            .appendingPathComponent("Library/Application Support", isDirectory: true)
        let owner = SweepOwner(identifier: "com.example.app", name: "Example")
        func support(_ url: URL, allocated: Int64) -> SweepNode {
            SweepNode(
                id: .item(url), name: "Application Support", kind: .folder,
                usage: SweepUsage(allocated: allocated, logical: allocated),
                owner: owner, category: .applicationData, safety: .safe)
        }
        let system = support(systemURL, allocated: 20)
        let user = support(userURL, allocated: 10)
        let duplicateUserURL = support(userURL, allocated: 5)
        let rootURL = URL(fileURLWithPath: "/fixture", isDirectory: true)
        let root = SweepNode(
            id: .item(rootURL), name: "fixture", kind: .folder, usage: nil,
            children: [system, user, duplicateUserURL])

        #expect(system.locationHint == "/Library")
        #expect(user.locationHint == "~/Library")
        #expect(system.locationScopeLabel == "所有用户")
        #expect(user.locationScopeLabel == "用户级")
        let systemLibrary = support(URL(fileURLWithPath: "/System/Library", isDirectory: true), allocated: 1)
        #expect(systemLibrary.locationHint == "/System")
        #expect(systemLibrary.locationScopeLabel == "系统")
        let firmlink = support(
            URL(fileURLWithPath: "/System/Volumes/Data/Library/Application Support", isDirectory: true),
            allocated: 1)
        #expect(firmlink.locationHint == "/Library")
        let aggregate = SweepNode(
            id: .aggregate(parent: systemURL), name: "", kind: .aggregate, usage: nil)
        #expect(aggregate.locationHint == nil)


        let expectedURLs: Set<URL> = [systemURL.standardizedFileURL, userURL.standardizedFileURL]
        let category = try #require(SweepGrouping.byCategory(root).first { $0.category == .applicationData })
        #expect(category.nodes.count == 2)
        #expect(Set(category.nodes.compactMap(\.url).map(\.standardizedFileURL)) == expectedURLs)

        let application = try #require(SweepGrouping.byOwner(root).first { $0.owner?.identifier == owner.identifier })
        #expect(application.nodes.count == 2)
        #expect(Set(application.nodes.compactMap(\.url).map(\.standardizedFileURL)) == expectedURLs)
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
