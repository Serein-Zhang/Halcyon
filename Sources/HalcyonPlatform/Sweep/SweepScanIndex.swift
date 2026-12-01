import CryptoKit
import Darwin
import Foundation

/// One local preview file and, separately, one process-local set of enumerated names.
package final class SweepScanIndexStore: @unchecked Sendable {
    package static let live = SweepScanIndexStore(directory: URL.applicationSupportDirectory
        .appendingPathComponent("com.serein.halcyon", isDirectory: true)
        .appendingPathComponent("SweepIndex", isDirectory: true))

    private static let filename = "recent"
    private static let temporary = "recent.new"
    private static let format: UInt8 = 1
    private static let headerSize = 1 + SHA256Digest.byteCount
    private static let maxFileSize = 8 * 1_024 * 1_024

    private let directory: URL
    // All mutable store state and commit ordering are protected by this lock. A scan only
    // touches its own listings after begin returns, with no lock or disk I/O per directory.
    private let lock = NSLock()
    private var revision: UInt64 = 0
    private var memory: (seal: SHA256Digest, listings: SweepIndexListings)?

    package init(directory: URL) {
        self.directory = directory
    }

    func begin(path: String, root: SweepIdentity, fd: Int32) -> SweepIndexSession {
        lock.withLock {
            revision &+= 1
            let current = revision
            guard let (scope, allowsListings) = Scope.read(path: path, root: root, fd: fd) else {
                memory = nil
                return SweepIndexSession(preview: nil)
            }
            let loaded = load(scope: scope)
            if memory?.seal != loaded?.seal { memory = nil }
            return SweepIndexSession(
                preview: loaded.map { ($0.root, $0.date) },
                previous: allowsListings ? memory?.listings : nil, cachesListings: allowsListings,
                save: { [self] listings, root in
                    commit(root: root, scope: scope, listings: allowsListings ? listings : nil, revision: current)
                })
        }
    }

    /// Deletes only the two fixed slots owned by this index, never their targets or contents.
    package func clear() throws {
        try lock.withLock {
            revision &+= 1
            memory = nil
            guard let parent = try openDirectory(create: false) else { return }
            defer { close(parent) }
            guard flock(parent, LOCK_EX | LOCK_NB) == 0 else { throw sweepErrno(errno) }
            for name in [Self.filename, Self.temporary] {
                if unlinkat(parent, name, 0) != 0 && errno != ENOENT { throw sweepErrno(errno) }
            }
        }
    }

    private func load(scope: Scope) -> (seal: SHA256Digest, root: SweepNode, date: Date)? {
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

        let seal = SHA256.hash(data: payload)
        guard seal.elementsEqual(header.dropFirst()),
              let envelope = try? JSONDecoder().decode(Envelope.self, from: payload),
              envelope.scope.matches(scope), let root = Self.previewTree(envelope.root, scope: scope) else { return nil }
        return (seal, root, envelope.date)
    }

    private func commit(root: SweepNode, scope: Scope, listings: SweepIndexListings?, revision: UInt64) {
        guard !Task.isCancelled, lock.withLock({ self.revision == revision }) else { return }
        let encoded: Data?
        if let preview = Self.previewTree(root, scope: scope, compact: true) {
            let encoder = JSONEncoder()
            encoder.outputFormatting = .withoutEscapingSlashes
            encoded = try? encoder.encode(Envelope(scope: scope, date: Date(), root: preview))
        } else {
            encoded = nil
        }
        let payload = encoded.flatMap { $0.count <= Self.maxFileSize - Self.headerSize ? $0 : nil }
        let seal = payload.map { SHA256.hash(data: $0) }
        lock.withLock {
            guard self.revision == revision, !Task.isCancelled else { return }
            memory = nil
            guard let payload, let seal, write(payload, seal: seal) else { return }
            if let listings { memory = (seal, listings) }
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
        let root: SweepNode
    }

    private struct Scope: Codable {
        let path: String
        let uuid: UUID
        let device, inode, generation, birthSeconds, birthNanos: Int64

        func matches(_ other: Self) -> Bool {
            uuid == other.uuid && device == other.device && inode == other.inode && generation == other.generation
                && birthSeconds == other.birthSeconds && birthNanos == other.birthNanos
                && path.utf8.elementsEqual(other.path.utf8)
        }

        private struct VolumeUUID {
            var length: UInt32 = 0
            var value: uuid_t = (0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0)
        }

        static func read(path: String, root: SweepIdentity, fd: Int32) -> (scope: Self, allowsListings: Bool)? {
            guard root.isDirectory, root.device != 0, root.inode != 0, root.birthSeconds > 0,
                  let actual = try? SweepIdentity.read(fd), root.sameObject(as: actual) else { return nil }
            var fileSystem = statfs()
            guard fstatfs(fd, &fileSystem) == 0, fileSystem.f_flags & UInt32(MNT_LOCAL) != 0,
                  let uuid = volumeUUID(fd, fileSystem: &fileSystem, device: root.device) else { return nil }
            let scope = Self(path: path, uuid: uuid, device: root.device, inode: root.inode,
                             generation: root.generation, birthSeconds: root.birthSeconds, birthNanos: root.birthNanos)
            // Other local filesystems can display a preview, but may have coarse directory timestamps.
            let isAPFS = withUnsafeBytes(of: &fileSystem.f_fstypename) { name in
                strncmp(name.baseAddress!.assumingMemoryBound(to: CChar.self), "apfs", 5) == 0
            }
            return (scope, isAPFS)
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

    /// This file format contains no cleanup inventory. Even a forged but well-formed
    /// preview is marked read-only, and cannot refer to a location outside this scope.
    private static func previewTree(_ root: SweepNode, scope: Scope, compact: Bool = false) -> SweepNode? {
        let path = scope.path.utf8
        let prefix = (scope.path == "/" ? "/" : scope.path + "/").utf8
        guard root.url?.path.utf8.elementsEqual(path) == true else { return nil }
        var nodesRemaining = 16_384
        var bytesRemaining = maxFileSize
        func visit(_ node: SweepNode, depth: Int) -> SweepNode? {
            guard !Task.isCancelled else { return nil }
            guard depth <= 16, nodesRemaining > 0, (compact || node.children.count < nodesRemaining),
                  node.itemCount >= 0, (node.usage?.allocated ?? 0) >= 0, (node.usage?.logical ?? 0) >= 0 else { return nil }
            nodesRemaining -= 1
            let url: URL
            switch node.id {
            case .item(let value), .aggregate(parent: let value): url = value
            }
            let nodePath = url.path.utf8
            guard url.isFileURL, url.host?.isEmpty != false, !nodePath.contains(0),
                  nodePath.elementsEqual(path) || nodePath.starts(with: prefix),
                  !nodePath.split(separator: 47).contains(where: {
                      $0.elementsEqual(".".utf8) || $0.elementsEqual("..".utf8)
                  }) else { return nil }
            bytesRemaining -= url.absoluteString.utf8.count + node.name.utf8.count + 128
            let owner = node.owner.map { SweepOwner(identifier: $0.identifier, name: $0.name) }
            if let owner { bytesRemaining -= owner.identifier.utf8.count + owner.name.utf8.count }
            guard bytesRemaining >= 0 else { return nil }
            var children: [SweepNode] = []
            // Huge Library owner tables should not prevent a useful startup preview. Totals
            // remain those of the completed walk; trimmed rows form one explicit aggregate.
            let shown = compact ? (depth < 3 ? min(node.children.count, 16) : 0) : node.children.count
            children.reserveCapacity(shown + (node.children.count > shown ? 1 : 0))
            for child in node.children.prefix(shown) {
                guard let child = visit(child, depth: depth + 1) else { return nil }
                children.append(child)
            }
            if shown < node.children.count {
                var usage = SweepUsage.zero
                var hasSize = false
                var complete = true
                var count = 0
                for child in node.children.dropFirst(shown) {
                    if let size = child.usage { usage.add(size); hasSize = true }
                    complete = complete && child.isComplete
                    count += min(Int.max - count, child.itemCount)
                }
                children.append(SweepNode(id: .aggregate(parent: url), name: "", kind: .aggregate,
                    usage: hasSize ? usage : nil, isComplete: complete, itemCount: count))
            }
            return SweepNode(id: node.id, name: node.name, kind: node.kind, usage: node.usage,
                             isComplete: node.isComplete, itemCount: node.itemCount, children: children,
                             owner: owner, category: node.category, safety: .protectedReadOnly)
        }
        return visit(root, depth: 0)
    }
}

/// Scan-owned, never shared with another thread. The caller records names only upon
/// real EOF and after confirming that the opened directory's signature stayed stable.
final class SweepIndexSession {
    let preview: (root: SweepNode, date: Date)?
    private var previous: SweepIndexListings?
    let cachesListings: Bool
    private var collected = SweepIndexListings()
    private var save: ((SweepIndexListings, SweepNode) -> Void)?

    fileprivate init(
        preview: (root: SweepNode, date: Date)?, previous: SweepIndexListings? = nil,
        cachesListings: Bool = false, save: ((SweepIndexListings, SweepNode) -> Void)? = nil
    ) {
        self.preview = preview
        self.previous = previous
        self.cachesListings = cachesListings
        self.save = save
    }

    func names(for identity: SweepIdentity) -> [String]? {
        guard save != nil, let listing = previous?.entries[identity.key], listing.identity == identity else { return nil }
        // A hit retains the original, authenticated enumeration for the next session.
        collected.insert(listing)
        return listing.names
    }

    func record(names: [String], for identity: SweepIdentity) {
        guard save != nil, cachesListings, identity.isDirectory else { return }
        // Replace a restored entry if the walker instead had to enumerate this directory.
        collected.discard(identity.key)
        guard names.count <= 16_384, collected.canInsert(identity.key, names: names.count) else { return }
        var bytes = 0
        for name in names {
            let raw = name.utf8
            guard !raw.isEmpty, name != ".", name != "..", !raw.contains(where: { $0 == 0 || $0 == 47 }) else { return }
            bytes += raw.count
            guard bytes <= 1_024 * 1_024 else { return }
        }
        // Keep raw ordering and do not deduplicate with Swift String's Unicode equality.
        collected.insert(.init(identity: identity, names: names, bytes: bytes))
    }

    func finish(root: SweepNode) {
        guard let save else { return }
        self.save = nil
        previous = nil
        let listings = collected
        collected = SweepIndexListings()
        save(listings, root)
    }
}

fileprivate struct SweepIndexListings {
    struct Listing {
        let identity: SweepIdentity
        let names: [String]
        let bytes: Int

        var cost: Int { bytes + names.count * (MemoryLayout<String>.stride + 32) + 256 }
    }

    private(set) var entries: [SweepFileKey: Listing] = [:]
    private var count = 0
    private var chargedBytes = 0

    func canInsert(_ key: SweepFileKey, names: Int) -> Bool {
        entries.count < 16_384 && names <= 262_144 - count && entries[key] == nil
    }

    mutating func discard(_ key: SweepFileKey) {
        guard let listing = entries.removeValue(forKey: key) else { return }
        count -= listing.names.count
        chargedBytes -= listing.cost
    }

    mutating func insert(_ listing: Listing) {
        let key = listing.identity.key
        let names = listing.names.count
        guard canInsert(key, names: names) else { return }
        // Charge storage overhead in addition to the UTF-8 payload.
        guard listing.cost <= 16 * 1_024 * 1_024 - chargedBytes else { return }
        entries[key] = listing
        count += names
        chargedBytes += listing.cost
    }
}
