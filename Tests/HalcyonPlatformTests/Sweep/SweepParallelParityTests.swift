import Darwin
import Foundation
import Testing
@testable import HalcyonPlatform

@Suite struct SweepParallelParityTests {
    @Test func oneAndFifteenWorkersPreserveVisibleInventoryAndCandidates() throws {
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

        let serial = try fixture.scan(workerCount: 1)
        let parallel = try fixture.scan(workerCount: 15)
        try expectParity(serial, parallel)
        expectSortedChildren(in: serial.root)
        expectSortedChildren(in: parallel.root)

        #expect(serial.root.itemCount == 14)
        #expect(serial.root.usage?.logical == Int64(8192 + 4096 + 1024 + 512 + 512
                                                  + fileLinkTarget.utf8.count + directoryLinkTarget.utf8.count))
        #expect(Set(serial.root.children.filter { kindName($0.kind) != "aggregate" }.map(\.name))
                == ["alpha", "beta", "gamma", "tie-a", "tie-b"])

        let alpha = try #require(child("alpha", of: serial.root))
        let nested = try #require(child("nested", of: alpha))
        let beta = try #require(child("beta", of: serial.root))
        let gamma = try #require(child("gamma", of: serial.root))
        let target = try #require(child("target", of: gamma))
        #expect(kindName(alpha.kind) == "folder")
        #expect(alpha.itemCount == 4)
        #expect(nested.itemCount == 2)
        #expect(beta.itemCount == 4)
        #expect(gamma.itemCount == 3)
        #expect(target.itemCount == 2)
        #expect(Set(beta.children.map(\.name)) == ["directory-link", "file-link", "shared.bin"])

        let owner = try fixture.candidate(relativePath: "alpha/owner.bin", in: serial)
        let hardLink = try fixture.candidate(relativePath: "beta/shared.bin", in: serial)
        #expect(Set([owner.usage.logical, hardLink.usage.logical]) == Set([Int64(0), Int64(8192)]))
        #expect(owner.usage.logical + hardLink.usage.logical == 8192)
        #expect(serial.candidates.values.contains { $0.digest != nil })
    }

    @Test func multiBranchHardLinksKeepSingleStableOwnership() throws {
        let fixture = try SweepParallelParityFixture()
        let branches = ["alpha", "beta", "gamma", "delta", "epsilon"]
        let source = "alpha/owner.bin"
        let size = 8192
        try fixture.write(source, size: size)
        for branch in branches {
            for alias in 0..<8 {
                try fixture.hardLink(source, to: "\(branch)/link-\(alias).bin")
            }
        }

        let serial = try fixture.scan(workerCount: 1)
        let parallel = try fixture.scan(workerCount: 15)
        try expectParity(serial, parallel)

        let aliases = try branches.flatMap { branch in
            try (0..<8).map { alias in
                try fixture.candidate(relativePath: "\(branch)/link-\(alias).bin", in: parallel)
            }
        }
        let owner = try fixture.candidate(relativePath: "alpha/owner.bin", in: parallel)
        let hardLinks = [owner] + aliases
        #expect(parallel.root.itemCount == 1 + branches.count + 1 + branches.count * 8)
        #expect(parallel.root.usage?.logical == Int64(size))
        #expect(hardLinks.reduce(Int64(0)) { $0 + $1.usage.logical } == Int64(size))
        #expect(hardLinks.filter { $0.usage.logical > 0 }.count == 1)
    }

    @Test func spillingDistinctInodesPreservesCountsAndHardLinkOwnership() throws {
        let fixture = try SweepParallelParityFixture()
        for index in 0..<8 {
            let original = "alpha/original-\(index)"
            try fixture.write(original, size: 4096 + index)
            try fixture.hardLink(original, to: "alpha/child/alias-\(index)")
            try fixture.hardLink(original, to: "bravo/nested/deep/alias-\(index)")
            try fixture.hardLink(original, to: "gamma/alias-\(index)")
        }
        let memory = try fixture.scan(workerCount: 1)
        try expectParity(memory, fixture.scan(workerCount: 1, hardLinkLimit: 1))
        try expectParity(memory, fixture.scan(workerCount: 15, hardLinkLimit: 1))
        #expect(memory.root.usage?.logical == (0..<8).reduce(Int64(0)) { $0 + 4096 + Int64($1) })
    }

    @Test func oneAndFifteenWorkersPreserveCountsForTwentyThousandEntries() throws {
        let fixture = try SweepParallelParityFixture()
        let names = try fixture.createEmptyFiles(count: 20_000)

        let serial = try fixture.scan(workerCount: 1)
        let parallel = try fixture.scan(workerCount: 15)
        try expectParity(serial, parallel)

        #expect(serial.root.itemCount == names.count + 1)
        #expect(serial.root.usage?.logical == 0)
        let serialFiles = serial.root.children.filter { kindName($0.kind) == "file" }
        let parallelFiles = parallel.root.children.filter { kindName($0.kind) == "file" }
        #expect(!serialFiles.isEmpty)
        #expect(serialFiles.map(\.name) == parallelFiles.map(\.name))
        #expect(serialFiles.map(\.name) == Array(names.sorted().prefix(serialFiles.count)))
        #expect(serialFiles.allSatisfy { $0.itemCount == 1 && $0.usage?.logical == 0 })

        let aggregate = try #require(serial.root.children.first { kindName($0.kind) == "aggregate" })
        #expect(aggregate.itemCount == names.count - serialFiles.count)
        #expect(aggregate.usage == .zero)
        #expect(serial.root.children.last.map { kindName($0.kind) == "aggregate" } == true)
    }

    @Test func oneAndFifteenWorkersStopAtTheMaximumDepthBoundary() throws {
        let fixture = try SweepParallelParityFixture()
        try fixture.createDepthBoundary(depth: SweepWalker.maxDepth)

        let serial = try fixture.scan(workerCount: 1)
        let parallel = try fixture.scan(workerCount: 15)
        try expectParity(serial, parallel)

        #expect(serial.root.itemCount == SweepWalker.maxDepth + 1)
        #expect(!serial.root.isComplete)
        #expect(serial.root.usage?.logical == 0)
        #expect(serial.coverage.otherUnreadable == 1)
        #expect(serial.coverage.unreadableExamples.count == 1)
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
    let root: URL

    init() throws {
        // /private/var is a protected policy tree. These cases need eligible paths.
        let workspace = URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
            .deletingLastPathComponent().appendingPathComponent(".build", isDirectory: true)
        let proposed = workspace.appendingPathComponent("halcyon-sweep-parity-\(UUID())", isDirectory: true)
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

    func scan(workerCount: Int, hardLinkLimit: Int = 65_536) throws -> SweepParallelParityResult {
        let scanner = SweepScanner(
            applications: SweepRunningApplications(paths: []), indexStore: nil, timings: nil,
            workerCount: workerCount, hardLinkLimit: hardLinkLimit)
        let inventory = try scanner.scan(.folder(root), progress: { _ in })
        return SweepParallelParityResult(
            root: inventory.root, candidates: inventory.candidates, coverage: inventory.coverage)
    }

    func candidate(relativePath: String, in result: SweepParallelParityResult) throws -> SweepCandidate {
        let url = root.appendingPathComponent(relativePath)
        return try #require(result.candidates[url])
    }
}

private func expectParity(_ serial: SweepParallelParityResult, _ parallel: SweepParallelParityResult) throws {
    #expect(SweepNodeSummary(serial.root) == SweepNodeSummary(parallel.root))
    #expect(serial.coverage == parallel.coverage)
    #expect(Set(serial.candidates.keys) == Set(parallel.candidates.keys))

    for (url, serialCandidate) in serial.candidates {
        let parallelCandidate = try #require(parallel.candidates[url])
        #expect(serialCandidate.usage == parallelCandidate.usage)
        #expect(serialCandidate.digest == parallelCandidate.digest)
        #expect(serialCandidate.isTrashOnly == parallelCandidate.isTrashOnly)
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
