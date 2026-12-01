import Darwin
import Darwin.sys.vnode

struct SweepDirectoryHint {
    let inode: Int64
    let mode: Int64
    let flags: Int64
    let birth: timespec
    let modification: timespec
    let change: timespec

    func matches(_ identity: SweepIdentity) -> Bool {
        identity.isDirectory && identity.inode == inode && identity.mode == mode && identity.flags == flags
            && identity.birthSeconds == Int64(birth.tv_sec) && identity.birthNanos == Int64(birth.tv_nsec)
            && identity.modificationSeconds == Int64(modification.tv_sec) && identity.modificationNanos == Int64(modification.tv_nsec)
            && identity.changeSeconds == Int64(change.tv_sec) && identity.changeNanos == Int64(change.tv_nsec)
    }
}

/// A synchronous, bounded stream in the order Darwin returns the entries.
final class SweepBulkDirectory {
    private static let initialCapacity = 2 * 1024
    private static let mediumCapacity = 8 * 1024
    private static let largeCapacity = 32 * 1024
    private static let nameCapacity = MemoryLayout.size(ofValue: dirent().d_name)

    private static let requiredCommon = attrgroup_t(ATTR_CMN_RETURNED_ATTRS) | attrgroup_t(ATTR_CMN_NAME)
    private static let errorAttr = attrgroup_t(ATTR_CMN_ERROR)
    private static let commonWords = attrgroup_t(ATTR_CMN_DEVID | ATTR_CMN_OBJTYPE | ATTR_CMN_ACCESSMASK | ATTR_CMN_FLAGS)
    private static let commonTimes = attrgroup_t(ATTR_CMN_CRTIME | ATTR_CMN_MODTIME | ATTR_CMN_CHGTIME)
    private static let commonInode = attrgroup_t(ATTR_CMN_FILEID)
    private static let exactCommon = requiredCommon | commonWords | commonTimes | commonInode
    private static let fileLinkCount = attrgroup_t(ATTR_FILE_LINKCOUNT)
    private static let fileSizes = attrgroup_t(ATTR_FILE_ALLOCSIZE | ATTR_FILE_DATALENGTH)
    private static let exactFile = fileLinkCount | fileSizes
    private static let directoryCount = attrgroup_t(ATTR_DIR_ENTRYCOUNT)
    private static let extendedFlags = attrgroup_t(ATTR_CMNEXT_EXT_FLAGS)
    private static let ordinaryFlags = UInt64(EF_NO_XATTRS | EF_MAY_SHARE_BLOCKS | EF_SHARES_ALL_BLOCKS)
    private static let liveStatFlags = UInt32(UF_COMPRESSED | UF_DATAVAULT | SF_FIRMLINK) | UInt32(SF_SYNTHETIC)

    private static let headerSize = MemoryLayout<UInt32>.size + MemoryLayout<attribute_set_t>.size
    private static let referenceSize = MemoryLayout<attrreference_t>.size
    private static let minimumRecordSize = headerSize + referenceSize + 4 // a component and NUL, padded
    private static let timeFieldsSize = 3 * MemoryLayout<timespec>.size
    private static let commonFieldsSize = 4 * MemoryLayout<UInt32>.size + timeFieldsSize + MemoryLayout<UInt64>.size
    private static let fileFieldsSize = MemoryLayout<UInt32>.size + 2 * MemoryLayout<Int64>.size
    private static let extendedFieldSize = MemoryLayout<UInt64>.size
    // Include an optional error word and the maximum 8-byte alignment gap.
    private static let maximumRecordSize = headerSize + MemoryLayout<UInt32>.size + referenceSize
        + commonFieldsSize + fileFieldsSize + extendedFieldSize + nameCapacity + 7
    private static let attributes: attrlist = {
        var attributes = attrlist()
        attributes.bitmapcount = UInt16(ATTR_BIT_MAP_COUNT)
        attributes.commonattr = exactCommon | errorAttr
        attributes.fileattr = exactFile
        attributes.forkattr = extendedFlags
        return attributes
    }()

    private let streamFD: Int32
    private let ownsStreamFD: Bool
    private let exactDevice: Int32?
    private let nativeSizes: Bool
    private var buffer: UnsafeMutableRawPointer
    private var capacity = SweepBulkDirectory.initialCapacity
    private var offset = 0
    private var remaining: Int
    private var reachedEnd: Bool
    private var failure: SweepFailure?
    private var exposedDirectory: Bool?

    /// Never owns `fd`. Normally the probe and stream use a new open-file description.
    /// `isolated` borrows an exclusive, fresh, zero-offset descriptor directly; in that
    /// case even a failed probe requires reopening `.` before trying readdir.
    /// Supply `verifiedAPFSDevice` only after fstatfs confirms local APFS and fstat
    /// returns that st_dev on this same open directory. An index cannot supply it.
    init?(fd: Int32, isolated: Bool = false, verifiedAPFSDevice: Int64? = nil, nativeSizes: Bool = false) {
        if verifiedAPFSDevice == nil {
            var volume = statfs()
            guard fstatfs(fd, &volume) == 0, volume.f_flags & UInt32(MNT_LOCAL) != 0,
                  withUnsafeBytes(of: &volume.f_fstypename, {
                      strncmp($0.baseAddress!.assumingMemoryBound(to: CChar.self), "apfs", 5) == 0
                  }) else {
                return nil
            }
        }
        let streamFD = isolated ? fd : openat(fd, ".", sweepDirectoryFlags)
        guard streamFD >= 0 else { return nil }
        let initialBuffer = Self.allocate(Self.initialCapacity)
        guard let first = try? Self.readBatch(fd: streamFD, into: initialBuffer, capacity: Self.initialCapacity,
                                              nativeSizes: nativeSizes) else {
            initialBuffer.deallocate()
            if !isolated { _ = close(streamFD) }
            return nil
        }
        self.streamFD = streamFD
        ownsStreamFD = !isolated
        self.nativeSizes = nativeSizes
        // stat(2) withholds st_gen from unprivileged users; XNU writes zero in
        // that case. ATTR_CMN_GEN_COUNT reports va_write_gencount, not va_gen.
        if geteuid() == 0 {
            exactDevice = nil
        } else if let verifiedAPFSDevice {
            exactDevice = Int32(exactly: verifiedAPFSDevice)
        } else {
            var directory = stat()
            exactDevice = fstat(streamFD, &directory) == 0 ? directory.st_dev : nil
        }
        buffer = initialBuffer
        remaining = first
        reachedEnd = first == 0
    }

    deinit {
        buffer.deallocate()
        if ownsStreamFD { _ = close(streamFD) }
    }

    /// A scheduling hint only, valid inside `next`'s callback. It does not identify
    /// the object reached by lookup, including a mount point or firmlink.
    var currentRowIsDirectory: Bool { exposedDirectory == true }
    private(set) var currentDirectoryEntries: UInt32?
    private(set) var currentDirectoryHint: SweepDirectoryHint?

    /// The name (with its trailing NUL) is valid only during `body`. The outer
    /// nil is EOF; a nil identity requires real fstatat. Stream failures are terminal.
    func next<R>(_ body: (UnsafePointer<CChar>, UInt16, SweepIdentity?) throws -> R) throws -> R? {
        guard exposedDirectory == nil else { throw SweepFailure.fileSystem(code: EBUSY) }
        if let failure { throw failure }
        while true {
            let row: Row
            do {
                guard let value = try pull() else { return nil }
                row = value
            } catch {
                failure = error
                throw error
            }
            let name = UnsafeRawPointer(buffer).advanced(by: offset - row.byteCount + row.nameOffset)
                .assumingMemoryBound(to: CChar.self)
            if name[0] == 46, row.nameLength == 1 || (row.nameLength == 2 && name[1] == 46) { continue }
            exposedDirectory = row.isDirectory
            currentDirectoryEntries = row.directoryEntries
            currentDirectoryHint = row.directoryHint
            defer { exposedDirectory = nil; currentDirectoryEntries = nil; currentDirectoryHint = nil }
            return .some(try body(name, row.nameLength, row.identity))
        }
    }

    private func pull() throws(SweepFailure) -> Row? {
        if remaining == 0 {
            guard !reachedEnd else { return nil }
            // Keep one small buffer per open depth. Escalate only after consuming a
            // batch whose free space may have prevented the next record from fitting.
            if capacity < Self.largeCapacity, capacity - offset < Self.maximumRecordSize {
                buffer.deallocate()
                capacity = capacity == Self.initialCapacity ? Self.mediumCapacity : Self.largeCapacity
                buffer = Self.allocate(capacity)
            }
            remaining = try Self.readBatch(fd: streamFD, into: buffer, capacity: capacity, nativeSizes: nativeSizes)
            offset = 0
            if remaining == 0 {
                reachedEnd = true
                return nil
            }
        }
        let bytes = UnsafeRawBufferPointer(start: buffer.advanced(by: offset), count: capacity - offset)
        let row = try Self.decodeRow(bytes, hasFollowingRow: remaining > 1, exactDevice: exactDevice,
                                     nativeSizes: nativeSizes)
        remaining -= 1
        offset += row.byteCount
        return row
    }

    private static func allocate(_ capacity: Int) -> UnsafeMutableRawPointer {
        let buffer = UnsafeMutableRawPointer.allocate(byteCount: capacity, alignment: 8)
        _ = buffer.bindMemory(to: CChar.self, capacity: capacity)
        return buffer
    }

    private static func readBatch(fd: Int32, into buffer: UnsafeMutableRawPointer, capacity: Int,
                                  nativeSizes: Bool) throws(SweepFailure) -> Int {
        var request = attributes
        if nativeSizes {
            request.forkattr = 0
            request.dirattr = directoryCount
        }
        let count = getattrlistbulk(fd, &request, buffer, capacity,
                                    UInt64(nativeSizes ? FSOPT_NOFOLLOW : FSOPT_ATTR_CMN_EXTENDED))
        guard count >= 0 else { throw sweepErrno(errno) }
        guard Int(count) <= capacity / minimumRecordSize else { throw .fileSystem(code: EILSEQ) }
        return Int(count)
    }

    struct Row {
        let byteCount: Int
        let nameOffset: Int
        let nameLength: UInt16
        let isDirectory: Bool
        let directoryEntries: UInt32?
        let directoryHint: SweepDirectoryHint?
        let identity: SweepIdentity?
    }

    /// Bounds each 4-byte-packed field and the relative name reference to this row.
    static func decodeRow(_ bytes: UnsafeRawBufferPointer, hasFollowingRow: Bool, exactDevice: Int32?,
                          nativeSizes: Bool = false) throws(SweepFailure) -> Row {
        guard bytes.count >= minimumRecordSize else { throw .fileSystem(code: EILSEQ) }
        let byteCount = Int(bytes.loadUnaligned(as: UInt32.self))
        // Darwin may omit 8-byte padding on the final record when it would not fit.
        let available = hasFollowingRow ? bytes.count - minimumRecordSize : bytes.count
        guard byteCount >= minimumRecordSize, byteCount <= available,
              byteCount.isMultiple(of: hasFollowingRow ? 8 : 4) else { throw .fileSystem(code: EILSEQ) }
        let returned = bytes.loadUnaligned(fromByteOffset: MemoryLayout<UInt32>.size, as: attribute_set_t.self)
        let common = returned.commonattr
        guard common & requiredCommon == requiredCommon, common & ~(exactCommon | errorAttr) == 0,
              returned.volattr == 0, returned.dirattr & ~(nativeSizes ? directoryCount : 0) == 0,
              returned.fileattr & ~exactFile == 0, returned.forkattr & ~extendedFlags == 0 else {
            throw .fileSystem(code: EILSEQ)
        }

        // Unlike the other common fields, the optional error precedes the name.
        // Without FSOPT_PACK_INVAL_ATTRS, only the bits in the returned masks consume field space.
        let hasError = common & errorAttr != 0
        let nameReference = headerSize + (hasError ? MemoryLayout<UInt32>.size : 0)
        let fieldsStart = nameReference + referenceSize
        let fullCommon = common & ~errorAttr == exactCommon
        let fullFile = returned.fileattr == exactFile
        // APFS normally returns all the common fields, plus all the file fields
        // for nondirectories. Count partial fields only on the fallback path.
        let commonSize = fullCommon ? commonFieldsSize :
            (common & commonWords).nonzeroBitCount * MemoryLayout<UInt32>.size
            + (common & commonTimes).nonzeroBitCount * MemoryLayout<timespec>.size
            + (common & commonInode).nonzeroBitCount * MemoryLayout<UInt64>.size
        let fileSize = fullFile ? fileFieldsSize :
            (returned.fileattr & fileLinkCount).nonzeroBitCount * MemoryLayout<UInt32>.size
            + (returned.fileattr & fileSizes).nonzeroBitCount * MemoryLayout<Int64>.size
        let directorySize = returned.dirattr == 0 ? 0 : MemoryLayout<UInt32>.size
        let fixedEnd = fieldsStart + commonSize + directorySize + fileSize + (returned.forkattr == 0 ? 0 : extendedFieldSize)
        guard fixedEnd <= byteCount else { throw .fileSystem(code: EILSEQ) }
        let reference = bytes.loadUnaligned(fromByteOffset: nameReference, as: attrreference_t.self)
        let nameOffset = nameReference + Int(reference.attr_dataoffset)
        let nameSize = Int(reference.attr_length)
        guard nameOffset >= fixedEnd, nameOffset <= byteCount, nameOffset.isMultiple(of: 4),
              nameSize > 1, nameSize <= nameCapacity, nameSize <= byteCount - nameOffset,
              bytes[nameOffset + nameSize - 1] == 0,
              isValidName(UnsafeRawBufferPointer(rebasing: bytes[nameOffset..<(nameOffset + nameSize - 1)])) else {
            throw .fileSystem(code: EILSEQ)
        }

        let badEntry = hasError && bytes.loadUnaligned(fromByteOffset: headerSize, as: UInt32.self) != 0
        var objectType: fsobj_type_t = 0
        if !badEntry, common & attrgroup_t(ATTR_CMN_OBJTYPE) != 0 {
            let typeOffset = fieldsStart + ((common & attrgroup_t(ATTR_CMN_DEVID) != 0) ? MemoryLayout<dev_t>.size : 0)
            objectType = bytes.loadUnaligned(fromByteOffset: typeOffset, as: fsobj_type_t.self)
        }
        var identity: SweepIdentity?
        if let exactDevice, objectType == fsobj_type_t(VREG.rawValue), returned.dirattr == 0,
           fullCommon, fullFile, returned.forkattr == (nativeSizes ? 0 : extendedFlags) {
            identity = exactIdentity(bytes, fieldsStart: fieldsStart, device: exactDevice, nativeSizes: nativeSizes)
        }
        let isDirectory = objectType == fsobj_type_t(VDIR.rawValue)
        let directoryHint = nativeSizes && isDirectory && fullCommon
            ? exactDevice.flatMap { Self.directoryHint(bytes, fieldsStart: fieldsStart, device: $0) } : nil
        return Row(byteCount: byteCount, nameOffset: nameOffset, nameLength: UInt16(nameSize - 1),
                   isDirectory: isDirectory,
                   directoryEntries: directorySize == 0 ? nil : bytes.loadUnaligned(fromByteOffset: fieldsStart + commonSize, as: UInt32.self),
                   directoryHint: directoryHint,
                   identity: identity)
    }

    /// A bulk directory row can describe the mount point rather than the
    /// opened object. Use it only to reject stale names; the opened fd must
    /// still match the real mount and provide the full BSD stat identity.
    private static func directoryHint(_ bytes: UnsafeRawBufferPointer, fieldsStart: Int,
                                      device: Int32) -> SweepDirectoryHint? {
        var fields = Fields(bytes: bytes, offset: fieldsStart)
        guard fields.take(dev_t.self) == device else { return nil }
        _ = fields.take(fsobj_type_t.self)
        let birth = fields.take(timespec.self)
        let modification = fields.take(timespec.self)
        let change = fields.take(timespec.self)
        let mode = fields.take(UInt32.self)
        let flags = fields.take(UInt32.self)
        let inode = fields.take(UInt64.self)
        guard inode != 0, flags & liveStatFlags == 0, mode <= UInt32(UInt16.max),
              mode & UInt32(S_IFMT) == 0 || mode & UInt32(S_IFMT) == UInt32(S_IFDIR) else { return nil }
        return SweepDirectoryHint(inode: Int64(bitPattern: inode), mode: Int64(mode | UInt32(S_IFDIR)),
                                  flags: Int64(flags), birth: birth, modification: modification, change: change)
    }

    private static func exactIdentity(_ bytes: UnsafeRawBufferPointer, fieldsStart: Int, device: Int32,
                                      nativeSizes: Bool) -> SweepIdentity? {
        var fields = Fields(bytes: bytes, offset: fieldsStart)
        let reportedDevice = fields.take(dev_t.self)
        guard reportedDevice != 0, reportedDevice == device else { return nil }
        let timesStart = fields.offset + MemoryLayout<fsobj_type_t>.size
        fields.offset = timesStart + timeFieldsSize
        let access = fields.take(UInt32.self)
        let flags = fields.take(UInt32.self)
        let inode = fields.take(UInt64.self)
        let links = fields.take(UInt32.self)
        let allocated = fields.take(Int64.self)
        let size = fields.take(Int64.self)

        let type = access & UInt32(S_IFMT)
        guard access <= UInt32(UInt16.max), type == 0 || type == UInt32(S_IFREG),
              flags & liveStatFlags == 0, inode != 0, links == 1, size >= 0, allocated >= size else { return nil }
        if !nativeSizes {
            let extended = fields.take(UInt64.self)
            guard extended & UInt64(EF_NO_XATTRS) != 0, extended & ~ordinaryFlags == 0 else { return nil }
        }

        fields.offset = timesStart
        let birth = fields.take(timespec.self)
        let modification = fields.take(timespec.self)
        let change = fields.take(timespec.self)
        guard (0..<1_000_000_000).contains(birth.tv_nsec), (0..<1_000_000_000).contains(modification.tv_nsec),
              (0..<1_000_000_000).contains(change.tv_nsec) else { return nil }

        // Native APFS bulk reports total allocation, while DATALENGTH is only
        // the data fork. These are the two quantities used by BSD stat.
        // The native path still sends compression, sparse or incomplete rows
        // through live stat, as well as every non-regular object and hard link.
        let blocks = allocated / 512 + (allocated % 512 == 0 ? 0 : 1)
        return SweepIdentity(
            device: Int64(reportedDevice), inode: Int64(bitPattern: inode), generation: 0,
            mode: Int64(access | UInt32(S_IFREG)), flags: Int64(flags), size: size, blocks: blocks, links: Int64(links),
            modificationSeconds: Int64(modification.tv_sec), modificationNanos: Int64(modification.tv_nsec),
            changeSeconds: Int64(change.tv_sec), changeNanos: Int64(change.tv_nsec),
            birthSeconds: Int64(birth.tv_sec), birthNanos: Int64(birth.tv_nsec))
    }

    private struct Fields {
        let bytes: UnsafeRawBufferPointer
        var offset: Int

        mutating func take<T>(_ type: T.Type) -> T {
            let value = bytes.loadUnaligned(fromByteOffset: offset, as: type)
            offset += MemoryLayout<T>.size
            return value
        }
    }

    /// Expects the original component bytes, without the trailing NUL.
    static func isValidName(_ bytes: UnsafeRawBufferPointer) -> Bool {
        guard !bytes.isEmpty, bytes.count < nameCapacity else { return false }
        var bits: UInt8 = 0
        for byte in bytes {
            guard byte != 0, byte != 47 else { return false }
            bits |= byte
        }
        if bits < 128 { return true }
        var input = bytes.makeIterator()
        var decoder = Unicode.UTF8.ForwardParser()
        while true {
            switch decoder.parseScalar(from: &input) {
            case .valid: continue
            case .emptyInput: return true
            case .error: return false
            }
        }
    }
}
