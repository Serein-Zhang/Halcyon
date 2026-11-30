import Darwin
import Foundation

/// Private, disk-backed traversal records. The 0600 temporary file is unlinked immediately,
/// leaving only a private descriptor; the traversal is never materialized in memory.
final class SweepManifest {
    enum Event: UInt8 {
        case enter = 1
        case file = 2
        case leave = 3
    }

    struct Record {
        let event: Event
        let name: String
        let identity: SweepIdentity
    }

    private struct IdentityFields {
        var device: Int64
        var inode: Int64
        var generation: Int64
        var mode: Int64
        var flags: Int64
        var size: Int64
        var blocks: Int64
        var links: Int64
        var modificationSeconds: Int64
        var modificationNanos: Int64
        var changeSeconds: Int64
        var changeNanos: Int64
        var birthSeconds: Int64
        var birthNanos: Int64

        init(_ identity: SweepIdentity) {
            device = identity.device
            inode = identity.inode
            generation = identity.generation
            mode = identity.mode
            flags = identity.flags
            size = identity.size
            blocks = identity.blocks
            links = identity.links
            modificationSeconds = identity.modificationSeconds
            modificationNanos = identity.modificationNanos
            changeSeconds = identity.changeSeconds
            changeNanos = identity.changeNanos
            birthSeconds = identity.birthSeconds
            birthNanos = identity.birthNanos
        }

        var identity: SweepIdentity {
            SweepIdentity(
                device: device, inode: inode, generation: generation, mode: mode, flags: flags,
                size: size, blocks: blocks, links: links,
                modificationSeconds: modificationSeconds, modificationNanos: modificationNanos,
                changeSeconds: changeSeconds, changeNanos: changeNanos,
                birthSeconds: birthSeconds, birthNanos: birthNanos
            )
        }

        static var zero: Self {
            Self(SweepIdentity(
                device: 0, inode: 0, generation: 0, mode: 0, flags: 0,
                size: 0, blocks: 0, links: 0,
                modificationSeconds: 0, modificationNanos: 0,
                changeSeconds: 0, changeNanos: 0, birthSeconds: 0, birthNanos: 0
            ))
        }
    }

    private let stream: UnsafeMutablePointer<FILE>
    private var writing = true

    init() throws {
        let templateURL = FileManager.default.temporaryDirectory
            .appendingPathComponent("halcyon-sweep-manifest-XXXXXX")
        var template = Array(templateURL.path.utf8CString)
        let descriptor = template.withUnsafeMutableBufferPointer { mkstemp($0.baseAddress!) }
        guard descriptor >= 0 else { throw sweepErrno(errno) }
        guard template.withUnsafeBufferPointer({ unlink($0.baseAddress!) }) == 0 else {
            let code = errno
            close(descriptor)
            template.withUnsafeBufferPointer { _ = unlink($0.baseAddress!) }
            throw sweepErrno(code)
        }
        guard fchmod(descriptor, S_IRUSR | S_IWUSR) == 0 else {
            let code = errno
            close(descriptor)
            throw sweepErrno(code)
        }
        guard let stream = fdopen(descriptor, "w+") else {
            let code = errno
            close(descriptor)
            throw sweepErrno(code)
        }
        guard setvbuf(stream, nil, _IOFBF, 64 * 1024) == 0 else {
            let code = errno
            fclose(stream)
            throw sweepErrno(code == 0 ? EIO : code)
        }
        self.stream = stream
    }

    deinit {
        fclose(stream)
    }

    func write(_ event: Event, name: String, identity: SweepIdentity) throws {
        guard writing else { throw SweepFailure.fileSystem(code: EINVAL) }
        guard name.utf8.count <= Int(UInt32.max), !name.utf8.contains(0), !name.contains("/") else {
            throw SweepFailure.fileSystem(code: ENAMETOOLONG)
        }
        if !name.isEmpty, name == "." || name == ".." {
            throw SweepFailure.fileSystem(code: EINVAL)
        }

        var tag = event.rawValue
        try withUnsafeBytes(of: &tag) { try writeAll($0) }
        var encodedName = name
        try encodedName.withUTF8 { bytes in
            var count = UInt32(bytes.count).littleEndian
            try withUnsafeBytes(of: &count) { try writeAll($0) }
            try writeAll(UnsafeRawBufferPointer(start: bytes.baseAddress, count: bytes.count))
        }
        var fields = IdentityFields(identity)
        try withUnsafeBytes(of: &fields) { try writeAll($0) }
    }

    func rewindForReading() throws {
        if writing {
            guard fflush(stream) == 0 else { throw sweepErrno(errno == 0 ? EIO : errno) }
            writing = false
        }
        guard fseeko(stream, 0, SEEK_SET) == 0 else { throw sweepErrno(errno) }
    }

    func next() throws -> Record? {
        guard !writing else { throw SweepFailure.fileSystem(code: EINVAL) }
        var tag: UInt8 = 0
        guard try readSome(&tag, count: 1) else { return nil }
        guard let event = Event(rawValue: tag) else { throw SweepFailure.fileSystem(code: EILSEQ) }

        var encodedCount: UInt32 = 0
        try readExactly(&encodedCount, count: MemoryLayout<UInt32>.size)
        let count = Int(UInt32(littleEndian: encodedCount))
        guard count <= 1_048_576 else { throw SweepFailure.fileSystem(code: EILSEQ) }
        var nameBytes = [UInt8](repeating: 0, count: count)
        if count > 0 { try nameBytes.withUnsafeMutableBytes { try readExactly($0) } }
        guard let name = String(bytes: nameBytes, encoding: .utf8), !name.contains("/"), !name.utf8.contains(0) else {
            throw SweepFailure.fileSystem(code: EILSEQ)
        }
        var fields = IdentityFields.zero
        try withUnsafeMutableBytes(of: &fields) { try readExactly($0) }
        return Record(event: event, name: name, identity: fields.identity)
    }

    private func writeAll(_ bytes: UnsafeRawBufferPointer) throws {
        guard let base = bytes.baseAddress else { return }
        var offset = 0
        while offset < bytes.count {
            errno = 0
            let written = fwrite(base.advanced(by: offset), 1, bytes.count - offset, stream)
            offset += written
            if ferror(stream) != 0 {
                let code = errno
                if code == EINTR {
                    clearerr(stream)
                    continue
                }
                throw sweepErrno(code == 0 ? EIO : code)
            }
            guard written > 0 else { throw SweepFailure.fileSystem(code: EIO) }
        }
    }

    private func readSome(_ value: inout UInt8, count: Int) throws -> Bool {
        precondition(count == 1)
        while true {
            let result = withUnsafeMutablePointer(to: &value) { fread($0, 1, 1, stream) }
            if result == 1 { return true }
            if ferror(stream) != 0 {
                let code = errno
                if code == EINTR {
                    clearerr(stream)
                    continue
                }
                throw sweepErrno(code == 0 ? EIO : code)
            }
            if feof(stream) != 0 { return false }
            throw SweepFailure.fileSystem(code: EIO)
        }
    }

    private func readExactly(_ value: inout UInt32, count: Int) throws {
        try withUnsafeMutableBytes(of: &value) { bytes in
            try readExactly(UnsafeMutableRawBufferPointer(start: bytes.baseAddress, count: count))
        }
    }

    private func readExactly(_ bytes: UnsafeMutableRawBufferPointer) throws {
        guard let base = bytes.baseAddress else { return }
        var offset = 0
        while offset < bytes.count {
            errno = 0
            let read = fread(base.advanced(by: offset), 1, bytes.count - offset, stream)
            offset += read
            if ferror(stream) != 0 {
                let code = errno
                if code == EINTR {
                    clearerr(stream)
                    continue
                }
                throw sweepErrno(code == 0 ? EIO : code)
            }
            guard read > 0 else { throw SweepFailure.fileSystem(code: EIO) }
        }
    }
}
