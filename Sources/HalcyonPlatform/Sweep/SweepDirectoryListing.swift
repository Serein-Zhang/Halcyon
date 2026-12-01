import Darwin

/// Borrows the caller's root. On success at a deeper level, takes ownership of the
/// traversal's already-open no-follow directory fd, including for cached enumerations.
final class SweepDirectoryListing {
    private static let nameLimit = 16 * 1024
    private static let byteLimit = 1024 * 1024
    private static let nameCapacity = MemoryLayout.size(ofValue: dirent().d_name)

    private let fd: Int32
    private let identity: SweepIdentity
    private let index: SweepIndexSession?
    private let stream: UnsafeMutablePointer<DIR>?
    private let cachedNames: [String]?
    private let ownsCachedFD: Bool
    private var cursor = 0
    private var reachedEnd = false
    private var collectedNames: [String]?
    private var collectedBytes = 0

    init(fd: Int32, identity: SweepIdentity, index: SweepIndexSession?, takeOwnership: Bool) throws {
        self.fd = fd
        self.identity = identity
        self.index = index

        // Descents just opened O_RDONLY | O_DIRECTORY and checked the opened identity.
        // The root may be reused by the caller, so only it gets an independent stream.
        let listingFD = takeOwnership ? fd : openat(fd, ".", sweepDirectoryFlags)
        guard listingFD >= 0 else { throw sweepErrno(errno) }

        // The index only vends names previously collected and validated in this process.
        if let names = index?.names(for: identity),
           Self.entryCount(fd) == names.count {
            if !takeOwnership { _ = close(listingFD) }
            ownsCachedFD = takeOwnership
            stream = nil
            cachedNames = names
            return
        }

        guard let directory = fdopendir(listingFD) else {
            let error = sweepErrno(errno)
            if !takeOwnership { _ = close(listingFD) }
            throw error
        }
        ownsCachedFD = false
        stream = directory
        cachedNames = nil
        if index != nil { collectedNames = [] }
    }

    deinit {
        if let stream { _ = closedir(stream) }
        if ownsCachedFD { _ = close(fd) }
    }

    /// The filename pointer, including its trailing NUL, is valid only inside `body`.
    /// The supplied length is the number of original bytes before the NUL.
    func next<R>(_ body: (UnsafePointer<CChar>, UInt16) throws -> R) throws -> R? {
        if let cachedNames {
            guard cursor < cachedNames.count else { return nil }
            let name = cachedNames[cursor]
            cursor += 1
            return .some(try name.withCString { try body($0, UInt16(name.utf8.count)) })
        }
        guard let stream, !reachedEnd else { return nil }

        while true {
            errno = 0
            guard let raw = readdir(stream) else {
                let error = errno
                if error != 0 {
                    collectedNames = nil
                    throw sweepErrno(error)
                }
                reachedEnd = true
                return nil
            }

            let length = raw.pointee.d_namlen
            let count = Int(length)
            let recordSize = Int(raw.pointee.d_reclen)
            let result: R? = try withUnsafePointer(to: &raw.pointee.d_name) { tuple in
                let offset = UnsafeRawPointer(raw).distance(to: UnsafeRawPointer(tuple))
                guard count > 0, count < Self.nameCapacity, count < recordSize - offset else {
                    collectedNames = nil
                    throw SweepFailure.fileSystem(code: EILSEQ)
                }
                return try tuple.withMemoryRebound(to: CChar.self, capacity: count + 1) { name in
                    let bytes = UnsafeRawBufferPointer(start: name, count: count)
                    if name[count] == 0, Self.isDot(bytes) { return nil }
                    guard name[count] == 0, Self.isComponent(bytes) else {
                        collectedNames = nil
                        throw SweepFailure.fileSystem(code: EILSEQ)
                    }
                    if let collectedCount = collectedNames?.count,
                       collectedCount == Self.nameLimit || collectedBytes + count > Self.byteLimit {
                        collectedNames = nil
                    }
                    if collectedNames != nil {
                        // The component check excludes embedded NULs; the terminator was checked above.
                        guard let decoded = String(validatingUTF8: name) else {
                            collectedNames = nil
                            throw SweepFailure.fileSystem(code: EILSEQ)
                        }
                        collectedBytes += count
                        collectedNames?.append(decoded)
                    } else if !Self.isUTF8(bytes) {
                        throw SweepFailure.fileSystem(code: EILSEQ)
                    }
                    return .some(try body(name, length))
                }
            }
            if let result { return .some(result) }
        }
    }

    private static func isUTF8(_ bytes: UnsafeRawBufferPointer) -> Bool {
        guard let firstNonASCII = bytes.firstIndex(where: { $0 >= 128 }) else { return true }
        var input = bytes[firstNonASCII...].makeIterator()
        var parser = Unicode.UTF8.ForwardParser()
        while true {
            switch parser.parseScalar(from: &input) {
            case .valid: continue
            case .emptyInput: return true
            case .error: return false
            }
        }
    }

    private static func isDot(_ bytes: UnsafeRawBufferPointer) -> Bool {
        (bytes.count == 1 && bytes[0] == 46) || (bytes.count == 2 && bytes[0] == 46 && bytes[1] == 46)
    }

    private static func isComponent(_ bytes: UnsafeRawBufferPointer) -> Bool {
        !bytes.isEmpty && bytes.count < nameCapacity && !bytes.contains { $0 == 0 || $0 == 47 }
    }

    private struct RawName: Hashable {
        let name: String

        static func == (lhs: Self, rhs: Self) -> Bool {
            lhs.name.utf8.elementsEqual(rhs.name.utf8)
        }

        func hash(into hasher: inout Hasher) {
            var name = name
            name.withUTF8 { hasher.combine(bytes: UnsafeRawBufferPointer($0)) }
        }
    }

    /// The walker calls this after its final fstat agrees with the starting directory.
    func recordCompletedListing() {
        guard reachedEnd, let index, let names = collectedNames else { return }
        collectedNames = nil
        if Self.hasUniqueRawNames(names) { index.record(names: names, for: identity) }
    }

    private static func hasUniqueRawNames(_ names: [String]) -> Bool {
        var seen = Set<RawName>()
        seen.reserveCapacity(names.count)
        for name in names {
            guard seen.insert(RawName(name: name)).inserted else { return false }
        }
        return true
    }

    private static func entryCount(_ fd: Int32) -> Int? {
        var attributes = attrlist()
        attributes.bitmapcount = UInt16(ATTR_BIT_MAP_COUNT)
        attributes.commonattr = attrgroup_t(ATTR_CMN_RETURNED_ATTRS)
        attributes.dirattr = attrgroup_t(ATTR_DIR_ENTRYCOUNT)
        // Darwin packs a UInt32 result length, the returned bitmap, then the count.
        var result: (length: UInt32, returned: attribute_set_t, count: UInt32) = (0, attribute_set_t(), 0)
        let status = withUnsafeMutableBytes(of: &result) { bytes in
            fgetattrlist(fd, &attributes, bytes.baseAddress, bytes.count, 0)
        }
        guard status == 0, result.length == MemoryLayout.size(ofValue: result),
              result.returned.dirattr & attributes.dirattr != 0 else { return nil }
        return Int(result.count)
    }
}
