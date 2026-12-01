import CoreServices
import Darwin
import Dispatch
import Foundation
import os

struct SweepJournalCursor: Codable, Equatable, Sendable {
    let database: UUID
    let id: UInt64
    /// An archived record retained to prove continuity when `id` is a live witness.
    let retainedAnchor: UInt64?

    init(database: UUID, id: UInt64, retainedAnchor: UInt64? = nil) {
        self.database = database
        self.id = id
        self.retainedAnchor = retainedAnchor
    }
}

struct SweepJournalEvent: Sendable {
    let path: String
    let flags: UInt32
}

struct SweepJournalBatch: Sendable {
    let end: SweepJournalCursor
    let historyDone: Bool
    let events: [SweepJournalEvent]
}

protocol SweepEventJournal: Sendable {
    func checkpoint(device: Int32) -> SweepJournalCursor?
    func replay(device: Int32, since: SweepJournalCursor, root: String) -> SweepJournalBatch?
}

/// Only proves continuity of the observable stream. FSEvents filters paths based on
/// the client's permissions; callers must independently verify directory access and
/// scope identity before reusing totals. No stream result authorizes a file action.
struct SweepSystemJournal: SweepEventJournal {
    private static let worker = DispatchQueue(label: "com.serein.halcyon.sweep.journal", qos: .userInitiated)
    private static let callbacks = DispatchQueue(label: "com.serein.halcyon.sweep.journal.events", qos: .userInitiated)
    private static let available = DispatchSemaphore(value: 1)
    let indexDirectory: URL
    var diagnostic: (@Sendable (String) -> Void)? = nil

    func checkpoint(device: Int32) -> SweepJournalCursor? {
        guard device != 0 else { return nil }
        let cursor: SweepJournalCursor? = Self.bounded { deadline in
            guard Self.hasInternalDataMount(device), DispatchTime.now() < deadline,
                  let database = Self.database(for: device) else { return nil }
            // The index may not exist on the first scan. When it does, reap
            // an interrupted writer's empty witnesses without touching other files.
            if let existing = SweepJournalFence(indexDirectory: indexDirectory, device: device),
               !existing.removeAbandoned() { return nil }
            // The time API supplies a search hint, not necessarily a visible record.
            // Only store an ordinary event actually seen in the archived device stream.
            let hint = FSEventsGetLastEventIdForDeviceBeforeTime(device, Date().timeIntervalSince1970 - 1)
            guard hint > 1, hint < .max else { return nil }
            let collector = SweepJournalCollector(deadline: deadline)
            return Self.withStream(device: device, after: hint - 1, collector: collector, deadline: deadline) { _ in
                guard Self.database(for: device) == database else { return nil }
                return Self.callbacks.sync {
                    guard collector.canFlush, collector.highestHistory > 1 else { return nil }
                    return SweepJournalCursor(database: database, id: collector.highestHistory)
                }
            }
        }
        diagnostic?(cursor == nil ? "checkpoint_unavailable" : "checkpoint_ready")
        return cursor
    }

    func replay(device: Int32, since: SweepJournalCursor, root: String) -> SweepJournalBatch? {
        let anchor = since.retainedAnchor ?? since.id
        guard device != 0, anchor > 1, anchor <= since.id, since.id < .max else { return nil }
        let batch: SweepJournalBatch? = Self.bounded { deadline in
            Self.collect(device: device, since: since, root: root, indexDirectory: indexDirectory,
                         deadline: deadline, diagnostic: diagnostic)
        }
        if let diagnostic {
            if let batch {
                let hardLink = UInt32(kFSEventStreamEventFlagItemIsHardlink | kFSEventStreamEventFlagItemIsLastHardlink)
                let hardLinkEvents = batch.events.filter { $0.flags & hardLink != 0 }.count
                diagnostic("replay_ready events=\(batch.events.count) hard_link_events=\(hardLinkEvents)")
            } else { diagnostic("replay_unavailable") }
        }
        return batch
    }

    private static func bounded<Result: Sendable>(
        _ work: @escaping @Sendable (DispatchTime) -> Result?
    ) -> Result? {
        guard !Task.isCancelled, available.wait(timeout: .now()) == .success else { return nil }
        let deadline = DispatchTime.now() + .milliseconds(950)
        let ready = DispatchSemaphore(value: 0)
        let output = OSAllocatedUnfairLock<Result?>(initialState: nil)
        worker.async {
            let result = autoreleasepool { work(deadline) }
            output.withLock { $0 = result }
            available.signal()
            ready.signal()
        }
        // CoreServices calls (in particular FlushSync) cannot be cancelled. The worker
        // owns the stream through cleanup; a stalled call cannot accumulate more streams.
        guard ready.wait(timeout: deadline) == .success, DispatchTime.now() < deadline,
              !Task.isCancelled else { return nil }
        return output.withLock { $0 }
    }

    private static func hasInternalDataMount(_ device: Int32) -> Bool {
        let fd = open(SweepClassification.dataPath, sweepAbsoluteDirectoryFlags)
        guard fd >= 0 else { return false }
        defer { close(fd) }
        var volume = statfs()
        return fstatfs(fd, &volume) == 0 && SweepJournalFence.isInternalData(&volume, device: device)
    }

    private static func database(for device: Int32) -> UUID? {
        guard let reference = FSEventsCopyUUIDForDevice(device) else { return nil }
        let bytes = CFUUIDGetUUIDBytes(reference)
        return UUID(uuid: (bytes.byte0, bytes.byte1, bytes.byte2, bytes.byte3,
                           bytes.byte4, bytes.byte5, bytes.byte6, bytes.byte7,
                           bytes.byte8, bytes.byte9, bytes.byte10, bytes.byte11,
                           bytes.byte12, bytes.byte13, bytes.byte14, bytes.byte15))
    }

    private static func collect(
        device: Int32, since: SweepJournalCursor, root: String, indexDirectory: URL, deadline: DispatchTime,
        diagnostic: (@Sendable (String) -> Void)?
    ) -> SweepJournalBatch? {
        guard let scope = SweepJournalScope(root: root, device: device), DispatchTime.now() < deadline,
              database(for: device) == since.database,
              let fence = SweepJournalFence(indexDirectory: indexDirectory, device: device) else {
            diagnostic?("scope_database_or_witness_directory_unavailable")
            return nil
        }
        let anchor = since.retainedAnchor ?? since.id
        let collector = SweepJournalCollector(scope: scope, anchor: anchor, after: since.id,
                                              fencePath: fence.path, deadline: deadline)
        return withStream(device: device, after: anchor - 1, collector: collector, deadline: deadline,
                          diagnostic: diagnostic) { stream in
            // FlushSync alone does not establish that the daemon has read the
            // kernel queue. First observe a file event issued on this device
            // after replay began, then drain callbacks through that watermark.
            guard fence.create() else { diagnostic?("witness_creation_failed"); return nil }
            guard collector.fence.wait(timeout: deadline) == .success, DispatchTime.now() < deadline else {
                diagnostic?("witness_wait_deadline")
                return nil
            }
            guard callbacks.sync(execute: { collector.canPublish }) else {
                diagnostic?(callbacks.sync { collector.failureReason ?? "witness_not_observed" })
                return nil
            }
            FSEventStreamFlushSync(stream)
            guard fence.remove(), DispatchTime.now() < deadline,
                  database(for: device) == since.database, scope.stillMatches() else {
                diagnostic?("witness_removal_deadline_or_scope_changed")
                return nil
            }
            return callbacks.sync { collector.batch(database: since.database) }
        }
    }

    private static func withStream<Result>(
        device: Int32, after id: UInt64, collector: SweepJournalCollector, deadline: DispatchTime,
        diagnostic: (@Sendable (String) -> Void)? = nil,
        _ consume: (FSEventStreamRef) -> Result?
    ) -> Result? {
        var context = FSEventStreamContext(version: 0, info: Unmanaged.passUnretained(collector).toOpaque(),
                                           retain: nil, release: nil, copyDescription: nil)
        let options = UInt32(kFSEventStreamCreateFlagFileEvents | kFSEventStreamCreateFlagFullHistory
                             | kFSEventStreamCreateFlagWatchRoot | kFSEventStreamCreateFlagNoDefer)
        // Only a whole-volume stream can prove that an anchor outside the scan root is
        // retained and see new hard links made elsewhere on this volume.
        guard let stream = FSEventStreamCreateRelativeToDevice(nil, { _, info, count, paths, flags, ids in
            guard let info else { return }
            Unmanaged<SweepJournalCollector>.fromOpaque(info).takeUnretainedValue()
                .receive(count: count, paths: paths, flags: flags, ids: ids)
        }, &context, device, [""] as CFArray, id, 0.01, options) else {
            diagnostic?("stream_creation_failed")
            return nil
        }
        FSEventStreamSetDispatchQueue(stream, callbacks)
        defer {
            FSEventStreamInvalidate(stream)
            FSEventStreamRelease(stream)
            withExtendedLifetime(collector) {}
        }
        guard DispatchTime.now() < deadline, FSEventStreamStart(stream) else {
            diagnostic?("stream_start_failed")
            return nil
        }
        defer { FSEventStreamStop(stream) }
        guard collector.history.wait(timeout: deadline) == .success else {
            diagnostic?("history_wait_deadline")
            return nil
        }
        guard callbacks.sync(execute: { collector.canFlush }) else {
            diagnostic?(callbacks.sync { collector.failureReason ?? "archived_anchor_not_observed" })
            return nil
        }
        guard DispatchTime.now() < deadline else { diagnostic?("history_wait_deadline"); return nil }

        return consume(stream)
    }
}

/// The only write used by history verification: an empty, exclusive file inside
/// the already existing 0700 index directory on the same internal Data volume.
final class SweepJournalFence {
    private static let prefix = ".sweep-history-"
    private let parent: Int32
    private let name: String
    let path: [UInt8]
    private var marker: Int32?

    static func isInternalData(_ volume: inout statfs, device: Int32) -> Bool {
        SweepJournalScope.watches(volume, device: device)
            && volume.f_flags_ext & UInt32(MNT_EXT_ROOT_DATA_VOL) != 0
            && SweepTraversalIO.hasEmbeddedSolidStateStorage(&volume)
    }

    init?(indexDirectory: URL, device: Int32) {
        guard let fd = try? SweepScanIndexStore.openDirectory(indexDirectory, create: false) else { return nil }
        var transferred = false
        defer { if !transferred { close(fd) } }
        var volume = statfs()
        guard fstatfs(fd, &volume) == 0, Self.isInternalData(&volume, device: device),
              let physical = SweepJournalScope.physicalPath(fd), let mount = SweepJournalScope.mountPath(&volume),
              let relative = SweepJournalScope.relativePhysical(physical, mount: mount), !relative.isEmpty,
              flock(fd, LOCK_EX | LOCK_NB) == 0 else { return nil }
        let name = Self.prefix + UUID().uuidString
        self.name = name
        path = Array(relative) + [47] + name.utf8
        parent = fd
        transferred = true
    }

    func create() -> Bool {
        guard marker == nil else { return false }
        let fd = openat(parent, name, O_WRONLY | O_CREAT | O_EXCL | O_NOFOLLOW | O_CLOEXEC, mode_t(0o600))
        guard fd >= 0 else { return false }
        marker = fd
        return fchmod(fd, mode_t(0o600)) == 0
    }

    func remove() -> Bool {
        guard let marker else { return false }
        var opened = stat(), named = stat()
        guard fstat(marker, &opened) == 0, Self.isWitness(opened),
              fstatat(parent, name, &named, AT_SYMLINK_NOFOLLOW) == 0,
              SweepIdentity(opened) == SweepIdentity(named), unlinkat(parent, name, 0) == 0 else { return false }
        close(marker)
        self.marker = nil
        return true
    }

    func removeAbandoned() -> Bool {
        guard let listing = try? SweepDirectoryListing(borrowing: parent) else { return false }
        do {
            var names: [String] = []
            while let name = try listing.next({ name, _, _, _ in String(cString: name) }) {
                guard name.hasPrefix(Self.prefix), UUID(uuidString: String(name.dropFirst(Self.prefix.count))) != nil else { continue }
                guard names.count < 4_096 else { return false }
                names.append(name)
            }
            for name in names {
                var file = stat()
                guard fstatat(parent, name, &file, AT_SYMLINK_NOFOLLOW) == 0 else { return false }
                if Self.isWitness(file), unlinkat(parent, name, 0) != 0 { return false }
            }
            return true
        } catch {
            return false
        }
    }

    private static func isWitness(_ file: stat) -> Bool {
        file.st_mode & (S_IFMT | 0o7777) == S_IFREG | 0o600
            && file.st_uid == geteuid() && file.st_nlink == 1 && file.st_size == 0
    }

    deinit {
        if let marker, !remove() { close(marker) }
        close(parent)
    }
}

final class SweepJournalCollector {
    private static let historyFlag = UInt32(kFSEventStreamEventFlagHistoryDone)
    private static let mustScan = UInt32(kFSEventStreamEventFlagMustScanSubDirs)
    private static let mountChange = UInt32(kFSEventStreamEventFlagMount | kFSEventStreamEventFlagUnmount)
    private static let hardLink = UInt32(kFSEventStreamEventFlagItemIsHardlink | kFSEventStreamEventFlagItemIsLastHardlink)
    private static let globalFailure = UInt32(kFSEventStreamEventFlagUserDropped | kFSEventStreamEventFlagKernelDropped
        | kFSEventStreamEventFlagEventIdsWrapped | kFSEventStreamEventFlagRootChanged)
    // The SDK defines all bits 0...22. A new flag must be understood before it can be filtered.
    private static let knownFlags: UInt32 = 0x007F_FFFF
    private static let maxObserved = 131_072
    private static let maxRetained = 16_384
    private static let maxBytes = 8 * 1_024 * 1_024

    let history = DispatchSemaphore(value: 0)
    let fence = DispatchSemaphore(value: 0)
    private let fencePath: [UInt8]
    private let scope: SweepJournalScope?
    private let anchor: UInt64?
    private let after: UInt64?
    private let deadline: DispatchTime
    // Mutable state belongs to the serial callbacks queue, including its sync readers.
    private var failed = false
    private(set) var failureReason: String?
    private var sawAnchor = false
    private var historyDone = false
    private var observed = 0
    private var retainedBytes = 0
    private(set) var highestHistory: UInt64 = 0
    private var fenceID: UInt64?
    var canPublish: Bool { canFlush && fenceID != nil }
    private var events: [(id: UInt64, event: SweepJournalEvent)] = []
    var canFlush: Bool { historyDone && (anchor == nil || sawAnchor) && !failed }

    init(scope: SweepJournalScope? = nil, anchor: UInt64? = nil, after: UInt64? = nil,
         fencePath: [UInt8] = [], deadline: DispatchTime) {
        self.scope = scope
        self.anchor = anchor
        self.after = after ?? anchor
        self.fencePath = fencePath
        self.deadline = deadline
    }

    func batch(database: UUID) -> SweepJournalBatch? {
        guard canFlush, let fenceID else { return nil }
        let events = events.compactMap { $0.id <= fenceID ? $0.event : nil }
        // Prefer the newest ordinary archived record that was seen before
        // HistoryDone. If a later replay cannot see it, rescan instead.
        let retained = highestHistory <= fenceID ? highestHistory : (anchor ?? 0)
        guard retained > 1 else { return nil }
        return SweepJournalBatch(end: SweepJournalCursor(database: database, id: fenceID, retainedAnchor: retained),
                                 historyDone: true, events: events)
    }

    func receive(count: Int, paths: UnsafeMutableRawPointer, flags: UnsafePointer<UInt32>, ids: UnsafePointer<UInt64>) {
        guard !failed else { return }
        let wasHistorical = !historyDone
        let hadFence = fenceID != nil
        var succeeded = false
        defer {
            failed = !succeeded
            if failed || (wasHistorical && historyDone) { history.signal() }
            if failed || (!hadFence && fenceID != nil) { fence.signal() }
        }
        guard count >= 0, count <= Self.maxObserved - observed, DispatchTime.now() < deadline else {
            failureReason = "callback_bounds_or_deadline"
            return
        }
        observed += count
        let names = paths.assumingMemoryBound(to: Optional<UnsafePointer<CChar>>.self)
        for i in 0..<count {
            let flag = flags[i]
            guard flag & (Self.globalFailure | ~Self.knownFlags) == 0 else {
                failureReason = "global_or_unknown_event flag=\(flag)"
                return
            }
            if flag & Self.historyFlag != 0 {
                guard flag == Self.historyFlag, !historyDone, anchor == nil || sawAnchor else {
                    failureReason = anchor != nil && !sawAnchor ? "archived_anchor_not_observed" : "invalid_history_marker"
                    return
                }
                historyDone = true
                continue // The sentinel's path and ID do not prove any coverage.
            }
            let id = ids[i]
            let isMount = flag & Self.mountChange != 0
            guard id != .max, id != 0 || isMount else { return }
            let ordinary = flag & (Self.mustScan | Self.mountChange | Self.hardLink) == 0
            if !historyDone, ordinary {
                highestHistory = max(highestHistory, id)
                if id == anchor { sawAnchor = true }
            }
            guard let anchor, let after, let scope else { continue }
            if id < anchor, !(isMount && id == 0) {
                guard !historyDone else { return }
                continue // FullHistory can repeat records before the requested interval.
            }
            // The prior witness was observed before the walk. Its event does not
            // need to be archived yet: the older retained record proves continuity.
            if id <= after, id != 0, id < after || ordinary || after != anchor { continue }
            guard let name = names[i], let relative = SweepJournalScope.relativePath(name) else { return }
            if historyDone, ordinary, id > after, fenceID == nil,
               flag & UInt32(kFSEventStreamEventFlagItemCreated | kFSEventStreamEventFlagItemIsFile)
                   == UInt32(kFSEventStreamEventFlagItemCreated | kFSEventStreamEventFlagItemIsFile),
               relative.elementsEqual(fencePath) {
                fenceID = id
            }
            switch scope.project(relative, always: flag & Self.hardLink != 0) {
            case .outside: continue
            case .invalid: return
            case .path(let path):
                let length = path.utf8.count
                guard events.count < Self.maxRetained, length <= Self.maxBytes - retainedBytes else { return }
                retainedBytes += length
                events.append((id, SweepJournalEvent(path: path, flags: flag)))
            }
        }
        succeeded = true
    }
}

struct SweepJournalScope {
    typealias EventPath = Slice<UnsafeBufferPointer<UInt8>>
    enum Projection { case outside, invalid, path(String) }

    private static let slash: UInt8 = 47
    private static let foldLocale = Locale(identifier: "en_US_POSIX")
    private let root: String
    private let mount: String
    private let physical: String
    private let identity: SweepIdentity
    private let fsid: (Int32, Int32)
    private let firmlink: Bool
    private let parts: [(bytes: Substring.UTF8View, folded: String)]

    static func watches(_ volume: statfs, device: Int32) -> Bool {
        volume.f_fsid.val.0 == device && volume.f_flags & UInt32(MNT_LOCAL | MNT_RDONLY) == UInt32(MNT_LOCAL)
    }

    init?(root: String, device: Int32) {
        guard root.utf8.first == Self.slash, root.utf8.count < Int(MAXPATHLEN), !root.utf8.contains(0),
              Self.canonical(root.utf8.dropFirst()) else { return nil }
        let fd = open(root, sweepAbsoluteDirectoryFlags)
        guard fd >= 0 else { return nil }
        defer { close(fd) }
        var volume = statfs()
        guard fstatfs(fd, &volume) == 0, Self.watches(volume, device: device),
              let identity = try? SweepIdentity.read(fd), identity.device == Int64(device),
              faccessat(fd, ".", R_OK | X_OK, AT_EACCESS) == 0,
              let physical = Self.physicalPath(fd) else { return nil }
        guard let mount = Self.mountPath(&volume), let relative = Self.relativePhysical(physical, mount: mount) else { return nil }
        let isFirmlink = !root.utf8.elementsEqual(physical.utf8)
        if isFirmlink {
            // The Data view may drop its mount prefix (e.g. /Users). Require that
            // the first visible component really is on this volume, not on the SSV.
            guard volume.f_flags_ext & UInt32(MNT_EXT_ROOT_DATA_VOL) != 0,
                  root.utf8.dropFirst().elementsEqual(relative), !relative.isEmpty else { return nil }
            let top = String(decoding: relative.prefix(while: { $0 != Self.slash }), as: UTF8.self)
            let alias = "/" + top
            let ancestor = open(alias, sweepAbsoluteDirectoryFlags)
            guard ancestor >= 0 else { return nil }
            defer { close(ancestor) }
            var other = statfs()
            guard fstatfs(ancestor, &other) == 0, other.f_fsid.val == volume.f_fsid.val,
                  let actual = Self.physicalPath(ancestor),
                  actual.utf8.elementsEqual((mount + alias).utf8) else { return nil }
        }
        self.root = root
        self.mount = mount
        self.physical = physical
        self.identity = identity
        fsid = volume.f_fsid.val
        firmlink = isFirmlink
        parts = relative.split(separator: Self.slash).map { piece in
            (piece, Self.fold(String(decoding: piece, as: UTF8.self)))
        }
    }

    func stillMatches() -> Bool {
        let fd = open(root, sweepAbsoluteDirectoryFlags)
        guard fd >= 0 else { return false }
        defer { close(fd) }
        var volume = statfs()
        guard fstatfs(fd, &volume) == 0, volume.f_fsid.val == fsid, Self.watches(volume, device: fsid.0),
              let observed = try? SweepIdentity.read(fd), observed.sameObject(as: identity),
              let path = Self.physicalPath(fd), path.utf8.elementsEqual(physical.utf8) else { return false }
        return faccessat(fd, ".", R_OK | X_OK, AT_EACCESS) == 0
    }

    static func relativePhysical(_ physical: String, mount: String) -> Substring.UTF8View? {
        guard physical.utf8.starts(with: mount.utf8) else { return nil }
        var relative = physical[...].utf8.dropFirst(mount.utf8.count)
        if mount != "/", !relative.isEmpty {
            guard relative.first == Self.slash else { return nil }
            relative = relative.dropFirst()
        }
        return canonical(relative) ? relative : nil
    }

    static func physicalPath(_ fd: Int32) -> String? {
        var bytes = [CChar](repeating: 0, count: Int(MAXPATHLEN))
        guard fcntl(fd, F_GETPATH_NOFIRMLINK, &bytes) == 0, bytes.last == 0 else { return nil }
        return bytes.withUnsafeBufferPointer { String(validatingCString: $0.baseAddress!) }
    }

    static func mountPath(_ volume: inout statfs) -> String? {
        withUnsafeBytes(of: &volume.f_mntonname) { entry in
            guard entry.first == slash, let end = entry.firstIndex(of: 0),
                  canonical(entry[1..<end]) else { return nil }
            return String(bytes: entry[..<end], encoding: .utf8)
        }
    }
    static func relativePath(_ path: UnsafePointer<CChar>) -> EventPath? {
        let length = strnlen(path, 4_096)
        guard length < 4_096 else { return nil }

        let bytes = UnsafeBufferPointer(start: UnsafeRawPointer(path).assumingMemoryBound(to: UInt8.self), count: length)
        var start = bytes.startIndex, end = bytes.endIndex
        if bytes.first == slash { start += 1 }
        if start < end, bytes[end - 1] == slash {
            end -= 1
            guard start < end else { return nil }
        }
        let relative = bytes[start..<end]
        return canonical(relative) ? relative : nil
    }

    private static func canonical<Path: Collection>(_ path: Path) -> Bool where Path.Element == UInt8 {
        if path.isEmpty { return true }
        var count = 0
        var dots = true
        for byte in path {
            if byte == slash {
                guard count > 0, !dots || count > 2 else { return false }
                count = 0
                dots = true
            } else {
                count += 1
                dots = dots && byte == 46
            }
        }
        return count > 0 && (!dots || count > 2)
    }

    private static func fold(_ part: String) -> String {
        // Over-match spelling variants: a false positive rescans, never reuses a stale path.
        part.folding(options: [.caseInsensitive, .diacriticInsensitive, .widthInsensitive], locale: foldLocale)
            .decomposedStringWithCanonicalMapping
    }

    func project(_ path: EventPath, always: Bool) -> Projection {
        var rest = path
        for part in parts {
            if rest.isEmpty {
                // The Data volume root does not have a firmlink alias at "/" (the SSV).
                // Any actual event there intersects the entire requested scope.
                if path.isEmpty { return .path(firmlink ? root : mount) }
                return Self.join(path, to: firmlink ? "/" : mount)
            }
            let separator = rest.firstIndex(of: Self.slash) ?? rest.endIndex
            let name = rest[..<separator]
            if let matches = Self.sameASCII(name, part.bytes) {
                if !matches { return always ? Self.join(path, to: mount) : .outside }
            } else if !name.elementsEqual(part.bytes) {
                guard let decoded = String(bytes: name, encoding: .utf8) else { return .invalid }
                if Self.fold(decoded) != part.folded {
                    return always ? Self.join(path, to: mount) : .outside
                }
            }
            let start = separator == rest.endIndex ? separator : separator + 1
            rest = rest[start..<rest.endIndex]
        }
        if rest.isEmpty { return .path(root) }
        return Self.join(rest, to: root)
    }

    private static func sameASCII(_ lhs: EventPath, _ rhs: Substring.UTF8View) -> Bool? {
        guard lhs.allSatisfy({ $0 < 128 }), rhs.allSatisfy({ $0 < 128 }) else { return nil }
        return lhs.elementsEqual(rhs) { a, b in
            a == b || ((65...90).contains(a & 0xDF) && (a & 0xDF) == (b & 0xDF))
        }
    }

    private static func join(_ path: EventPath, to base: String) -> Projection {
        guard let decoded = String(bytes: path, encoding: .utf8) else { return .invalid }
        return .path((base == "/" ? base : base + "/") + decoded)
    }
}
