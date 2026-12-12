import Foundation
import HalcyonPlatform

/// Recent result-source snapshots, so returning to a parent level draws at once.
struct SweepMapSnapshotCache {
    private struct Entry {
        let key: SweepMapSnapshot.Key
        let snapshot: SweepMapSnapshot
    }

    private let capacity: Int
    /// Most-recently used entries come first.
    private var entries: [Entry] = []

    init(capacity: Int = 8) {
        self.capacity = max(0, capacity)
    }

    mutating func snapshot(for key: SweepMapSnapshot.Key) -> SweepMapSnapshot? {
        guard let index = entries.firstIndex(where: { $0.key == key }) else { return nil }
        let entry = entries.remove(at: index)
        entries.insert(entry, at: 0)
        return entry.snapshot
    }

    mutating func insert(_ snapshot: SweepMapSnapshot) {
        guard capacity > 0, case .result = snapshot.key.source else { return }
        if let index = entries.firstIndex(where: { $0.key == snapshot.key }) {
            entries.remove(at: index)
        }
        entries.insert(Entry(key: snapshot.key, snapshot: snapshot), at: 0)
        if entries.count > capacity {
            entries.removeLast(entries.count - capacity)
        }
    }

    mutating func removeAll() {
        entries.removeAll(keepingCapacity: true)
    }
}

enum SweepMapSnapshotOrdering {
    /// Whether a finished build may replace the installed snapshot while `current` is wanted.
    static func accepts(
        _ candidate: SweepMapSnapshot.Key,
        installed: SweepMapSnapshot.Key?,
        current: SweepMapSnapshot.Key
    ) -> Bool {
        if candidate == current { return true }
        guard sameStructure(candidate, current),
              case .preview(let candidateRevision) = candidate.source,
              case .preview(let currentRevision) = current.source,
              candidateRevision <= currentRevision
        else { return false }

        if let installed,
           sameStructure(candidate, installed),
           case .preview(let installedRevision) = installed.source
        {
            return candidateRevision > installedRevision
        }
        return true
    }

    private static func sameStructure(
        _ lhs: SweepMapSnapshot.Key, _ rhs: SweepMapSnapshot.Key
    ) -> Bool {
        lhs.rootID == rhs.rootID
            && lhs.levelID == rhs.levelID
            && lhs.path == rhs.path
            && lhs.size == rhs.size
    }
}
