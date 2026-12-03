import Darwin
import Darwin.sys.clonefile
import Darwin.sys.vnode
import Foundation
import Testing

@testable import HalcyonPlatform

private final class BulkFixture {
    let root: URL
    let fd: Int32

    init() throws {
        let files = FileManager.default
        let root = files.temporaryDirectory.appendingPathComponent("sweep-bulk-\(UUID().uuidString)", isDirectory: true)
        try files.createDirectory(at: root, withIntermediateDirectories: false, attributes: [.posixPermissions: 0o700])
        let fd = open(root.path, sweepDirectoryFlags)
        guard fd >= 0 else {
            let error = sweepErrno(errno)
            try? files.removeItem(at: root)
            throw error
        }
        self.root = root
        self.fd = fd
    }

    deinit {
        _ = close(fd)
        try? FileManager.default.removeItem(at: root)
    }

    func isLocalAPFS() throws -> Bool {
        var volume = statfs()
        guard fstatfs(fd, &volume) == 0 else { throw sweepErrno(errno) }
        return volume.f_flags & UInt32(MNT_LOCAL) != 0 && withUnsafeBytes(of: &volume.f_fstypename) {
            strncmp($0.baseAddress!.assumingMemoryBound(to: CChar.self), "apfs", 5) == 0
        }
    }
}

private func fallbackNames(taking fd: Int32) throws -> Set<[UInt8]> {
    guard let directory = fdopendir(fd) else {
        let error = sweepErrno(errno)
        _ = close(fd)
        throw error
    }
    defer { _ = closedir(directory) }
    var names: Set<[UInt8]> = []
    while true {
        errno = 0
        guard let entry = readdir(directory) else {
            if errno != 0 { throw sweepErrno(errno) }
            return names
        }
        let length = Int(entry.pointee.d_namlen)
        let bytes = withUnsafeBytes(of: &entry.pointee.d_name) { Array($0.prefix(length)) }
        if bytes != [46], bytes != [46, 46] { names.insert(bytes) }
    }
}

/// macOS may attach system xattrs such as `com.apple.provenance` to freshly
/// written files; any xattr makes the bulk row uncertain by design.
private func hasExtendedAttributes(_ fd: Int32, _ name: UnsafePointer<CChar>) -> Bool {
    let file = openat(fd, name, O_RDONLY | O_NOFOLLOW | O_CLOEXEC)
    guard file >= 0 else { return false }
    defer { _ = close(file) }
    return flistxattr(file, nil, 0, 0) > 0
}

@Test func bulkOrdinaryFilesMatchStatAndUncertainFilesFallBack() throws {
    let fixture = try BulkFixture()
    let fd = fixture.fd
    guard try fixture.isLocalAPFS() else {
        #expect(SweepBulkDirectory(fd: fd) == nil)
        return
    }
    let ordinary = fixture.root.appendingPathComponent("plain")
    try Data(repeating: 0x41, count: 8192).write(to: ordinary)
    try #require(chmod(ordinary.path, 0o751) == 0)
    try #require(clonefileat(fd, "plain", fd, "clone", 0) == 0)
    try #require(chflags(ordinary.path, UInt32(UF_NODUMP)) == 0)
    // A multibyte, decomposed filename also exercises byte-preserving enumeration.
    let unicodeName = "e\u{301}-空"
    try Data().write(to: fixture.root.appendingPathComponent(unicodeName))
    try #require(mkdirat(fd, "folder", 0o700) == 0)
    try #require(symlinkat("plain", fd, "symlink") == 0)
    try Data([4]).write(to: fixture.root.appendingPathComponent("linked"))
    try #require(linkat(fd, "linked", fd, "hard-link", 0) == 0)

    let marked = fixture.root.appendingPathComponent("xattrs")
    try Data([5]).write(to: marked)
    var value: UInt8 = 1
    try #require(setxattr(marked.path, "com.serein.sweep-bulk-test", &value, 1, 0, 0) == 0)

    let sparse = openat(fd, "sparse", O_CREAT | O_EXCL | O_WRONLY | O_CLOEXEC, mode_t(0o600))
    try #require(sparse >= 0)
    do {
        defer { _ = close(sparse) }
        try #require(ftruncate(sparse, 1_048_577) == 0)
    }

    let listing = try #require(SweepBulkDirectory(fd: fd))
    let unprivileged = geteuid() != 0
    var observed: Set<[UInt8]> = []
    while let bytes = try listing.next({ filename, length, identity in
        let actual = try SweepIdentity.read(fd, filename)
        let name = String(cString: filename)
        #expect(Int(length) == strlen(filename))
        #expect(listing.currentRowIsDirectory == actual.isDirectory)
        if name == "plain" { #expect(actual.flags & Int64(UF_NODUMP) != 0) }
        if name == "plain" || name == "clone" || name == unicodeName {
            let file = openat(fd, filename, O_RDONLY | O_NOFOLLOW | O_CLOEXEC)
            try #require(file >= 0)
            defer { _ = close(file) }
            let opened = try SweepIdentity.read(file)
            #expect(opened == actual)
            if unprivileged, !hasExtendedAttributes(fd, filename) {
                let bulkIdentity = try #require(identity)
                #expect(bulkIdentity == opened)
            } else {
                #expect(identity == nil, "bulk cannot supply privileged st_gen or xattr-bearing files")
            }
        } else {
            #expect(identity == nil, "\(name) needs real fstatat")
        }
        if name == "sparse" { #expect(actual.blocks * 512 < actual.size) }
        return Array(UnsafeRawBufferPointer(start: filename, count: Int(length)))
    }) {
        #expect(observed.insert(bytes).inserted)
    }
    #expect(!listing.currentRowIsDirectory)
    // Default bulk probing and successful consumption leave the original stream untouched.
    let fallback = dup(fd)
    try #require(fallback >= 0)
    #expect(try fallbackNames(taking: fallback) == observed)
    #expect(observed.count == 9)
}

@Test func bulkResourceForkUsesBSDDataAndAllocationSemantics() throws {
    let fixture = try BulkFixture()
    guard try fixture.isLocalAPFS() else { return }

    let forked = fixture.root.appendingPathComponent("resource-fork")
    let dataFork = Data([1, 2, 3])
    try dataFork.write(to: forked)
    let resourceFork = Data(repeating: 0x52, count: 24_577)
    let setFork = resourceFork.withUnsafeBytes {
        setxattr(forked.path, "com.apple.ResourceFork", $0.baseAddress, $0.count, 0, 0)
    }
    try #require(setFork == 0)
    try #require(getxattr(forked.path, "com.apple.ResourceFork", nil, 0, 0, 0) == resourceFork.count)

    let fd = fixture.fd
    for nativeSizes in [false, true] {
        let listing = try #require(SweepBulkDirectory(fd: fd, nativeSizes: nativeSizes))
        var observed: Set<String> = []
        while let name = try listing.next({ filename, _, identity in
            let name = String(cString: filename)
            guard name == "resource-fork" else { return name }
            let file = openat(fd, filename, O_RDONLY | O_NOFOLLOW | O_CLOEXEC)
            try #require(file >= 0)
            defer { _ = close(file) }
            let actual = try SweepIdentity.read(file)
            #expect(try SweepIdentity.read(fd, filename) == actual)
            #expect(actual.size == Int64(dataFork.count))
            if nativeSizes, geteuid() != 0 {
                #expect(identity == actual)
            } else {
                #expect(identity == nil)
            }
            return name
        }) {
            #expect(observed.insert(name).inserted)
        }
        #expect(observed == ["resource-fork"])
    }
}

@Test func bulkCompressedRecordRequiresLiveStatEvenWhenOtherMetadataLooksOrdinary() throws {
    var returned = attribute_set_t()
    returned.commonattr = ATTR_CMN_RETURNED_ATTRS | UInt32(ATTR_CMN_NAME | ATTR_CMN_DEVID | ATTR_CMN_OBJTYPE
        | ATTR_CMN_CRTIME | ATTR_CMN_MODTIME | ATTR_CMN_CHGTIME | ATTR_CMN_ACCESSMASK | ATTR_CMN_FLAGS | ATTR_CMN_FILEID)
    returned.fileattr = UInt32(ATTR_FILE_LINKCOUNT | ATTR_FILE_ALLOCSIZE | ATTR_FILE_DATALENGTH)
    returned.forkattr = UInt32(ATTR_CMNEXT_EXT_FLAGS)
    let device: Int32 = 7
    for flags in [UInt32(0), UInt32(UF_COMPRESSED)] {
        var bytes: [UInt8] = []
        func push<T>(_ field: T) { withUnsafeBytes(of: field) { bytes.append(contentsOf: $0) } }
        push(UInt32(136))
        push(returned)
        push(attrreference_t(attr_dataoffset: 108, attr_length: 2))
        push(device)
        push(fsobj_type_t(VREG.rawValue))
        let timestamp = timespec(tv_sec: 1, tv_nsec: 0)
        for _ in 0..<3 { push(timestamp) }
        push(UInt32(0o600))
        push(flags)
        push(UInt64(41))
        push(UInt32(1))
        push(Int64(512))
        push(Int64(3))
        push(UInt64(EF_NO_XATTRS))
        bytes.append(contentsOf: [97, 0, 0, 0])
        let row = try bytes.withUnsafeBytes {
            try SweepBulkDirectory.decodeRow($0, hasFollowingRow: false, exactDevice: device)
        }
        #expect(row.identity?.size == (flags == 0 ? 3 : nil))
    }
}

@Test func bulkWideDirectoryStreamsAllBatchesAndNeverMasksARefillError() throws {
    let fixture = try BulkFixture()
    guard try fixture.isLocalAPFS() else { return }
    let fd = fixture.fd
    let suffix = String(repeating: "x", count: 70)
    var expected: Set<String> = []
    for index in 0..<384 {
        let name = "entry-\(index)-\(suffix)"
        let file = openat(fd, name, O_CREAT | O_EXCL | O_RDONLY | O_CLOEXEC, mode_t(0o600))
        try #require(file >= 0)
        _ = close(file)
        expected.insert(name)
    }

    let complete = try #require(SweepBulkDirectory(fd: fd))
    var observed: Set<String> = []
    for _ in 0...expected.count {
        guard let name = try complete.next({ name, _, _ in String(cString: name) }) else { break }
        #expect(observed.insert(name).inserted)
    }
    #expect(observed == expected)
    #expect(try complete.next { _, _, _ in true } == nil)

    let isolatedFD = openat(fd, ".", sweepDirectoryFlags)
    try #require(isolatedFD >= 0)
    defer { _ = close(isolatedFD) }
    let incomplete = try #require(SweepBulkDirectory(fd: isolatedFD, isolated: true))
    let first = try #require(try incomplete.next { name, _, _ in String(cString: name) })
    let regular = openat(fd, first, O_RDONLY | O_CLOEXEC)
    try #require(regular >= 0)
    defer { _ = close(regular) }
    // Invalidate the borrowed stream deterministically without making its fd number
    // available to other tests: after its first batch, the next syscall sees a file.
    try #require(dup2(regular, isolatedFD) == isolatedFD)
    let failure = SweepFailure.fileSystem(code: ENOTDIR)
    #expect(throws: failure) {
        for _ in 0..<expected.count {
            guard try incomplete.next({ _, _, _ in true }) != nil else { break }
        }
    }
    #expect(throws: failure) { _ = try incomplete.next { _, _, _ in true } }
}

@Test func bulkProbeFailureLeavesTheBorrowedDirectoryAvailableToReaddir() throws {
    let fixture = try BulkFixture()
    guard geteuid() != 0, try fixture.isLocalAPFS() else { return }
    let fd = fixture.fd
    try Data([1]).write(to: fixture.root.appendingPathComponent("readable"))
    // A read-only directory without search permission admits readdir but not
    // getattrlistbulk's metadata request, which also requires search permission.
    try #require(fchmod(fd, 0o400) == 0)
    defer { _ = fchmod(fd, 0o700) }
    #expect(SweepBulkDirectory(fd: fd) == nil)
    let fallback = dup(fd)
    try #require(fallback >= 0)
    #expect(try fallbackNames(taking: fallback) == [Array("readable".utf8)])
}

@Test func bulkRejectsUnsupportedVolumesWithoutTakingOwnership() throws {
    let dev = open("/dev", sweepDirectoryFlags)
    try #require(dev >= 0)
    #expect(SweepBulkDirectory(fd: dev) == nil)
    let names = try fallbackNames(taking: dev)
    #expect(names.contains(Array("null".utf8)))
}

private func packedName(
    _ terminatedName: [UInt8], type: fsobj_type_t? = nil, error: UInt32? = nil,
    offset: Int32? = nil, nameSize: UInt32? = nil
) -> [UInt8] {
    var mask = attribute_set_t()
    mask.commonattr = attrgroup_t(ATTR_CMN_RETURNED_ATTRS) | attrgroup_t(ATTR_CMN_NAME)
    if type != nil { mask.commonattr |= attrgroup_t(ATTR_CMN_OBJTYPE) }
    if error != nil { mask.commonattr |= attrgroup_t(ATTR_CMN_ERROR) }
    let span = MemoryLayout<attrreference_t>.size + (type == nil ? 0 : MemoryLayout<fsobj_type_t>.size)
    let size = MemoryLayout<UInt32>.size + MemoryLayout<attribute_set_t>.size
        + (error == nil ? 0 : MemoryLayout<UInt32>.size) + span + terminatedName.count
    let paddedSize = (size + 7) & ~7

    var bytes: [UInt8] = []
    func append<T>(_ value: T) {
        withUnsafeBytes(of: value) { bytes.append(contentsOf: $0) }
    }
    append(UInt32(paddedSize))
    append(mask)
    if let error { append(error) }
    append(attrreference_t(attr_dataoffset: offset ?? Int32(span), attr_length: nameSize ?? UInt32(terminatedName.count)))
    if let type { append(type) }
    bytes.append(contentsOf: terminatedName)
    bytes.append(contentsOf: repeatElement(0, count: paddedSize - size))
    return bytes
}

@Test func bulkRowsWithMissingAttributesOrEntryErrorsPreserveTheOriginalName() throws {
    let name = Array("原名".utf8)
    let terminated = name + [0]
    let rows = [packedName(terminated, type: fsobj_type_t(VREG.rawValue)),
                packedName(terminated, type: fsobj_type_t(VDIR.rawValue), error: UInt32(EACCES))]
    for bytes in rows {
        try bytes.withUnsafeBytes { record in
            let row = try SweepBulkDirectory.decodeRow(record, hasFollowingRow: false, exactDevice: 1)
            #expect(row.identity == nil)
            #expect(!row.isDirectory)
            #expect(Array(record[row.nameOffset..<(row.nameOffset + Int(row.nameLength))]) == name)
        }
    }
}

@Test func bulkRejectsMalformedNamesAndReferencesRatherThanStoppingEarly() {
    let cases = [
        packedName([0]),
        packedName([97, 0, 98, 0]),                 // embedded NUL
        packedName([97, 47, 98, 0]),                // not a single component
        packedName([0xC0, 0xAF, 0]),                // overlong UTF-8
        packedName([97, 98]),                      // missing terminator
        packedName([97, 0], offset: -8),           // before the reference
        packedName([97, 0], offset: 9),            // not 4-byte aligned
        packedName([97, 0], type: fsobj_type_t(VREG.rawValue), offset: 8), // inside the fixed fields
        packedName([97, 0], nameSize: UInt32.max),  // past the record
        Array(packedName([97, 0]).dropLast()),      // truncated record
    ]
    for bytes in cases {
        #expect(throws: SweepFailure.fileSystem(code: EILSEQ)) {
            _ = try bytes.withUnsafeBytes {
                try SweepBulkDirectory.decodeRow($0, hasFollowingRow: false, exactDevice: 1)
            }
        }
    }
}
