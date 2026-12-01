/// A speculative worker is independent only while every non-directory has one
/// link. In all other cases the ordered walker measures that subtree itself.
enum SweepParallelFallback: Error {
    case needsOrderedWalk
}

struct SweepParallelResult: Sendable {
    let entry: Entry
    let coverage: SweepScanCoverage
    let shards: [SweepParallelShards.Record]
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

    mutating func record(path: String, usage: SweepUsage, items: Int, directories: [String]) -> Bool {
        let cost = path.utf8.count + directories.reduce(0) { $0 + $1.utf8.count + 32 } + 128
        guard cost <= 4 * 1024 * 1024 - bytes else { return false }
        records.append(Record(path: path, usage: usage, items: items, directories: directories))
        bytes += cost
        return true
    }
}
