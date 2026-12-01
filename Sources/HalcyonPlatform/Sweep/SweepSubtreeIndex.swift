import CoreServices
import Darwin
import Foundation

/// Never encoded. The only production issuer is a scan that closed both ends of
/// an unbroken device journal interval. File actions still inspect the real tree.
struct SweepReuseProof: Sendable {
    private let check: @Sendable (String) throws -> Void

    init(check: @escaping @Sendable (String) throws -> Void) { self.check = check }
    func validate(path: String) throws { try check(path) }
}

struct SweepIndexHit: Sendable {
    let path: String
    let checked: [String]
    let usage: SweepUsage
    let items: Int
    let proof: SweepReuseProof
}

/// Both directions matter: an edit below a cached directory and a rename of an
/// ancestor invalidate it. Byte paths from the walk remain distinct. Only event
/// comparisons fold spelling (extra invalidations on a case-sensitive FS are safe).
private struct SweepDirtyPaths: Sendable {
    private var changed = Set<String>()
    private var parents = Set<String>()
    private static let globalFailure = UInt32(kFSEventStreamEventFlagUserDropped | kFSEventStreamEventFlagKernelDropped
        | kFSEventStreamEventFlagEventIdsWrapped | kFSEventStreamEventFlagRootChanged
        | kFSEventStreamEventFlagItemIsHardlink | kFSEventStreamEventFlagItemIsLastHardlink)
    private static let knownFlags = UInt32(kFSEventStreamEventFlagMustScanSubDirs | kFSEventStreamEventFlagMount
        | kFSEventStreamEventFlagUnmount | kFSEventStreamEventFlagItemCreated | kFSEventStreamEventFlagItemRemoved
        | kFSEventStreamEventFlagItemInodeMetaMod | kFSEventStreamEventFlagItemRenamed | kFSEventStreamEventFlagItemModified
        | kFSEventStreamEventFlagItemFinderInfoMod | kFSEventStreamEventFlagItemChangeOwner | kFSEventStreamEventFlagItemXattrMod
        | kFSEventStreamEventFlagItemIsFile | kFSEventStreamEventFlagItemIsDir | kFSEventStreamEventFlagItemIsSymlink
        | kFSEventStreamEventFlagOwnEvent | kFSEventStreamEventFlagItemCloned) | globalFailure

    init?(batch: SweepJournalBatch?, since: SweepJournalCursor) {
        guard let batch, since.id > 0, since.id != .max, batch.historyDone,
              batch.end.database == since.database, batch.end.id >= since.id, batch.end.id != .max,
              batch.events.count <= 16_384 else { return nil }
        for event in batch.events {
            guard event.flags & Self.globalFailure == 0, event.flags & ~Self.knownFlags == 0,
                  event.path.utf8.first == 47, !event.path.utf8.contains(0),
                  !event.path.utf8.split(separator: 47).contains(where: { $0.elementsEqual(".".utf8) || $0.elementsEqual("..".utf8) }) else { return nil }
            guard !event.path.contains("//") else { return nil }
            var path = Self.fold(event.path)
            if path.count > 1, path.last == "/" { path.removeLast() }
            if changed.insert(path).inserted {
                var part = path.utf8[...]
                while let last = part.lastIndex(of: 47) {
                    part = part[..<last]
                    if !parents.insert(part.isEmpty ? "/" : String(decoding: part, as: UTF8.self)).inserted { break }
                }
            }
        }
    }

    private static func fold(_ path: String) -> String {
        path.folding(options: [.caseInsensitive, .diacriticInsensitive, .widthInsensitive],
                     locale: Locale(identifier: "en_US_POSIX"))
            .decomposedStringWithCanonicalMapping
    }

    func permits(_ path: String) -> Bool {
        if changed.isEmpty { return true }
        let folded = Self.fold(path)
        if changed.contains(folded) || parents.contains(folded) || changed.contains("/") { return false }
        var part = folded.utf8[...]
        while let last = part.lastIndex(of: 47), last != part.startIndex {
            part = part[..<last]
            if changed.contains(String(decoding: part, as: UTF8.self)) { return false }
        }
        return true
    }
}

/// Single-consumer state. A record exists only for a complete, ordinary subtree
/// with no multiply-linked leaf, hidden protection, failed enumeration or mount.
/// The file contains only its totals and directory structure, never authorization.
final class SweepIndexSession {
    typealias Shards = [String: SweepIndexShard]
    let cachesSubtrees: Bool
    private let root: String
    private let device: Int32
    private let fsid: (Int32, Int32)
    private let journal: (any SweepEventJournal)?
    private let baseline: SweepJournalCursor?
    private let checkScope: @Sendable () -> Bool
    private let old: Shards
    private let dirty: SweepDirtyPaths?
    private let proof: SweepReuseProof?
    private var restored: [String] = []
    private var collected: Shards = [:]
    private var collectedBytes = 0
    private var collision = false
    private(set) var reusedSubtrees = 0
    private(set) var reusedItems = 0
    typealias Reader = @Sendable (String, Int32, SweepIdentity, SweepRunningApplications,
                                  () throws -> Void, SweepPrefetch?) throws -> SweepIndexHit?
    var reader: Reader? {
        guard let dirty, let proof else { return nil }
        return { [root, old, device, fsid] path, fd, identity, running, checking, descriptorPool in
            try Self.prepare(path: path, fd: fd, identity: identity, running: running, checking: checking,
                             descriptorPool: descriptorPool, root: root, old: old, device: device, fsid: fsid,
                             dirty: dirty, proof: proof)
        }
    }
    private var save: (@Sendable (SweepNode, Shards, SweepJournalCursor?) -> Void)?

    init(root: String = "", device: Int32 = 0, fsid: (Int32, Int32) = (0, 0),
         journal: (any SweepEventJournal)? = nil, baseline: SweepJournalCursor? = nil,
         previous: SweepJournalCursor? = nil, shards: Shards = [:],
         checkScope: @escaping @Sendable () -> Bool = { false },
         save: (@Sendable (SweepNode, Shards, SweepJournalCursor?) -> Void)? = nil) {
        self.root = root
        self.device = device
        self.fsid = fsid
        self.journal = journal
        self.checkScope = checkScope
        self.save = save
        cachesSubtrees = journal != nil && baseline != nil && save != nil
        if let journal, let previous, let baseline, previous.database == baseline.database,
           baseline.id >= (previous.retainedAnchor ?? previous.id), !shards.isEmpty,
           let replay = journal.replay(device: device, since: previous, root: root),
           replay.end.id >= baseline.id, let dirty = SweepDirtyPaths(batch: replay, since: previous) {
            let verificationStart = replay.end.retainedAnchor == nil ? baseline : replay.end
            self.baseline = verificationStart
            self.dirty = dirty
            old = shards
            proof = SweepReuseProof { path in
                guard Self.relative(path, to: root) != nil, checkScope(),
                      let changes = SweepDirtyPaths(
                        batch: journal.replay(device: device, since: verificationStart, root: root), since: verificationStart
                      ),
                      changes.permits(path), checkScope() else { throw SweepFailure.changedSinceScan }
            }
        } else {
            self.baseline = baseline
            dirty = nil
            old = [:]
            proof = nil
        }
    }

    private static func relative(_ path: String, to root: String) -> String? {
        let bytes = path.utf8, base = root.utf8
        guard bytes.starts(with: base) else { return nil }
        if bytes.count == base.count { return "" }
        let rest = bytes.dropFirst(base.count)
        if root == "/" { return String(decoding: rest, as: UTF8.self) }
        guard rest.first == 47 else { return nil }
        return String(decoding: rest.dropFirst(), as: UTF8.self)
    }

    private static func exact(_ key: String, in table: Shards) -> SweepIndexShard? {
        guard let index = table.index(forKey: key), table[index].key.utf8.elementsEqual(key.utf8) else { return nil }
        return table[index].value
    }

    /// ATTR_CMN_USERACCESS includes ACLs for the effective user. Ask for the real
    /// volume ID: st_dev can be identical on the sealed System volume and Data.
    private static func readableDirectory(_ fd: Int32, running: SweepRunningApplications,
                                          device: Int32, fsid: (Int32, Int32)) -> Bool {
        var attrs = attrlist()
        attrs.bitmapcount = UInt16(ATTR_BIT_MAP_COUNT)
        attrs.commonattr = ATTR_CMN_RETURNED_ATTRS | UInt32(ATTR_CMN_FSID | ATTR_CMN_FLAGS | ATTR_CMN_USERACCESS | ATTR_CMN_FILEID)
        // length, returned bitmap (20), fsid (8), flags (4), access (4), fileid (8).
        var buffer = (UInt64(0), UInt64(0), UInt64(0), UInt64(0), UInt64(0), UInt64(0))
        return withUnsafeMutableBytes(of: &buffer) { bytes in
            guard fgetattrlist(fd, &attrs, bytes.baseAddress, bytes.count, UInt32(FSOPT_RETURN_REALDEV)) == 0,
                  bytes.loadUnaligned(as: UInt32.self) == bytes.count,
                  bytes.loadUnaligned(fromByteOffset: 4, as: attribute_set_t.self).commonattr == attrs.commonattr,
                  bytes.loadUnaligned(fromByteOffset: 24, as: Int32.self) == fsid.0,
                  bytes.loadUnaligned(fromByteOffset: 28, as: Int32.self) == fsid.1 else { return false }
            let access = bytes.loadUnaligned(fromByteOffset: 36, as: UInt32.self)
            let flags = bytes.loadUnaligned(fromByteOffset: 32, as: UInt32.self)
            let inode = bytes.loadUnaligned(fromByteOffset: 40, as: Int64.self)
            let restricted = UInt32(UF_IMMUTABLE | SF_IMMUTABLE | UF_APPEND | SF_APPEND | SF_RESTRICTED | SF_NOUNLINK)
            return access & UInt32(R_OK | X_OK) == UInt32(R_OK | X_OK) && flags & restricted == 0
                && !running.bundleKeys.contains(SweepFileKey(device: Int64(device), inode: inode))
        }
    }

    /// FSEvents filters paths the caller cannot currently reach. Re-open every
    /// directory in the recorded structure and check actual list/search access.
    /// No file contents or regular-file metadata are read on this path.
    private static func prepare(
        path: String, fd: Int32, identity: SweepIdentity, running: SweepRunningApplications,
        checking: () throws -> Void, descriptorPool: SweepPrefetch?, root: String, old: Shards,
        device: Int32, fsid: (Int32, Int32),
        dirty: SweepDirtyPaths, proof: SweepReuseProof
    ) throws -> SweepIndexHit? {
        guard let relative = Self.relative(path, to: root), let shard = Self.exact(relative, in: old),
              dirty.permits(path), !running.protectsTree(at: path, identity: identity),
              !identity.isRestricted, identity.device == Int64(device) else { return nil }
        var checked: [String] = []
        func visit(_ descriptor: Int32, key: String, record: SweepIndexShard, depth: Int) throws -> Bool {
            try checking()
            guard depth < SweepWalker.maxDepth,
                  readableDirectory(descriptor, running: running, device: device, fsid: fsid) else { return false }
            for name in record.directories {
                let next = key.isEmpty ? name : key + "/" + name
                guard let child = Self.exact(next, in: old) else { return false }
                let permit = try descriptorPool?.reserveDescriptor()
                let childFD = openat(descriptor, name, sweepDirectoryFlags)
                guard childFD >= 0 else { return false }
                let verified: Bool
                do {
                    defer { _ = close(childFD); withExtendedLifetime(permit) {} }
                    verified = try visit(childFD, key: next, record: child, depth: depth + 1)
                }
                if !verified { return false }
            }
            checked.append(key)
            return true
        }
        guard try visit(fd, key: relative, record: shard, depth: 0),
              try SweepIdentity.read(fd) == identity else { return nil }
        return SweepIndexHit(path: path, checked: checked, usage: shard.usage, items: shard.items, proof: proof)
    }

    /// Only the ordered reducer can commit a live read's result, and only after
    /// matching the completed root to the current name in its parent directory.
    func accept(_ hit: SweepIndexHit) {
        for key in hit.checked {
            if let value = old[key] { _ = insert(value, at: key) }
        }
        reusedSubtrees += 1
        reusedItems += min(Int.max - reusedItems, hit.items)
        restored.append(hit.path)
    }

    private func insert(_ shard: SweepIndexShard, at key: String) -> Bool {
        if let existing = collected.index(forKey: key) {
            if !collected[existing].key.utf8.elementsEqual(key.utf8) { collision = true }
            return !collision
        }
        guard collected.count < 65_536, shard.directories.count <= 16_384 else { return false }
        let cost = key.utf8.count + shard.directories.reduce(0) { $0 + $1.utf8.count + 32 } + 128
        guard cost <= 32 * 1_024 * 1_024 - collectedBytes else { return false }
        collectedBytes += cost
        collected[key] = shard
        return true
    }

    @discardableResult func recordSubtree(path: String, usage: SweepUsage, items: Int, directories: [String]) -> Bool {
        guard !collision, cachesSubtrees, let key = Self.relative(path, to: root), items > 0,
              directories.allSatisfy({ Self.exact(key.isEmpty ? $0 : key + "/" + $0, in: collected) != nil }) else { return false }
        return insert(.init(usage: usage, items: items, directories: directories), at: key)
    }

    /// Close the window a second time: changes during proof reconstruction cannot
    /// be hidden behind a newly published cursor. On failure the caller walks live.
    func verifyRestoredSubtrees() -> Bool {
        guard !restored.isEmpty else { return true }
        guard let journal, let baseline, checkScope(),
              let changes = SweepDirtyPaths(batch: journal.replay(device: device, since: baseline, root: root), since: baseline),
              checkScope() else { return false }
        return restored.allSatisfy(changes.permits)
    }

    func deferredWrite(root: SweepNode) -> (@Sendable () -> Void)? {
        guard let save else { return nil }
        self.save = nil
        return { [shards = collision ? [:] : collected, baseline] in save(root, shards, baseline) }
    }
}
