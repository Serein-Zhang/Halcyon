import Darwin
import Foundation
import Testing
@testable import HalcyonPlatform

@Suite struct SweepParallelEdgeTests {
    private static let scanPath = "/Users/Fixture/Documents"

    @Test func cancellationDrainsPrefetchedWorkAndClosesFixtureDescriptors() async throws {
        let fixture = try SweepParallelEdgeFixture()
        guard try fixture.isLocalAPFS() else { return }
        for branch in 0..<4 {
            _ = try fixture.populateDirectory("branch-\(branch)", count: 512)
        }

        let root = fixture.root
        let firstProgress = try await Task.detached { () throws -> SweepScanProgress in
            let fd = open(root.path, sweepAbsoluteDirectoryFlags)
            guard fd >= 0 else { throw sweepErrno(errno) }
            defer { _ = close(fd) }
            let identity = try SweepIdentity.read(fd)
            var updates: [SweepScanProgress] = []
            var cancelledAt: ContinuousClock.Instant?
            let walker = SweepWalker(
                scanner: SweepScanner(runningBundlePaths: []), device: identity.device, accountSizes: true,
                progress: { update in
                    updates.append(update)
                    cancelledAt = .now
                    withUnsafeCurrentTask { $0?.cancel() }
                }, traversal: .inventory(.prefetchedBulk))

            #expect(throws: CancellationError.self) {
                _ = try walker.directory(fd, identity: identity, path: Self.scanPath, depth: 0, visible: true)
            }
            let requestTime = try #require(cancelledAt)
            #expect(requestTime.duration(to: .now) < .milliseconds(200))
            #expect(updates.count == 1)
            return try #require(updates.first)
        }.value

        #expect(firstProgress.items >= 128)
        #expect(firstProgress.items < 1 + 4 * 513)
        #expect(firstProgress.partialRoot?.isComplete == false)
        #expect(fixture.openFixtureDescriptors().isEmpty)
    }

    @Test func inaccessibleBranchIsReportedWhilePrefetchedSiblingsContinue() throws {
        guard geteuid() != 0 else { return }
        let fixture = try SweepParallelEdgeFixture()
        guard try fixture.isLocalAPFS() else { return }
        for name in ["blocked", "first", "second"] {
            try fixture.write("\(name)/payload", size: 16)
        }
        let blocked = fixture.root.appendingPathComponent("blocked", isDirectory: true)
        try #require(chmod(blocked.path, mode_t(0)) == 0)
        defer { _ = chmod(blocked.path, mode_t(0o700)) }

        let fd = open(fixture.root.path, sweepAbsoluteDirectoryFlags)
        guard fd >= 0 else { throw sweepErrno(errno) }
        defer { _ = close(fd) }
        let identity = try SweepIdentity.read(fd)
        let walker = SweepWalker(
            scanner: SweepScanner(runningBundlePaths: []), device: identity.device, accountSizes: true,
            traversal: .inventory(.prefetchedBulk))
        let entry = try walker.directory(fd, identity: identity, path: Self.scanPath, depth: 0, visible: true)
        let unreadable = try #require(entry.children.first { $0.name == "blocked" })
        let readable = try #require(entry.children.first { $0.name == "first" })
        let coverage = walker.coverage

        #expect(!entry.complete)
        #expect(!unreadable.complete)
        #expect(readable.complete)
        #expect(coverage.permissionDenied > 0)
        #expect(coverage.unreadableExamples.contains { $0.path == "\(Self.scanPath)/blocked" })
        let open = fixture.openFixtureDescriptors()
        #expect(open.count == 1)
        #expect(open[fd] == fixture.root.path)
    }

    @Test func closingBorrowedRootDescriptorDuringProgressKeepsTheListingUsable() throws {
        let fixture = try SweepParallelEdgeFixture()
        _ = try fixture.populateDirectory("large", count: 256)
        let fd = open(fixture.root.path, sweepAbsoluteDirectoryFlags)
        guard fd >= 0 else { throw sweepErrno(errno) }
        var ownedFD: Int32? = fd
        defer { if let ownedFD { _ = close(ownedFD) } }
        let identity = try SweepIdentity.read(fd)
        var closedDuringProgress = false
        var currentPath: String?
        let walker = SweepWalker(
            scanner: SweepScanner(runningBundlePaths: []), device: identity.device, accountSizes: true,
            progress: { update in
                guard !closedDuringProgress else { return }
                closedDuringProgress = true
                currentPath = update.currentPath
                if let descriptor = ownedFD {
                    let status = close(descriptor)
                    ownedFD = nil
                    #expect(status == 0)
                }
            }, traversal: .inventory(.prefetchedBulk))
        let entry = try walker.directory(fd, identity: identity, path: Self.scanPath, depth: 0, visible: true)

        #expect(closedDuringProgress)
        #expect(currentPath == "\(Self.scanPath)/large")
        #expect(entry.complete)
        #expect(entry.items == 258)
        #expect(fixture.openFixtureDescriptors().isEmpty)
    }

    @Test func renamingTheActiveDirectoryDuringProgressStillUsesItsOpenListing() throws {
        let fixture = try SweepParallelEdgeFixture()
        let active = try fixture.populateDirectory("large", count: 256)
        let renamed = fixture.root.appendingPathComponent("renamed", isDirectory: true)
        let fd = open(fixture.root.path, sweepAbsoluteDirectoryFlags)
        guard fd >= 0 else { throw sweepErrno(errno) }
        defer { _ = close(fd) }
        let identity = try SweepIdentity.read(fd)
        var attemptedRename = false
        var didRename = false
        var currentPath: String?
        let walker = SweepWalker(
            scanner: SweepScanner(runningBundlePaths: []), device: identity.device, accountSizes: true,
            progress: { update in
                guard !attemptedRename else { return }
                attemptedRename = true
                currentPath = update.currentPath
                do {
                    try FileManager.default.moveItem(at: active, to: renamed)
                    didRename = true
                } catch {
                    Issue.record("Could not rename the active fixture directory: \(error)")
                }
            }, traversal: .inventory(.prefetchedBulk))
        let entry = try walker.directory(fd, identity: identity, path: Self.scanPath, depth: 0, visible: true)
        let open = fixture.openFixtureDescriptors()

        #expect(attemptedRename)
        #expect(didRename)
        #expect(currentPath == "\(Self.scanPath)/large")
        #expect(entry.items == 258)
        #expect(entry.children.first?.name == "large")
        #expect(FileManager.default.fileExists(atPath: renamed.path))
        #expect(!FileManager.default.fileExists(atPath: active.path))
        #expect(open.count == 1)
        #expect(open[fd] == fixture.root.path)
    }

    @Test func prefetchedInventoryDoesNotFollowDirectorySymlinks() throws {
        let fixture = try SweepParallelEdgeFixture()
        let outside = try fixture.makeDirectory("outside")
        try fixture.write("outside/secret", size: 4096)
        let scope = try fixture.makeDirectory("scope")
        let link = scope.appendingPathComponent("shortcut", isDirectory: true)
        try FileManager.default.createSymbolicLink(at: link, withDestinationURL: outside)

        let fd = open(scope.path, sweepAbsoluteDirectoryFlags)
        guard fd >= 0 else { throw sweepErrno(errno) }
        defer { _ = close(fd) }
        let identity = try SweepIdentity.read(fd)
        let walker = SweepWalker(
            scanner: SweepScanner(runningBundlePaths: []), device: identity.device, accountSizes: true,
            traversal: .inventory(.prefetchedBulk))
        let entry = try walker.directory(fd, identity: identity, path: Self.scanPath, depth: 0, visible: true)
        let symbolicLink = try #require(entry.children.first { $0.name == "shortcut" })
        let open = fixture.openFixtureDescriptors()

        #expect(entry.complete)
        #expect(entry.items == 2)
        #expect(symbolicLink.kind == .symbolicLink)
        #expect(symbolicLink.children.isEmpty)
        #expect(open.count == 1)
        #expect(open[fd] == scope.path)
    }

    @Test func physicalStartupDataMountStopsAtItsEntry() throws {
        let parent = open("/System/Volumes", sweepAbsoluteDirectoryFlags)
        guard parent >= 0 else { return }
        defer { _ = close(parent) }
        let data = openat(parent, "Data", sweepDirectoryFlags)
        guard data >= 0 else { return }
        defer { _ = close(data) }
        let parentVolume = try SweepTraversalVolume(SweepTraversalVolume.read(parent))
        let dataVolume = try SweepTraversalVolume(SweepTraversalVolume.read(data))
        guard parentVolume != dataVolume else { return }
        let identity = try SweepIdentity.read(parent)
        let walker = SweepWalker(scanner: SweepScanner(runningBundlePaths: []), device: identity.device,
                                 accountSizes: true, traversal: .inventory(.prefetchedBulk))
        let path = "/System/Volumes"
        let root = try walker.directory(parent, identity: identity, path: path, depth: 0, visible: true)
        let entry = try #require(root.children.first { $0.name == "Data" })
        #expect(entry.kind == .unavailable)
        #expect(entry.items == 1)
        #expect(entry.usage == nil)
        #expect(entry.children.isEmpty)
        #expect(walker.coverage.skippedMounts > 0)
    }
}

private final class SweepParallelEdgeFixture {
    let root: URL

    init() throws {
        let proposed = FileManager.default.temporaryDirectory
            .appendingPathComponent("halcyon-sweep-parallel-edge-\(UUID())", isDirectory: true)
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

    func makeDirectory(_ relative: String) throws -> URL {
        let directory = root.appendingPathComponent(relative, isDirectory: true)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        return directory
    }

    @discardableResult
    func write(_ relative: String, size: Int) throws -> URL {
        let file = root.appendingPathComponent(relative)
        try FileManager.default.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
        try Data(repeating: 0x51, count: size).write(to: file)
        return file
    }

    func populateDirectory(_ relative: String, count: Int) throws -> URL {
        let directory = try makeDirectory(relative)
        for index in 0..<count {
            try Data([0x51]).write(to: directory.appendingPathComponent("item-\(index)"))
        }
        return directory
    }

    func isLocalAPFS() throws -> Bool {
        let fd = open(root.path, sweepAbsoluteDirectoryFlags)
        guard fd >= 0 else { throw sweepErrno(errno) }
        defer { _ = close(fd) }
        var volume = try SweepTraversalVolume.read(fd)
        return SweepTraversalIO.isLocalAPFS(&volume)
    }

    func openFixtureDescriptors() -> [Int32: String] {
        var descriptors: [Int32: String] = [:]
        let bytes = proc_pidinfo(getpid(), PROC_PIDLISTFDS, 0, nil, 0)
        guard bytes > 0 else { return descriptors }
        let stride = MemoryLayout<proc_fdinfo>.stride
        var rows = [proc_fdinfo](repeating: .init(), count: Int(bytes) / stride + 64)
        let read = rows.withUnsafeMutableBytes { raw in
            proc_pidinfo(getpid(), PROC_PIDLISTFDS, 0, raw.baseAddress, Int32(raw.count))
        }
        guard read > 0 else { return descriptors }
        var buffer = [CChar](repeating: 0, count: Int(MAXPATHLEN))
        for row in rows.prefix(Int(read) / stride) {
            let fd = row.proc_fd
            guard fcntl(fd, F_GETPATH, &buffer) == 0 else { continue }
            let path = buffer.withUnsafeBufferPointer { values -> String? in
                guard let base = values.baseAddress else { return nil }
                return String(validatingCString: base)
            }
            guard let path, path == root.path || path.hasPrefix(root.path + "/") else { continue }
            descriptors[fd] = path
        }
        return descriptors
    }
}
