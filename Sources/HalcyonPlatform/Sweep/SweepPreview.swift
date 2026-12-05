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
    let stage: SweepScanStage
    private let tree: (@Sendable () -> SweepNode)?

    init(rootPath: String, rootName: String, rootKind: SweepNode.Kind, usage: SweepUsage, items: Int,
         rows: [Row], currentPath: String?) {
        self.rootPath = rootPath
        self.rootName = rootName
        self.rootKind = rootKind
        self.usage = usage
        self.items = items
        self.rows = rows
        self.currentPath = currentPath
        stage = .deep
        tree = nil
    }

    /// Kernel snapshots defer node construction to the presentation queue.
    init(stage: SweepScanStage, currentPath: String?, tree: @escaping @Sendable () -> SweepNode) {
        rootPath = ""
        rootName = ""
        rootKind = .folder
        usage = .zero
        items = 0
        rows = []
        self.currentPath = currentPath
        self.stage = stage
        self.tree = tree
    }

    func event() -> SweepScanProgress {
        if let tree {
            let root = tree()
            return SweepScanProgress(usage: root.usage ?? .zero, items: root.itemCount, partialRoot: root,
                                     currentPath: currentPath, stage: stage)
        }
        let url = URL(fileURLWithPath: rootPath, isDirectory: true)
        let nodes = rows.map { row in
            let child = url.appendingPathComponent(row.name, isDirectory: row.kind == .folder || row.kind == .package)
            return SweepNode(id: .item(child), name: row.name, kind: row.kind, usage: row.usage,
                             isComplete: row.complete, itemCount: row.items)
        }
        let root = SweepNode(id: .item(url), name: rootName, kind: rootKind, usage: usage,
                             isComplete: false, itemCount: items, children: nodes)
        return SweepScanProgress(usage: usage, items: items, partialRoot: root,
                                 currentPath: currentPath, stage: stage)
    }
}

extension SweepScanKernel {
    /// Mirrors `reduce`'s materialization so preview node IDs, names, ranking and aggregates
    /// match the finished tree. Unfinished branches report a measured lower bound.
    func makePreviewTree(_ snapshot: Snapshot, root: Outline) -> SweepNode {
        func leaf(_ leaf: PartialLeaf) -> Entry {
            let summary = leaf.summary
            return Entry(name: leaf.outline.name, kind: leaf.outline.kind, identity: nil,
                         usage: summary.hasSize ? summary.usage : nil, complete: !summary.incomplete,
                         protected: summary.protected, reason: summary.running ? .runningApplication : nil,
                         trashOnly: summary.trashOnly, items: summary.items, cacheable: false)
        }
        func directory(_ node: Outline) -> Entry {
            let partial = snapshot.partial[node]
            var summary = partial?.direct ?? Summary(items: 1)
            if let hidden = snapshot.hidden[node] { summary.merge(hidden) }
            let settled = partial?.finished == true && snapshot.outstanding[node] == 0
                && !snapshot.failures.contains(node)
            var entry = Entry(name: node.name, kind: partial?.unavailable == true ? .unavailable : node.kind,
                              identity: nil, usage: summary.hasSize ? summary.usage : .zero,
                              complete: settled && !summary.incomplete, protected: summary.protected,
                              reason: summary.running ? .runningApplication : nil, trashOnly: summary.trashOnly,
                              listsOwners: node.showChildren && node.policy.listsOwners, items: summary.items,
                              cacheable: false)
            var hasKnownChildSize = false
            if let dropped = partial?.omitted, dropped.items > 0 {
                entry.includeUsage(dropped.hasSize ? dropped.usage : nil, items: dropped.items,
                                   complete: !dropped.incomplete, protected: dropped.protected,
                                   reason: dropped.running ? .runningApplication : nil, trashOnly: dropped.trashOnly)
                entry.otherUsage = dropped.usage
                entry.otherItems = dropped.items
                entry.otherEntries = dropped.entries
                entry.otherIncomplete = dropped.incomplete
                entry.otherHasSize = dropped.hasSize
                hasKnownChildSize = dropped.hasSize
            }
            for item in partial?.leaves ?? [] {
                entry.include(leaf(item), visible: true)
                hasKnownChildSize = hasKnownChildSize || item.summary.hasSize
            }
            for item in partial?.unrankedLeaves ?? [] {
                entry.include(leaf(item), visible: true)
                hasKnownChildSize = hasKnownChildSize || item.summary.hasSize
            }
            for child in node.directoryChildren {
                let childEntry = directory(child)
                hasKnownChildSize = hasKnownChildSize || childEntry.usage != nil
                entry.include(childEntry, visible: true)
            }
            if !summary.hasSize {
                if hasKnownChildSize { entry.complete = false }
                else { entry.usage = nil }
            }
            if entry.listsOwners { entry.children.sort(by: Entry.larger) }
            return entry
        }
        var scratch: [URL: SweepCandidate] = [:]
        return directory(root).makeNode(path: rootPath, isScopeRoot: true, index: &scratch)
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
            let progress = snapshot.event()
            guard state.withLock({ !$0.stopped }) else { continue }
            deliver(progress)
        }
    }

    func stop() {
        state.withLock {
            $0.stopped = true
            $0.pending = nil
        }
    }
}
