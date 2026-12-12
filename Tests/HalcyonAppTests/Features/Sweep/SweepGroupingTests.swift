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

    @Test @MainActor func precomputedGroupMetadataMatchesPerNodeReference() async throws {
        let owner = SweepOwner(identifier: "com.example.app", name: "Example")
        func item(_ path: String, name: String, safety: SweepSafety = .safe, allocated: Int64) -> SweepNode {
            SweepNode(
                id: .item(URL(fileURLWithPath: path)), name: name, kind: .file,
                usage: SweepUsage(allocated: allocated, logical: allocated), isComplete: true,
                itemCount: 1, children: [], owner: owner, category: .applicationData, safety: safety)
        }
        let rootURL = URL(fileURLWithPath: "/fixture", isDirectory: true)
        let nodes = [
            item("/fixture/a/Report", name: "Report", allocated: 30),
            item("/fixture/b/Report", name: "Report", allocated: 20),
            item("/fixture/c/report", name: "report", allocated: 10),
            item("/fixture/d/Locked", name: "Locked", safety: .protectedReadOnly, allocated: 5)
        ]
        let root = SweepNode(
            id: .item(rootURL), name: "fixture", kind: .folder, usage: nil, children: nodes)
        let result = SweepGrouping.compute(root: root, mode: .category)
        let group = try #require(result.groups.first { $0.category == .applicationData })
        #expect(group.duplicateNames == ["Report"])
        #expect(result.groupIDs == result.groups.map(\.id))

        let scanResult = SweepScanResult(id: UUID(), root: root, coverage: SweepScanCoverage())
        let service = FakeSweepService()
        service.scanEvents = [.finished(scanResult)]
        let model = SweepViewModel()
        await model.start(.startupVolume, service: service).value
        let cached = SweepGroupRowSelectionSummaryCache(group: group, model: model)

        func expectMatchesPerNodeReference() {
            var hasSelectable = false
            var hasSelected = false
            var firstUnavailable: (node: SweepNode, state: SweepViewModel.NodeSelectionState)?
            for node in group.nodes {
                let state = model.selectionState(for: node)
                switch state {
                case .selectable:
                    hasSelectable = true
                case .selected:
                    hasSelected = true
                case .coveredByAncestor, .removed, .limitReached, .unavailable:
                    if firstUnavailable == nil { firstUnavailable = (node, state) }
                }
            }
            #expect(cached.summary.hasSelectable == hasSelectable)
            #expect(cached.summary.hasSelected == hasSelected)
            #expect(cached.summary.firstUnavailable?.node.id == firstUnavailable?.node.id)
            #expect(cached.summary.firstUnavailable?.state == firstUnavailable?.state)
        }

        expectMatchesPerNodeReference()
        let selectable = group.nodes.filter { model.selectionState(for: $0) == .selectable }
        model.setSelected(true, nodes: selectable)
        cached.refresh(group: group, model: model)
        expectMatchesPerNodeReference()
        if let first = selectable.first {
            model.setSelected(false, node: first)
            cached.refresh(group: group, model: model)
            expectMatchesPerNodeReference()
        }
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

    @Test func groupingResultsUseStableIdentifierTieBreaks() throws {
        let ownerIDs = (0..<13).map { index in
            let suffix = index < 10 ? "0\(index)" : "\(index)"
            return "com.example.app-\(suffix)"
        }
        let owners = ownerIDs.map { SweepOwner(identifier: $0, name: "Same name") }

        func item(_ path: String, owner: SweepOwner, allocated: Int64) -> SweepNode {
            SweepNode(
                id: .item(URL(fileURLWithPath: path)), name: "Same name", kind: .file,
                usage: SweepUsage(allocated: allocated, logical: allocated),
                owner: owner, category: .applicationData, safety: .safe)
        }

        var children: [SweepNode] = []
        for (index, owner) in owners.enumerated() {
            if index == 0 {
                children.append(item("/fixture/z", owner: owner, allocated: 5))
                children.append(item("/fixture/a", owner: owner, allocated: 5))
            } else {
                children.append(item("/fixture/\(index)", owner: owner, allocated: 10))
            }
        }
        children.reverse()
        let root = SweepNode(
            id: .item(URL(fileURLWithPath: "/fixture", isDirectory: true)),
            name: "fixture", kind: .folder, usage: nil, children: children)

        let first = SweepGrouping.compute(root: root, mode: .owner)
        let second = SweepGrouping.compute(root: root, mode: .owner)

        #expect(first == second)
        #expect(first.groupIDs == ownerIDs.map { SweepGroup.Key.owner($0) })
        #expect(first.groups[0].nodes.compactMap(\.url).map(\.path) == ["/fixture/a", "/fixture/z"])
        #expect(first.map.items == [.rest] + (0..<11).map { .group(index: $0) })
    }

    @Test func unknownUsageContributesOnlyKnownBytesAndMarksTheGroupAsLowerBound() throws {
        let owner = SweepOwner(identifier: "com.example.unknown", name: "Unknown sizes")
        func item(_ path: String, usage: SweepUsage?) -> SweepNode {
            SweepNode(
                id: .item(URL(fileURLWithPath: path)), name: URL(fileURLWithPath: path).lastPathComponent,
                kind: .file, usage: usage, owner: owner, category: .applicationData, safety: .safe)
        }
        let root = SweepNode(
            id: .item(URL(fileURLWithPath: "/fixture", isDirectory: true)),
            name: "fixture", kind: .folder, usage: nil,
            children: [
                item("/fixture/known-a", usage: SweepUsage(allocated: 12, logical: 12)),
                item("/fixture/unknown", usage: nil),
                item("/fixture/known-b", usage: SweepUsage(allocated: 23, logical: 23)),
            ])

        let group = try #require(SweepGrouping.byOwner(root).first)

        #expect(group.allocated == 35)
        #expect(group.unknownCount == 1)
        #expect(group.isLowerBound)
    }

    @Test @MainActor func olderTreeRevisionCannotReplaceInstalledGrouping() async throws {
        let result = SweepFixtures.result()
        let cache = SweepGroupingCache()
        let oldTask = cache.request(root: result.root, scanID: result.id, revision: 1, mode: .owner)
        await oldTask?.value
        let oldKey = SweepGroupingCache.Key(scanID: result.id, revision: 1, mode: .owner)
        #expect(cache.result(for: oldKey) != nil)

        let newTask = cache.request(root: result.root, scanID: result.id, revision: 2, mode: .owner)
        await newTask?.value
        let newKey = SweepGroupingCache.Key(scanID: result.id, revision: 2, mode: .owner)
        let newResult = try #require(cache.result(for: newKey))

        let staleTask = cache.request(root: result.root, scanID: result.id, revision: 1, mode: .owner)

        #expect(staleTask == nil)
        #expect(cache.currentKey == newKey)
        #expect(cache.currentResult == newResult)
        #expect(cache.result(for: oldKey) == nil)
    }

    @Test @MainActor func cachedGroupingRequestDoesNotStartAnotherComputation() async throws {
        let result = SweepFixtures.result()
        let cache = SweepGroupingCache()
        let key = SweepGroupingCache.Key(scanID: result.id, revision: 1, mode: .category)
        let firstTask = cache.request(root: result.root, scanID: result.id, revision: 1, mode: .category)
        await firstTask?.value
        let cached = try #require(cache.result(for: key))

        let warmTask = cache.request(root: result.root, scanID: result.id, revision: 1, mode: .category)

        #expect(warmTask == nil)
        #expect(cache.result(for: key) == cached)
    }

    @Test @MainActor func mapLayoutCacheRequiresItsGroupingKeyAndNonzeroSize() async throws {
        let cache = SweepGroupingCache()
        let scanID = UUID()
        let key = SweepGroupingCache.Key(scanID: scanID, revision: 1, mode: .owner)
        let otherKey = SweepGroupingCache.Key(scanID: scanID, revision: 2, mode: .owner)
        let size = CGSize(width: 200, height: 100)

        #expect(cache.requestMapLayout(weights: [1, 2], for: key, size: .zero) == nil)
        #expect(cache.mapLayout(for: key, size: .zero) == nil)
        let task = cache.requestMapLayout(weights: [1, 2], for: key, size: size)
        await task?.value

        #expect(cache.mapLayout(for: key, size: size)?.count == 2)
        #expect(cache.mapLayout(for: key, size: CGSize(width: 201, height: 100)) == nil)
        #expect(cache.mapLayout(for: otherKey, size: size) == nil)
    }
}
