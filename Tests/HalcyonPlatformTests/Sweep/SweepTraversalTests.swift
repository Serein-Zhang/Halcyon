import Darwin
import Foundation
import Testing
@testable import HalcyonPlatform

@Suite struct SweepTraversalTests {
    @Test func hiddenProtectionReachesTheVisibleDirectory() throws {
        let fixture = try SweepTraversalFixture()
        let deep = "first/second/third"
        try fixture.write("reserved/\(deep)/.TrAsHeS", size: 1)
        let fifo = try fixture.url("special/\(deep)/pipe")
        let status = mkfifo(fifo.path, 0o600)
        try #require(status == 0)
        let activeApp = try fixture.url("running/\(deep)/Active.app/Contents/piece")
        try Data([1]).write(to: activeApp)
        try fixture.write("ordinary/\(deep)/.config", size: 1)
        let applications = SweepRunningApplications(
            paths: [activeApp.deletingLastPathComponent().deletingLastPathComponent().path], includeDataOwners: false)
        let path = "/Users/Fixture/Documents"
        let entry = try fixture.walk(path: path, traversal: .inventory(.prefetchedBulk), applications: applications)
        var candidates: [URL: SweepCandidate] = [:]
        let root = entry.makeNode(path: path, isScopeRoot: true, index: &candidates)

        let reserved = try #require(root.children.first { $0.name == "reserved" })
        let special = try #require(root.children.first { $0.name == "special" })
        let running = try #require(root.children.first { $0.name == "running" })
        let ordinary = try #require(root.children.first { $0.name == "ordinary" })
        #expect(root.isComplete)
        #expect(!reserved.canClean)
        #expect(!special.canClean)
        #expect(!running.canClean && running.protectionReason == .runningApplication)
        #expect(ordinary.canClean)
        #expect(Set(candidates.values.map(\.url.path)).isDisjoint(with: [reserved.url, special.url, running.url].compactMap { $0?.path }))
        #expect(candidates[try #require(ordinary.url)]?.digest != nil)
    }

    @Test func prefetchPreservesHardLinkOwnershipRankingAndActionDigest() throws {
        let fixture = try SweepTraversalFixture()
        let owner = try fixture.write("links/alpha/shared", size: 8192)
        let peers = ["bravo", "charlie", "delta", "echo"]
        for peer in peers {
            let link = try fixture.url("links/\(peer)/shared")
            try FileManager.default.linkItem(at: owner, to: link)
        }
        let directory = fixture.root.appendingPathComponent("links", isDirectory: true)
        let linksFD = open(directory.path, sweepAbsoluteDirectoryFlags)
        try #require(linksFD >= 0)
        defer { close(linksFD) }
        var volume = try SweepTraversalVolume.read(linksFD)
        let listing = try SweepDirectoryListing(borrowing: linksFD, useBulk: SweepTraversalIO.isLocalAPFS(&volume))
        let first = try #require(try listing.next { name, _, _, _ in String(cString: name) })
        let sharedIdentity = try "shared".withCString { filename -> SweepIdentity in
            let firstFD = openat(linksFD, first, sweepDirectoryFlags)
            guard firstFD >= 0 else { throw sweepErrno(errno) }
            defer { close(firstFD) }
            return try SweepIdentity.read(firstFD, filename)
        }
        for i in 0..<24 {
            try fixture.write("ranking/\(i)", size: 4096 * (i + 1))
        }

        let path = "/Users/Fixture/Documents"
        let scanned = try fixture.walk(path: path, traversal: .inventory(.prefetchedBulk))
        let manifest = try SweepManifest()
        let verified = try fixture.walk(path: path, traversal: .verification, manifest: manifest)
        let links = try #require(scanned.children.first { $0.name == "links" })
        let ranking = try #require(scanned.children.first { $0.name == "ranking" })
        #expect(links.usage?.logical == 8192)
        #expect(links.children.count == 5)
        for peer in links.children {
            let shared = try #require(peer.children.first { $0.name == "shared" })
            #expect(shared.usage == (peer.name == first ? sharedIdentity.usage : .zero))
        }
        #expect(ranking.children.map(\.name) == (4..<24).reversed().map(String.init))
        #expect(ranking.otherItems == 4)
        #expect(scanned.complete && verified.complete)
        #expect(scanned.usage == verified.usage && scanned.items == verified.items)
        #expect(scanned.digest != nil && scanned.digest == verified.digest)
    }

    @Test func cancellationDiscardsSpeculationAndKeepsTheBorrowedRootUsable() async throws {
        let fixture = try SweepTraversalFixture()
        for branch in 0..<4 {
            for leaf in 0..<144 {
                try fixture.write("branch-\(branch)/part-\(leaf)", size: 1)
            }
        }
        let url = fixture.root
        let firstProgress = try await Task.detached { () throws -> SweepScanProgress in
            let fd = open(url.path, sweepAbsoluteDirectoryFlags)
            try #require(fd >= 0)
            defer { close(fd) }
            let identity = try SweepIdentity.read(fd)
            let scanner = SweepScanner(runningBundlePaths: [])
            var updates: [SweepScanProgress] = []
            let path = "/Users/Fixture/Documents"
            let cancelled = SweepWalker(scanner: scanner, device: identity.device, accountSizes: true, progress: { update in
                updates.append(update)
                withUnsafeCurrentTask { $0?.cancel() }
            }, traversal: .inventory(.prefetchedBulk))
            #expect(throws: CancellationError.self) {
                _ = try cancelled.directory(fd, identity: identity, path: path, depth: 0, visible: true)
            }
            #expect(updates.count == 1)
            let resumed = try SweepWalker(scanner: scanner, device: identity.device, accountSizes: true,
                                          traversal: .inventory(.prefetchedBulk), checkCancellation: {}).directory(
                fd, identity: identity, path: path, depth: 0, visible: true)
            #expect(resumed.complete)
            #expect(resumed.items == 581)
            #expect(resumed.usage?.logical == 576)
            return try #require(updates.first)
        }.value
        #expect(firstProgress.items >= 128 && firstProgress.items < 581)
        let partial = try #require(firstProgress.partialRoot)
        #expect(!partial.canClean && !partial.isComplete)
    }
}

private final class SweepTraversalFixture {
    let root: URL

    init() throws {
        let proposed = FileManager.default.temporaryDirectory
            .appendingPathComponent("halcyon-sweep-walk-\(UUID())", isDirectory: true)
        try FileManager.default.createDirectory(at: proposed, withIntermediateDirectories: false)
        guard let physical = realpath(proposed.path, nil) else {
            let error = sweepErrno(errno)
            try? FileManager.default.removeItem(at: proposed)
            throw error
        }
        defer { free(physical) }
        root = URL(fileURLWithPath: String(cString: physical), isDirectory: true)
    }

    deinit { try? FileManager.default.removeItem(at: root) }

    func url(_ relative: String) throws -> URL {
        let url = root.appendingPathComponent(relative)
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        return url
    }

    @discardableResult
    func write(_ relative: String, size: Int) throws -> URL {
        let url = try url(relative)
        try Data(repeating: 1, count: size).write(to: url)
        return url
    }

    func walk(
        path: String, traversal: SweepWalker.Traversal, manifest: SweepManifest? = nil,
        applications: SweepRunningApplications = .init(paths: [])
    ) throws -> Entry {
        let fd = open(root.path, sweepAbsoluteDirectoryFlags)
        guard fd >= 0 else { throw sweepErrno(errno) }
        defer { close(fd) }
        let identity = try SweepIdentity.read(fd)
        return try SweepWalker(scanner: SweepScanner(applications: applications), device: identity.device,
                               accountSizes: true, manifest: manifest, traversal: traversal).directory(
            fd, identity: identity, path: path, depth: 0, visible: manifest == nil)
    }
}
