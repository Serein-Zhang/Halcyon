import Darwin
import SQLite3

/// A lane owns its temporary database until it finishes. A reducer may then read it,
/// never concurrently with the lane. Only inode winners are written, not link names.
final class SweepHardLinkSpill: @unchecked Sendable {
    private var database: OpaquePointer?
    private var insert: OpaquePointer?
    private var buckets: [Int64: SweepScanKernel.Outline] = [:]

    init() throws {
        guard sqlite3_open("", &database) == SQLITE_OK,
              sqlite3_exec(database, """
                PRAGMA cache_size=-512; PRAGMA journal_mode=OFF;
                CREATE TABLE links (inode INTEGER PRIMARY KEY, bucket INTEGER NOT NULL,
                                    position BLOB NOT NULL, allocated INTEGER NOT NULL, logical INTEGER NOT NULL);
                BEGIN;
                """, nil, nil, nil) == SQLITE_OK,
              sqlite3_prepare_v2(database, """
                INSERT INTO links VALUES(?, ?, ?, ?, ?) ON CONFLICT(inode) DO UPDATE
                    SET bucket=excluded.bucket, position=excluded.position,
                        allocated=excluded.allocated, logical=excluded.logical
                    WHERE excluded.position < links.position
                """, -1, &insert, nil) == SQLITE_OK else { throw SweepFailure.fileSystem(code: EIO) }
    }

    deinit {
        sqlite3_finalize(insert)
        sqlite3_close(database)
    }

    func record(_ inode: UInt64, _ link: SweepScanKernel.Link) throws {
        // Big endian fixed-width ordinals compare as the original DFS sequence,
        // independent of worker completion and filename normalization.
        try withUnsafeTemporaryAllocation(of: UInt64.self, capacity: link.directory.depth + 1) { words in
            words[link.directory.depth] = UInt64(link.order).bigEndian
            var next: SweepScanKernel.Route? = link.directory
            while let route = next, let parent = route.parent {
                words[route.depth - 1] = UInt64(route.order).bigEndian
                next = parent
            }
            try write(inode, bucket: link.bucket, order: UnsafeRawBufferPointer(words), usage: link.usage)
        }
    }

    private func write(_ inode: UInt64, bucket: SweepScanKernel.Outline, order: UnsafeRawBufferPointer,
                       usage: SweepUsage) throws {
        defer { sqlite3_reset(insert); sqlite3_clear_bindings(insert) }
        let key = Int64(bitPattern: UInt64(UInt(bitPattern: ObjectIdentifier(bucket))))
        buckets[key] = bucket
        guard sqlite3_bind_int64(insert, 1, Int64(bitPattern: inode)) == SQLITE_OK,
              sqlite3_bind_int64(insert, 2, key) == SQLITE_OK,
              sqlite3_bind_blob(insert, 3, order.baseAddress, Int32(order.count), nil) == SQLITE_OK,
              sqlite3_bind_int64(insert, 4, usage.allocated) == SQLITE_OK,
              sqlite3_bind_int64(insert, 5, usage.logical) == SQLITE_OK else { throw SweepFailure.fileSystem(code: EIO) }
        guard sqlite3_step(insert) == SQLITE_DONE else { throw SweepFailure.fileSystem(code: EIO) }
    }

    func merge(_ lane: SweepHardLinkSpill, checking: () throws -> Void) throws {
        try lane.visit(checking: checking) { inode, bucket, order, usage in
            try write(inode, bucket: bucket, order: order, usage: usage)
        }
    }

    func visit(checking: () throws -> Void,
               _ apply: (UInt64, SweepScanKernel.Outline, UnsafeRawBufferPointer, SweepUsage) throws -> Void) throws {
        var select: OpaquePointer?
        defer { sqlite3_finalize(select) }
        guard sqlite3_prepare_v2(database, "SELECT inode, bucket, position, allocated, logical FROM links",
                                 -1, &select, nil) == SQLITE_OK else { throw SweepFailure.fileSystem(code: EIO) }
        var index = 0
        while true {
            if index & 255 == 0 { try checking() }
            let status = sqlite3_step(select)
            if status == SQLITE_DONE { return }
            guard status == SQLITE_ROW, let bucket = buckets[sqlite3_column_int64(select, 1)],
                  let pointer = sqlite3_column_blob(select, 2) else { throw SweepFailure.fileSystem(code: EIO) }
            let order = UnsafeRawBufferPointer(start: pointer, count: Int(sqlite3_column_bytes(select, 2)))
            let usage = SweepUsage(allocated: sqlite3_column_int64(select, 3), logical: sqlite3_column_int64(select, 4))
            try apply(UInt64(bitPattern: sqlite3_column_int64(select, 0)), bucket, order, usage)
            index += 1
        }
    }
}
