import Darwin
import Dispatch

/// A bounded read-ahead window for wide directories on local APFS. All names come from
/// the same verified listing; only fstatat is parallel. The caller consumes the original
/// order, so hard-link attribution, digests and candidate selection remain deterministic.
final class SweepMetadataWindow {
    enum Metadata: Sendable {
        case available(SweepIdentity), unavailable(SweepFailure)
    }

    private struct Row: Sendable {
        let name: String
        var metadata: Metadata?
    }

    /// Each worker owns a disjoint range; concurrentPerform joins within the buffer's lifetime.
    private struct Rows: @unchecked Sendable {
        let buffer: UnsafeMutableBufferPointer<Row>
    }

    private let directory: SweepDirectoryListing
    private let fd: Int32
    private var rows: [Row] = []
    private var offset = 0
    private var end = false
    private var listingError: SweepFailure?

    init(directory: SweepDirectoryListing, fd: Int32) {
        self.directory = directory
        self.fd = fd
        rows.reserveCapacity(64)
    }

    func next<R>(_ body: (UnsafePointer<CChar>, UInt16, Metadata?) throws -> R) throws -> R? {
        if offset == rows.count {
            if let error = listingError {
                listingError = nil
                throw error
            }
            guard !end else { return nil }
            rows.removeAll(keepingCapacity: true)
            offset = 0
            for _ in 0..<64 {
                do {
                    guard let name = try directory.next({ filename, _ in String(cString: filename) }) else {
                        end = true
                        break
                    }
                    rows.append(Row(name: name))
                } catch let error as SweepFailure {
                    if rows.isEmpty { throw error }
                    listingError = error
                    break
                }
            }
            guard !rows.isEmpty else { return nil }
            if rows.count >= 16 {
                let descriptor = fd
                rows.withUnsafeMutableBufferPointer { buffer in
                    let entries = Rows(buffer: buffer)
                    let count = buffer.count
                    let workers = min(4, (count + 7) / 8)
                    DispatchQueue.concurrentPerform(iterations: workers) { worker in
                        let lower = worker * count / workers
                        let upper = (worker + 1) * count / workers
                        for i in lower..<upper {
                            entries.buffer[i].metadata = entries.buffer[i].name.withCString { filename in
                                var info = stat()
                                guard fstatat(descriptor, filename, &info, AT_SYMLINK_NOFOLLOW) == 0 else {
                                    return .unavailable(sweepErrno(errno))
                                }
                                return .available(SweepIdentity(info))
                            }
                        }
                    }
                }
            }
        }
        let row = rows[offset]
        offset += 1
        return .some(try row.name.withCString { try body($0, UInt16(row.name.utf8.count), row.metadata) })
    }
}
