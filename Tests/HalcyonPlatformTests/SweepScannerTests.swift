import Darwin
import Foundation
import Testing
@testable import HalcyonPlatform

@Test func scannerUsesAllocatedBlocksAndLogicalFileSizes() throws {
    let root = try makeFixtureRoot()
    defer { try? FileManager.default.removeItem(at: root) }

    let denseURL = root.appendingPathComponent("dense.bin")
    let sparseURL = root.appendingPathComponent("sparse.bin")
    try writeAllocatedFile(at: denseURL, byteCount: 256 * 1_024)
    try createSparseFile(at: sparseURL, byteCount: 8 * 1_024 * 1_024)

    let inventory = try scanFolder(root)
    let dense = try #require(inventory.root.children.first { $0.name == denseURL.lastPathComponent })
    let sparse = try #require(inventory.root.children.first { $0.name == sparseURL.lastPathComponent })
    let denseInfo = try metadata(at: denseURL)
    let sparseInfo = try metadata(at: sparseURL)
    let rootInfo = try metadata(at: root)
    let sparseUsage = try #require(sparse.usage)
    let expectedLogical: Int64 = 8 * 1_024 * 1_024

    #expect(dense.usage?.logical == Int64(denseInfo.st_size))
    #expect(dense.usage?.allocated == allocatedBytes(denseInfo))
    #expect(sparseUsage.logical == Int64(sparseInfo.st_size))
    #expect(sparseUsage.logical == expectedLogical)
    #expect(sparseUsage.allocated == allocatedBytes(sparseInfo))
    #expect(sparseUsage.allocated < sparseUsage.logical)
    #expect(inventory.root.usage?.logical == Int64(denseInfo.st_size + sparseInfo.st_size))
    #expect(inventory.root.usage?.allocated == allocatedBytes(rootInfo) + allocatedBytes(denseInfo) + allocatedBytes(sparseInfo))
    #expect(inventory.root.itemCount == 3)
}

@Test func scannerCountsHardLinksOnceAndDoesNotFollowSymbolicLinks() throws {
    let fixture = try makeFixtureRoot()
    defer { try? FileManager.default.removeItem(at: fixture) }
    let root = fixture.appendingPathComponent("scan", isDirectory: true)
    try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)

    let firstURL = root.appendingPathComponent("first.bin")
    let secondURL = root.appendingPathComponent("second.bin")
    let outsideURL = fixture.appendingPathComponent("outside.bin")
    let linkURL = root.appendingPathComponent("outside-link")
    try writeAllocatedFile(at: firstURL, byteCount: 96 * 1_024)
    try FileManager.default.linkItem(at: firstURL, to: secondURL)
    try writeAllocatedFile(at: outsideURL, byteCount: 2 * 1_024 * 1_024)
    try FileManager.default.createSymbolicLink(at: linkURL, withDestinationURL: outsideURL)

    let inventory = try scanFolder(root)
    let first = try #require(inventory.root.children.first { $0.name == firstURL.lastPathComponent })
    let second = try #require(inventory.root.children.first { $0.name == secondURL.lastPathComponent })
    let symbolicLink = try #require(inventory.root.children.first { $0.name == linkURL.lastPathComponent })
    let sourceInfo = try metadata(at: firstURL)
    let linkInfo = try metadata(at: linkURL)
    let rootInfo = try metadata(at: root)
    let hardLinkLogicalSizes = (first.usage?.logical ?? 0) + (second.usage?.logical ?? 0)
    let hardLinkAllocatedSizes = (first.usage?.allocated ?? 0) + (second.usage?.allocated ?? 0)

    #expect(sourceInfo.st_nlink == 2)
    #expect(hardLinkLogicalSizes == Int64(sourceInfo.st_size))
    #expect(hardLinkAllocatedSizes == allocatedBytes(sourceInfo))
    #expect(symbolicLink.kind == .symbolicLink)
    #expect(symbolicLink.usage?.logical == Int64(linkInfo.st_size))
    #expect(symbolicLink.children.isEmpty)
    #expect(inventory.root.usage?.logical == Int64(sourceInfo.st_size + linkInfo.st_size))
    #expect(inventory.root.usage?.allocated == allocatedBytes(rootInfo) + allocatedBytes(sourceInfo) + allocatedBytes(linkInfo))
    #expect(inventory.root.itemCount == 4)
    #expect(inventory.candidates.keys.contains(linkURL))
}

@Test func scannerBoundsVisibleChildrenAndKeepsAggregateUnselectable() throws {
    let root = try makeFixtureRoot()
    defer { try? FileManager.default.removeItem(at: root) }
    let fileCount = SweepWalker.childrenLimit + 6
    for index in 0..<fileCount {
        let name = String(format: "item-%03d.bin", index)
        try writeAllocatedFile(at: root.appendingPathComponent(name), byteCount: 1_024 + index)
    }

    let inventory = try scanFolder(root)
    let aggregates = inventory.root.children.filter { if case .aggregate = $0.kind { true } else { false } }
    let aggregate = try #require(aggregates.first)
    let visibleURLs = Set(inventory.root.children.compactMap(\.url))
    var childrenUsage = SweepUsage(allocated: 0, logical: 0)
    for child in inventory.root.children {
        if let usage = child.usage { childrenUsage.add(usage) }
    }
    let rootInfo = try metadata(at: root)

    #expect(aggregates.count == 1)
    #expect(inventory.root.children.count == SweepWalker.childrenLimit + 1)
    #expect(inventory.root.itemCount == fileCount + 1)
    #expect(aggregate.itemCount == 6)
    #expect(aggregate.url == nil)
    #expect(!aggregate.canClean)
    #expect(inventory.candidates.count == SweepWalker.childrenLimit)
    #expect(Set(inventory.candidates.keys) == visibleURLs)
    #expect(childrenUsage.logical == inventory.root.usage?.logical)
    #expect(childrenUsage.allocated + allocatedBytes(rootInfo) == inventory.root.usage?.allocated)
}

@Test func scannerCountsAggregateDirectFoldersSeparatelyFromRecursiveItems() throws {
    let root = try makeFixtureRoot()
    defer { try? FileManager.default.removeItem(at: root) }
    let folderCount = SweepWalker.childrenLimit + 6
    let filesPerFolder = 3
    for folderIndex in 0..<folderCount {
        let folder = root.appendingPathComponent(String(format: "folder-%03d", folderIndex), isDirectory: true)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        for fileIndex in 0..<filesPerFolder {
            let file = folder.appendingPathComponent(String(format: "payload-%03d.bin", fileIndex))
            try writeAllocatedFile(at: file, byteCount: 1_024 + fileIndex)
        }
    }

    let inventory = try scanFolder(root)
    let aggregates = inventory.root.children.filter { if case .aggregate = $0.kind { true } else { false } }
    let aggregate = try #require(aggregates.first)
    let directCount = folderCount - SweepWalker.childrenLimit

    #expect(aggregates.count == 1)
    #expect(aggregate.directItemCount == directCount)
    #expect(aggregate.itemCount == directCount * (filesPerFolder + 1))
    #expect(aggregate.itemCount > directCount)
}

@Test func scannerRecognizesRootAndRunningApplicationPackages() throws {
    let fixture = try makeFixtureRoot()
    defer { try? FileManager.default.removeItem(at: fixture) }
    let packageRoot = fixture.appendingPathComponent("Fixture.app", isDirectory: true)
    let contents = packageRoot.appendingPathComponent("Contents", isDirectory: true)
    try FileManager.default.createDirectory(at: contents, withIntermediateDirectories: true)
    let payload = contents.appendingPathComponent("payload.bin")
    try writeAllocatedFile(at: payload, byteCount: 32 * 1_024)

    let rootInventory = try scanFolder(packageRoot)
    let rootPayloadInfo = try metadata(at: payload)
    if case .package = rootInventory.root.kind {} else { Issue.record("A package root was not recognized.") }
    #expect(rootInventory.root.name == packageRoot.lastPathComponent)
    #expect(rootInventory.root.children.isEmpty)
    #expect(rootInventory.root.usage?.logical == Int64(rootPayloadInfo.st_size))
    #expect(!rootInventory.root.canClean)
    #expect(rootInventory.candidates.isEmpty)

    let applications = fixture.appendingPathComponent("Applications", isDirectory: true)
    let runningApp = applications.appendingPathComponent("Running.app", isDirectory: true)
    let runningContents = runningApp.appendingPathComponent("Contents", isDirectory: true)
    try FileManager.default.createDirectory(at: runningContents, withIntermediateDirectories: true)
    try writeAllocatedFile(at: runningContents.appendingPathComponent("payload.bin"), byteCount: 1_024)
    let runningInventory = try scanFolder(applications, runningBundlePaths: [runningApp.path])
    let runningNode = try #require(runningInventory.root.children.first { $0.name == runningApp.lastPathComponent })

    if case .package = runningNode.kind {} else { Issue.record("A running application was not recognized as a package.") }
    #expect(!runningNode.canClean)
    #expect(!runningInventory.candidates.keys.contains(runningApp))
}

@Test func scannerResolvesDistinctVisibleOwnersAfterTraversal() async throws {
    let fixture = try makeFixtureRoot()
    defer { try? FileManager.default.removeItem(at: fixture) }
    let root = fixture
        .appendingPathComponent("Library", isDirectory: true)
        .appendingPathComponent("Caches", isDirectory: true)
        .appendingPathComponent("com.example", isDirectory: true)
    try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
    let firstURL = root.appendingPathComponent("first.cache")
    let secondURL = root.appendingPathComponent("second.cache")
    try writeAllocatedFile(at: firstURL, byteCount: 1_024)
    try writeAllocatedFile(at: secondURL, byteCount: 2_048)

    let scanner = SweepScanner(runningBundlePaths: [])
    let inventory = try await scanner.scanResolvingOwners(.folder(root), progress: { _ in })
    let first = try #require(inventory.root.children.first { $0.name == firstURL.lastPathComponent })
    let second = try #require(inventory.root.children.first { $0.name == secondURL.lastPathComponent })

    #expect(inventory.root.owner?.identifier == "com.example")
    #expect(first.owner?.identifier == "com.example")
    #expect(second.owner?.identifier == "com.example")
    #expect(inventory.candidates.keys.contains(firstURL))
    #expect(inventory.candidates.keys.contains(secondURL))
}

@Test func scannerResolvesParentLinksButRejectsFinalDirectoryLinks() throws {
    let fixture = try makeFixtureRoot()
    defer { try? FileManager.default.removeItem(at: fixture) }
    let physicalRoot = fixture.appendingPathComponent("physical", isDirectory: true)
    let selected = physicalRoot.appendingPathComponent("selected", isDirectory: true)
    try FileManager.default.createDirectory(at: selected, withIntermediateDirectories: true)
    let candidate = selected.appendingPathComponent("candidate.bin")
    try writeAllocatedFile(at: candidate, byteCount: 2_048)

    let parentLink = fixture.appendingPathComponent("parent-link", isDirectory: true)
    try FileManager.default.createSymbolicLink(at: parentLink, withDestinationURL: physicalRoot)
    let inventory = try scanFolder(parentLink.appendingPathComponent("selected", isDirectory: true))
    #expect(inventory.root.url?.path == selected.path)
    #expect(inventory.candidates.keys.contains(candidate))

    let finalLink = fixture.appendingPathComponent("final-link", isDirectory: true)
    try FileManager.default.createSymbolicLink(at: finalLink, withDestinationURL: physicalRoot)
    let failure = #expect(throws: SweepFailure.self) { try scanFolder(finalLink) }
    #expect(failure == .invalidScope)
}

@Test func scannerProtectsRestrictedAncestorsAndReportsUnreadableDirectories() throws {
    let fixture = try makeFixtureRoot()
    defer { try? FileManager.default.removeItem(at: fixture) }
    let allowedRoot = fixture.appendingPathComponent("selected", isDirectory: true)
    try FileManager.default.createDirectory(at: allowedRoot, withIntermediateDirectories: true)
    try writeAllocatedFile(at: allowedRoot.appendingPathComponent("candidate.bin"), byteCount: 2_048)

    let descriptor = open(allowedRoot.path, sweepDirectoryFlags)
    guard descriptor >= 0 else { throw sweepErrno(errno) }
    defer { close(descriptor) }
    let identity = try SweepIdentity.read(descriptor)
    let walker = SweepWalker(scanner: SweepScanner(runningBundlePaths: []), device: identity.device, accountSizes: true)
    let entry = try walker.directory(
        descriptor, identity: identity, path: allowedRoot.path, depth: 0, visible: true,
        name: allowedRoot.lastPathComponent, ancestorRestricted: true)
    var candidates: [URL: SweepCandidate] = [:]
    let protectedRoot = entry.makeNode(path: allowedRoot.path, index: &candidates)
    let protectedChild = try #require(protectedRoot.children.first { $0.name == "candidate.bin" })

    #expect(!protectedChild.canClean)
    #expect(candidates.isEmpty)

    let protectedParent = fixture.appendingPathComponent(".Trashes", isDirectory: true)
    let protectedSelection = protectedParent.appendingPathComponent("selected", isDirectory: true)
    try FileManager.default.createDirectory(at: protectedSelection, withIntermediateDirectories: true)
    try writeAllocatedFile(at: protectedSelection.appendingPathComponent("hidden.bin"), byteCount: 1_024)
    let pathProtected = try scanFolder(protectedSelection)
    let pathProtectedChild = try #require(pathProtected.root.children.first)
    #expect(!pathProtected.root.canClean)
    #expect(!pathProtectedChild.canClean)
    #expect(pathProtected.candidates.isEmpty)

    guard geteuid() != 0 else { return }
    let unreadable = fixture.appendingPathComponent("unreadable", isDirectory: true)
    try FileManager.default.createDirectory(at: unreadable, withIntermediateDirectories: true)
    try writeAllocatedFile(at: unreadable.appendingPathComponent("hidden.bin"), byteCount: 1_024)
    guard chmod(unreadable.path, mode_t(0)) == 0 else { throw sweepErrno(errno) }
    defer { _ = chmod(unreadable.path, mode_t(0o700)) }

    let inventory = try scanFolder(fixture)
    let unreadableNode = try #require(inventory.root.children.first { $0.name == unreadable.lastPathComponent })
    #expect(inventory.coverage.permissionDenied > 0)
    #expect(inventory.coverage.unreadableExamples.contains { $0.path == unreadable.path })
    #expect(!unreadableNode.isComplete)
    #expect(!unreadableNode.canClean)
    #expect(!inventory.candidates.keys.contains(unreadable))
}

@Test func walkerHonorsInjectedCancellationBeforeReading() throws {
    let root = try makeFixtureRoot()
    defer { try? FileManager.default.removeItem(at: root) }
    let descriptor = open(root.path, sweepDirectoryFlags)
    guard descriptor >= 0 else { throw sweepErrno(errno) }
    defer { close(descriptor) }
    let identity = try SweepIdentity.read(descriptor)
    let walker = SweepWalker(
        scanner: SweepScanner(runningBundlePaths: []), device: identity.device, accountSizes: true,
        checkCancellation: { throw CancellationError() })

    #expect(throws: CancellationError.self) {
        _ = try walker.directory(descriptor, identity: identity, path: root.path, depth: 0, visible: true)
    }
}

@Test func scannerSkipsEntriesOnOtherDevices() throws {
    let root = try makeFixtureRoot()
    defer { try? FileManager.default.removeItem(at: root) }
    let file = root.appendingPathComponent("foreign-volume-entry.bin")
    try writeAllocatedFile(at: file, byteCount: 1_024)

    let descriptor = open(root.path, sweepDirectoryFlags)
    guard descriptor >= 0 else { throw sweepErrno(errno) }
    defer { close(descriptor) }
    let identity = try SweepIdentity.read(descriptor)
    let otherDevice = identity.device == .max ? .min : identity.device + 1
    let walker = SweepWalker(scanner: SweepScanner(runningBundlePaths: []), device: otherDevice, accountSizes: true)
    let entry = try walker.directory(descriptor, identity: identity, path: root.path, depth: 0, visible: true)
    var candidates: [URL: SweepCandidate] = [:]
    let node = entry.makeNode(path: root.path, isScopeRoot: true, index: &candidates)
    let skipped = try #require(node.children.first)

    #expect(walker.coverage.skippedMounts == 1)
    if case .unavailable = skipped.kind {} else { Issue.record("A foreign-device entry was traversed.") }
    #expect(!skipped.canClean)
    #expect(candidates.isEmpty)
}

@Test func scannerMarksDirectoriesBeyondMaximumDepthIncomplete() throws {
    let root = try makeFixtureRoot()
    var deepest = root
    var directories: [URL] = []
    defer {
        try? FileManager.default.removeItem(at: deepest.appendingPathComponent("leaf.bin"))
        for directory in directories.reversed() { try? FileManager.default.removeItem(at: directory) }
        try? FileManager.default.removeItem(at: root)
    }
    for _ in 0...SweepWalker.maxDepth {
        deepest.appendPathComponent("d", isDirectory: true)
        try FileManager.default.createDirectory(at: deepest, withIntermediateDirectories: false)
        directories.append(deepest)
    }
    try writeAllocatedFile(at: deepest.appendingPathComponent("leaf.bin"), byteCount: 1_024)

    let inventory = try scanFolder(root)

    #expect(!inventory.root.isComplete)
    #expect(inventory.root.itemCount <= SweepWalker.maxDepth + 1)
    #expect(inventory.coverage.otherUnreadable > 0)
    #expect(!inventory.root.canClean)
}

@Test func noUnlinkFlagsProtectOnlyTheirNodeButRestrictedFlagsProtectDescendants() {
    var info = stat()
    info.st_mode = mode_t(S_IFDIR)
    info.st_flags = UInt32(SF_NOUNLINK)
    let noUnlink = SweepIdentity(info)
    #expect(noUnlink.hasProtectedFlags)
    #expect(noUnlink.isRestricted)
    #expect(!noUnlink.protectsDescendants)

    info.st_flags = UInt32(SF_RESTRICTED)
    let restricted = SweepIdentity(info)
    #expect(restricted.protectsDescendants)
}

@Test(.enabled(if: ProcessInfo.processInfo.environment["HALCYON_SWEEP_PERFORMANCE"] == "1"))
func scannerPerformanceMeasuresWallClockAndPeakRSS() throws {
    let root = try makeFixtureRoot()
    defer { try? FileManager.default.removeItem(at: root) }
    for directoryIndex in 0..<8 {
        let directory = root.appendingPathComponent("group-\(directoryIndex)", isDirectory: true)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        for fileIndex in 0..<128 {
            let file = directory.appendingPathComponent("entry-\(fileIndex).bin")
            try writeAllocatedFile(at: file, byteCount: 4 * 1_024)
        }
    }

    let peakBefore = try peakRSSBytes()
    let started = ContinuousClock.now
    let inventory = try scanFolder(root)
    let elapsed = started.duration(to: .now)
    let peakAfter = try peakRSSBytes()
    print("SweepScanner performance: elapsed=\(elapsed), peakRSSBefore=\(peakBefore) bytes, peakRSSAfter=\(peakAfter) bytes")
    #expect(inventory.root.itemCount == 1 + 8 + 8 * 128)
}

private func makeFixtureRoot() throws -> URL {
    let repository = URL(fileURLWithPath: #filePath)
        .deletingLastPathComponent()
        .deletingLastPathComponent()
        .deletingLastPathComponent()
    let root = repository
        .appendingPathComponent(".build", isDirectory: true)
        .appendingPathComponent("sweep-test-fixtures", isDirectory: true)
        .appendingPathComponent(UUID().uuidString, isDirectory: true)
    try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
    return root
}

private func scanFolder(_ root: URL, runningBundlePaths: [String] = []) throws -> SweepInventory {
    try SweepScanner(runningBundlePaths: runningBundlePaths).scan(.folder(root), progress: { _ in })
}

private func writeAllocatedFile(at url: URL, byteCount: Int) throws {
    var random = SystemRandomNumberGenerator()
    let contents = Data((0..<byteCount).map { _ in UInt8.random(in: UInt8.min...UInt8.max, using: &random) })
    guard FileManager.default.createFile(atPath: url.path, contents: contents) else {
        throw SweepFailure.fileSystem(code: EIO)
    }
}

private func createSparseFile(at url: URL, byteCount: Int64) throws {
    let descriptor = open(url.path, O_CREAT | O_EXCL | O_RDWR, mode_t(0o600))
    guard descriptor >= 0 else { throw sweepErrno(errno) }
    defer { close(descriptor) }
    guard ftruncate(descriptor, off_t(byteCount)) == 0 else { throw sweepErrno(errno) }
}

private func metadata(at url: URL) throws -> stat {
    var info = stat()
    guard lstat(url.path, &info) == 0 else { throw sweepErrno(errno) }
    return info
}

private func allocatedBytes(_ info: stat) -> Int64 {
    max(0, Int64(info.st_blocks)) * 512
}

private func peakRSSBytes() throws -> Int64 {
    var usage = rusage()
    guard getrusage(RUSAGE_SELF, &usage) == 0 else { throw sweepErrno(errno) }
    return Int64(usage.ru_maxrss)
}
