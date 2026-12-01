import Darwin
import Dispatch
import Foundation
import Testing
import os
@testable import HalcyonPlatform

@Suite struct SweepParallelEdgeTests {
    @Test func cancellationClosesScannerOwnedDescriptors() async throws {
        let fixture = try SweepParallelEdgeFixture()
        let workerCount = 15
        let branchCount = 4
        let filesPerBranch = 512
        let branchNames = Set((0..<branchCount).map { "branch-\($0)" })
        for branch in 0..<branchCount {
            _ = try fixture.populateDirectory("branch-\(branch)", count: filesPerBranch)
        }

        let rootPath = fixture.root.path
        let (openedDirectories, continuation) = AsyncStream<String>.makeStream()
        let gate = DispatchSemaphore(value: 0)
        let scanner = makeScanner(workerCount: workerCount, directoryOpened: { path in
            let name = URL(fileURLWithPath: path).lastPathComponent
            guard branchNames.contains(name) else { return }
            continuation.yield(name)
            // An unavailable branch must fail the assertion rather than stall all workers.
            _ = gate.wait(timeout: .now() + .seconds(5))
        })
        let scan = Task.detached {
            defer { continuation.finish() }
            _ = try scanner.scan(.folder(URL(fileURLWithPath: rootPath, isDirectory: true))) { _ in }
        }

        var cancelledAtOpenedDirectory = false
        var openedBranches: Set<String> = []
        var cancellationRequestedAt: UInt64?
        var callbacksReleasedAt: UInt64?
        for await branch in openedDirectories {
            openedBranches.insert(branch)
            guard openedBranches.count == branchNames.count else { continue }
            cancelledAtOpenedDirectory = true
            cancellationRequestedAt = DispatchTime.now().uptimeNanoseconds
            scan.cancel()
            for _ in 0..<branchCount { gate.signal() }
            callbacksReleasedAt = DispatchTime.now().uptimeNanoseconds
            break
        }

        do {
            try await scan.value
            Issue.record("The scan completed without cancellation.")
        } catch {
            #expect(error is CancellationError)
        }
        let workerExitAt = DispatchTime.now().uptimeNanoseconds
        #expect(cancelledAtOpenedDirectory)
        #expect(openedBranches == branchNames)
        #expect(listOpenFixtureDescriptors(under: rootPath).isEmpty)
        #expect(fixture.openFixtureDescriptors().isEmpty)

        if ProcessInfo.processInfo.environment["HALCYON_SWEEP_CANCELLATION_TIMING"] == "1",
            let cancellationRequestedAt, let callbacksReleasedAt {
            print(
                "[SweepCancellationTiming] cancel_to_worker_exit_ns=\(workerExitAt - cancellationRequestedAt) " +
                    "callbacks_released_to_worker_exit_ns=\(workerExitAt - callbacksReleasedAt) " +
                    "worker_count=\(workerCount) active_branches=\(openedBranches.sorted().joined(separator: ",")) " +
                    "branch_count=\(branchCount) files_per_branch=\(filesPerBranch) " +
                    "completion=scan_task_returned_after_all_worker_lanes_finished")
        }
    }

    @Test func inaccessibleBranchIsReportedWhileReadableSiblingsContinue() throws {
        guard geteuid() != 0 else { return }
        let fixture = try SweepParallelEdgeFixture()
        for name in ["blocked", "first", "second"] {
            try fixture.write("\(name)/payload", size: 16)
        }
        let blockedPath = fixture.root.appendingPathComponent("blocked", isDirectory: true).path
        try #require(chmod(blockedPath, mode_t(0)) == 0)
        defer { _ = chmod(blockedPath, mode_t(0o700)) }

        let inventory = try makeScanner(workerCount: 15).scan(
            .folder(fixture.root), progress: { _ in })
        let unreadable = try #require(child("blocked", of: inventory.root))
        let readable = try #require(child("first", of: inventory.root))

        #expect(!inventory.root.isComplete)
        #expect(!unreadable.isComplete)
        #expect(readable.isComplete)
        #expect(inventory.coverage.permissionDenied > 0)
        #expect(inventory.coverage.unreadableExamples.contains { $0.path == blockedPath })
        #expect(fixture.openFixtureDescriptors().isEmpty)
    }

    @Test func renamingOpenedDirectoryMarksItsBranchIncomplete() throws {
        let fixture = try SweepParallelEdgeFixture()
        let active = try fixture.populateDirectory("large", count: 256)
        let renamed = fixture.root.appendingPathComponent("renamed", isDirectory: true)
        let activePath = active.path
        let renamedPath = renamed.path
        let scanner = makeScanner(workerCount: 15, directoryOpened: { path in
            guard path == activePath else { return }
            _ = activePath.withCString { source in
                renamedPath.withCString { destination in
                    rename(source, destination)
                }
            }
        })
        let inventory = try scanner.scan(.folder(fixture.root), progress: { _ in })
        let branch = try #require(child("large", of: inventory.root))

        #expect(FileManager.default.fileExists(atPath: renamedPath))
        #expect(!FileManager.default.fileExists(atPath: activePath))
        #expect(!branch.isComplete)
        #expect(!inventory.root.isComplete)
        #expect(inventory.candidates.keys.allSatisfy {
            $0.path != activePath && !$0.path.hasPrefix(activePath + "/")
                && $0.path != renamedPath && !$0.path.hasPrefix(renamedPath + "/")
        })
        #expect(fixture.openFixtureDescriptors().isEmpty)
    }

    @Test func movingAnAncestorAfterItsOwnEnumerationInvalidatesThePath() throws {
        let fixture = try SweepParallelEdgeFixture()
        let ancestor = try fixture.makeDirectory("ancestor")
        let childPath = try fixture.populateDirectory("ancestor/child", count: 3).path
        let originalPath = ancestor.path
        let relocated = fixture.root.appendingPathComponent("relocated", isDirectory: true).path
        // One worker guarantees the parent has completed its own enumeration
        // before the child callback, while the parent descriptor may remain pinned.
        let scanner = makeScanner(workerCount: 1, directoryOpened: { path in
            guard path == childPath else { return }
            _ = rename(originalPath, relocated)
        })
        let inventory = try scanner.scan(.folder(fixture.root), progress: { _ in })
        let branch = try #require(child("ancestor", of: inventory.root))
        #expect(FileManager.default.fileExists(atPath: relocated))
        #expect(!branch.isComplete)
        #expect(!inventory.root.isComplete)
        #expect(inventory.coverage.unreadableExamples.contains { $0.path == originalPath })
    }

    @Test func movingTheScopesParentInvalidatesTheScopePath() throws {
        let fixture = try SweepParallelEdgeFixture()
        let parent = try fixture.makeDirectory("parent")
        let scope = try fixture.makeDirectory("parent/scope")
        let childPath = try fixture.populateDirectory("parent/scope/child", count: 3).path
        let oldParent = parent.path
        let newParent = fixture.root.appendingPathComponent("renamed-parent", isDirectory: true).path
        let scanner = makeScanner(workerCount: 1, directoryOpened: { path in
            guard path == childPath else { return }
            _ = rename(oldParent, newParent)
        })
        let inventory = try scanner.scan(.folder(scope), progress: { _ in })
        #expect(!inventory.root.isComplete)
        #expect(inventory.candidates.isEmpty)
        #expect(inventory.coverage.unreadableExamples.contains { $0.path == scope.path })
    }

    @Test(arguments: [false, true])
    func delayedDirectoryLookupDistinguishesTimestampChangeFromReplacement(replace: Bool) throws {
        let fixture = try SweepParallelEdgeFixture()
        let scope = try fixture.makeDirectory("scope")
        let paths = try ["alpha", "bravo"].map { name in
            _ = try fixture.write("scope/\(name)/original", size: 16)
            return scope.appendingPathComponent(name, isDirectory: true).path
        }
        let holding = fixture.root.appendingPathComponent("holding", isDirectory: true).path
        let edited = OSAllocatedUnfairLock<String?>(initialState: nil)
        let scanner = makeScanner(workerCount: 1, directoryOpened: { visited in
            guard paths.contains(visited), let next = paths.first(where: { $0 != visited }) else { return }
            let first = edited.withLock { path in
                guard path == nil else { return false }
                path = next
                return true
            }
            guard first else { return }
            do {
                if replace {
                    guard rename(next, holding) == 0, mkdir(next, 0o700) == 0 else { throw sweepErrno(errno) }
                }
                try Data(repeating: 1, count: 7).write(to: URL(fileURLWithPath: next + "/added"))
            } catch { Issue.record("Could not change the queued directory: \(error)") }
        })
        let inventory = try scanner.scan(.folder(scope), progress: { _ in })
        let path = try #require(edited.withLock { $0 })
        let changed = try #require(child(URL(fileURLWithPath: path).lastPathComponent, of: inventory.root))
        #expect(changed.isComplete == !replace)
        #expect(inventory.root.isComplete == !replace)
        if replace {
            #expect(inventory.root.usage?.logical == 16)
            #expect(inventory.coverage.unreadableExamples.contains { $0.path == path })
            #expect(!changed.canClean)
        } else {
            #expect(inventory.root.itemCount == 6)
            #expect(inventory.root.usage?.logical == 39)
            #expect(inventory.coverage.otherUnreadable == 0)
        }
    }

    @Test func deletingOpenedDirectoryMarksItsBranchIncomplete() throws {
        let fixture = try SweepParallelEdgeFixture()
        let active = try fixture.populateDirectory("large", count: 256)
        let activePath = active.path
        let scanner = makeScanner(workerCount: 15, directoryOpened: { path in
            guard path == activePath else { return }
            try? FileManager.default.removeItem(atPath: activePath)
        })
        let inventory = try scanner.scan(.folder(fixture.root), progress: { _ in })
        let branch = try #require(child("large", of: inventory.root))

        #expect(!FileManager.default.fileExists(atPath: activePath))
        #expect(!branch.isComplete)
        #expect(!inventory.root.isComplete)
        #expect(inventory.candidates.keys.allSatisfy {
            $0.path != activePath && !$0.path.hasPrefix(activePath + "/")
        })
        #expect(fixture.openFixtureDescriptors().isEmpty)
    }

    @Test func scanningDirectorySymlinkDoesNotFollowItsTarget() throws {
        let fixture = try SweepParallelEdgeFixture()
        let outside = try fixture.makeDirectory("outside")
        try fixture.write("outside/secret", size: 4096)
        let scope = try fixture.makeDirectory("scope")
        let link = scope.appendingPathComponent("shortcut", isDirectory: true)
        try FileManager.default.createSymbolicLink(at: link, withDestinationURL: outside)

        let inventory = try makeScanner(workerCount: 15).scan(.folder(scope), progress: { _ in })
        let symbolicLink = try #require(child("shortcut", of: inventory.root))

        #expect(inventory.root.isComplete)
        #expect(inventory.root.itemCount == 2)
        #expect(symbolicLink.kind == .symbolicLink)
        #expect(symbolicLink.children.isEmpty)
        #expect(fixture.openFixtureDescriptors().isEmpty)
    }

    @Test func parallelDeepBranchesKeepCountsAndCloseDescriptors() throws {
        let fixture = try SweepParallelEdgeFixture()
        let branchCount = 12
        let depth = 48
        var expectedLogicalBytes: Int64 = 0
        for index in 0..<branchCount {
            let relativeDirectory = "chain-\(index)/" + String(repeating: "d/", count: depth)
            _ = try fixture.makeDirectory(relativeDirectory)
            _ = try fixture.write(relativeDirectory + "payload", size: index + 1)
            expectedLogicalBytes += Int64(index + 1)
        }

        let inventory = try makeScanner(workerCount: 15).scan(.folder(fixture.root), progress: { _ in })

        #expect(inventory.root.isComplete)
        #expect(inventory.root.itemCount == 1 + branchCount * (depth + 2))
        #expect(inventory.root.usage?.logical == expectedLogicalBytes)
        for index in 0..<branchCount {
            let branch = try #require(child("chain-\(index)", of: inventory.root))
            #expect(branch.isComplete)
            #expect(branch.itemCount == depth + 2)
            #expect(branch.usage?.logical == Int64(index + 1))
        }
        #expect(fixture.openFixtureDescriptors().isEmpty)
    }
}

private func makeScanner(
    workerCount: Int, directoryOpened: (@Sendable (String) -> Void)? = nil
) -> SweepScanner {
    SweepScanner(
        applications: SweepRunningApplications(paths: []), indexStore: nil, timings: nil,
        workerCount: workerCount, directoryOpened: directoryOpened)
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

    func openFixtureDescriptors() -> [Int32: String] {
        listOpenFixtureDescriptors(under: root.path)
    }
}

private func listOpenFixtureDescriptors(under rootPath: String) -> [Int32: String] {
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
        guard let path, path == rootPath || path.hasPrefix(rootPath + "/") else { continue }
        descriptors[fd] = path
    }
    return descriptors
}

private func child(_ name: String, of parent: SweepNode) -> SweepNode? {
    parent.children.first { $0.name == name && $0.kind != .aggregate }
}
