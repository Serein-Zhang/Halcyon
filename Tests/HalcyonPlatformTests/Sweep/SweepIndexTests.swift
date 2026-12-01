import CryptoKit
import Darwin
import Foundation
import Testing

@testable import HalcyonPlatform

private final class SweepIndexFixture {
    let directory: URL
    let store: SweepScanIndexStore

    var root: URL { directory.appendingPathComponent("root", isDirectory: true) }
    var index: URL { directory.appendingPathComponent("index", isDirectory: true) }
    var indexFile: URL { index.appendingPathComponent("recent") }
    var payload: URL { root.appendingPathComponent("payload", isDirectory: true) }
    var nested: URL { payload.appendingPathComponent("nested", isDirectory: true) }
    var body: URL { payload.appendingPathComponent("body.txt") }
    var leaf: URL { nested.appendingPathComponent("leaf.txt") }
    var keep: URL { root.appendingPathComponent("keep.txt") }

    init() throws {
        var project = URL(fileURLWithPath: #filePath)
        for _ in 0..<4 { project.deleteLastPathComponent() }
        let build = project.appendingPathComponent(".build", isDirectory: true)
        let files = FileManager.default
        try files.createDirectory(at: build, withIntermediateDirectories: true)
        var info = stat()
        let buildIsDirectory = lstat(build.path, &info) == 0 && SweepIdentity(info).isDirectory
        try #require(buildIsDirectory)
        let physicalPath = try #require(realpath(build.path, nil))
        defer { free(physicalPath) }
        let physicalBuild = URL(fileURLWithPath: String(cString: physicalPath), isDirectory: true)
        directory = physicalBuild.appendingPathComponent("sweep-index-\(UUID().uuidString)", isDirectory: true)
        store = SweepScanIndexStore(directory: directory.appendingPathComponent("index", isDirectory: true))

        try files.createDirectory(at: directory, withIntermediateDirectories: false,
                                  attributes: [.posixPermissions: 0o700])
        do {
            try files.createDirectory(at: index, withIntermediateDirectories: false,
                                      attributes: [.posixPermissions: 0o700])
            try files.createDirectory(at: nested, withIntermediateDirectories: true)
            try Data("keep".utf8).write(to: keep)
            try Data("body".utf8).write(to: body)
            try Data("nested leaf".utf8).write(to: leaf)
        } catch {
            try? files.removeItem(at: directory)
            throw error
        }
    }

    deinit {
        try? FileManager.default.removeItem(at: directory)
    }

    func scan(
        at scope: URL? = nil, using indexStore: SweepScanIndexStore? = nil,
        onProgress: ((SweepScanProgress) -> Void)? = nil
    ) throws -> (inventory: SweepInventory, updates: [SweepScanProgress]) {
        let scanner = SweepScanner(runningBundlePaths: [], indexStore: indexStore ?? store)
        var updates: [SweepScanProgress] = []
        let inventory = try scanner.scan(.folder(scope ?? root)) { update in
            updates.append(update)
            onProgress?(update)
        }
        return (inventory, updates)
    }

    func expectFreshMatch(_ actual: SweepInventory, at scope: URL? = nil) throws {
        let selected = scope ?? root
        let fresh = try SweepScanner(runningBundlePaths: []).scan(.folder(selected)) { _ in }
        #expect(actual.root.url == selected)
        #expect(actual.root == fresh.root)
        #expect(actual.coverage == fresh.coverage)
        #expect(actual.coverage == SweepScanCoverage())
        #expect(actual.root.isComplete)
        let usage = try #require(actual.root.usage)
        #expect(usage.logical > 0)
        try #require(!fresh.candidates.isEmpty)
        #expect(Set(actual.candidates.keys) == Set(fresh.candidates.keys))
        for (url, expected) in fresh.candidates {
            let candidate = try #require(actual.candidates[url])
            #expect(candidate.url == expected.url)
            #expect(candidate.identity == expected.identity)
            #expect(candidate.digest == expected.digest)
            #expect(candidate.usage == expected.usage)
            #expect(candidate.isTrashOnly == expected.isTrashOnly)
        }
    }

    func identity(at url: URL) throws -> SweepIdentity {
        var info = stat()
        let status = lstat(url.path, &info)
        try #require(status == 0)
        return SweepIdentity(info)
    }

    func session(using store: SweepScanIndexStore) throws -> SweepIndexSession {
        let fd = open(root.path, sweepAbsoluteDirectoryFlags)
        try #require(fd >= 0)
        defer { close(fd) }
        return try store.begin(path: root.path, root: SweepIdentity.read(fd), fd: fd)
    }
}

private func expectReadOnlyPreview(_ updates: [SweepScanProgress], of previous: SweepInventory) throws {
    let update = try #require(updates.first)
    try #require(update.cachedAt != nil)
    let preview = try #require(update.partialRoot)
    #expect(update.currentPath == previous.root.url?.path)
    #expect(update.items == 0)
    #expect(update.usage == .zero)
    try #require(previous.root.children.contains { $0.canClean })
    func compare(_ cached: SweepNode, _ original: SweepNode) {
        #expect(cached.id == original.id)
        #expect(cached.usage == original.usage)
        #expect(cached.itemCount == original.itemCount)
        #expect(cached.safety == .protectedReadOnly)
        #expect(!cached.canClean)
        #expect(cached.children.map(\.id) == original.children.map(\.id))
        for (cachedChild, originalChild) in zip(cached.children, original.children) {
            compare(cachedChild, originalChild)
        }
    }
    compare(preview, previous.root)
}

@Suite struct SweepIndexTests {
    enum Mutation: CaseIterable, Sendable {
        case addFile, removeFile, renameFile, moveSubtreeOut, growFileInPlace
    }

    @Test func partialResultsAreReadOnlyAndCancellationNeverCommitsThem() async throws {
        let fixture = try SweepIndexFixture()
        for i in 0..<256 {
            try Data([0x5a]).write(to: fixture.payload.appendingPathComponent("piece-\(i)"))
        }
        let url = fixture.root
        let scanner = SweepScanner(runningBundlePaths: [], indexStore: fixture.store)
        let (progress, cancelled) = try await Task.detached {
            var first: SweepScanProgress?
            do {
                _ = try scanner.scan(.folder(url)) { update in
                    guard update.cachedAt == nil, update.partialRoot?.children.isEmpty == false else { return }
                    first = update
                    withUnsafeCurrentTask { $0?.cancel() }
                }
                return (first, false)
            } catch is CancellationError {
                return (first, true)
            }
        }.value
        #expect(cancelled)
        let measured = try #require(progress)
        let partial = try #require(measured.partialRoot)
        #expect(measured.items > 0 && measured.items < 256)
        #expect(measured.usage.logical > 0 && measured.currentPath != nil)
        #expect(!partial.isComplete && !partial.canClean)
        #expect(partial.children.allSatisfy { !$0.canClean })
        #expect(!FileManager.default.fileExists(atPath: fixture.indexFile.path))
    }

    @Test func wideDirectoryMetadataKeepsPhysicalSizesAndEnumerationOrder() throws {
        let fixture = try SweepIndexFixture()
        for i in 0..<96 {
            try Data(repeating: UInt8(i), count: i + 1).write(to: fixture.root.appendingPathComponent("file-\(i)"))
        }
        try FileManager.default.linkItem(at: fixture.body, to: fixture.root.appendingPathComponent("linked-body"))
        try FileManager.default.createSymbolicLink(at: fixture.root.appendingPathComponent("symbolic-dir"),
                                                   withDestinationURL: fixture.payload)
        for _ in 0..<2 {
            let measured = try fixture.scan()
            try fixture.expectFreshMatch(measured.inventory)
            #expect(measured.inventory.root.itemCount == 104)
        }
    }

    @Test(arguments: Mutation.allCases)
    func indexedScanMatchesFreshAfterMutation(_ mutation: Mutation) throws {
        let fixture = try SweepIndexFixture()
        let cold = try fixture.scan().inventory
        let oldBody = try #require(cold.candidates[fixture.body])
        let oldPayload = try #require(cold.candidates[fixture.payload])
        let oldRoot = try fixture.identity(at: fixture.root)
        let oldUsage = try #require(cold.root.usage)
        var expectedPaths = Set([fixture.keep, fixture.payload, fixture.nested, fixture.body, fixture.leaf])
        #expect(Set(cold.candidates.keys) == expectedPaths)
        var expectedLogical = oldUsage.logical
        let files = FileManager.default
        let renamed = fixture.payload.appendingPathComponent("renamed.txt")
        let added = fixture.payload.appendingPathComponent("added.txt")

        switch mutation {
        case .addFile:
            let contents = Data("new file".utf8)
            try contents.write(to: added)
            expectedPaths.insert(added)
            expectedLogical += Int64(contents.count)
        case .removeFile:
            try files.removeItem(at: fixture.body)
            expectedPaths.remove(fixture.body)
            expectedLogical -= oldBody.usage.logical
        case .renameFile:
            try files.moveItem(at: fixture.body, to: renamed)
            expectedPaths.remove(fixture.body)
            expectedPaths.insert(renamed)
        case .moveSubtreeOut:
            let moved = fixture.directory.appendingPathComponent("detached", isDirectory: true)
            try files.moveItem(at: fixture.payload, to: moved)
            #expect(files.fileExists(atPath: moved.appendingPathComponent("nested/leaf.txt").path))
            expectedPaths.subtract([fixture.payload, fixture.nested, fixture.body, fixture.leaf])
            expectedLogical -= oldPayload.usage.logical
        case .growFileInPlace:
            let handle = try FileHandle(forWritingTo: fixture.body)
            defer { try? handle.close() }
            try handle.seekToEnd()
            let appended = Data(repeating: 0x78, count: 16_384)
            try handle.write(contentsOf: appended)
            expectedLogical += Int64(appended.count)
            #expect(try fixture.identity(at: fixture.root) == oldRoot)
            #expect(try fixture.identity(at: fixture.payload) == oldPayload.identity)
        }

        let warm = try fixture.scan()
        try expectReadOnlyPreview(warm.updates, of: cold)
        try fixture.expectFreshMatch(warm.inventory)
        #expect(Set(warm.inventory.candidates.keys) == expectedPaths)
        #expect(warm.inventory.root.usage?.logical == expectedLogical)
        if mutation == .growFileInPlace {
            let newBody = try #require(warm.inventory.candidates[fixture.body])
            let newPayload = try #require(warm.inventory.candidates[fixture.payload])
            let previousDigest = try #require(oldPayload.digest)
            let currentDigest = try #require(newPayload.digest)
            #expect(newBody.identity.sameObject(as: oldBody.identity))
            #expect(newBody.usage.logical > oldBody.usage.logical)
            #expect(currentDigest != previousDigest)
        }
    }

    @Test func warmScanShowsDatedReadOnlyPreviewAndCanReuseCompletedNames() throws {
        let fixture = try SweepIndexFixture()
        let rootIdentity = try fixture.identity(at: fixture.root)
        let payloadIdentity = try fixture.identity(at: fixture.payload)
        let emptySession = try fixture.session(using: fixture.store)
        #expect(emptySession.names(for: rootIdentity) == nil)
        let cold = try fixture.scan()
        #expect(!cold.updates.contains { $0.cachedAt != nil })
        try fixture.expectFreshMatch(cold.inventory)

        let session = try fixture.session(using: fixture.store)
        var volume = statfs()
        let status = statfs(fixture.root.path, &volume)
        try #require(status == 0)
        let isAPFS = withUnsafeBytes(of: &volume.f_fstypename) { $0.starts(with: [97, 112, 102, 115, 0]) }
        if isAPFS {
            let rootNames = try #require(session.names(for: rootIdentity))
            let payloadNames = try #require(session.names(for: payloadIdentity))
            #expect(rootNames.sorted() == ["keep.txt", "payload"])
            #expect(payloadNames.sorted() == ["body.txt", "nested"])
        } else {
            #expect(session.names(for: rootIdentity) == nil)
            #expect(session.names(for: payloadIdentity) == nil)
        }
        let warm = try fixture.scan()
        try expectReadOnlyPreview(warm.updates, of: cold.inventory)
        try fixture.expectFreshMatch(warm.inventory)
    }

    @Test func damagedIndexIsIgnoredAndRebuiltFromTheLiveTree() throws {
        let fixture = try SweepIndexFixture()
        _ = try fixture.scan()
        do {
            let handle = try FileHandle(forUpdating: fixture.indexFile)
            defer { try? handle.close() }
            // Leave the format byte and payload intact and corrupt only the checksum.
            try handle.seek(toOffset: 1)
            let byte = try #require(handle.read(upToCount: 1)?.first)
            try handle.seek(toOffset: 1)
            try handle.write(contentsOf: Data([byte ^ 0xff]))
        }
        try FileManager.default.removeItem(at: fixture.body)
        let recovered = try fixture.scan()
        #expect(!recovered.updates.contains { $0.cachedAt != nil })
        #expect(recovered.inventory.candidates[fixture.body] == nil)
        try fixture.expectFreshMatch(recovered.inventory)
        let warm = try fixture.scan()
        try expectReadOnlyPreview(warm.updates, of: recovered.inventory)
        try fixture.expectFreshMatch(warm.inventory)
    }

    @Test func clearedIndexDoesNotRestoreTheOldPreviewOrCandidates() throws {
        let fixture = try SweepIndexFixture()
        _ = try fixture.scan()
        try #require(FileManager.default.fileExists(atPath: fixture.indexFile.path))
        try fixture.store.clear()
        #expect(!FileManager.default.fileExists(atPath: fixture.indexFile.path))
        try FileManager.default.removeItem(at: fixture.body)

        let cleared = try fixture.scan()
        #expect(!cleared.updates.contains { $0.cachedAt != nil })
        #expect(cleared.inventory.candidates[fixture.body] == nil)
        try fixture.expectFreshMatch(cleared.inventory)
    }

    @Test(arguments: [false, true])
    func changingRootDoesNotRestoreThePreviousScope(replaceAtSamePath: Bool) throws {
        let fixture = try SweepIndexFixture()
        let old = try fixture.scan().inventory
        try #require(!old.candidates.isEmpty)
        try #require(FileManager.default.fileExists(atPath: fixture.indexFile.path))
        let files = FileManager.default
        let otherRoot = fixture.directory.appendingPathComponent("other", isDirectory: true)
        if replaceAtSamePath { try files.moveItem(at: fixture.root, to: otherRoot) }
        let newRoot = replaceAtSamePath ? fixture.root : otherRoot
        try files.createDirectory(at: newRoot, withIntermediateDirectories: false)
        let newFile = newRoot.appendingPathComponent("new-scope.txt")
        try Data("new scope".utf8).write(to: newFile)

        let changed = try fixture.scan(at: newRoot)
        #expect(!changed.updates.contains { $0.cachedAt != nil })
        #expect(Set(changed.inventory.candidates.keys) == Set([newFile]))
        try fixture.expectFreshMatch(changed.inventory, at: newRoot)
    }

    @Test func restartedStoreShowsOnlyAReadOnlyPreviewUntilTheLiveScanReturns() throws {
        let fixture = try SweepIndexFixture()
        let old = try fixture.scan().inventory
        try #require(old.candidates[fixture.body] != nil)
        let restarted = SweepScanIndexStore(directory: fixture.index)
        let payloadIdentity = try fixture.identity(at: fixture.payload)
        let session = try fixture.session(using: restarted)
        #expect(session.names(for: payloadIdentity) == nil)
        try FileManager.default.removeItem(at: fixture.body)

        let live = try fixture.scan(using: restarted)
        try expectReadOnlyPreview(live.updates, of: old)
        #expect(live.inventory.candidates[fixture.body] == nil)
        try fixture.expectFreshMatch(live.inventory)
    }

    @Test func clearingDuringAnInFlightScanDoesNotLetItRepopulateTheIndex() throws {
        let fixture = try SweepIndexFixture()
        let initial = try fixture.scan().inventory
        var cleared: Result<Void, Error>?
        let inFlight = try fixture.scan { update in
            if update.cachedAt != nil { cleared = Result { try fixture.store.clear() } }
        }
        try #require(cleared).get()
        try expectReadOnlyPreview(inFlight.updates, of: initial)
        try fixture.expectFreshMatch(inFlight.inventory)
        #expect(!FileManager.default.fileExists(atPath: fixture.indexFile.path))
        let session = try fixture.session(using: fixture.store)
        let payloadIdentity = try fixture.identity(at: fixture.payload)
        #expect(session.names(for: payloadIdentity) == nil)

        let next = try fixture.scan()
        #expect(!next.updates.contains { $0.cachedAt != nil })
        try fixture.expectFreshMatch(next.inventory)
        let warm = try fixture.scan()
        try expectReadOnlyPreview(warm.updates, of: next.inventory)
        try fixture.expectFreshMatch(warm.inventory)
    }
}
