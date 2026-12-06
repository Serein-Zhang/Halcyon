import CryptoKit
import Darwin
import Foundation

/// One private, atomically replaced slot. The journal cursor precedes the walk;
/// neither a classification, a candidate identity nor a cleanup digest is serialized.
package final class SweepScanIndexStore: @unchecked Sendable {
    package static let live = SweepScanIndexStore(directory: URL.applicationSupportDirectory
        .appendingPathComponent("com.serein.halcyon", isDirectory: true)
        .appendingPathComponent("SweepIndex", isDirectory: true))

    private static let filename = "recent"
    private static let temporary = "recent.new"
    private static let format: UInt8 = 5
    private static let headerSize = 1 + SHA256Digest.byteCount
    private static let maxFileSize = 24 * 1_024 * 1_024

    private let directory: URL
    private let journal: any SweepEventJournal
    private let volumeToken: @Sendable (UUID) -> UUID
    private let lock = NSLock()
    private let writer: DispatchQueue
    private var revision: UInt64 = 0

    package convenience init(directory: URL) {
        self.init(directory: directory, journal: SweepSystemJournal(indexDirectory: directory))
    }

    package static func benchmark(directory: URL, writer: DispatchQueue) -> SweepScanIndexStore {
        benchmark(directory: directory, writer: writer, journalDiagnostic: nil)
    }

    package static func benchmark(directory: URL, writer: DispatchQueue,
                                  journalDiagnostic: (@Sendable (String) -> Void)?) -> SweepScanIndexStore {
        SweepScanIndexStore(directory: directory,
                            journal: SweepSystemJournal(indexDirectory: directory, diagnostic: journalDiagnostic),
                            writer: writer)
    }

    init(directory: URL, journal: any SweepEventJournal,
         volumeToken: @escaping @Sendable (UUID) -> UUID = { $0 },
         writer: DispatchQueue = DispatchQueue(label: "com.serein.halcyon.sweep-index", qos: .utility)) {
        self.directory = directory
        self.journal = journal
        self.volumeToken = volumeToken
        self.writer = writer
    }

    /// For a benchmark or a caller deliberately closing the process; never on the UI result path.
    package func waitForPendingWrites() { writer.sync {} }

    func begin(path: String, root: SweepIdentity, fd: Int32, allowingReuse: Bool,
               collectingShards: Bool = true, hasFullDiskAccess: Bool = false,
               preview: (SweepNode, Date) -> Void) -> SweepIndexSession {
        let current = lock.withLock {
            revision &+= 1
            return revision
        }
        guard let (scope, eligible) = Scope.read(path: path, root: root, fd: fd, token: volumeToken,
                                                 hasFullDiskAccess: hasFullDiskAccess),
              let device = Int32(exactly: scope.device) else { return SweepIndexSession() }
        let loaded = allowingReuse ? load(scope: scope, includingShards: collectingShards) : nil
        if let loaded { preview(loaded.root, loaded.envelope.date) }
        let useJournal = eligible && collectingShards
        let baseline = useJournal ? journal.checkpoint(device: device) : nil
        return SweepIndexSession(
            root: path, device: device, fsid: (scope.fsid0, scope.fsid1),
            journal: useJournal ? journal : nil, baseline: baseline, previous: loaded?.envelope.cursor,
            shards: loaded?.shards ?? [:], checkScope: { [volumeToken] in
                let check = open(path, sweepAbsoluteDirectoryFlags)
                guard check >= 0 else { return false }
                defer { close(check) }
                guard let actual = try? SweepIdentity.read(check), root.sameObject(as: actual),
                      let (now, local) = Scope.read(path: path, root: actual, fd: check, token: volumeToken,
                                                   hasFullDiskAccess: hasFullDiskAccess)
                else { return false }
                return local && scope.matches(now)
            }, save: { [self] result, shards, cursor in
                guard !Task.isCancelled else { return }
                writer.async { [self] in
                    commit(root: result, scope: scope, cursor: cursor, shards: shards, revision: current)
                }
            })
    }

    /// Deletes only the two fixed slots owned by this index, never their targets or contents.
    package func clear() throws {
        try lock.withLock {
            revision &+= 1
            guard let parent = try openDirectory(create: false) else { return }
            defer { close(parent) }
            guard flock(parent, LOCK_EX | LOCK_NB) == 0 else { throw sweepErrno(errno) }
            for name in [Self.filename, Self.temporary] {
                if unlinkat(parent, name, 0) != 0 && errno != ENOENT { throw sweepErrno(errno) }
            }
        }
    }

    private func load(scope: Scope, includingShards: Bool) -> (envelope: Envelope, root: SweepNode, shards: SweepIndexSession.Shards)? {
        guard let parent = try? openDirectory(create: false) else { return nil }
        defer { close(parent) }
        var original = stat()
        guard fstatat(parent, Self.filename, &original, AT_SYMLINK_NOFOLLOW) == 0,
              Self.isPrivateFile(original), original.st_size > Self.headerSize,
              original.st_size <= Self.maxFileSize else { return nil }
        let fd = openat(parent, Self.filename, O_RDONLY | O_NOFOLLOW | O_NONBLOCK | O_NOCTTY | O_CLOEXEC)
        guard fd >= 0 else { return nil }
        defer { close(fd) }
        let identity = SweepIdentity(original)
        var opened = stat()
        guard fstat(fd, &opened) == 0, Self.isPrivateFile(opened), SweepIdentity(opened) == identity else { return nil }

        var header = [UInt8](repeating: 0, count: Self.headerSize)
        guard header.withUnsafeMutableBytes({ Self.readAll(fd, into: $0) }), header[0] == Self.format else { return nil }
        var payload = Data(count: Int(original.st_size) - Self.headerSize)
        guard payload.withUnsafeMutableBytes({ Self.readAll(fd, into: $0) }),
              fstatat(parent, Self.filename, &opened, AT_SYMLINK_NOFOLLOW) == 0,
              Self.isPrivateFile(opened), SweepIdentity(opened) == identity else { return nil }

        guard SHA256.hash(data: payload).elementsEqual(header.dropFirst()),
              let envelope = try? PropertyListDecoder().decode(Envelope.self, from: payload),
              envelope.scope.matches(scope), let root = envelope.preview.restore(path: scope.path),
              let shards = (includingShards ? SweepShardTable.decode(envelope.table) : [:]) else { return nil }
        return (envelope, root, shards)
    }

    private func commit(root: SweepNode, scope: Scope, cursor: SweepJournalCursor?, shards: SweepIndexSession.Shards, revision: UInt64) {
        guard lock.withLock({ self.revision == revision }),
              let preview = Preview.capture(root), let table = SweepShardTable.encode(shards) else { return }
        let encoder = PropertyListEncoder()
        encoder.outputFormat = .binary
        guard let payload = try? encoder.encode(Envelope(scope: scope, date: Date(), preview: preview, cursor: cursor, table: table)),
              payload.count <= Self.maxFileSize - Self.headerSize else { return }
        let seal = SHA256.hash(data: payload)
        lock.withLock {
            if self.revision == revision { _ = write(payload, seal: seal) }
        }
    }

    private func write(_ payload: Data, seal: SHA256Digest) -> Bool {
        guard let parent = try? openDirectory(create: true) else { return false }
        defer { close(parent) }
        guard flock(parent, LOCK_EX | LOCK_NB) == 0 else { return false }
        // The fixed staging slot bounds disk use even if the process stops before rename.
        guard unlinkat(parent, Self.temporary, 0) == 0 || errno == ENOENT else { return false }
        let fd = openat(parent, Self.temporary, O_WRONLY | O_CREAT | O_EXCL | O_NOFOLLOW | O_CLOEXEC, mode_t(0o600))
        guard fd >= 0 else { return false }
        var replaced = false
        defer {
            close(fd)
            if !replaced { _ = unlinkat(parent, Self.temporary, 0) }
        }
        var header = [Self.format]
        header.append(contentsOf: seal)
        guard fchmod(fd, mode_t(0o600)) == 0,
              header.withUnsafeBytes({ Self.writeAll(fd, from: $0) }),
              payload.withUnsafeBytes({ Self.writeAll(fd, from: $0) }), fsync(fd) == 0 else { return false }
        var written = stat()
        var staged = stat()
        guard fstat(fd, &written) == 0,
              fstatat(parent, Self.temporary, &staged, AT_SYMLINK_NOFOLLOW) == 0,
              Self.isPrivateFile(staged), SweepIdentity(written) == SweepIdentity(staged),
              !Task.isCancelled,
              renameat(parent, Self.temporary, parent, Self.filename) == 0 else { return false }
        replaced = true
        return true
    }

    /// Walk from `/` with an fd per component, including during creation. Never normalize
    /// symlinks or trust a checked string path for subsequent operations.
    private func openDirectory(create: Bool) throws -> Int32? {
        try Self.openDirectory(directory, create: create)
    }

    static func openDirectory(_ directory: URL, create: Bool) throws -> Int32? {
        let path = directory.path
        let components = path.utf8.split(separator: 47)
        guard directory.isFileURL, path.hasPrefix("/"), !components.isEmpty,
              directory.host?.isEmpty != false, !path.utf8.contains(0),
              components.allSatisfy({ !$0.elementsEqual(".".utf8) && !$0.elementsEqual("..".utf8) })
        else { throw SweepFailure.invalidScope }
        var parent = open("/", sweepDirectoryFlags)
        guard parent >= 0 else { throw sweepErrno(errno) }
        var transferred = false
        defer { if !transferred { close(parent) } }
        for component in components {
            let name = String(decoding: component, as: UTF8.self)
            var child = openat(parent, name, sweepDirectoryFlags)
            if child < 0 && errno == ENOENT {
                guard create else { return nil }
                guard mkdirat(parent, name, mode_t(0o700)) == 0 || errno == EEXIST else { throw sweepErrno(errno) }
                child = openat(parent, name, sweepDirectoryFlags)
            }
            guard child >= 0 else { throw sweepErrno(errno) }
            close(parent)
            parent = child
        }
        var info = stat()
        guard fstat(parent, &info) == 0 else { throw sweepErrno(errno) }
        guard info.st_uid == geteuid(), info.st_mode & 0o7777 == 0o700 else { throw SweepFailure.permissionDenied }
        var fileSystem = statfs()
        guard fstatfs(parent, &fileSystem) == 0 else { throw sweepErrno(errno) }
        guard fileSystem.f_flags & UInt32(MNT_LOCAL) != 0 else { throw SweepFailure.invalidScope }
        transferred = true
        return parent
    }

    private static func isPrivateFile(_ info: stat) -> Bool {
        info.st_mode & S_IFMT == S_IFREG && info.st_mode & 0o7777 == 0o600
            && info.st_uid == geteuid() && info.st_nlink == 1
    }

    private static func readAll(_ fd: Int32, into buffer: UnsafeMutableRawBufferPointer) -> Bool {
        var offset = 0
        while offset < buffer.count {
            let n = Darwin.read(fd, buffer.baseAddress!.advanced(by: offset), buffer.count - offset)
            if n < 0 && errno == EINTR { continue }
            guard n > 0 else { return false }
            offset += n
        }
        return true
    }

    private static func writeAll(_ fd: Int32, from buffer: UnsafeRawBufferPointer) -> Bool {
        var offset = 0
        while offset < buffer.count {
            let n = Darwin.write(fd, buffer.baseAddress!.advanced(by: offset), buffer.count - offset)
            if n < 0 && errno == EINTR { continue }
            guard n > 0 else { return false }
            offset += n
        }
        return true
    }

    private struct Envelope: Codable {
        let scope: Scope
        let date: Date
        let preview: Preview
        let cursor: SweepJournalCursor?
        let table: Data
    }

    private struct Scope: Codable, Sendable {
        let path: String
        let uuid: UUID
        let fsid0, fsid1: Int32
        let device, inode, generation, birthSeconds, birthNanos: Int64
        let hasFullDiskAccess: Bool

        func matches(_ other: Self) -> Bool {
            uuid == other.uuid && fsid0 == other.fsid0 && fsid1 == other.fsid1
                && device == other.device && inode == other.inode && generation == other.generation
                && birthSeconds == other.birthSeconds && birthNanos == other.birthNanos
                && path.utf8.elementsEqual(other.path.utf8)
                && hasFullDiskAccess == other.hasFullDiskAccess
        }

        private struct VolumeUUID {
            var length: UInt32 = 0
            var value: uuid_t = (0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0)
        }

        static func read(path: String, root: SweepIdentity, fd: Int32, token: (UUID) -> UUID,
                         hasFullDiskAccess: Bool) -> (scope: Self, eligible: Bool)? {
            guard root.isDirectory, root.device != 0, root.inode != 0, root.birthSeconds > 0,
                  let actual = try? SweepIdentity.read(fd), root.sameObject(as: actual) else { return nil }
            var fileSystem = statfs()
            guard fstatfs(fd, &fileSystem) == 0, fileSystem.f_flags & UInt32(MNT_LOCAL) != 0,
                  let uuid = volumeUUID(fd, fileSystem: &fileSystem, device: root.device) else { return nil }
            let scope = Self(path: path, uuid: token(uuid), fsid0: fileSystem.f_fsid.val.0, fsid1: fileSystem.f_fsid.val.1,
                             device: root.device, inode: root.inode,
                             generation: root.generation, birthSeconds: root.birthSeconds, birthNanos: root.birthNanos,
                             hasFullDiskAccess: hasFullDiskAccess)
            let isAPFS = withUnsafeBytes(of: &fileSystem.f_fstypename) { name in
                strncmp(name.baseAddress!.assumingMemoryBound(to: CChar.self), "apfs", 5) == 0
            }
            return (scope, isAPFS && fileSystem.f_flags & UInt32(MNT_RDONLY) == 0)
        }

        private static func volumeUUID(_ fd: Int32, fileSystem: inout statfs, device: Int64) -> UUID? {
            if let uuid = readUUID(fd) { return uuid }
            // Some volumes return volume attributes only at their mount root. Confirm
            // that the reopened mount is the same filesystem as the scan descriptor.
            let mount = withUnsafeBytes(of: &fileSystem.f_mntonname) { path -> Int32 in
                guard path.first == 47, path.contains(0), let bytes = path.baseAddress else { return -1 }
                return open(bytes.assumingMemoryBound(to: CChar.self), sweepAbsoluteDirectoryFlags)
            }
            guard mount >= 0 else { return nil }
            defer { close(mount) }
            var mounted = statfs()
            guard let identity = try? SweepIdentity.read(mount), identity.device == device,
                  fstatfs(mount, &mounted) == 0 else { return nil }
            let sameFilesystem = withUnsafeBytes(of: &fileSystem.f_fsid) { expected in
                withUnsafeBytes(of: &mounted.f_fsid) { expected.elementsEqual($0) }
            }
            return sameFilesystem ? readUUID(mount) : nil
        }

        private static func readUUID(_ fd: Int32) -> UUID? {
            var attributes = attrlist()
            attributes.bitmapcount = UInt16(ATTR_BIT_MAP_COUNT)
            attributes.volattr = ATTR_VOL_INFO | UInt32(ATTR_VOL_UUID)
            var result = VolumeUUID()
            guard fgetattrlist(fd, &attributes, &result, MemoryLayout<VolumeUUID>.size, 0) == 0,
                  result.length == MemoryLayout<VolumeUUID>.size,
                  withUnsafeBytes(of: &result.value, { $0.contains(where: { $0 != 0 }) }) else { return nil }
            return UUID(uuid: result.value)
        }
    }

    /// Presentation geometry only. Even the dated preview derives its URLs from
    /// the live scope and has no owner, category decision or cleanup authority.
    private struct Preview: Codable {
        let name: String
        let kind: SweepNode.Kind
        let usage: SweepUsage?
        let items: Int
        let entries: Int?
        let complete: Bool
        let children: [Preview]

        static func capture(_ root: SweepNode) -> Self? {
            var budget = 8 * 1_024 * 1_024
            func convert(_ node: SweepNode, depth: Int) -> Self? {
                budget -= node.name.utf8.count + 128
                guard budget >= 0 else { return nil }
                let limit = depth < 3 ? min(16, node.children.count) : 0
                var children: [Self] = []
                for child in node.children.prefix(limit) {
                    guard let child = convert(child, depth: depth + 1) else { return nil }
                    children.append(child)
                }
                if limit < node.children.count {
                    var count = 0, total = SweepUsage.zero, complete = true, known = false
                    var entries: Int? = 0
                    for child in node.children.dropFirst(limit) {
                        let representedEntries: Int? = child.kind == .aggregate ? child.directItemCount : 1
                        if let current = entries, let representedEntries {
                            let sum = current.addingReportingOverflow(max(0, representedEntries))
                            entries = sum.overflow ? .max : max(0, sum.partialValue)
                        } else {
                            entries = nil
                        }
                        count += min(Int.max - count, child.itemCount)
                        if let usage = child.usage { total.add(usage); known = true }
                        complete = complete && child.isComplete
                    }
                    children.append(Self(name: "", kind: .aggregate, usage: known ? total : nil,
                                         items: count, entries: entries, complete: complete, children: []))
                }
                return Self(name: node.name, kind: node.kind, usage: node.usage, items: node.itemCount,
                            entries: node.kind == .aggregate ? node.directItemCount : nil,
                            complete: node.isComplete, children: children)
            }
            return convert(root, depth: 0)
        }

        func restore(path: String) -> SweepNode? {
            guard kind == .folder || kind == .package else { return nil }
            var remaining = 16_384
            func visit(_ entry: Self, url: URL, depth: Int) -> SweepNode? {
                remaining -= 1
                guard remaining >= 0, depth <= 4, entry.children.count <= 17,
                      entry.items >= 0, (entry.usage?.logical ?? 0) >= 0, (entry.usage?.allocated ?? 0) >= 0,
                      entry.entries.map({ $0 >= 0 }) != false
                else { return nil }
                var children: [SweepNode] = []
                for child in entry.children {
                    if child.kind == .aggregate {
                        guard child.name.isEmpty, child.children.isEmpty else { return nil }
                    } else {
                        guard !child.name.isEmpty, child.name != ".", child.name != "..", child.name.utf8.count <= Int(NAME_MAX) * 3,
                              !child.name.utf8.contains(where: { $0 == 0 || $0 == 47 }) else { return nil }
                    }
                    let next = child.kind == .aggregate ? url : url.appendingPathComponent(
                        child.name, isDirectory: child.kind == .folder || child.kind == .package)
                    guard let restored = visit(child, url: next, depth: depth + 1) else { return nil }
                    children.append(restored)
                }
                return SweepNode(id: entry.kind == .aggregate ? .aggregate(parent: url) : .item(url),
                                 name: entry.name, kind: entry.kind, usage: entry.usage, isComplete: entry.complete,
                                 itemCount: entry.items,
                                 directItemCount: entry.kind == .aggregate ? entry.entries : nil,
                                 children: children, safety: .protectedReadOnly)
            }
            return visit(self, url: URL(fileURLWithPath: path, isDirectory: true), depth: 0)
        }
    }
}
