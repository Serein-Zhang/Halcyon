import Darwin
import Foundation
import Testing

@testable import HalcyonPlatform

@Suite struct SweepParallelParityTests {
    @Test func bulkAndPrefetchedBulkPreserveVisibleInventoryAndCandidates() throws {
        let fixture = try SweepParallelParityFixture()
        try fixture.write("alpha/owner.bin", size: 8192)
        try fixture.write("alpha/nested/inner.bin", size: 4096)
        try fixture.write("gamma/target/payload.bin", size: 1024)
        try fixture.write("tie-a", size: 512)
        try fixture.write("tie-b", size: 512)
        try fixture.hardLink("alpha/owner.bin", to: "beta/shared.bin")

        let fileLinkTarget = "../alpha/owner.bin"
        let directoryLinkTarget = "../gamma/target"
        try fixture.symbolicLink("beta/file-link", destination: fileLinkTarget)
        try fixture.symbolicLink("beta/directory-link", destination: directoryLinkTarget)

        let bulk = try fixture.scan(traversal: .inventory(.bulk))
        let prefetched = try fixture.scan(traversal: .inventory(.prefetchedBulk))
        try expectParity(bulk, prefetched)
        expectSortedChildren(in: bulk.root)
        expectSortedChildren(in: prefetched.root)

        #expect(bulk.root.itemCount == 14)
        #expect(bulk.root.usage?.logical == Int64(8192 + 4096 + 1024 + 512 + 512
                                                  + fileLinkTarget.utf8.count + directoryLinkTarget.utf8.count))
        #expect(Set(bulk.root.children.filter { kindName($0.kind) != "aggregate" }.map(\.name))
                == ["alpha", "beta", "gamma", "tie-a", "tie-b"])

        let alpha = try #require(child("alpha", of: bulk.root))
        let nested = try #require(child("nested", of: alpha))
        let beta = try #require(child("beta", of: bulk.root))
        let gamma = try #require(child("gamma", of: bulk.root))
        let target = try #require(child("target", of: gamma))
        #expect(kindName(alpha.kind) == "folder")
        #expect(alpha.itemCount == 4)
        #expect(nested.itemCount == 2)
        #expect(beta.itemCount == 4)
        #expect(gamma.itemCount == 3)
        #expect(target.itemCount == 2)
        #expect(Set(beta.children.map(\.name)) == ["directory-link", "file-link", "shared.bin"])

        let fileLink = try #require(child("file-link", of: beta))
        let directoryLink = try #require(child("directory-link", of: beta))
        #expect(kindName(fileLink.kind) == "symbolicLink")
        #expect(kindName(directoryLink.kind) == "symbolicLink")
        #expect(fileLink.children.isEmpty && directoryLink.children.isEmpty)
        #expect(fileLink.usage?.logical == Int64(fileLinkTarget.utf8.count))
        #expect(directoryLink.usage?.logical == Int64(directoryLinkTarget.utf8.count))

        let owner = try candidate(relativePath: "alpha/owner.bin", in: bulk)
        let hardLink = try candidate(relativePath: "beta/shared.bin", in: bulk)
        #expect(Set([owner.usage.logical, hardLink.usage.logical]) == Set([Int64(0), Int64(8192)]))
        #expect(owner.usage.logical + hardLink.usage.logical == 8192)
        #expect(bulk.candidates.values.contains { $0.digest != nil })
    }

    @Test func exhaustedLinkQuotaStillKeepsOriginalOwnershipAndCandidates() throws {
        let fixture = try SweepParallelParityFixture()
        try fixture.write("alpha/source", size: 8192)
        for index in 0..<6 {
            if index > 0 { try fixture.hardLink("alpha/source", to: "alpha/peer-\(index)") }
            try fixture.hardLink("alpha/source", to: "beta/peer-\(index)")
        }
        let bulk = try fixture.scan(traversal: .inventory(.bulk))
        let parallel = try fixture.scan(traversal: .inventory(.prefetchedBulk), linkQuota: .init(limit: 1))
        try expectParity(bulk, parallel)
        #expect(parallel.root.itemCount == 15)
        #expect(parallel.root.usage?.logical == 8192)
    }

    @Test func bulkAndPrefetchedBulkPreserveCountsForTwentyThousandEntries() throws {
        let fixture = try SweepParallelParityFixture()
        let names = try fixture.createEmptyFiles(count: 20_000)

        let bulk = try fixture.scan(traversal: .inventory(.bulk))
        let prefetched = try fixture.scan(traversal: .inventory(.prefetchedBulk))
        try expectParity(bulk, prefetched)

        #expect(bulk.root.itemCount == names.count + 1)
        #expect(bulk.root.usage?.logical == 0)
        let bulkFiles = bulk.root.children.filter { kindName($0.kind) == "file" }
        let prefetchedFiles = prefetched.root.children.filter { kindName($0.kind) == "file" }
        #expect(!bulkFiles.isEmpty)
        #expect(bulkFiles.map(\.name) == prefetchedFiles.map(\.name))
        #expect(bulkFiles.map(\.name) == Array(names.sorted().prefix(bulkFiles.count)))
        #expect(bulkFiles.allSatisfy { $0.itemCount == 1 && $0.usage?.logical == 0 })

        let aggregate = try #require(bulk.root.children.first { kindName($0.kind) == "aggregate" })
        #expect(aggregate.itemCount == names.count - bulkFiles.count)
        #expect(aggregate.usage == .zero)
        #expect(bulk.root.children.last.map { kindName($0.kind) == "aggregate" } == true)
    }

    @Test func bulkAndPrefetchedBulkStopAtTheDepthNinetySixBoundary() throws {
        let fixture = try SweepParallelParityFixture()
        try fixture.createDepthBoundary(depth: 96)

        let bulk = try fixture.scan(traversal: .inventory(.bulk))
        let prefetched = try fixture.scan(traversal: .inventory(.prefetchedBulk))
        try expectParity(bulk, prefetched)

        #expect(bulk.root.itemCount == 97)
        #expect(!bulk.root.isComplete)
        #expect(bulk.root.usage?.logical == 0)
        #expect(bulk.coverage.otherUnreadable == 1)
        #expect(bulk.coverage.unreadableExamples.count == 1)
    }
}

private struct SweepParallelParityResult {
    let root: SweepNode
    let candidates: [URL: SweepCandidate]
    let coverage: SweepScanCoverage
}

private struct SweepNodeSummary: Equatable {
    let id: String
    let name: String
    let kind: String
    let usage: SweepUsage?
    let isComplete: Bool
    let itemCount: Int
    let children: [SweepNodeSummary]

    init(_ node: SweepNode) {
        switch node.id {
        case .item(let url): id = "item:\(url.path)"
        case .aggregate(let parent): id = "aggregate:\(parent.path)"
        }
        name = node.name
        kind = kindName(node.kind)
        usage = node.usage
        isComplete = node.isComplete
        itemCount = node.itemCount
        children = node.children.map(SweepNodeSummary.init)
    }
}

private final class SweepParallelParityFixture {
    static let scanPath = "/Users/Fixture/Documents"

    let root: URL

    init() throws {
        let proposed = FileManager.default.temporaryDirectory
            .appendingPathComponent("halcyon-sweep-parity-\(UUID())", isDirectory: true)
        try FileManager.default.createDirectory(at: proposed, withIntermediateDirectories: false,
                                                attributes: [.posixPermissions: 0o700])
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

    func hardLink(_ source: String, to destination: String) throws {
        let sourceURL = root.appendingPathComponent(source)
        let destinationURL = try url(destination)
        try FileManager.default.linkItem(at: sourceURL, to: destinationURL)
    }

    func symbolicLink(_ relative: String, destination: String) throws {
        let linkURL = try url(relative)
        try FileManager.default.createSymbolicLink(atPath: linkURL.path, withDestinationPath: destination)
    }

    func createEmptyFiles(count: Int) throws -> [String] {
        let fd = open(root.path, sweepAbsoluteDirectoryFlags)
        guard fd >= 0 else { throw sweepErrno(errno) }
        defer { _ = close(fd) }

        var names: [String] = []
        names.reserveCapacity(count)
        for index in 0..<count {
            let name = "item-\(index)"
            let file = name.withCString {
                openat(fd, $0, O_CREAT | O_EXCL | O_WRONLY | O_CLOEXEC, mode_t(0o600))
            }
            guard file >= 0 else { throw sweepErrno(errno) }
            _ = close(file)
            names.append(name)
        }
        return names
    }

    func createDepthBoundary(depth: Int) throws {
        var directory = root
        for _ in 0..<depth {
            directory.appendPathComponent("d", isDirectory: true)
            try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: false)
        }
        try Data([1]).write(to: directory.appendingPathComponent("beyond-limit"))
    }

    func scan(traversal: SweepWalker.Traversal, linkQuota: SweepLinkQuota = .shared) throws -> SweepParallelParityResult {
        let fd = open(root.path, sweepAbsoluteDirectoryFlags)
        guard fd >= 0 else { throw sweepErrno(errno) }
        defer { _ = close(fd) }
        let identity = try SweepIdentity.read(fd)
        let scanner = SweepScanner(applications: SweepRunningApplications(paths: []))
        let walker = SweepWalker(scanner: scanner, device: identity.device, accountSizes: true,
                                 traversal: traversal, linkQuota: linkQuota)
        let entry = try walker.directory(fd, identity: identity, path: Self.scanPath, depth: 0, visible: true)
        var candidates: [URL: SweepCandidate] = [:]
        let root = entry.makeNode(path: Self.scanPath, isScopeRoot: true, index: &candidates)
        return SweepParallelParityResult(root: root, candidates: candidates, coverage: walker.coverage)
    }
}

private func expectParity(_ bulk: SweepParallelParityResult, _ prefetched: SweepParallelParityResult) throws {
    #expect(SweepNodeSummary(bulk.root) == SweepNodeSummary(prefetched.root))
    #expect(bulk.coverage == prefetched.coverage)
    #expect(Set(bulk.candidates.keys) == Set(prefetched.candidates.keys))

    for (url, bulkCandidate) in bulk.candidates {
        let prefetchedCandidate = try #require(prefetched.candidates[url])
        #expect(bulkCandidate.usage == prefetchedCandidate.usage)
        #expect(bulkCandidate.digest == prefetchedCandidate.digest)
        #expect(bulkCandidate.isTrashOnly == prefetchedCandidate.isTrashOnly)
    }
}

private func expectSortedChildren(in node: SweepNode) {
    let displayed = node.children.filter { kindName($0.kind) != "aggregate" }
    for (left, right) in zip(displayed, displayed.dropFirst()) {
        let leftSize = left.usage?.allocated ?? -1
        let rightSize = right.usage?.allocated ?? -1
        #expect(leftSize > rightSize || (leftSize == rightSize && left.name < right.name))
    }

    let aggregates = node.children.filter { kindName($0.kind) == "aggregate" }
    #expect(aggregates.count <= 1)
    if let aggregate = aggregates.first {
        #expect(node.children.last.map { $0.id == aggregate.id } == true)
    }
    for child in node.children { expectSortedChildren(in: child) }
}

private func child(_ name: String, of parent: SweepNode) -> SweepNode? {
    parent.children.first { $0.name == name && kindName($0.kind) != "aggregate" }
}

private func candidate(relativePath: String, in result: SweepParallelParityResult) throws -> SweepCandidate {
    let path = SweepParallelParityFixture.scanPath + "/" + relativePath
    return try #require(result.candidates.first { $0.key.path == path }?.value)
}

private func kindName(_ kind: SweepNode.Kind) -> String {
    switch kind {
    case .folder: return "folder"
    case .file: return "file"
    case .symbolicLink: return "symbolicLink"
    case .package: return "package"
    case .aggregate: return "aggregate"
    case .unavailable: return "unavailable"
    }
}
