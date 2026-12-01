import CoreServices
import Darwin
import Foundation
import Testing
import os

@testable import HalcyonPlatform

private final class SweepFixtureJournal: SweepEventJournal, @unchecked Sendable {
    let device: Int32
    let root: String
    private let lock = NSLock()
    private var state: (cursor: SweepJournalCursor, windows: [UInt64: SweepJournalBatch])

    init(device: Int32, root: String, cursor: SweepJournalCursor, since: UInt64, batch: SweepJournalBatch?) {
        self.device = device
        self.root = root
        var windows = [cursor.id: SweepJournalBatch(end: cursor, historyDone: true, events: [])]
        if let batch { windows[since] = batch }
        state = (cursor, windows)
    }

    func checkpoint(device: Int32) -> SweepJournalCursor? {
        guard device == self.device else { return nil }
        return lock.withLock { state.cursor }
    }

    func replay(device: Int32, since: SweepJournalCursor, root: String) -> SweepJournalBatch? {
        guard device == self.device, root == self.root else { return nil }
        return lock.withLock { since.database == state.cursor.database ? state.windows[since.id] : nil }
    }

    func advance(to cursor: SweepJournalCursor, events: [SweepJournalEvent]) {
        lock.withLock {
            state = (cursor, [
                state.cursor.id: SweepJournalBatch(end: cursor, historyDone: true, events: events),
                cursor.id: SweepJournalBatch(end: cursor, historyDone: true, events: []),
            ])
        }
    }
}

private final class SweepRecordedJournal: SweepEventJournal {
    let base: SweepSystemJournal
    private let steps = OSAllocatedUnfairLock(initialState: [String]())

    init(index: URL) { base = SweepSystemJournal(indexDirectory: index) }

    var trace: String { steps.withLock { $0.joined(separator: " | ") } }

    func checkpoint(device: Int32) -> SweepJournalCursor? {
        let result = base.checkpoint(device: device)
        steps.withLock { $0.append("checkpoint \(result?.id.description ?? "nil")") }
        return result
    }

    func replay(device: Int32, since: SweepJournalCursor, root: String) -> SweepJournalBatch? {
        let batch = base.replay(device: device, since: since, root: root)
        let events = batch?.events.prefix(24).map {
            let path = $0.path.hasPrefix(root) ? String($0.path.dropFirst(root.count)) : "<outside>"
            return "\(path):\($0.flags)"
        }.joined(separator: ", ") ?? "no replay"
        steps.withLock { $0.append("\(since.id)→\(batch?.end.id.description ?? "nil"): \(events)") }
        return batch
    }
}

private final class SweepIncrementalFixture {
    static let shards = ["left", "left-neighbor", "right"]
    static let appendedBytes = 16_384

    let directory: URL
    let root: URL
    let device: Int32
    let database = UUID()
    let volume = UUID()

    var index: URL { directory.appendingPathComponent("index", isDirectory: true) }
    var indexFile: URL { index.appendingPathComponent("recent", isDirectory: false) }
    var anchor: SweepJournalCursor { cursor(100) }

    init() throws {
        var project = URL(fileURLWithPath: #filePath)
        for _ in 0..<4 { project.deleteLastPathComponent() }
        let build = project.appendingPathComponent(".build", isDirectory: true)
        let files = FileManager.default
        try files.createDirectory(at: build, withIntermediateDirectories: true)
        var buildInfo = stat()
        let buildStatus = lstat(build.path, &buildInfo)
        try #require(buildStatus == 0 && SweepIdentity(buildInfo).isDirectory)
        let physical = try #require(realpath(build.path, nil))
        defer { free(physical) }
        let physicalBuild = URL(fileURLWithPath: String(cString: physical), isDirectory: true)
        let directory = physicalBuild.appendingPathComponent("sweep-incremental-\(UUID().uuidString)", isDirectory: true)
        let root = directory.appendingPathComponent("root", isDirectory: true)
        try files.createDirectory(at: directory, withIntermediateDirectories: false,
                                  attributes: [.posixPermissions: 0o700])
        do {
            for name in Self.shards {
                try Self.populate(root.appendingPathComponent("trunk/groups/\(name)", isDirectory: true))
            }
            var info = stat()
            let status = lstat(root.path, &info)
            try #require(status == 0)
            self.directory = directory
            self.root = root
            device = info.st_dev
        } catch {
            try? files.removeItem(at: directory)
            throw error
        }
    }

    deinit { try? FileManager.default.removeItem(at: directory) }

    static func populate(_ shard: URL) throws {
        let deep = shard.appendingPathComponent("nested/inner", isDirectory: true)
        try FileManager.default.createDirectory(at: deep, withIntermediateDirectories: true)
        try Data(repeating: 0x51, count: 4096).write(to: deep.appendingPathComponent("payload.dat"))
    }

    func shard(_ name: String) -> URL {
        root.appendingPathComponent("trunk/groups/\(name)", isDirectory: true)
    }

    func payload(_ name: String = "left") -> URL {
        shard(name).appendingPathComponent("nested/inner/payload.dat", isDirectory: false)
    }

    func eventRelativeRoot() throws -> String {
        let fd = open(root.path, sweepAbsoluteDirectoryFlags)
        try #require(fd >= 0)
        defer { close(fd) }
        var volume = try SweepTraversalVolume.read(fd)
        let mount = try #require(SweepJournalScope.mountPath(&volume))
        let physical = try #require(SweepJournalScope.physicalPath(fd))
        let relative = try #require(SweepJournalScope.relativePhysical(physical, mount: mount))
        return String(decoding: relative, as: UTF8.self)
    }

    func growDeepFile(_ name: String = "left") throws {
        let handle = try FileHandle(forWritingTo: payload(name))
        defer { try? handle.close() }
        try handle.seekToEnd()
        try handle.write(contentsOf: Data(repeating: 0x72, count: Self.appendedBytes))
    }

    func cursor(_ id: UInt64) -> SweepJournalCursor { SweepJournalCursor(database: database, id: id) }

    func journal(
        cursor: SweepJournalCursor, batch: SweepJournalBatch?, since: UInt64 = 100, device: Int32? = nil
    ) -> SweepFixtureJournal {
        SweepFixtureJournal(device: device ?? self.device, root: root.path, cursor: cursor, since: since, batch: batch)
    }

    func replaying(_ events: [SweepJournalEvent] = [], since: UInt64 = 100, endingAt id: UInt64 = 200) -> SweepFixtureJournal {
        let end = cursor(id)
        return journal(cursor: end, batch: SweepJournalBatch(end: end, historyDone: true, events: events), since: since)
    }

    func seed(volumeToken: @escaping @Sendable (UUID) -> UUID = { $0 }) throws -> SweepInventory {
        let initial = try indexed(journal(cursor: anchor, batch: nil), volumeToken: volumeToken)
        expectNoReuse(initial)
        try expectFreshMatch(initial)
        try #require(initial.root.isComplete)
        try #require(FileManager.default.fileExists(atPath: indexFile.path))
        return initial
    }

    func indexed(
        _ journal: any SweepEventJournal, running: [String] = [],
        volumeToken: @escaping @Sendable (UUID) -> UUID = { $0 },
        progress: @escaping (SweepScanProgress) -> Void = { _ in }
    ) throws -> SweepInventory {
        let store = SweepScanIndexStore(directory: index, journal: journal, volumeToken: volumeToken)
        defer { store.waitForPendingWrites() }
        return try scan(store, running: running, progress: progress)
    }

    private func scan(
        _ store: SweepScanIndexStore? = nil, running: [String],
        progress: @escaping (SweepScanProgress) -> Void = { _ in }
    ) throws -> SweepInventory {
        let applications = SweepRunningApplications(paths: running, includeDataOwners: false)
        return try SweepScanner(applications: applications, indexStore: store).scan(.folder(root), progress: progress)
    }

    func expectFreshMatch(_ actual: SweepInventory, running: [String] = []) throws {
        let expected = try scan(running: running)
        #expect(actual.root == expected.root)
        #expect(actual.root.itemCount == expected.root.itemCount)
        #expect(actual.root.usage == expected.root.usage)
        #expect(actual.coverage == expected.coverage)
        #expect(Set(actual.candidates.keys) == Set(expected.candidates.keys))
        for (url, cold) in expected.candidates {
            let candidate = try #require(actual.candidates[url], "扫描遗漏候选：\(url.path)")
            #expect(candidate.url == cold.url)
            #expect(candidate.usage == cold.usage)
            #expect(candidate.identity == cold.identity)
            #expect(candidate.isTrashOnly == cold.isTrashOnly)
            if candidate.digest == nil && cold.digest != nil {
                #expect(candidate.reuseProof != nil, "快照候选缺少实时校验所需的证据：\(url.path)")
            } else {
                #expect(candidate.digest == cold.digest)
            }
        }
    }

    func expectReused(_ names: [String], in inventory: SweepInventory) throws {
        let displayed = inventory.root.children.flatMap(\.children).flatMap(\.children)
        var reusedItems = 0
        for name in names {
            let url = shard(name)
            let node = try #require(displayed.first { $0.url == url })
            let candidate = try #require(inventory.candidates[url])
            #expect(node.isComplete && node.canClean && node.children.isEmpty && node.itemCount > 1)
            #expect(candidate.reuseProof != nil, "展示深度 3 的未变目录未命中：\(url.path)")
            reusedItems += node.itemCount
        }
        #expect(inventory.reusedSubtrees >= names.count)
        #expect(inventory.reusedItems >= reusedItems)
        #expect(inventory.reusedItems <= inventory.root.itemCount)
    }

    func expectLive(_ name: String, in inventory: SweepInventory) throws {
        let candidate = try #require(inventory.candidates[shard(name)])
        #expect(candidate.digest != nil)
        #expect(candidate.reuseProof == nil)
    }
}

private func expectNoReuse(_ inventory: SweepInventory) {
    #expect(inventory.reusedSubtrees == 0)
    #expect(inventory.reusedItems == 0)
    #expect(inventory.candidates.values.allSatisfy { $0.reuseProof == nil })
}

private func event(_ url: URL, _ flags: UInt32) -> SweepJournalEvent {
    SweepJournalEvent(path: url.path, flags: flags)
}

@Suite struct SweepIncrementalTests {
    @Test func unchangedReopenReusesCleanableShards() throws {
        let fixture = try SweepIncrementalFixture()
        let cold = try fixture.seed()
        let warm = try fixture.indexed(fixture.replaying())
        try fixture.expectFreshMatch(warm)
        try fixture.expectReused(SweepIncrementalFixture.shards, in: warm)
        #expect(warm.root == cold.root)
        #expect(!warm.candidates.isEmpty)
    }

    enum Mutation: CaseIterable {
        case add, remove, rename, moveTreeIn, moveTreeOut
    }

    @Test(arguments: Mutation.allCases)
    func localMutationsRewalkOnlyTheirBranch(_ mutation: Mutation) throws {
        let fixture = try SweepIncrementalFixture()
        _ = try fixture.seed()
        let files = FileManager.default
        let payload = fixture.payload()
        let sibling = payload.deletingLastPathComponent().appendingPathComponent("new.dat", isDirectory: false)
        let nested = fixture.shard("left").appendingPathComponent("nested", isDirectory: true)
        let detached = fixture.directory.appendingPathComponent("detached", isDirectory: true)
        let events: [SweepJournalEvent]
        switch mutation {
        case .add:
            try Data([0x42]).write(to: sibling)
            events = [event(sibling, UInt32(kFSEventStreamEventFlagItemCreated))]
        case .remove:
            try files.removeItem(at: payload)
            events = [event(payload, UInt32(kFSEventStreamEventFlagItemRemoved))]
        case .rename:
            try files.moveItem(at: payload, to: sibling)
            events = [payload, sibling].map { event($0, UInt32(kFSEventStreamEventFlagItemRenamed)) }
        case .moveTreeIn:
            let subtree = nested.appendingPathComponent("inner/moved", isDirectory: true)
            try SweepIncrementalFixture.populate(detached)
            try files.moveItem(at: detached, to: subtree)
            let flags = UInt32(kFSEventStreamEventFlagItemRenamed | kFSEventStreamEventFlagItemIsDir)
            events = [event(detached, flags), event(subtree, flags)]
        case .moveTreeOut:
            try files.moveItem(at: nested, to: detached)
            let flags = UInt32(kFSEventStreamEventFlagItemRenamed | kFSEventStreamEventFlagItemIsDir)
            events = [event(nested, flags), event(detached, flags)]
        }
        let warm = try fixture.indexed(fixture.replaying(events))
        try fixture.expectFreshMatch(warm)
        try fixture.expectLive("left", in: warm)
        try fixture.expectReused(["left-neighbor", "right"], in: warm)
    }

    @Test func deepWriteInvalidatesAnIssuedProofWithoutChangingItsDirectoryIdentity() throws {
        let fixture = try SweepIncrementalFixture()
        let cold = try fixture.seed()
        let journal = fixture.replaying()
        let warm = try fixture.indexed(journal)
        try fixture.expectFreshMatch(warm)
        try fixture.expectReused(SweepIncrementalFixture.shards, in: warm)
        let left = try #require(warm.candidates[fixture.shard("left")])
        let right = try #require(warm.candidates[fixture.shard("right")])
        let leftProof = try #require(left.reuseProof)
        let rightProof = try #require(right.reuseProof)
        try leftProof.validate(path: left.url.path)

        try fixture.growDeepFile()
        journal.advance(to: fixture.cursor(300), events: [event(fixture.payload(), UInt32(kFSEventStreamEventFlagItemModified))])
        #expect(throws: SweepFailure.changedSinceScan) { try leftProof.validate(path: left.url.path) }
        try rightProof.validate(path: right.url.path)
        let changed = try fixture.indexed(journal)
        try fixture.expectFreshMatch(changed)
        try fixture.expectLive("left", in: changed)
        try fixture.expectReused(["left-neighbor", "right"], in: changed)
        let updated = try #require(changed.candidates[left.url])
        #expect(updated.identity == left.identity)
        #expect(updated.usage.logical == left.usage.logical + Int64(SweepIncrementalFixture.appendedBytes))
        #expect(updated.digest != cold.candidates[left.url]?.digest)
    }

    @Test func changeDuringWarmScanCannotHideBehindThePublishedCursor() throws {
        let fixture = try SweepIncrementalFixture()
        let cold = try fixture.seed()
        let journal = fixture.replaying()
        var mutation: Result<Void, Error>?
        let changed = try fixture.indexed(journal, progress: { update in
            // The first history replay completed, but the walker has not opened any shard yet.
            guard update.cachedAt != nil, mutation == nil else { return }
            mutation = Result {
                try fixture.growDeepFile()
                journal.advance(to: fixture.cursor(300),
                                events: [event(fixture.payload(), UInt32(kFSEventStreamEventFlagItemModified))])
            }
        })
        try #require(mutation, "缺少已读取快照的进度回调，未触发扫描期间的写入").get()
        try fixture.expectFreshMatch(changed)
        try fixture.expectLive("left", in: changed)
        #expect(changed.root.usage?.logical == cold.root.usage.map { $0.logical + Int64(SweepIncrementalFixture.appendedBytes) })
    }

    enum HistoryFailure: CaseIterable {
        case unavailable, unfinished, truncated, olderThanSnapshot, otherDatabase
    }

    @Test(arguments: HistoryFailure.allCases)
    func discontinuousHistoryForcesFullScan(_ failure: HistoryFailure) throws {
        let fixture = try SweepIncrementalFixture()
        _ = try fixture.seed()
        try fixture.growDeepFile()
        let end = fixture.cursor(200)
        let batch: SweepJournalBatch?
        switch failure {
        case .unavailable: batch = nil
        case .unfinished: batch = SweepJournalBatch(end: end, historyDone: false, events: [])
        case .truncated: batch = SweepJournalBatch(end: fixture.cursor(150), historyDone: true, events: [])
        case .olderThanSnapshot: batch = SweepJournalBatch(end: fixture.cursor(99), historyDone: true, events: [])
        case .otherDatabase:
            batch = SweepJournalBatch(end: SweepJournalCursor(database: UUID(), id: end.id), historyDone: true, events: [])
        }
        let fallback = try fixture.indexed(fixture.journal(cursor: end, batch: batch))
        expectNoReuse(fallback)
        try fixture.expectFreshMatch(fallback)
    }

    @Test(arguments: [
        UInt32(kFSEventStreamEventFlagUserDropped), UInt32(kFSEventStreamEventFlagKernelDropped),
        UInt32(kFSEventStreamEventFlagEventIdsWrapped), UInt32(kFSEventStreamEventFlagRootChanged),
    ])
    func globalHistoryFlagsForbidReuse(_ flag: UInt32) throws {
        let fixture = try SweepIncrementalFixture()
        _ = try fixture.seed()
        try fixture.growDeepFile()
        let fallback = try fixture.indexed(fixture.replaying([SweepJournalEvent(path: "/", flags: flag)]))
        expectNoReuse(fallback)
        try fixture.expectFreshMatch(fallback)
    }

    enum ScopeMismatch: CaseIterable {
        case journalDevice, journalDatabase, physicalVolumeUUID
    }

    @Test(arguments: ScopeMismatch.allCases)
    func changedScopeCannotReusePersistentShards(_ mismatch: ScopeMismatch) throws {
        let fixture = try SweepIncrementalFixture()
        let originalVolume = fixture.volume
        _ = try fixture.seed(volumeToken: { _ in originalVolume })
        try fixture.growDeepFile()
        let end: SweepJournalCursor = mismatch == .journalDatabase
            ? SweepJournalCursor(database: UUID(), id: 200) : fixture.cursor(200)
        let journal = fixture.journal(
            cursor: end, batch: SweepJournalBatch(end: end, historyDone: true, events: []),
            device: mismatch == .journalDevice ? fixture.device ^ 1 : fixture.device)
        let observedVolume = mismatch == .physicalVolumeUUID ? UUID() : originalVolume
        let fallback = try fixture.indexed(journal, volumeToken: { _ in observedVolume })
        expectNoReuse(fallback)
        try fixture.expectFreshMatch(fallback)
    }

    @Test func modeledCrossVolumeMoveIsRemovalAndCreationInSeparateHistories() throws {
        let source = try SweepIncrementalFixture()
        let destination = try SweepIncrementalFixture()
        let fromVolume = source.volume
        let toVolume = destination.volume
        #expect(source.device == destination.device, "本测试用同一物理卷模拟两个设备，不挂载真实卷")
        _ = try source.seed(volumeToken: { _ in fromVolume })
        _ = try destination.seed(volumeToken: { _ in toVolume })
        let removed = source.shard("left")
        let added = destination.shard("incoming")
        try FileManager.default.copyItem(at: removed, to: added)
        try FileManager.default.removeItem(at: removed)
        let leaving = source.replaying([event(removed, UInt32(kFSEventStreamEventFlagItemRemoved | kFSEventStreamEventFlagItemIsDir))])
        let arriving = destination.replaying([event(added, UInt32(kFSEventStreamEventFlagItemCreated | kFSEventStreamEventFlagItemIsDir))])
        let afterSource = try source.indexed(leaving, volumeToken: { _ in fromVolume })
        let afterDestination = try destination.indexed(arriving, volumeToken: { _ in toVolume })
        try source.expectFreshMatch(afterSource)
        try destination.expectFreshMatch(afterDestination)
        #expect(afterSource.candidates[removed] == nil)
        try destination.expectLive("incoming", in: afterDestination)
        try source.expectReused(["left-neighbor", "right"], in: afterSource)
        try destination.expectReused(SweepIncrementalFixture.shards, in: afterDestination)
    }

    @Test(arguments: [
        UInt32(kFSEventStreamEventFlagMount), UInt32(kFSEventStreamEventFlagUnmount),
        UInt32(kFSEventStreamEventFlagMustScanSubDirs),
    ])
    func modeledMountAndSubdirectoryFlagsInvalidateTheIntersectingShard(_ flag: UInt32) throws {
        let fixture = try SweepIncrementalFixture()
        _ = try fixture.seed()
        try fixture.growDeepFile()
        let warm = try fixture.indexed(fixture.replaying([event(fixture.shard("left"), flag)]))
        try fixture.expectFreshMatch(warm)
        try fixture.expectLive("left", in: warm)
        #expect(warm.coverage.skippedMounts == 0, "仅注入事件标志，没有挂载真实卷")
    }

    enum IndexDamage: CaseIterable {
        case version, checksum
    }

    @Test(arguments: IndexDamage.allCases)
    func corruptPersistentIndexFallsBackAndCanBeRebuilt(_ damage: IndexDamage) throws {
        let fixture = try SweepIncrementalFixture()
        _ = try fixture.seed()
        do {
            let handle = try FileHandle(forUpdating: fixture.indexFile)
            defer { try? handle.close() }
            let offset: UInt64 = damage == .version ? 0 : 1
            try handle.seek(toOffset: offset)
            let byte = try #require(handle.read(upToCount: 1)?.first)
            try handle.seek(toOffset: offset)
            try handle.write(contentsOf: Data([byte ^ 0xff]))
        }
        try fixture.growDeepFile()
        let fallback = try fixture.indexed(fixture.replaying())
        expectNoReuse(fallback)
        try fixture.expectFreshMatch(fallback)
        let rebuilt = try fixture.indexed(fixture.replaying(since: 200, endingAt: 300))
        try fixture.expectFreshMatch(rebuilt)
        try fixture.expectReused(SweepIncrementalFixture.shards, in: rebuilt)
    }

    @Test func existingHardLinksAreCountedOnceAndTheirShardIsNotReused() throws {
        let fixture = try SweepIncrementalFixture()
        let payload = fixture.payload()
        let alias = payload.deletingLastPathComponent().appendingPathComponent("alias.dat", isDirectory: false)
        let beforeLink = try fixture.seed()
        try FileManager.default.linkItem(at: payload, to: alias)
        let localEvent = event(alias, UInt32(kFSEventStreamEventFlagItemCreated | kFSEventStreamEventFlagItemIsHardlink))
        let afterLink = try fixture.indexed(fixture.replaying([localEvent]))
        expectNoReuse(afterLink)
        try fixture.expectFreshMatch(afterLink)
        #expect(afterLink.root.itemCount == beforeLink.root.itemCount + 1)
        #expect(afterLink.root.usage?.logical == beforeLink.root.usage?.logical)
        let stable = try fixture.indexed(fixture.replaying(since: 200, endingAt: 300))
        try fixture.expectFreshMatch(stable)
        try fixture.expectLive("left", in: stable)
        try fixture.expectReused(["left-neighbor", "right"], in: stable)
    }

    @Test func hardLinkEventOutsideTheScopeStillInvalidatesAllShards() throws {
        let fixture = try SweepIncrementalFixture()
        let cold = try fixture.seed()
        let alias = fixture.directory.appendingPathComponent("external-link.dat", isDirectory: false)
        try FileManager.default.linkItem(at: fixture.payload(), to: alias)
        let history = fixture.replaying([event(alias, UInt32(kFSEventStreamEventFlagItemCreated | kFSEventStreamEventFlagItemIsHardlink))])
        let warm = try fixture.indexed(history)
        expectNoReuse(warm)
        try fixture.expectFreshMatch(warm)
        #expect(warm.candidates[fixture.shard("left")]?.digest != cold.candidates[fixture.shard("left")]?.digest)
    }

    @Test func hiddenProtectedFilePreventsOnlyItsShardFromBecomingCleanable() throws {
        let fixture = try SweepIncrementalFixture()
        let left = fixture.shard("left")
        let protected = left.appendingPathComponent("nested/inner/.sweep-cleanup", isDirectory: false)
        try Data([0x53]).write(to: protected)
        let cold = try fixture.seed()
        #expect(cold.candidates[left] == nil)
        let warm = try fixture.indexed(fixture.replaying())
        try fixture.expectFreshMatch(warm)
        #expect(warm.candidates[left] == nil)
        try fixture.expectReused(["left-neighbor", "right"], in: warm)
    }

    @Test func newlyRunningApplicationCannotInheritCleanableCoverage() throws {
        let fixture = try SweepIncrementalFixture()
        let left = fixture.shard("left")
        let application = left.appendingPathComponent("nested/Active.app", isDirectory: true)
        try SweepIncrementalFixture.populate(application)
        let cold = try fixture.seed()
        try #require(cold.candidates[left] != nil)
        let inactive = try fixture.indexed(fixture.replaying())
        try fixture.expectFreshMatch(inactive)
        try fixture.expectReused(SweepIncrementalFixture.shards, in: inactive)
        let warm = try fixture.indexed(fixture.replaying(since: 200, endingAt: 300), running: [application.path])
        try fixture.expectFreshMatch(warm, running: [application.path])
        #expect(warm.candidates[left] == nil)
        #expect(warm.root.protectionReason == .runningApplication)
        try fixture.expectReused(["left-neighbor", "right"], in: warm)
    }

    @Test func journalWitnessOnlyPublishesEventsThroughAnExactLiveMarker() throws {
        let fixture = try SweepIncrementalFixture()
        let scope = try #require(SweepJournalScope(root: fixture.root.path, device: fixture.device))
        let prefix = try fixture.eventRelativeRoot()
        let marker = prefix + "/private-index/fence"
        let before = prefix + "/trunk/groups/left/nested/inner/payload.dat"
        let after = prefix + "/trunk/groups/right/nested/inner/payload.dat"
        let ordinary = UInt32(kFSEventStreamEventFlagItemCreated | kFSEventStreamEventFlagItemIsFile)
        let historical = UInt32(kFSEventStreamEventFlagHistoryDone)
        let lost = UInt32(kFSEventStreamEventFlagKernelDropped)
        for lossAfterFence in [false, true] {
            let collector = SweepJournalCollector(scope: scope, anchor: 100, fencePath: Array(marker.utf8),
                                                  deadline: .now() + .seconds(2))
            deliver(to: collector, path: marker, flags: ordinary, id: 100)
            deliver(to: collector, path: "", flags: historical, id: 101)
            deliver(to: collector, path: marker + "-different", flags: ordinary, id: 105)
            #expect(collector.fence.wait(timeout: .now()) == .timedOut)
            #expect(collector.batch(database: fixture.database) == nil)
            deliver(to: collector, path: before, flags: ordinary, id: 109)
            deliver(to: collector, path: marker, flags: ordinary, id: 110)
            deliver(to: collector, path: after, flags: ordinary, id: 111)
            #expect(collector.fence.wait(timeout: .now()) == .success)
            if lossAfterFence {
                deliver(to: collector, path: "", flags: lost, id: 112)
                #expect(collector.batch(database: fixture.database) == nil)
            } else {
                let batch = try #require(collector.batch(database: fixture.database))
                #expect(batch.end == SweepJournalCursor(database: fixture.database, id: 110, retainedAnchor: 100))
                #expect(batch.events.contains { $0.path == fixture.payload().path })
                #expect(!batch.events.contains { $0.path == fixture.payload("right").path })
            }
        }
    }

    // Exercise the real file rules in the end-to-end test, not concurrently with replay.
    private func exerciseWitnessFileRules() throws {
        let fixture = try SweepIncrementalFixture()
        #expect(SweepJournalFence(indexDirectory: fixture.index, device: fixture.device) == nil)
        try FileManager.default.createDirectory(at: fixture.index, withIntermediateDirectories: false,
                                                attributes: [.posixPermissions: 0o700])
        #expect(SweepJournalFence(indexDirectory: fixture.index, device: fixture.device ^ 1) == nil)
        let fence = try #require(SweepJournalFence(indexDirectory: fixture.index, device: fixture.device))
        let name = try #require(fence.path.split(separator: 47).last)
        let marker = fixture.index.appendingPathComponent(String(decoding: name, as: UTF8.self))
        try Data([41]).write(to: marker)
        #expect(!fence.create())
        #expect(try Data(contentsOf: marker) == Data([41]))
        let abandoned = fixture.index.appendingPathComponent(".sweep-history-\(UUID().uuidString)")
        let fd = open(abandoned.path, O_WRONLY | O_CREAT | O_EXCL | O_CLOEXEC, mode_t(0o600))
        try #require(fd >= 0)
        close(fd)
        #expect(fence.removeAbandoned())
        #expect(!FileManager.default.fileExists(atPath: abandoned.path))
        #expect(FileManager.default.fileExists(atPath: marker.path))
    }

    private func deliver(to collector: SweepJournalCollector, path: String, flags: UInt32, id: UInt64) {
        path.withCString { path in
            var pointer: UnsafePointer<CChar>? = path
            var flags = flags, id = id
            withUnsafeMutablePointer(to: &pointer) {
                collector.receive(count: 1, paths: UnsafeMutableRawPointer($0), flags: &flags, ids: &id)
            }
        }
    }

    @Test(.enabled(if: ProcessInfo.processInfo.environment["HALCYON_SWEEP_REAL_FSEVENTS"] == "1",
                   "仅在可验证本地 APFS 历史的主机启用：HALCYON_SWEEP_REAL_FSEVENTS=1"))
    func realFSEventsTracksDeepWrites() throws {
        try exerciseWitnessFileRules()
        let fixture = try SweepIncrementalFixture()
        let journal = SweepRecordedJournal(index: fixture.index)
        let cold = try fixture.indexed(journal)
        try fixture.expectFreshMatch(cold)
        try #require(FileManager.default.fileExists(atPath: fixture.indexFile.path))
        let unchanged = try fixture.indexed(journal)
        try #require(unchanged.reusedSubtrees > 0 && unchanged.reusedItems > 0, Comment(rawValue: journal.trace))
        try fixture.expectFreshMatch(unchanged)
        try fixture.expectReused(SweepIncrementalFixture.shards, in: unchanged)
        let left = try #require(unchanged.candidates[fixture.shard("left")])

        try fixture.growDeepFile()
        let changed = try fixture.indexed(journal)
        try fixture.expectFreshMatch(changed)
        try fixture.expectLive("left", in: changed)
        if changed.reusedSubtrees > 0 {
            try fixture.expectReused(["left-neighbor", "right"], in: changed)
        } else {
            // macOS can refuse continuous archived history even between adjacent
            // reads. A fallback is safe only if it returns the exact fresh tree.
            expectNoReuse(changed)
        }
        let updated = try #require(changed.candidates[left.url])
        #expect(updated.identity == left.identity)
        #expect(updated.usage.logical == left.usage.logical + Int64(SweepIncrementalFixture.appendedBytes))
        let right = try #require(unchanged.candidates[fixture.shard("right")])
        let proof = try #require(right.reuseProof)
        try fixture.growDeepFile("right")
        #expect(throws: SweepFailure.changedSinceScan) { try proof.validate(path: right.url.path) }
        #expect(try FileManager.default.contentsOfDirectory(atPath: fixture.index.path) == ["recent"])
    }
}
