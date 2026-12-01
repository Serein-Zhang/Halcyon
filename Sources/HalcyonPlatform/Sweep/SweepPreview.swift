import Foundation
import os

struct SweepPreviewSnapshot: Sendable {
    struct Row: Sendable {
        let name: String
        let kind: SweepNode.Kind
        let usage: SweepUsage?
        let complete: Bool
        let items: Int
    }

    let rootPath: String
    let rootName: String
    let rootKind: SweepNode.Kind
    let usage: SweepUsage
    let items: Int
    let rows: [Row]
    let currentPath: String?

    func event() -> SweepScanProgress {
        let url = URL(fileURLWithPath: rootPath, isDirectory: true)
        let nodes = rows.map { row in
            let child = url.appendingPathComponent(row.name, isDirectory: row.kind == .folder || row.kind == .package)
            return SweepNode(id: .item(child), name: row.name, kind: row.kind, usage: row.usage,
                             isComplete: row.complete, itemCount: row.items)
        }
        let root = SweepNode(id: .item(url), name: rootName, kind: rootKind, usage: usage,
                             isComplete: false, itemCount: items, children: nodes)
        return SweepScanProgress(usage: usage, items: items, partialRoot: root, currentPath: currentPath)
    }
}

/// Only the latest bounded snapshot is retained. Foundation URL and node
/// construction run on the presentation queue, never on a traversal worker.
final class SweepPreviewPublisher: Sendable {
    private struct State {
        var pending: SweepPreviewSnapshot?
        var scheduled = false
        var stopped = false
    }

    private let state = OSAllocatedUnfairLock(initialState: State())
    private let queue = DispatchQueue(label: "com.serein.halcyon.sweep-preview", qos: .userInitiated)
    private let deliver: @Sendable (SweepScanProgress) -> Void

    init(deliver: @escaping @Sendable (SweepScanProgress) -> Void) { self.deliver = deliver }

    func offer(_ snapshot: SweepPreviewSnapshot) {
        let enqueue = state.withLock { state in
            guard !state.stopped else { return false }
            state.pending = snapshot
            guard !state.scheduled else { return false }
            state.scheduled = true
            return true
        }
        if enqueue { queue.async { [self] in drain() } }
    }

    private func drain() {
        while let snapshot = state.withLock({ state -> SweepPreviewSnapshot? in
            guard !state.stopped, let pending = state.pending else {
                state.scheduled = false
                return nil
            }
            state.pending = nil
            return pending
        }) {
            deliver(snapshot.event())
        }
    }

    func stop() {
        state.withLock {
            $0.stopped = true
            $0.pending = nil
        }
    }
}
