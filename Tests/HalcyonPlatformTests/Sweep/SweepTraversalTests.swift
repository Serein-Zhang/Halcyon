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
        let entry = try fixture.walk(path: path, applications: applications)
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

    @Test func parallelScanPreservesHardLinkOwnershipRankingAndActionDigest() throws {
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
        let scanned = try fixture.walk(path: path)
        let manifest = try SweepManifest()
        let verified = try fixture.walk(path: path, manifest: manifest)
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

    @Test func directoryDigestUsesNameBytesRatherThanEnumerationOrder() throws {
        let fixture = try SweepTraversalFixture()
        let files = ["é", "a", "Z"].map { fixture.root.appendingPathComponent($0) }
        let identities = try files.enumerated().map { index, file -> SweepIdentity in
            try Data(repeating: UInt8(index), count: index + 1).write(to: file)
            var info = stat()
            try #require(lstat(file.path, &info) == 0)
            return SweepIdentity(info)
        }
        var forward = SweepTreeDigest.Leaves()
        var reverse = SweepTreeDigest.Leaves()
        for position in files.indices {
            let name = files[position].lastPathComponent
            name.withCString { forward.append($0, length: name.utf8.count, identity: identities[position]) }
        }
        for position in files.indices.reversed() {
            let name = files[position].lastPathComponent
            name.withCString { reverse.append($0, length: name.utf8.count, identity: identities[position]) }
        }
        var empty: [SweepTreeDigest.Child] = []
        let leafHash = forward.finalize()
        #expect(leafHash == reverse.finalize())
        let first = Array("left".utf8CString)
        let second = Array("right".utf8CString)
        let subtree = SweepTreeDigest.directory(leafHash, children: &empty)
        let left = SweepTreeDigest.Child(name: first, metadata: SweepTreeDigest.directoryMetadata(
            name: first, identity: identities[0]), digest: subtree)
        let right = SweepTreeDigest.Child(name: second, metadata: SweepTreeDigest.directoryMetadata(
            name: second, identity: identities[1]), digest: subtree)
        var a = [left, right]
        var b = [right, left]
        #expect(SweepTreeDigest.directory(leafHash, children: &a) == SweepTreeDigest.directory(leafHash, children: &b))
    }

    @Test func verificationCancellationKeepsTheBorrowedRootUsable() async throws {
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
            })
            #expect(throws: CancellationError.self) {
                _ = try cancelled.directory(fd, identity: identity, path: path, depth: 0, visible: true)
            }
            #expect(updates.count == 1)
            let resumed = try SweepWalker(scanner: scanner, device: identity.device, accountSizes: true,
                                          checkCancellation: {}).directory(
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
        path: String, manifest: SweepManifest? = nil,
        applications: SweepRunningApplications = .init(paths: [])
    ) throws -> Entry {
        let fd = open(root.path, sweepAbsoluteDirectoryFlags)
        guard fd >= 0 else { throw sweepErrno(errno) }
        defer { close(fd) }
        let identity = try SweepIdentity.read(fd)
        if let manifest {
            return try SweepWalker(scanner: SweepScanner(applications: applications), device: identity.device,
                                   accountSizes: true, manifest: manifest, digestVersion: .directoryV1).directory(
                fd, identity: identity, path: path, depth: 0, visible: false)
        }
        var physical = try SweepTraversalVolume.read(fd)
        let kernel = SweepScanKernel(
            applications: applications, workerCount: 15,
            bulkDevice: SweepTraversalIO.isLocalAPFS(&physical) ? Int32(identity.device) : nil,
            device: Int32(identity.device), volume: SweepTraversalVolume(physical),
            rootFD: fd, rootPath: path, rootIdentity: identity, readOnly: false, indexReader: nil,
            collectShards: false, digestRoot: true, directoryOpened: nil, physicalRootPath: root.path)
        return try kernel.walk(name: root.lastPathComponent, ancestorRestricted: false, checking: {}).root
    }
}
