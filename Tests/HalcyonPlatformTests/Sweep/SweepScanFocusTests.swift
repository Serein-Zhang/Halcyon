import Darwin
import Foundation
import Testing
import os
@testable import HalcyonPlatform

@Suite struct SweepScanFocusTests {
    @Test func focusMovesEveryDeepDirectoryInTheSelectedBranchAhead() throws {
        let fixture = try SweepScanFocusFixture()
        let branches = try fixture.makeBranches()
        let ordinaryOpened = try openedDirectoriesWithKernel(root: fixture.root, control: nil)
        let ordinaryDeep = deepDirectoryOrder(ordinaryOpened, branches: branches)
        #expect(ordinaryDeep.count == branches.reduce(0) { $0 + $1.deepDirectoryPaths.count })

        let target = try branchAfterFirst(ordinaryDeep, branches: branches)
        let firstOther = try #require(ordinaryDeep.firstIndex { !target.deepDirectoryPaths.contains($0) })
        let lastTarget = try #require(ordinaryDeep.lastIndex { target.deepDirectoryPaths.contains($0) })
        #expect(firstOther < lastTarget)

        let control = SweepScanControl()
        control.focusScan(on: target.directory)
        let focusedOpened = try openedDirectoriesWithKernel(root: fixture.root, control: control)
        let focusedDeep = deepDirectoryOrder(focusedOpened, branches: branches)

        #expect(focusedDeep != ordinaryDeep)
        try expectBranchBeforeOthers(focusedDeep, target: target, branches: branches)
    }

    @Test func taskLocalFocusIsUsedBySweepScannerScan() throws {
        let fixture = try SweepScanFocusFixture()
        let branches = try fixture.makeBranches()
        let ordinaryDeep = deepDirectoryOrder(
            try openedDirectoriesWithScanner(root: fixture.root), branches: branches)
        #expect(ordinaryDeep.count == branches.reduce(0) { $0 + $1.deepDirectoryPaths.count })
        let target = try branchAfterFirst(ordinaryDeep, branches: branches)

        let opened = OSAllocatedUnfairLock(initialState: [String]())
        let scanner = SweepScanner(
            applications: SweepRunningApplications(paths: []), indexStore: nil, timings: nil,
            workerCount: 1,
            directoryOpened: { path in opened.withLock { $0.append(path) } })
        let control = SweepScanControl()
        control.focusScan(on: target.directory)
        _ = try SweepScanControl.$current.withValue(control) {
            try scanner.scan(.folder(fixture.root), progress: { _ in })
        }

        let focusedDeep = deepDirectoryOrder(opened.withLock { $0 }, branches: branches)
        #expect(focusedDeep != ordinaryDeep)
        try expectBranchBeforeOthers(focusedDeep, target: target, branches: branches)
    }
}

private func openedDirectoriesWithKernel(root: URL, control: SweepScanControl?) throws -> [String] {
    let rootFD = open(root.path, sweepAbsoluteDirectoryFlags)
    guard rootFD >= 0 else { throw sweepErrno(errno) }
    defer { close(rootFD) }

    let identity = try SweepIdentity.read(rootFD)
    let physicalVolume = try SweepTraversalVolume.read(rootFD)
    let opened = OSAllocatedUnfairLock(initialState: [String]())
    let kernel = SweepScanKernel(
        applications: SweepRunningApplications(paths: []), workerCount: 1, bulkDevice: nil,
        device: Int32(identity.device), volume: SweepTraversalVolume(physicalVolume),
        rootFD: rootFD, rootPath: root.path, rootIdentity: identity, readOnly: false,
        indexReader: nil, collectShards: false, digestRoot: false,
        directoryOpened: { path in opened.withLock { $0.append(path) } },
        control: control, physicalRootPath: root.path)
    _ = try kernel.walk(name: root.lastPathComponent, ancestorRestricted: false, checking: {})
    return opened.withLock { $0 }
}

private func openedDirectoriesWithScanner(root: URL) throws -> [String] {
    let opened = OSAllocatedUnfairLock(initialState: [String]())
    let scanner = SweepScanner(
        applications: SweepRunningApplications(paths: []), indexStore: nil, timings: nil,
        workerCount: 1,
        directoryOpened: { path in opened.withLock { $0.append(path) } })
    _ = try scanner.scan(.folder(root), progress: { _ in })
    return opened.withLock { $0 }
}

private func deepDirectoryOrder(_ opened: [String], branches: [SweepFocusBranch]) -> [String] {
    let deepPaths = Set(branches.flatMap { $0.deepDirectoryPaths })
    return opened.filter { deepPaths.contains($0) }
}

private func branchAfterFirst(_ order: [String], branches: [SweepFocusBranch]) throws -> SweepFocusBranch {
    let firstPath = try #require(order.first)
    let firstBranch = try #require(branches.first { $0.deepDirectoryPaths.contains(firstPath) })
    let nextPath = try #require(order.first { path in
        branches.contains { $0.name != firstBranch.name && $0.deepDirectoryPaths.contains(path) }
    })
    return try #require(branches.first { $0.deepDirectoryPaths.contains(nextPath) })
}

private func expectBranchBeforeOthers(
    _ order: [String], target: SweepFocusBranch, branches: [SweepFocusBranch]
) throws {
    #expect(order.count == branches.reduce(0) { $0 + $1.deepDirectoryPaths.count })
    let targetPaths = Set(target.deepDirectoryPaths)
    let targetPositions = order.enumerated().compactMap { targetPaths.contains($0.element) ? $0.offset : nil }
    let otherPositions = order.enumerated().compactMap { targetPaths.contains($0.element) ? nil : $0.offset }
    #expect(targetPositions.count == target.deepDirectoryPaths.count)
    #expect(otherPositions.count == branches.reduce(0) { $0 + $1.deepDirectoryPaths.count } - target.deepDirectoryPaths.count)
    let lastTarget = try #require(targetPositions.max())
    let firstOther = try #require(otherPositions.min())
    #expect(lastTarget < firstOther)
}

private struct SweepFocusBranch {
    let name: String
    let directory: URL
    let deepDirectoryPaths: [String]
}

private final class SweepScanFocusFixture {
    let root: URL

    init() throws {
        let proposed = FileManager.default.temporaryDirectory
            .appendingPathComponent("halcyon-sweep-focus-\(UUID().uuidString)", isDirectory: true)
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

    func makeBranches() throws -> [SweepFocusBranch] {
        try ["branch-a", "branch-b", "branch-c", "branch-d"].map { name in
            var directory = root.appendingPathComponent(name, isDirectory: true)
            try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: false)
            for level in 1..<(SweepScanKernel.shallowDepth - 1) {
                directory = directory.appendingPathComponent("level-\(level)", isDirectory: true)
                try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: false)
            }
            var deepDirectoryPaths: [String] = []
            for leaf in ["deep-a", "deep-b"] {
                let deepDirectory = directory.appendingPathComponent(leaf, isDirectory: true)
                try FileManager.default.createDirectory(at: deepDirectory, withIntermediateDirectories: false)
                deepDirectoryPaths.append(deepDirectory.path)
            }
            return SweepFocusBranch(name: name, directory: root.appendingPathComponent(name, isDirectory: true),
                                    deepDirectoryPaths: deepDirectoryPaths)
        }
    }
}
