import CryptoKit
import Darwin
import Foundation
import SQLite3

/// Absolute paths in results are physical, so aliases (including /var) cannot bypass policy.
package struct SweepScanner: Sendable {
    let running: Set<SweepFileKey>

    package init(runningBundlePaths: [String]) {
        var keys: Set<SweepFileKey> = []
        for path in runningBundlePaths {
            var info = stat()
            if stat(path, &info) == 0 { keys.insert(SweepIdentity(info).key) }
        }
        running = keys
    }

    package static func live() async -> Self {
        let paths = await SweepApplications.runningBundlePaths()
        return Self(runningBundlePaths: paths)
    }

    package func scan(
        _ scope: SweepScope, progress: @escaping (SweepScanProgress) -> Void
    ) throws -> SweepInventory {
        try Task.checkCancellation()
        let requested: URL
        switch scope {
        case .folder(let url):
            requested = url
        case .startupVolume:
            let data = SweepClassification.dataPath
            requested = URL(fileURLWithPath: access(data, F_OK) == 0 ? data : "/", isDirectory: true)
        }
        guard requested.isFileURL else { throw SweepFailure.invalidScope }
        let accessed = requested.startAccessingSecurityScopedResource()
        defer { if accessed { requested.stopAccessingSecurityScopedResource() } }

        var requestedPath = requested.path
        while requestedPath.count > 1 && requestedPath.last == "/" { requestedPath.removeLast() }
        var original = stat()
        guard lstat(requestedPath, &original) == 0 else { throw sweepErrno(errno) }
        guard SweepIdentity(original).isDirectory else { throw SweepFailure.invalidScope }
        guard let resolved = realpath(requestedPath, nil) else { throw sweepErrno(errno) }
        defer { free(resolved) }
        guard let path = String(validatingCString: resolved) else { throw SweepFailure.invalidScope }
        let fd = open(resolved, sweepAbsoluteDirectoryFlags)
        guard fd >= 0 else { throw sweepErrno(errno) }
        defer { close(fd) }
        let identity = try SweepIdentity.read(fd)
        guard identity.sameObject(as: SweepIdentity(original)) else { throw SweepFailure.changedSinceScan }
        let ancestorRestricted = try Self.hasProtectedAncestorFlags(path)
        var volume = statfs()
        guard fstatfs(fd, &volume) == 0 else { throw sweepErrno(errno) }
        let rootName = URL(fileURLWithPath: path, isDirectory: true).lastPathComponent
        let rootIsPackage = SweepClassification.isPackage(rootName)
        let walker = SweepWalker(
            scanner: self, device: identity.device, accountSizes: true, progress: progress,
            readOnly: ancestorRestricted || volume.f_flags & UInt32(MNT_RDONLY) != 0
                || Self.insidePackage(path) || rootIsPackage)
        let entry = try walker.directory(
            fd, identity: identity, path: path, depth: 0, visible: true,
            name: rootName, ancestorRestricted: ancestorRestricted)
        try Task.checkCancellation()
        walker.publish(force: true)
        var index: [URL: SweepCandidate] = [:]
        let root = entry.makeNode(path: path, isScopeRoot: true, index: &index)
        try Task.checkCancellation()
        return SweepInventory(root: root, coverage: walker.coverage, candidates: index)
    }

    /// Resolves one owner per distinct visible identifier on the main actor, outside the file walk.
    package func scanResolvingOwners(
        _ scope: SweepScope, progress: @escaping @Sendable (SweepScanProgress) -> Void
    ) async throws -> SweepInventory {
        try Task.checkCancellation()
        let inventory = try scan(scope, progress: progress)
        var pending: [SweepOwner] = []
        var unique: Set<String> = []
        func collect(_ node: SweepNode) {
            if let owner = node.owner, unique.insert(owner.identifier).inserted { pending.append(owner) }
            for child in node.children { collect(child) }
        }
        collect(inventory.root)

        var resolved: [String: SweepOwner] = [:]
        resolved.reserveCapacity(pending.count)
        for owner in pending {
            try Task.checkCancellation()
            resolved[owner.identifier] = await SweepApplications.resolve(owner)
        }
        try Task.checkCancellation()

        func replacingOwners(_ node: SweepNode) -> (SweepNode, Bool) {
            var children: [SweepNode]?
            for index in node.children.indices {
                let (child, changed) = replacingOwners(node.children[index])
                if changed {
                    if children == nil { children = Array(node.children[..<index]) }
                    children?.append(child)
                } else if children != nil {
                    children?.append(node.children[index])
                }
            }
            let owner = node.owner.flatMap { resolved[$0.identifier] } ?? node.owner
            let changed = owner != node.owner || children != nil
            guard changed else { return (node, false) }
            return (SweepNode(
                id: node.id, name: node.name, kind: node.kind, usage: node.usage,
                isComplete: node.isComplete, itemCount: node.itemCount,
                children: children ?? node.children, owner: owner,
                category: node.category, safety: node.safety), true)
        }

        let (root, _) = replacingOwners(inventory.root)
        try Task.checkCancellation()
        return SweepInventory(root: root, coverage: inventory.coverage, candidates: inventory.candidates)
    }

    private static func hasProtectedAncestorFlags(_ path: String) throws -> Bool {
        var prefix = ""
        let dataPath = SweepClassification.dataPath
        let isDataPath = path == dataPath || path.hasPrefix(dataPath + "/")
        for component in path.split(separator: "/").dropLast() {
            try Task.checkCancellation()
            prefix.append("/")
            prefix.append(contentsOf: component)
            if isDataPath && (prefix == "/System" || prefix == "/System/Volumes") { continue }
            var info = stat()
            guard lstat(prefix, &info) == 0 else { throw sweepErrno(errno) }
            let identity = SweepIdentity(info)
            guard identity.isDirectory else { throw SweepFailure.changedSinceScan }
            if identity.protectsDescendants { return true }
        }
        return false
    }

    static func insidePackage(_ path: String) -> Bool {
        SweepClassification.components(path).dropLast().contains { SweepClassification.isPackage(String($0)) }
    }
}

package struct SweepInventory: Sendable {
    package let root: SweepNode
    package let coverage: SweepScanCoverage
    package let candidates: [URL: SweepCandidate]
}

package struct SweepCandidate: Sendable {
    package let url: URL
    package let usage: SweepUsage
    let identity: SweepIdentity
    let digest: SHA256Digest?
}

struct SweepFileKey: Hashable, Sendable {
    let device: Int64
    let inode: Int64
}

// Uniform-width fields also allow hashing/writing the bytes with no per-entry encoding allocation.
struct SweepIdentity: Equatable, Sendable {
    let device, inode, generation, mode, flags, size, blocks, links: Int64
    let modificationSeconds, modificationNanos, changeSeconds, changeNanos, birthSeconds, birthNanos: Int64

    init(_ info: stat) {
        device = Int64(info.st_dev)
        inode = Int64(bitPattern: info.st_ino)
        generation = Int64(info.st_gen)
        mode = Int64(info.st_mode)
        flags = Int64(info.st_flags)
        size = info.st_size
        blocks = info.st_blocks
        links = Int64(info.st_nlink)
        modificationSeconds = Int64(info.st_mtimespec.tv_sec)
        modificationNanos = Int64(info.st_mtimespec.tv_nsec)
        changeSeconds = Int64(info.st_ctimespec.tv_sec)
        changeNanos = Int64(info.st_ctimespec.tv_nsec)
        birthSeconds = Int64(info.st_birthtimespec.tv_sec)
        birthNanos = Int64(info.st_birthtimespec.tv_nsec)
    }
    init(
        device: Int64, inode: Int64, generation: Int64, mode: Int64, flags: Int64,
        size: Int64, blocks: Int64, links: Int64,
        modificationSeconds: Int64, modificationNanos: Int64,
        changeSeconds: Int64, changeNanos: Int64, birthSeconds: Int64, birthNanos: Int64
    ) {
        self.device = device
        self.inode = inode
        self.generation = generation
        self.mode = mode
        self.flags = flags
        self.size = size
        self.blocks = blocks
        self.links = links
        self.modificationSeconds = modificationSeconds
        self.modificationNanos = modificationNanos
        self.changeSeconds = changeSeconds
        self.changeNanos = changeNanos
        self.birthSeconds = birthSeconds
        self.birthNanos = birthNanos
    }


    var key: SweepFileKey { SweepFileKey(device: device, inode: inode) }
    var type: Int64 { mode & Int64(S_IFMT) }
    var isDirectory: Bool { type == S_IFDIR }
    var isLink: Bool { type == S_IFLNK }
    var isRegular: Bool { type == S_IFREG }
    var hasProtectedFlags: Bool {
        flags & Int64(UF_IMMUTABLE | SF_IMMUTABLE | UF_APPEND | SF_APPEND | SF_RESTRICTED | SF_NOUNLINK) != 0
    }
    var protectsDescendants: Bool {
        flags & Int64(UF_IMMUTABLE | SF_IMMUTABLE | UF_APPEND | SF_APPEND | SF_RESTRICTED) != 0
    }
    var isRestricted: Bool { hasProtectedFlags || (!isDirectory && !isRegular && !isLink) }
    var usage: SweepUsage {
        SweepUsage(allocated: min(max(0, blocks), .max / 512) * 512, logical: isDirectory ? 0 : max(0, size))
    }

    func sameObject(as other: Self) -> Bool {
        device == other.device && inode == other.inode && generation == other.generation && type == other.type
            && birthSeconds == other.birthSeconds && birthNanos == other.birthNanos
    }

    func sameContents(as other: Self) -> Bool {
        sameObject(as: other) && size == other.size && mode == other.mode && flags == other.flags
            && links == other.links && modificationSeconds == other.modificationSeconds
            && modificationNanos == other.modificationNanos
    }

    static func read(_ fd: Int32) throws -> Self {
        var info = stat()
        guard fstat(fd, &info) == 0 else { throw sweepErrno(errno) }
        return Self(info)
    }

    static func read(_ fd: Int32, _ name: UnsafePointer<CChar>) throws -> Self {
        var info = stat()
        guard fstatat(fd, name, &info, AT_SYMLINK_NOFOLLOW) == 0 else { throw sweepErrno(errno) }
        return Self(info)
    }
}

let sweepDirectoryFlags = O_RDONLY | O_DIRECTORY | O_NOFOLLOW | O_CLOEXEC
let sweepAbsoluteDirectoryFlags = O_RDONLY | O_DIRECTORY | O_CLOEXEC | O_NOFOLLOW_ANY

func sweepErrno(_ code: Int32) -> SweepFailure {
    code == EACCES || code == EPERM ? .permissionDenied : .fileSystem(code: code)
}

/// A readdir/fstatat walk uses an independent stream descriptor per active level, never
/// materializes a whole directory, and keeps only the largest immediate entries at visible levels.
final class SweepWalker {
    static let maxDepth = 96
    static let visibleDepth = 3
    static let childrenLimit = 20

    let scanner: SweepScanner
    let device: Int64
    let readOnly: Bool
    let manifest: SweepManifest?
    private let links: SweepHardLinks?
    private let progress: ((SweepScanProgress) -> Void)?
    private let checkCancellation: @Sendable () throws -> Void
    private var items = 0
    private var usage = SweepUsage.zero
    private var publishAfter = ContinuousClock.now
    private var permissionDenied = 0
    private var otherUnreadable = 0
    private var skippedMounts = 0
    private var examples: [URL] = []

    init(
        scanner: SweepScanner, device: Int64, accountSizes: Bool = false,
        manifest: SweepManifest? = nil, progress: ((SweepScanProgress) -> Void)? = nil,
        readOnly: Bool = false,
        checkCancellation: @escaping @Sendable () throws -> Void = { try Task.checkCancellation() }
    ) {
        self.scanner = scanner
        self.device = device
        self.manifest = manifest
        self.progress = progress
        self.readOnly = readOnly
        self.checkCancellation = checkCancellation
        links = accountSizes ? SweepHardLinks(checkCancellation: checkCancellation) : nil
    }

    var coverage: SweepScanCoverage {
        SweepScanCoverage(permissionDenied: permissionDenied, otherUnreadable: otherUnreadable,
                          skippedMounts: skippedMounts, unreadableExamples: examples)
    }

    func publish(force: Bool = false) {
        guard let progress, force || items & 127 == 0 && ContinuousClock.now >= publishAfter else { return }
        publishAfter = ContinuousClock.now + .milliseconds(100)
        progress(SweepScanProgress(usage: usage, items: items))
    }

    private func count(_ size: SweepUsage) {
        if items < .max { items += 1 }
        usage.add(size)
        publish()
    }

    private func record(_ error: SweepFailure, path: @autoclosure () -> String) {
        if error == .permissionDenied {
            if permissionDenied < .max { permissionDenied += 1 }
        } else if otherUnreadable < .max {
            otherUnreadable += 1
        }
        if examples.count < 64 { examples.append(URL(fileURLWithPath: path())) }
    }

    private struct DirectoryRequest {
        let fd: Int32
        let identity: SweepIdentity
        let path: String
        let depth: Int
        let visible: Bool
        let name: String
        let ancestorRestricted: Bool
    }

    private struct Frame {
        let fd: Int32
        let ownsFD: Bool
        let directory: UnsafeMutablePointer<DIR>
        let identity: SweepIdentity
        let path: String
        let depth: Int
        let name: String
        let ancestorRestricted: Bool
        let showChildren: Bool
        var entry: Entry
        var hash = SHA256()
        var pendingVisibility: Bool?

        init(
            fd: Int32, ownsFD: Bool, directory: UnsafeMutablePointer<DIR>, identity: SweepIdentity,
            path: String, depth: Int, visible: Bool, name: String,
            ancestorRestricted: Bool, entry: Entry
        ) {
            self.fd = fd
            self.ownsFD = ownsFD
            self.directory = directory
            self.identity = identity
            self.path = path
            self.depth = depth
            self.name = name
            self.ancestorRestricted = ancestorRestricted
            showChildren = visible && entry.kind == .folder && depth < SweepWalker.visibleDepth
            self.entry = entry
        }
    }

    private enum FrameStart {
        case active(Frame)
        case completed(Entry)
    }

    private enum Step {
        case keepGoing
        case child(Entry, visible: Bool)
        case descend(DirectoryRequest)
        case end
    }

    func directory(
        _ fd: Int32, identity: SweepIdentity, path: String, depth: Int, visible: Bool,
        name: String = "", ancestorRestricted: Bool = false
    ) throws -> Entry {
        var frames: [Frame] = []
        frames.reserveCapacity(Self.maxDepth + 1)
        switch try startFrame(
            fd: fd, ownsFD: false, identity: identity, path: path, depth: depth,
            visible: visible, name: name, ancestorRestricted: ancestorRestricted)
        {
        case .completed(let entry):
            return entry
        case .active(let frame):
            frames.append(frame)
        }
        defer {
            for frame in frames.reversed() { closeFrame(frame) }
        }

        while !frames.isEmpty {
            try checkCancellation()
            let index = frames.count - 1
            switch try nextStep(&frames[index]) {
            case .keepGoing:
                continue
            case .child(let child, visible: let visible):
                frames[index].entry.include(child, visible: visible)
            case .descend(let request):
                switch try startFrame(
                    fd: request.fd, ownsFD: true, identity: request.identity, path: request.path,
                    depth: request.depth, visible: request.visible, name: request.name,
                    ancestorRestricted: request.ancestorRestricted)
                {
                case .active(let childFrame):
                    frames[index].pendingVisibility = request.visible
                    frames.append(childFrame)
                case .completed(let child):
                    appendDigest(child.digest, to: &frames[index])
                    frames[index].entry.include(child, visible: request.visible)
                }
            case .end:
                try finish(&frames[index])
                let completed = frames.removeLast()
                closeFrame(completed)
                guard !frames.isEmpty else { return completed.entry }
                let parentIndex = frames.count - 1
                guard let visible = frames[parentIndex].pendingVisibility else {
                    throw SweepFailure.fileSystem(code: EIO)
                }
                frames[parentIndex].pendingVisibility = nil
                appendDigest(completed.entry.digest, to: &frames[parentIndex])
                frames[parentIndex].entry.include(completed.entry, visible: visible)
            }
        }
        throw SweepFailure.scanEndedWithoutResult
    }

    private func startFrame(
        fd: Int32, ownsFD: Bool, identity: SweepIdentity, path: String, depth: Int,
        visible: Bool, name: String, ancestorRestricted: Bool
    ) throws -> FrameStart {
        var stream: UnsafeMutablePointer<DIR>?
        var transferred = false
        defer {
            if let stream { closedir(stream) }
            if ownsFD && !transferred { _ = close(fd) }
        }
        try checkCancellation()
        let kind: SweepNode.Kind = SweepClassification.isPackage(name) ? .package : .folder
        var entry = Entry(
            name: name, kind: kind, identity: identity, usage: identity.usage,
            protected: readOnly || ancestorRestricted || identity.isRestricted
                || scanner.running.contains(identity.key)
                || SweepClassification.protectedPath(SweepClassification.components(path)))
        count(identity.usage)
        guard depth < Self.maxDepth else {
            record(.fileSystem(code: ELOOP), path: path)
            entry.complete = false
            return .completed(entry)
        }
        let listing = openat(fd, ".", sweepDirectoryFlags)
        guard listing >= 0 else {
            record(sweepErrno(errno), path: path)
            entry.complete = false
            return .completed(entry)
        }
        guard let directory = fdopendir(listing) else {
            let error = sweepErrno(errno)
            _ = close(listing)
            record(error, path: path)
            entry.complete = false
            return .completed(entry)
        }
        stream = directory
        try manifest?.write(.enter, name: name, identity: identity)
        let frame = Frame(
            fd: fd, ownsFD: ownsFD, directory: directory, identity: identity,
            path: path, depth: depth, visible: visible, name: name,
            ancestorRestricted: ancestorRestricted, entry: entry)
        stream = nil
        transferred = true
        return .active(frame)
    }

    private func nextStep(_ frame: inout Frame) throws -> Step {
        try checkCancellation()
        errno = 0
        guard let raw = readdir(frame.directory) else {
            if errno != 0 {
                record(sweepErrno(errno), path: frame.path)
                frame.entry.complete = false
            }
            return .end
        }
        return try withUnsafePointer(to: &raw.pointee.d_name) { tuple in
            try tuple.withMemoryRebound(to: CChar.self, capacity: Int(raw.pointee.d_namlen) + 1) { filename in
                if filename[0] == 46 && (filename[1] == 0 || filename[1] == 46 && filename[2] == 0) {
                    return .keepGoing
                }
                guard let childName = String(validatingCString: filename) else {
                    record(.fileSystem(code: EILSEQ), path: frame.path)
                    count(.zero)
                    frame.entry.addItems(1)
                    frame.entry.complete = false
                    return .keepGoing
                }
                let childPath = frame.path == "/" ? "/" + childName : frame.path + "/" + childName
                let child: Entry
                let info: SweepIdentity
                do { info = try SweepIdentity.read(frame.fd, filename) }
                catch let error as SweepFailure {
                    record(error, path: childPath)
                    count(.zero)
                    child = Entry(
                        name: childName, kind: .unavailable, identity: nil, usage: nil,
                        complete: false, protected: true)
                    return .child(child, visible: frame.showChildren)
                }
                if info.device != device {
                    if skippedMounts < .max { skippedMounts += 1 }
                    count(.zero)
                    child = Entry(
                        name: childName, kind: .unavailable, identity: nil, usage: nil,
                        complete: false, protected: true)
                    return .child(child, visible: frame.showChildren)
                }
                if info.isDirectory {
                    let childFD = openat(frame.fd, filename, sweepDirectoryFlags)
                    if childFD < 0 {
                        record(sweepErrno(errno), path: childPath)
                        count(info.usage)
                        child = Entry(
                            name: childName, kind: .folder, identity: info, usage: info.usage,
                            complete: false, protected: true)
                        appendEntryToHash(
                            &frame, filename: filename, encodedLength: raw.pointee.d_namlen,
                            byteCount: Int(raw.pointee.d_namlen), identity: info)
                        return .child(child, visible: frame.showChildren)
                    }
                    let opened: SweepIdentity
                    do { opened = try SweepIdentity.read(childFD) }
                    catch {
                        _ = close(childFD)
                        throw error
                    }
                    if info != opened {
                        _ = close(childFD)
                        record(.changedSinceScan, path: childPath)
                        count(.zero)
                        child = Entry(
                            name: childName, kind: .unavailable, identity: nil, usage: nil,
                            complete: false, protected: true)
                        appendEntryToHash(
                            &frame, filename: filename, encodedLength: raw.pointee.d_namlen,
                            byteCount: Int(raw.pointee.d_namlen), identity: info)
                        return .child(child, visible: frame.showChildren)
                    }
                    appendEntryToHash(
                        &frame, filename: filename, encodedLength: raw.pointee.d_namlen,
                        byteCount: Int(raw.pointee.d_namlen), identity: info)
                    return .descend(DirectoryRequest(
                        fd: childFD, identity: opened, path: childPath, depth: frame.depth + 1,
                        visible: frame.showChildren, name: childName,
                        ancestorRestricted: frame.ancestorRestricted || frame.identity.protectsDescendants))
                }

                var duplicate = false
                if info.links > 1, let links { duplicate = !(try links.insert(info.inode)) }
                let size = duplicate ? .zero : info.usage
                count(size)
                child = Entry(
                    name: childName, kind: info.isLink ? .symbolicLink : .file,
                    identity: info, usage: size,
                    protected: readOnly || frame.ancestorRestricted || info.isRestricted
                        || SweepClassification.isProtectedName(childName)
                        || SweepClassification.protectedPath(SweepClassification.components(childPath)))
                try manifest?.write(.file, name: childName, identity: info)
                appendEntryToHash(
                    &frame, filename: filename, encodedLength: raw.pointee.d_namlen,
                    byteCount: Int(raw.pointee.d_namlen), identity: info)
                return .child(child, visible: frame.showChildren)
            }
        }
    }

    private func appendEntryToHash<Length>(
        _ frame: inout Frame, filename: UnsafePointer<CChar>, encodedLength: Length,
        byteCount: Int, identity: SweepIdentity
    ) {
        var length = encodedLength
        withUnsafeBytes(of: &length) { frame.hash.update(bufferPointer: $0) }
        frame.hash.update(bufferPointer: UnsafeRawBufferPointer(start: filename, count: byteCount))
        withUnsafeBytes(of: identity) { frame.hash.update(bufferPointer: $0) }
    }

    private func appendDigest(_ digest: SHA256Digest?, to frame: inout Frame) {
        digest?.withUnsafeBytes { frame.hash.update(bufferPointer: $0) }
    }

    private func finish(_ frame: inout Frame) throws {
        if try SweepIdentity.read(frame.fd) != frame.identity {
            record(.changedSinceScan, path: frame.path)
            frame.entry.complete = false
        }
        try manifest?.write(.leave, name: frame.name, identity: frame.identity)
        frame.entry.digest = frame.hash.finalize()
    }

    private func closeFrame(_ frame: Frame) {
        _ = closedir(frame.directory)
        if frame.ownsFD { _ = close(frame.fd) }
    }
}

struct Entry {
    let name: String
    let kind: SweepNode.Kind
    let identity: SweepIdentity?
    var usage: SweepUsage?
    var complete = true
    var protected = false
    var items = 1
    var digest: SHA256Digest?
    var children: [Entry] = []
    var otherUsage = SweepUsage.zero
    var otherItems = 0
    var otherIncomplete = false
    var otherHasSize = false

    mutating func addItems(_ count: Int) {
        let sum = items.addingReportingOverflow(max(0, count))
        items = sum.overflow ? .max : max(0, sum.partialValue)
    }

    mutating func include(_ child: Self, visible: Bool) {
        if let size = child.usage { usage?.add(size) }
        complete = complete && child.complete
        protected = protected || child.protected
        addItems(child.items)
        guard visible else { return }
        if children.count == SweepWalker.childrenLimit, let last = children.last {
            if Self.larger(child, last) {
                aggregate(children.removeLast())
            } else {
                aggregate(child)
                return
            }
        }
        // Binary insertion into a short, bounded list. Discarded subtrees are freed here.
        var lower = 0
        var upper = children.count
        while lower < upper {
            let middle = (lower + upper) / 2
            if Self.larger(child, children[middle]) { upper = middle } else { lower = middle + 1 }
        }
        children.insert(child, at: lower)
    }

    private mutating func aggregate(_ entry: Self) {
        let sum = otherItems.addingReportingOverflow(max(0, entry.items))
        otherItems = sum.overflow ? .max : max(0, sum.partialValue)
        otherIncomplete = otherIncomplete || !entry.complete
        if let size = entry.usage {
            otherHasSize = true
            otherUsage.add(size)
        }
    }

    private static func larger(_ left: Self, _ right: Self) -> Bool {
        let lhs = left.usage?.allocated ?? -1
        let rhs = right.usage?.allocated ?? -1
        return lhs == rhs ? left.name < right.name : lhs > rhs
    }

    func makeNode(path: String, isScopeRoot: Bool = false, index: inout [URL: SweepCandidate]) -> SweepNode {
        let url = URL(fileURLWithPath: path, isDirectory: kind == .folder || kind == .package)
        let classification = SweepClassification.classify(path: path, kind: kind, usage: usage ?? .zero)
        let blocked = protected || !complete || isScopeRoot
            || SweepClassification.protectedPath(SweepClassification.components(path))
            || SweepScanner.insidePackage(path)
        if !blocked, let identity, let usage {
            index[url] = SweepCandidate(url: url, usage: usage, identity: identity, digest: digest)
        }
        var nodes = children.map { child in
            child.makeNode(path: path == "/" ? "/" + child.name : path + "/" + child.name, index: &index)
        }
        if otherItems > 0 {
            nodes.append(SweepNode(id: .aggregate(parent: url), name: "", kind: .aggregate,
                                   usage: otherHasSize ? otherUsage : nil, isComplete: !otherIncomplete, itemCount: otherItems))
        }
        return SweepNode(id: .item(url), name: isScopeRoot ? (url.lastPathComponent.isEmpty ? path : url.lastPathComponent) : name,
                         kind: kind, usage: usage, isComplete: complete, itemCount: items,
                         children: nodes, owner: classification.owner, category: classification.category,
                         safety: blocked ? .protectedReadOnly : classification.safety)
    }
}

/// Only multiply linked inodes need tracking. Pathological scans spill to a private SQLite
/// temporary database instead of growing memory; the result remains exact on all supported volumes.
private final class SweepHardLinks {
    private var seen: Set<Int64> = []
    private var db: OpaquePointer?
    private var stmt: OpaquePointer?

    private let checkCancellation: @Sendable () throws -> Void

    init(checkCancellation: @escaping @Sendable () throws -> Void) {
        self.checkCancellation = checkCancellation
    }

    deinit {
        sqlite3_finalize(stmt)
        sqlite3_close(db)
    }

    func insert(_ inode: Int64) throws -> Bool {
        try checkCancellation()
        if db == nil {
            if seen.count < 65_536 { return seen.insert(inode).inserted }
            guard sqlite3_open("", &db) == SQLITE_OK,
                  sqlite3_exec(db, "PRAGMA cache_size=-1024; PRAGMA journal_mode=OFF; CREATE TABLE links (inode INTEGER PRIMARY KEY); BEGIN", nil, nil, nil) == SQLITE_OK,
                  sqlite3_prepare_v2(db, "INSERT OR IGNORE INTO links VALUES (?)", -1, &stmt, nil) == SQLITE_OK
            else { throw SweepFailure.fileSystem(code: EIO) }
            for key in seen {
                try checkCancellation()
                _ = try insert(key)
            }
            seen.removeAll(keepingCapacity: false)
        }
        sqlite3_reset(stmt)
        sqlite3_bind_int64(stmt, 1, inode)
        guard sqlite3_step(stmt) == SQLITE_DONE else { throw SweepFailure.fileSystem(code: EIO) }
        return sqlite3_changes(db) != 0
    }
}
