import Darwin
import Darwin.sys.vnode
import Foundation

// Read-only experiment; deliberately shares no code or persisted state with Halcyon.
private let directoryFlags = O_RDONLY | O_DIRECTORY | O_NOFOLLOW | O_CLOEXEC
private let bufferSize = 256 * 1024
private let header = 4 + MemoryLayout<attribute_set_t>.size
private let required = attrgroup_t(ATTR_CMN_RETURNED_ATTRS) | attrgroup_t(ATTR_CMN_NAME)
private let words = attrgroup_t(ATTR_CMN_DEVID | ATTR_CMN_OBJTYPE | ATTR_CMN_FLAGS)
private let fileID = attrgroup_t(ATTR_CMN_FILEID)
private let errorBit = attrgroup_t(ATTR_CMN_ERROR)
private let linksBit = attrgroup_t(ATTR_FILE_LINKCOUNT)
private let sizes = attrgroup_t(ATTR_FILE_ALLOCSIZE | ATTR_FILE_DATALENGTH)
private let namespaceFlags = UInt32(SF_FIRMLINK) | UInt32(SF_SYNTHETIC)
private let unsafeFlags = UInt32(UF_COMPRESSED | UF_DATAVAULT) | namespaceFlags

private struct Sum {
    var items = 0
    var directories = 0
    var allocated: Int64 = 0
    var logical: Int64 = 0
    var deniedDirectories = 0
    var otherDirectories = 0
    var otherEntries = 0
    var boundaries = 0
    var statFallbacks = 0
    var descriptorErrors = 0

    mutating func add(_ other: Self) {
        items += other.items
        directories += other.directories
        allocated += other.allocated
        logical += other.logical
        deniedDirectories += other.deniedDirectories
        otherDirectories += other.otherDirectories
        otherEntries += other.otherEntries
        boundaries += other.boundaries
        statFallbacks += other.statFallbacks
        descriptorErrors += other.descriptorErrors
    }

    mutating func directoryError(_ code: Int32) {
        if code == EMFILE || code == ENFILE { descriptorErrors += 1 }
        if code == EACCES || code == EPERM { deniedDirectories += 1 } else { otherDirectories += 1 }
    }

    var report: String {
        "items=\(items) dirs=\(directories) allocated=\(allocated) logical=\(logical)"
            + " denied_dirs=\(deniedDirectories) other_unreadable_dirs=\(otherDirectories)"
            + " unreadable_entries=\(otherEntries) boundaries=\(boundaries) stat_fallbacks=\(statFallbacks)"
            + " descriptor_errors=\(descriptorErrors)"
    }
}

private struct Link {
    let top: Int
    let allocated: Int64
    let logical: Int64
}

private struct LinkKey: Hashable {
    let component: Int
    let inode: UInt64
}

private struct Lane {
    var totals: [Int: Sum] = [:]
    var links: [LinkKey: Link] = [:]

    mutating func bytes(_ sum: inout Sum, top: Int, component: Int, inode: UInt64, links count: UInt32,
                        allocated: Int64, logical: Int64) {
        if count > 1 {
            // Assign each multiply linked object to the first top-level bucket in
            // root listing order, independent of the timing of worker completion.
            let key = LinkKey(component: component, inode: inode)
            if links[key].map({ top < $0.top }) ?? true {
                links[key] = Link(top: top, allocated: allocated, logical: logical)
            }
        } else {
            sum.allocated += allocated
            sum.logical += logical
        }
    }
}

private struct Row {
    let length: Int
    let name: UnsafePointer<CChar>
    let nameLength: Int
    var device: dev_t = 0
    var type: fsobj_type_t = 0
    var flags: UInt32 = 0
    var inode: UInt64 = 0
    var allocated: Int64 = -1
    var logical: Int64 = -1

    init?(_ raw: UnsafeRawPointer, remaining: Int, hasNext: Bool, expectedDevice: dev_t?, packed: Bool) {
        let nameReferenceSize = MemoryLayout<attrreference_t>.size
        let minimum = header + nameReferenceSize + 4
        guard remaining >= minimum else { return nil }
        length = Int(raw.loadUnaligned(as: UInt32.self))
        guard length >= minimum, length <= remaining, !hasNext || length.isMultiple(of: 8) else { return nil }
        let returned = raw.loadUnaligned(fromByteOffset: 4, as: attribute_set_t.self)
        let common = returned.commonattr
        guard common & required == required, common & ~(required | words | fileID | errorBit) == 0,
              returned.volattr == 0, returned.dirattr == 0, returned.fileattr & ~(linksBit | sizes) == 0,
              returned.forkattr == 0 else { return nil }
        let hasError = common & errorBit != 0
        let referenceOffset = header + (packed || hasError ? 4 : 0)
        var offset = referenceOffset + nameReferenceSize
        let fixedCommon = packed ? words | fileID : common
        let fixedEnd = offset + (fixedCommon & words).nonzeroBitCount * 4 + (fixedCommon & fileID == 0 ? 0 : 8)
            + (returned.fileattr & linksBit == 0 ? 0 : 4) + (returned.fileattr & sizes).nonzeroBitCount * 8
        guard fixedEnd <= length else { return nil }
        let reference = raw.loadUnaligned(fromByteOffset: referenceOffset, as: attrreference_t.self)
        let start = referenceOffset + Int(reference.attr_dataoffset)
        let count = Int(reference.attr_length)
        guard start >= fixedEnd, start < length, count > 1, count <= length - start,
              raw.load(fromByteOffset: start + count - 1, as: UInt8.self) == 0 else { return nil }
        name = raw.advanced(by: start).assumingMemoryBound(to: CChar.self)
        nameLength = count
        if hasError, raw.loadUnaligned(fromByteOffset: header, as: UInt32.self) != 0 { return }
        if common & attrgroup_t(ATTR_CMN_DEVID) != 0 {
            device = raw.loadUnaligned(fromByteOffset: offset, as: dev_t.self)
        }
        if fixedCommon & attrgroup_t(ATTR_CMN_DEVID) != 0 { offset += 4 }
        if common & attrgroup_t(ATTR_CMN_OBJTYPE) != 0 {
            type = raw.loadUnaligned(fromByteOffset: offset, as: fsobj_type_t.self)
        }
        if fixedCommon & attrgroup_t(ATTR_CMN_OBJTYPE) != 0 { offset += 4 }
        if common & attrgroup_t(ATTR_CMN_FLAGS) != 0 {
            flags = raw.loadUnaligned(fromByteOffset: offset, as: UInt32.self)
        }
        if fixedCommon & attrgroup_t(ATTR_CMN_FLAGS) != 0 { offset += 4 }
        if common & fileID != 0 {
            inode = raw.loadUnaligned(fromByteOffset: offset, as: UInt64.self)
        }
        if fixedCommon & fileID != 0 { offset += 8 }
        guard type == fsobj_type_t(VREG.rawValue), common & words == words, device == expectedDevice,
              inode != 0, flags & unsafeFlags == 0, returned.fileattr == linksBit | sizes,
              raw.loadUnaligned(fromByteOffset: offset, as: UInt32.self) == 1 else { return }
        let allocation = raw.loadUnaligned(fromByteOffset: offset + 4, as: Int64.self)
        let size = raw.loadUnaligned(fromByteOffset: offset + 12, as: Int64.self)
        // The bulk ALLOCSIZE and BSD st_blocks both use total allocation;
        // DATALENGTH is the data fork, not the combined lengths of all forks.
        // Compression and ambiguous/missing fields take the live stat path.
        guard size >= 0, allocation >= size, allocation <= Int64.max - 511 else { return }
        allocated = (allocation / 512 + (allocation % 512 == 0 ? 0 : 1)) * 512
        logical = size
    }
}

// A queued child pins only its immediate parent; it does not retain the ancestor chain.
private final class Descriptor: Sendable {
    let fd: Int32
    init(_ fd: Int32) { self.fd = fd }
    deinit { _ = close(fd) }
}

private struct Job: Sendable {
    let parent: Descriptor?
    let name: [CChar]
    let inode: UInt64
    let flags: UInt32
    let component: Int
    let top: Int
}

// Idle workers draw from the shared LIFO; busy workers keep unexported work in a
// private DFS stack. Each busy lane stays active until its private stack is empty.
private final class Scheduler: @unchecked Sendable {
    private let changed = NSCondition()
    private let shareLimit: Int
    private var ready: [Job]
    private var active = 0
    private var lanes: [Lane] = []
    private var names: [(component: Int, name: String)] = []
    private let workers: Int

    init(roots: [String], workers: Int) {
        self.workers = workers
        shareLimit = workers * 32
        ready = roots.indices.reversed().map { i in
            Job(parent: nil, name: Array(roots[i].utf8CString), inode: 0, flags: 0, component: i, top: -i - 1)
        }
    }

    func next(afterWorking: Bool) -> Job? {
        changed.lock()
        defer { changed.unlock() }
        if afterWorking { active -= 1 }
        while ready.isEmpty {
            guard active > 0 else {
                changed.broadcast()
                return nil
            }
            changed.wait()
        }
        active += 1
        return ready.removeLast()
    }

    func offer(_ children: inout [Job], local: inout [Job]) {
        guard !children.isEmpty else { return }
        if workers > 1 {
            changed.lock()
            let shared = min(children.count, max(0, shareLimit - ready.count))
            if shared > 0 {
                ready.append(contentsOf: children.suffix(shared))
                children.removeLast(shared)
                changed.broadcast()
            }
            changed.unlock()
        }
        local.append(contentsOf: children)
        children.removeAll(keepingCapacity: true)
    }

    func name(_ name: UnsafePointer<CChar>, component: Int) -> Int {
        changed.lock()
        defer { changed.unlock() }
        names.append((component, String(cString: name)))
        return names.count - 1
    }

    func finish(_ lane: Lane) {
        changed.lock()
        lanes.append(lane)
        changed.broadcast()
        changed.unlock()
    }

    func result(rootCount: Int) -> (roots: [Sum], top: [(Int, String, Sum)]) {
        changed.lock()
        while lanes.count < workers { changed.wait() }
        changed.unlock()
        var totals: [Int: Sum] = [:]
        var links: [LinkKey: Link] = [:]
        for lane in lanes {
            for (top, value) in lane.totals { totals[top, default: .init()].add(value) }
            for (inode, link) in lane.links where links[inode].map({ link.top < $0.top }) ?? true {
                links[inode] = link
            }
        }
        for link in links.values {
            totals[link.top, default: .init()].allocated += link.allocated
            totals[link.top, default: .init()].logical += link.logical
        }
        var roots = (0..<rootCount).map { totals[-$0 - 1, default: .init()] }
        let top = names.enumerated().map { i, name in
            let sum = totals[i, default: .init()]
            roots[name.component].add(sum)
            return (name.component, name.name, sum)
        }
        return (roots, top)
    }
}

private struct Volume: Sendable {
    let device: dev_t
    let fsid: (Int32, Int32)
    let bulkFileDevice: dev_t?
    let packed: Bool

    init?(_ fd: Int32, forceStat: Bool) {
        var mount = statfs()
        var info = stat()
        guard fstat(fd, &info) == 0, fstatfs(fd, &mount) == 0 else { return nil }
        device = info.st_dev
        fsid = mount.f_fsid.val
        let apfs = withUnsafeBytes(of: &mount.f_fstypename) { $0.starts(with: [97, 112, 102, 115, 0]) }
        bulkFileDevice = !forceStat && apfs && mount.f_flags & UInt32(MNT_LOCAL) != 0 ? device : nil
        packed = getenv("SWEEP_BENCH_PACK") != nil
    }
}

private struct DirectoryAttributes {
    let fsid: (Int32, Int32)
    let inode: UInt64
    let allocated: Int64

    init?(_ fd: Int32) {
        let common = attrgroup_t(ATTR_CMN_RETURNED_ATTRS) | attrgroup_t(ATTR_CMN_FSID | ATTR_CMN_FILEID)
        let directory = attrgroup_t(ATTR_DIR_ALLOCSIZE)
        var request = attrlist()
        request.bitmapcount = UInt16(ATTR_BIT_MAP_COUNT)
        request.commonattr = common
        request.dirattr = directory
        var storage = SIMD8<UInt64>()
        let status = withUnsafeMutableBytes(of: &storage) { bytes in
            fgetattrlist(fd, &request, bytes.baseAddress!, bytes.count, UInt32(FSOPT_RETURN_REALDEV))
        }
        guard status == 0 else { return nil }
        let observed = withUnsafeBytes(of: &storage) { bytes -> Self? in
            let length = bytes.loadUnaligned(as: UInt32.self)
            let mask = bytes.loadUnaligned(fromByteOffset: 4, as: attribute_set_t.self)
            guard length == header + 24, mask.commonattr == common, mask.dirattr == directory else { return nil }
            return Self(fsid: bytes.loadUnaligned(fromByteOffset: header, as: fsid_t.self).val,
                        inode: bytes.loadUnaligned(fromByteOffset: header + 8, as: UInt64.self),
                        allocated: bytes.loadUnaligned(fromByteOffset: header + 16, as: Int64.self))
        }
        guard let observed else { return nil }
        self = observed
    }

    private init(fsid: (Int32, Int32), inode: UInt64, allocated: Int64) {
        self.fsid = fsid
        self.inode = inode
        self.allocated = allocated
    }
}

private func scan(_ job: Job, volume: Volume, scheduler: Scheduler, buffer: UnsafeMutableRawPointer,
                  lane: inout Lane, local: inout [Job]) {
    var sum = Sum(items: 1, directories: 1)
    defer { lane.totals[job.top, default: .init()].add(sum) }
    let fd = job.name.withUnsafeBufferPointer { name in
        openat(job.parent?.fd ?? AT_FDCWD, name.baseAddress!, directoryFlags)
    }
    var info = stat()
    if fd < 0 {
        sum.directoryError(errno)
        if let parent = job.parent, job.name.withUnsafeBufferPointer({ fstatat(parent.fd, $0.baseAddress!, &info, AT_SYMLINK_NOFOLLOW) }) == 0,
           info.st_dev == volume.device, info.st_mode & S_IFMT == S_IFDIR, job.inode == 0 || job.inode == info.st_ino {
            sum.allocated = max(0, info.st_blocks) * 512
        }
        return
    }
    let directory = Descriptor(fd)
    // The opened descriptor, not the listing's mount-point row, identifies the
    // file system. Physical APFS IDs may differ from BSD aliases at mount roots.
    if let attrs = DirectoryAttributes(fd), volume.bulkFileDevice != nil {
        guard attrs.fsid == volume.fsid else {
            sum.boundaries += 1
            return
        }
        if job.inode != 0, attrs.inode == job.inode, attrs.allocated == 0, job.flags & unsafeFlags == 0 {
            // Zero directory allocation is common. Nonzero and exceptional rows
            // take BSD stat so the summary counts total rather than data blocks.
        } else {
            guard fstat(fd, &info) == 0 else {
                sum.directoryError(errno)
                return
            }
            if job.inode != 0, info.st_ino != job.inode, job.flags & namespaceFlags == 0 {
                sum.otherDirectories += 1
                return
            }
            sum.allocated = max(0, info.st_blocks) * 512
        }
    } else {
        var actual = statfs()
        guard fstat(fd, &info) == 0, fstatfs(fd, &actual) == 0 else {
            sum.directoryError(errno)
            return
        }
        guard info.st_dev == volume.device, actual.f_fsid.val == volume.fsid else {
            sum.boundaries += 1
            return
        }
        if job.inode != 0, info.st_ino != job.inode, job.flags & namespaceFlags == 0 {
            sum.otherDirectories += 1
            return
        }
        sum.allocated = max(0, info.st_blocks) * 512
    }
    var request = attrlist()
    request.bitmapcount = UInt16(ATTR_BIT_MAP_COUNT)
    request.commonattr = required | errorBit | words | fileID
    request.fileattr = linksBit | sizes
    let options = UInt64(FSOPT_NOFOLLOW | (volume.packed ? FSOPT_PACK_INVAL_ATTRS : 0))
    var children: [Job] = []
    repeat {
        let count = getattrlistbulk(fd, &request, buffer, bufferSize, options)
        if count < 0 {
            let code = errno
            if code == EINTR { continue }
            sum.directoryError(code)
            return
        }
        if count == 0 { return }
        var pos = 0
        for index in 0..<Int(count) {
            guard let row = Row(UnsafeRawPointer(buffer).advanced(by: pos), remaining: bufferSize - pos,
                                hasNext: index + 1 < count, expectedDevice: volume.bulkFileDevice,
                                packed: volume.packed) else {
                sum.otherDirectories += 1
                return
            }
            pos += row.length
            if row.name[0] == 46, row.nameLength == 2 || (row.nameLength == 3 && row.name[1] == 46) { continue }
            if row.allocated >= 0, job.parent != nil {
                sum.items += 1
                sum.allocated += row.allocated
                sum.logical += row.logical
                continue
            }
            let top = job.parent == nil ? scheduler.name(row.name, component: job.component) : job.top
            // Avoid dictionary lookup for the common case: all descendants of a job share its bucket.
            var direct = Sum()
            let child = accumulate(row, directory: directory, top: top, component: job.component,
                                   volume: volume, lane: &lane, sum: &direct)
            if top == job.top { sum.add(direct) } else { lane.totals[top, default: .init()].add(direct) }
            if let child {
                children.append(child)
                if job.parent == nil || children.count == 32 { scheduler.offer(&children, local: &local) }
            }
        }
        scheduler.offer(&children, local: &local)
    } while true
}

private func accumulate(_ row: Row, directory: Descriptor, top: Int, component: Int, volume: Volume,
                        lane: inout Lane, sum: inout Sum) -> Job? {
    if row.allocated >= 0 {
        sum.items = 1
        sum.allocated = row.allocated
        sum.logical = row.logical
        return nil
    }
    if row.type == fsobj_type_t(VDIR.rawValue) {
        return Job(parent: directory, name: Array(UnsafeBufferPointer(start: row.name, count: row.nameLength)),
                   inode: row.inode, flags: row.flags, component: component, top: top)
    }
    sum.statFallbacks = 1
    var info = stat()
    guard fstatat(directory.fd, row.name, &info, AT_SYMLINK_NOFOLLOW) == 0 else {
        sum.items = 1
        sum.otherEntries = 1
        return nil
    }
    if info.st_mode & S_IFMT == S_IFDIR {
        return Job(parent: directory, name: Array(UnsafeBufferPointer(start: row.name, count: row.nameLength)),
                   inode: info.st_ino, flags: info.st_flags, component: component, top: top)
    }
    sum.items = 1
    guard info.st_dev == volume.device else {
        sum.boundaries = 1
        return nil
    }
    lane.bytes(&sum, top: top, component: component, inode: info.st_ino, links: UInt32(info.st_nlink),
               allocated: max(0, info.st_blocks) * 512, logical: max(0, info.st_size))
    return nil
}

private func run(_ roots: [String], workers: Int) -> Sum {
    let volumes = roots.map { root in
        let fd = open(root, directoryFlags)
        if fd < 0 { fail("open root errno=\(errno)") }
        defer { _ = close(fd) }
        guard let volume = Volume(fd, forceStat: getenv("SWEEP_BENCH_STAT") != nil) else {
            fail("identify root errno=\(errno)")
        }
        return volume
    }
    let scheduler = Scheduler(roots: roots, workers: workers)
    for _ in 0..<workers {
        let thread = Thread {
            let buffer = UnsafeMutableRawPointer.allocate(byteCount: bufferSize, alignment: 8)
            _ = buffer.bindMemory(to: CChar.self, capacity: bufferSize)
            var lane = Lane()
            var local: [Job] = []
            var worked = false
            while let job = local.popLast() ?? scheduler.next(afterWorking: worked) {
                worked = true
                scan(job, volume: volumes[job.component], scheduler: scheduler, buffer: buffer, lane: &lane, local: &local)
            }
            buffer.deallocate()
            scheduler.finish(lane)
        }
        thread.qualityOfService = .userInitiated
        thread.start()
    }
    let result = scheduler.result(rootCount: roots.count)
    var combined = Sum()
    for (i, root) in roots.enumerated() {
        for (_, name, sum) in result.top.filter({ $0.0 == i }).sorted(by: { $0.1 < $1.1 }) {
            print("TOP \(sum.report) name=\(name.debugDescription) root=\(root.debugDescription)")
        }
        print("RESULT \(result.roots[i].report) root=\(root.debugDescription)")
        combined.add(result.roots[i])
    }
    return combined
}

private func fail(_ message: String) -> Never {
    FileHandle.standardError.write(Data("sweep-parallel-prototype: \(message)\n".utf8))
    exit(EXIT_FAILURE)
}

let args = CommandLine.arguments
guard args.count >= 3, let workers = Int(args[1]), (1...64).contains(workers) else {
    fail("usage: sweep-parallel-prototype WORKERS ABSOLUTE_ROOT [ABSOLUTE_ROOT ...]")
}
let start = DispatchTime.now().uptimeNanoseconds
print("workers=\(workers) buffer_bytes=\(bufferSize) packed=\(getenv("SWEEP_BENCH_PACK") != nil)")
let roots = Array(args.dropFirst(2))
guard roots.allSatisfy({ $0.hasPrefix("/") }) else { fail("root must be absolute") }
private let combined = run(roots, workers: workers)
var usage = rusage()
_ = getrusage(RUSAGE_SELF, &usage)
let seconds = Double(DispatchTime.now().uptimeNanoseconds - start) / 1e9
let userMS = Int64(usage.ru_utime.tv_sec) * 1_000 + Int64(usage.ru_utime.tv_usec) / 1_000
let systemMS = Int64(usage.ru_stime.tv_sec) * 1_000 + Int64(usage.ru_stime.tv_usec) / 1_000
print("TOTAL seconds=\(String(format: "%.6f", seconds)) items_sec=\(Int(Double(combined.items) / seconds))"
    + " rss_bytes=\(usage.ru_maxrss) user_cpu_ms=\(userMS) system_cpu_ms=\(systemMS) \(combined.report)")
if combined.descriptorErrors != 0 { fail("descriptor limit reached; totals are incomplete") }
