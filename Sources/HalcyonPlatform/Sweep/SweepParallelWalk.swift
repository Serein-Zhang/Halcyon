import os

enum SweepParallelBudget: Error, Sendable {
    case deferredHardLinks
    case descriptors
}

/// Held by unresolved rows even while a finished branch waits to be merged.
final class SweepLinkQuota: Sendable {
    static let shared = SweepLinkQuota(limit: 131_072)
    private let inUse = OSAllocatedUnfairLock(initialState: 0)
    private let limit: Int

    init(limit: Int) { self.limit = limit }

    func reserve() throws -> SweepLinkToken {
        guard inUse.withLock({ count in
            guard count < limit else { return false }
            count += 1
            return true
        }) else { throw SweepParallelBudget.deferredHardLinks }
        return SweepLinkToken(quota: self)
    }

    fileprivate func release() { inUse.withLock { $0 -= 1 } }
}

final class SweepLinkToken: Sendable {
    private let quota: SweepLinkQuota
    fileprivate init(quota: SweepLinkQuota) { self.quota = quota }
    deinit { quota.release() }
}

/// Hard-link sizes are committed in the original traversal order. The common
/// case does not retain a row. An invisible branch retains only link effects.
enum SweepLinkEffect: Sendable {
    case file(Int64, SweepUsage, SweepLinkToken)
    case branch([SweepLinkEffect])
    indirect case visible(Entry, SweepLinkToken? = nil)

    func apply(_ choose: (Int64) throws -> Bool, to entry: inout Entry) rethrows -> SweepUsage {
        switch self {
        case .file(let inode, let usage, _):
            return try choose(inode) ? usage : .zero
        case .branch(let effects):
            var total = SweepUsage.zero
            for effect in effects { total.add(try effect.apply(choose, to: &entry)) }
            return total
        case .visible(var child, _):
            let additional: SweepUsage
            if let identity = child.identity, !identity.isDirectory, identity.links > 1 {
                additional = try choose(identity.inode) ? identity.usage : .zero
                child.usage = additional
            } else {
                additional = try child.resolveLinks(choose)
            }
            entry.rank(child)
            return additional
        }
    }
}

struct SweepWalkActivity: Sendable {
    let path: String
    let items: Int
    let usage: SweepUsage
}

struct SweepParallelResult: Sendable {
    let entry: Entry
    let coverage: SweepScanCoverage
    let shards: [SweepParallelShards.Record]
    let restored: [SweepIndexHit]
}

enum SweepParallelOutcome: Sendable {
    case ready(SweepParallelResult)
    case orderedOnly(SweepParallelBudget)
}

/// A bounded post-order buffer of summaries, not leaf rows. Discarded on retry.
struct SweepParallelShards {
    struct Record: Sendable {
        let path: String
        let usage: SweepUsage
        let items: Int
        let directories: [String]
    }

    let enabled: Bool
    private(set) var records: [Record] = []
    private var bytes = 0

    mutating func include(_ records: [Record], root: String) -> Bool {
        var saved = false
        for item in records {
            let recorded = record(path: item.path, usage: item.usage, items: item.items, directories: item.directories)
            if recorded, item.path.utf8.elementsEqual(root.utf8) { saved = true }
        }
        return saved
    }

    mutating func record(path: String, usage: SweepUsage, items: Int, directories: [String]) -> Bool {
        let cost = path.utf8.count + directories.reduce(0) { $0 + $1.utf8.count + 32 } + 128
        guard cost <= 4 * 1024 * 1024 - bytes else { return false }
        records.append(Record(path: path, usage: usage, items: items, directories: directories))
        bytes += cost
        return true
    }
}
