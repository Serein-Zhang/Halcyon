import Darwin

final class SweepOwnedDirectory: Sendable {
    let fd: Int32
    private let permit: SweepPrefetch.DescriptorPermit?
    init(_ fd: Int32, permit: SweepPrefetch.DescriptorPermit?) {
        self.fd = fd
        self.permit = permit
    }
    func reserveFallbackStream() throws -> SweepPrefetch.DescriptorPermit? { try permit?.reserveSibling() }
    deinit { _ = close(fd) }
}

/// One directory's enumerator and its descriptor. `taking` consumes the descriptor on
/// both success and failure; `borrowing` isolates enumeration from the caller's descriptor.
final class SweepDirectoryListing {
    private static let nameCapacity = MemoryLayout.size(ofValue: dirent().d_name)

    let fd: Int32
    private let stream: UnsafeMutablePointer<DIR>?
    private let bulk: SweepBulkDirectory?
    private let ownsDescriptor: Bool
    private let retainedDescriptor: SweepOwnedDirectory?
    private let streamPermit: SweepPrefetch.DescriptorPermit?
    private var reachedEnd = false

    var usesBulk: Bool { bulk != nil }
    var currentDirectoryEntries: UInt32? { bulk?.currentDirectoryEntries }
    var currentDirectoryHint: SweepDirectoryHint? { bulk?.currentDirectoryHint }

    /// Pin the lookup descriptor while another thread runs openat. The enumerator
    /// and its offset still belong exclusively to the ordered reader.
    struct Anchor: @unchecked Sendable {
        fileprivate let listing: SweepDirectoryListing

        func withDescriptor<T>(_ body: (Int32) throws -> T) rethrows -> T {
            try withExtendedLifetime(listing) { try body(listing.fd) }
        }
    }

    var anchor: Anchor { Anchor(listing: self) }

    convenience init(borrowing fd: Int32, useBulk: Bool = false, nativeSizes: Bool = false) throws {
        let isolated = openat(fd, ".", sweepDirectoryFlags)
        guard isolated >= 0 else { throw sweepErrno(errno) }
        try self.init(taking: isolated, useBulk: useBulk, nativeSizes: nativeSizes)
    }

    convenience init(streamingBorrowed owner: SweepOwnedDirectory, verifiedAPFSDevice: Int64) throws {
        let fd = owner.fd
        if let bulk = SweepBulkDirectory(fd: fd, isolated: true, verifiedAPFSDevice: verifiedAPFSDevice, nativeSizes: true) {
            self.init(retaining: owner, bulk: bulk)
        } else {
            let permit = try owner.reserveFallbackStream()
            let isolated = openat(fd, ".", sweepDirectoryFlags)
            guard isolated >= 0 else {
                if errno == EMFILE || errno == ENFILE { throw SweepParallelBudget.descriptors }
                throw sweepErrno(errno)
            }
            try self.init(taking: isolated, useBulk: false, retaining: owner, streamPermit: permit)
        }
    }

    private init(retaining owner: SweepOwnedDirectory, bulk: SweepBulkDirectory) {
        fd = owner.fd
        self.bulk = bulk
        stream = nil
        ownsDescriptor = false
        retainedDescriptor = owner
        streamPermit = nil
    }

    init(taking fd: Int32, useBulk: Bool, verifiedAPFSDevice: Int64? = nil, nativeSizes: Bool = false,
         retaining owner: SweepOwnedDirectory? = nil, streamPermit: SweepPrefetch.DescriptorPermit? = nil) throws {
        var descriptor = fd
        var transferred = false
        defer { if !transferred { _ = close(descriptor) } }

        if useBulk {
            if let bulk = SweepBulkDirectory(fd: descriptor, isolated: true, verifiedAPFSDevice: verifiedAPFSDevice,
                                             nativeSizes: nativeSizes) {
                self.fd = descriptor
                self.bulk = bulk
                stream = nil
                ownsDescriptor = true
                retainedDescriptor = owner
                self.streamPermit = streamPermit
                transferred = true
                return
            }
            // Bulk and readdir cannot share an open file description, even if the first
            // bulk read appeared to fail without yielding any entries.
            let reopened = openat(descriptor, ".", sweepDirectoryFlags)
            guard reopened >= 0 else { throw sweepErrno(errno) }
            _ = close(descriptor)
            descriptor = reopened
        }

        guard let stream = fdopendir(descriptor) else { throw sweepErrno(errno) }
        self.fd = descriptor
        self.stream = stream
        bulk = nil
        ownsDescriptor = true
        retainedDescriptor = owner
        self.streamPermit = streamPermit
        transferred = true
    }

    deinit {
        if let stream { _ = closedir(stream) }
        else if ownsDescriptor { _ = close(fd) }
    }

    /// The NUL-terminated name is valid only in `body`. A directory hint is for prefetch
    /// scheduling only. The caller must get real metadata when `identity` is missing.
    func next<R>(_ body: (UnsafePointer<CChar>, UInt16, SweepIdentity?, Bool) throws -> R) throws -> R? {
        guard !reachedEnd else { return nil }
        if let bulk {
            let result: Result<R, Error>?
            do {
                result = try bulk.next { name, length, identity in
                    Result { try body(name, length, identity, bulk.currentRowIsDirectory) }
                }
            } catch {
                // In particular, a malformed bulk record must not generate endless EILSEQ.
                reachedEnd = true
                throw error
            }
            guard let result else {
                reachedEnd = true
                return nil
            }
            return .some(try result.get())
        }

        guard let stream else { return nil }
        while true {
            errno = 0
            guard let raw = readdir(stream) else {
                let code = errno
                reachedEnd = true
                if code != 0 { throw sweepErrno(code) }
                return nil
            }

            let length = raw.pointee.d_namlen
            let count = Int(length)
            let recordSize = Int(raw.pointee.d_reclen)
            let result: R? = try withUnsafePointer(to: &raw.pointee.d_name) { tuple in
                let offset = UnsafeRawPointer(raw).distance(to: UnsafeRawPointer(tuple))
                guard count > 0, count < Self.nameCapacity, count < recordSize - offset else {
                    throw SweepFailure.fileSystem(code: EILSEQ)
                }
                return try tuple.withMemoryRebound(to: CChar.self, capacity: count + 1) { name in
                    guard name[count] == 0 else { throw SweepFailure.fileSystem(code: EILSEQ) }
                    if name[0] == 46 && (count == 1 || (count == 2 && name[1] == 46)) { return nil }
                    let bytes = UnsafeRawBufferPointer(start: name, count: count)
                    guard SweepBulkDirectory.isValidName(bytes) else { throw SweepFailure.fileSystem(code: EILSEQ) }
                    return .some(try body(name, length, nil, false))
                }
            }
            if let result { return .some(result) }
        }
    }
}
