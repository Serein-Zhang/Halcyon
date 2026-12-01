/// Read a small window of sibling names. Completed walks and errors are consumed
/// in the directory's original order, irrespective of worker completion order.
final class SweepMetadataWindow {
    private static let rowLimit = 96

    private struct Row {
        let offset: Int
        let length: UInt16
        let identity: SweepIdentity?
        let isDirectory: Bool
        let directoryHint: SweepDirectoryHint?
        var ticket: SweepPrefetch.Ticket? = nil
    }

    private enum Head<Value> {
        case direct(Value)
        case queued
    }

    private let listing: SweepDirectoryListing
    private let prefetch: SweepPrefetch
    private let work: SweepPrefetch.Work
    private let checkCancellation: @Sendable () throws -> Void
    private let waiting: () throws -> Void
    private var names: [CChar] = []
    private var rows: [Row] = []
    private var cursor = 0
    private var pendingError: Error?

    init(listing: SweepDirectoryListing, prefetch: SweepPrefetch, work: @escaping SweepPrefetch.Work,
         checkCancellation: @escaping @Sendable () throws -> Void, waiting: @escaping () throws -> Void) {
        self.listing = listing
        self.prefetch = prefetch
        self.work = work
        self.checkCancellation = checkCancellation
        self.waiting = waiting
    }

    deinit {
        for i in cursor..<rows.count {
            if let ticket = rows[i].ticket { prefetch.discard(ticket) }
        }
    }

    private func append(_ name: UnsafePointer<CChar>, length: UInt16, identity: SweepIdentity?,
                        isDirectory: Bool) {
        rows.append(Row(offset: names.count, length: length, identity: identity, isDirectory: isDirectory,
                        directoryHint: listing.currentDirectoryHint))
        names.append(contentsOf: UnsafeBufferPointer(start: name, count: Int(length) + 1))
    }

    func next<R>(
        _ body: (UnsafePointer<CChar>, UInt16, SweepIdentity?, SweepDirectoryHint?, SweepParallelOutcome?) throws -> R
    ) throws -> R? {
        if cursor == rows.count {
            if let pendingError {
                self.pendingError = nil
                throw pendingError
            }
            rows.removeAll(keepingCapacity: true)
            names.removeAll(keepingCapacity: true)
            cursor = 0

            let head: Head<R>? = try listing.next { name, length, identity, isDirectory in
                guard isDirectory else { return .direct(try body(name, length, identity, nil, nil)) }
                append(name, length: length, identity: identity, isDirectory: true)
                return .queued
            }
            switch head {
            case nil:
                return nil
            case .direct(let value):
                return .some(value)
            case .queued:
                break
            }

            for _ in 1..<Self.rowLimit {
                do {
                    let next: Void? = try listing.next { name, length, identity, isDirectory in
                        let canDonate = isDirectory && (listing.currentDirectoryEntries ?? .max) > 4
                        append(name, length: length, identity: identity, isDirectory: canDonate)
                    }
                    if next == nil { break }
                } catch {
                    pendingError = error
                    break
                }
            }
            // Follow the first child locally. Export later branches as one
            // ordered dependency batch; a one-child chain needs no handoff.
            var first = true
            names.withUnsafeBufferPointer { buffer in
                guard let base = buffer.baseAddress else { return }
                for i in rows.indices where rows[i].isDirectory {
                    if first { first = false; continue }
                    rows[i].ticket = prefetch.schedule(anchor: listing.anchor, name: base.advanced(by: rows[i].offset),
                                                       length: rows[i].length, work: work)
                }
            }
        }

        let row = rows[cursor]
        rows[cursor].ticket = nil
        cursor += 1
        let prepared: SweepParallelOutcome?
        if let ticket = row.ticket {
            do {
                prepared = try prefetch.take(ticket, checking: checkCancellation, waiting: waiting)
            } catch {
                prefetch.discard(ticket)
                throw error
            }
        } else {
            prepared = nil
        }
        return .some(try names.withUnsafeBufferPointer {
            try body($0.baseAddress!.advanced(by: row.offset), row.length, row.identity, row.directoryHint, prepared)
        })
    }
}
