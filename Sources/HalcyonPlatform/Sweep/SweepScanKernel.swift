import CryptoKit
import Darwin
import Darwin.sys.vnode
import Foundation
import os

/// One pool per walk. Busy lanes keep a DFS stack; an idle lane takes a batch of work
/// from the shared LIFO. A directory never waits for its descendants.
struct SweepScanKernel: Sendable {
    static let bufferSize = 256 * 1024
    static let directoryDepth = 96
    static let visibleDepth = 3
    static let childrenLimit = 20

    let applications: SweepRunningApplications
    let workerCount: Int
    let bulkDevice: dev_t?
    let device: dev_t
    let volume: SweepTraversalVolume
    let rootFD: Int32
    let rootPath: String
    let rootIdentity: SweepIdentity
    let readOnly: Bool
    let indexReader: SweepIndexSession.Reader?
    let collectShards: Bool
    let digestRoot: Bool
    let directoryOpened: (@Sendable (String) -> Void)?
    var hardLinkLimit = 65_536
    var physicalRootPath: String? = nil

    struct Summary: Sendable {
        var items = 0
        var usage = SweepUsage.zero
        var protected = false
        var running = false
        var trashOnly = false
        var incomplete = false
        var uncacheable = false
        var hasSize = false

        mutating func merge(_ other: Self) {
            items += min(Int.max - items, other.items)
            usage.add(other.usage)
            protected = protected || other.protected
            running = running || other.running
            trashOnly = trashOnly || other.trashOnly
            incomplete = incomplete || other.incomplete
            uncacheable = uncacheable || other.uncacheable
            hasSize = hasSize || other.hasSize
        }
    }

    /// The route is independent of descriptor ownership. It is used for reopening only when the
    /// process descriptor budget is exhausted, for diagnostic paths, and to break hard-link ties.
    final class Route: Sendable {
        let parent: Route?
        let name: [CChar]
        let order: Int
        let depth: Int
        let pathBytes: Int

        init(parent: Route? = nil, name: [CChar] = [], order: Int = 0) {
            self.parent = parent
            self.name = name
            self.order = order
            depth = parent.map { $0.depth + 1 } ?? 0
            pathBytes = parent.map { $0.pathBytes + name.count } ?? 0
        }

        func path(from root: String) -> String {
            guard let parent else { return root }
            let path = parent.path(from: root)
            let component = name.withUnsafeBufferPointer { String(cString: $0.baseAddress!) }
            return path == "/" ? "/" + component : path + "/" + component
        }

        // Compare the physical listing order without constructing paths or retaining link aliases.
        static func precedes(_ left: Route, _ leftOrder: Int, _ right: Route, _ rightOrder: Int) -> Bool {
            var a = left, b = right
            var i = leftOrder, j = rightOrder
            while a.depth > b.depth, let parent = a.parent { i = a.order; a = parent }
            while b.depth > a.depth, let parent = b.parent { j = b.order; b = parent }
            while a !== b, let p = a.parent, let q = b.parent {
                i = a.order; j = b.order
                a = p; b = q
            }
            return i < j
        }

        func reopen(root fd: Int32) -> Int32 {
            guard parent != nil else { return openat(fd, ".", sweepDirectoryFlags) }
            if pathBytes <= Int(MAXPATHLEN) {
                return withUnsafeTemporaryAllocation(of: CChar.self, capacity: pathBytes) { bytes in
                    var cursor = pathBytes
                    var next: Route? = self
                    while let route = next, let parent = route.parent {
                        cursor -= route.name.count
                        route.name.withUnsafeBufferPointer { name in
                            bytes.baseAddress!.advanced(by: cursor).update(from: name.baseAddress!, count: name.count - 1)
                        }
                        bytes[cursor + route.name.count - 1] = route === self ? 0 : 47
                        next = parent
                    }
                    return openat(fd, bytes.baseAddress!, sweepAbsoluteDirectoryFlags)
                }
            }
            // A path assembled from valid individual components can exceed PATH_MAX.
            // Open it a component at a time without retaining the descriptor chain.
            var route: Route? = self
            var components: [Route] = []
            while let part = route, part.parent != nil { components.append(part); route = part.parent }
            var current = fd
            for part in components.reversed() {
                let child = part.name.withUnsafeBufferPointer { openat(current, $0.baseAddress!, sweepDirectoryFlags) }
                let failure = errno
                if current != fd { _ = close(current) }
                guard child >= 0 else { errno = failure; return -1 }
                current = child
            }
            return current
        }
    }

    /// Main thread limits retained parent descriptors. A worker always has space for its own
    /// transient opens (including the slow path above). An anchor pins no further ancestor.
    final class DescriptorBudget: Sendable {
        private static let reserved = OSAllocatedUnfairLock(initialState: 0)
        private let limit: Int

        init(workers: Int) {
            limit = max(0, min(2_048, Self.softLimit - 48 - workers * 4))
        }

        static var softLimit: Int {
            var count = rlimit()
            return getrlimit(RLIMIT_NOFILE, &count) == 0 ? Int(clamping: count.rlim_cur) : 256
        }

        func reserve() -> Bool {
            Self.reserved.withLock { used in
                guard used < limit else { return false }
                used += 1
                return true
            }
        }

        func release() { Self.reserved.withLock { $0 -= 1 } }
    }

    final class Descriptor: Sendable {
        let fd: Int32
        private let budget: DescriptorBudget

        init(_ fd: Int32, budget: DescriptorBudget) {
            self.fd = fd
            self.budget = budget
        }

        deinit { _ = close(fd); budget.release() }
    }

    /// Retained only at the presentation frontier. A link winner may also refer to this bucket.
    final class Outline: Hashable, Sendable {
        let parent: Outline?
        let name: String
        let path: String
        let kind: SweepNode.Kind
        let policy: SweepPathPolicy
        let showChildren: Bool

        init(parent: Outline?, name: String, path: String, kind: SweepNode.Kind, policy: SweepPathPolicy,
             showChildren: Bool) {
            self.parent = parent
            self.name = name
            self.path = path
            self.kind = kind
            self.policy = policy
            self.showChildren = showChildren
        }

        static func == (lhs: Outline, rhs: Outline) -> Bool { lhs === rhs }
        func hash(into hasher: inout Hasher) { hasher.combine(ObjectIdentifier(self)) }
    }

    final class Trace: Hashable, Sendable {
        let parent: Trace?
        let name: [CChar]
        let depth: Int
        let outline: Outline?
        let cache: Bool

        init(parent: Trace?, route: Route, outline: Outline?, cache: Bool) {
            self.parent = parent
            name = route.name
            depth = route.depth
            self.outline = outline
            self.cache = cache
        }

        static func == (lhs: Trace, rhs: Trace) -> Bool { lhs === rhs }
        func hash(into hasher: inout Hasher) { hasher.combine(ObjectIdentifier(self)) }
    }

    struct Job: Sendable {
        let parent: Descriptor?
        let route: Route
        let bucket: Outline
        let outline: Outline?
        let trace: Trace?
        let expectedInode: UInt64
        let expectedFlags: UInt32
        let expectedIdentity: SweepIdentity?
        let hint: SweepDirectoryHint?
        let ancestorBlocked: Bool
        let ancestorProtected: Bool
        let inheritedTrashOnly: Bool
        let inheritedRunning: Bool
        let digest: Bool
    }

    struct Snapshot: Sendable {
        var top: [Outline: Summary] = [:]
        var current: String?
        var rootLeaves: [SweepPreviewSnapshot.Row]?

        mutating func merge(_ other: Self) {
            for (node, summary) in other.top { top[node, default: .init()].merge(summary) }
            if let current = other.current { self.current = current }
            if let rootLeaves = other.rootLeaves { self.rootLeaves = rootLeaves }
        }
    }

    final class Scheduler: @unchecked Sendable {
        private let changed = NSCondition()
        private let shareLimit: Int
        private var ready: [Job]
        private var active = 0
        private var lanes: [Lane] = []
        private var pending = Snapshot()
        private var firstSnapshot: Snapshot?
        private let needsFirst = OSAllocatedUnfairLock(initialState: true)
        let stopped = OSAllocatedUnfairLock(initialState: false)
        let workers: Int
        let descriptors: DescriptorBudget
        let reportsProgress: Bool

        init(_ root: Job, workers: Int, reportsProgress: Bool) {
            self.workers = workers
            self.reportsProgress = reportsProgress
            shareLimit = workers * 32
            descriptors = DescriptorBudget(workers: workers)
            ready = [root]
        }

        func next(afterWorking: Bool) -> Job? {
            changed.lock()
            defer { changed.unlock() }
            if afterWorking { active -= 1 }
            while ready.isEmpty {
                guard active > 0, !stopped.withLock({ $0 }) else {
                    changed.broadcast()
                    return nil
                }
                changed.wait()
            }
            active += 1
            return ready.removeLast()
        }

        func offer(_ children: inout [Job], local: inout [Job]) {
            guard !children.isEmpty else { return }
            if workers > 1 {
                changed.lock()
                if stopped.withLock({ $0 }) {
                    changed.unlock()
                    children.removeAll(keepingCapacity: false)
                    return
                }
                let shared = min(children.count, max(0, shareLimit - ready.count))
                if shared > 0 {
                    ready.append(contentsOf: children.suffix(shared))
                    children.removeLast(shared)
                    changed.broadcast()
                }
                changed.unlock()
            }
            local.append(contentsOf: children)
            children.removeAll(keepingCapacity: true)
        }

        func claimFirstProgress() -> Bool {
            needsFirst.withLock { pending in
                guard pending else { return false }
                pending = false
                return true
            }
        }

        func publish(_ snapshot: inout Snapshot, first: Bool = false) {
            changed.lock()
            pending.merge(snapshot)
            if first {
                firstSnapshot = pending
                pending = Snapshot()
                changed.broadcast()
            }
            changed.unlock()
            snapshot.top.removeAll(keepingCapacity: true)
            snapshot.rootLeaves = nil
        }

        func finish(_ lane: Lane) {
            changed.lock()
            lanes.append(lane)
            changed.broadcast()
            changed.unlock()
        }

        func stopForAccountingError() {
            changed.lock()
            stopped.withLock { $0 = true }
            ready.removeAll(keepingCapacity: false)
            changed.broadcast()
            changed.unlock()
        }

        func result(checking: () throws -> Void, report: ((Snapshot) -> Void)?) throws -> [Lane] {
            var error: Error?
            var highWater = Snapshot()
            var nextReport = ContinuousClock.now + .milliseconds(350)
            changed.lock()
            while lanes.count < workers {
                _ = changed.wait(until: Date(timeIntervalSinceNow: 0.035))
                if error == nil {
                    do { try checking() }
                    catch let cancelled {
                        error = cancelled
                        stopped.withLock { $0 = true }
                        ready.removeAll(keepingCapacity: false)
                        changed.broadcast()
                    }
                }
                if let report, error == nil, firstSnapshot != nil || .now >= nextReport {
                    let progress: Snapshot
                    if let firstSnapshot {
                        progress = firstSnapshot
                        self.firstSnapshot = nil
                    } else {
                        progress = pending
                        pending = Snapshot()
                    }
                    nextReport = .now + .milliseconds(350)
                    changed.unlock()
                    highWater.merge(progress)
                    report(highWater)
                    changed.lock()
                }
            }
            changed.unlock()
            if error == nil, let firstSnapshot { report?(firstSnapshot) }
            if let error { throw error }
            try checking()
            let finished = lanes
            lanes.removeAll(keepingCapacity: false)
            return finished
        }
    }

    struct Link: Sendable {
        let bucket: Outline
        let directory: Route
        let order: Int
        let usage: SweepUsage
    }

    struct Traced: Sendable {
        let trace: Trace
        let directHash: SHA256Digest?
        let metadata: SHA256Digest?
    }

    struct Indexed: Sendable {
        let trace: Trace
        let route: Route
        let direct: Summary
        let hit: SweepIndexHit?
    }

    struct Lane: Sendable {
        var buckets: [Outline: Summary] = [:]
        var identities: [Outline: SweepIdentity] = [:]
        var omitted: [Outline: Summary] = [:]
        var unavailable: Set<Outline> = []
        var links: [UInt64: Link] = [:]
        var spilledLinks: SweepHardLinkSpill?
        var linkFailure = false
        var traced: [Traced] = []
        var indexed: [Indexed] = []
        var denied = 0
        var unreadable = 0
        var mounts = 0
        var enqueuedDirectories = 0
        var processedDirectories = 0
        var abandonedDirectories = 0
        var examples: [URL] = []
        var pending = Snapshot()
        var pendingItems = 0
        var pendingDirectories = 0

        mutating func link(_ inode: UInt64, bucket: Outline, directory: Route, order: Int,
                           usage: SweepUsage, limit: Int, checking: () throws -> Void) throws {
            let candidate = Link(bucket: bucket, directory: directory, order: order, usage: usage)
            if let spilledLinks { try spilledLinks.record(inode, candidate); return }
            if let prior = links[inode] {
                if Route.precedes(directory, order, prior.directory, prior.order) { links[inode] = candidate }
            } else if links.count < limit {
                links[inode] = candidate
            } else {
                let spill = try SweepHardLinkSpill()
                for (offset, row) in links.enumerated() {
                    if offset & 255 == 0 { try checking() }
                    try spill.record(row.key, row.value)
                }
                try spill.record(inode, candidate)
                links.removeAll(keepingCapacity: false)
                spilledLinks = spill
            }
        }

        mutating func error(_ code: Int32, _ path: @autoclosure () -> String) {
            if code == EACCES || code == EPERM { denied += 1 } else { unreadable += 1 }
            if examples.count < 64 { examples.append(URL(fileURLWithPath: path())) }
        }

        mutating func addProgress(_ summary: Summary, top: Outline) {
            pending.top[top, default: .init()].merge(summary)
            pendingItems += summary.items
        }
    }

    struct Result {
        let root: Entry
        let coverage: SweepScanCoverage
    }

    func walk(name: String, ancestorRestricted: Bool, checking: () throws -> Void,
              report: ((SweepPreviewSnapshot) -> Void)? = nil, index: SweepIndexSession? = nil,
              timing: ((String) -> Void)? = nil) throws -> Result {
        let policy = SweepPathPolicy.evaluate(path: rootPath, isDirectory: true, running: applications)
        let root = Outline(parent: nil, name: name, path: rootPath,
                           kind: SweepClassification.isPackage(name) ? .package : .folder, policy: policy,
                           showChildren: !SweepClassification.isPackage(name))
        let route = Route()
        let digest = digestRoot && !readOnly && !ancestorRestricted && !rootIdentity.isRestricted && !policy.blocked
        let trace = digest ? Trace(parent: nil, route: route, outline: root, cache: false) : nil
        let seed = Job(parent: nil, route: route, bucket: root, outline: root, trace: trace,
                       expectedInode: UInt64(bitPattern: rootIdentity.inode), expectedFlags: UInt32(rootIdentity.flags),
                       expectedIdentity: rootIdentity, hint: nil, ancestorBlocked: ancestorRestricted,
                       ancestorProtected: policy.blocksDescendants, inheritedTrashOnly: policy.trashOnly,
                       inheritedRunning: policy.reason == .runningApplication, digest: digest)
        let scheduler = Scheduler(seed, workers: workerCount, reportsProgress: report != nil)
        for _ in 0..<workerCount {
            let thread = Thread {
                let buffer = UnsafeMutableRawPointer.allocate(byteCount: Self.bufferSize, alignment: 8)
                _ = buffer.bindMemory(to: CChar.self, capacity: Self.bufferSize)
                var lane = Lane()
                var local: [Job] = []
                var worked = false
                while !scheduler.stopped.withLock({ $0 }), let job = local.popLast() ?? scheduler.next(afterWorking: worked) {
                    worked = true
                    autoreleasepool {
                        scan(job, scheduler: scheduler, buffer: buffer, lane: &lane, local: &local)
                    }
                }
                local.removeAll(keepingCapacity: false)
                buffer.deallocate()
                scheduler.finish(lane)
            }
            thread.qualityOfService = .userInitiated
            thread.start()
        }
        let progressConsumer: ((Snapshot) -> Void)? = report.map { deliver in
            { snapshot in
                var sum = Summary()
                for value in snapshot.top.values { sum.merge(value) }
                guard sum.items > 0 else { return }
                var rows = snapshot.rootLeaves ?? []
                for (outline, row) in snapshot.top where outline !== root {
                    rows.append(SweepPreviewSnapshot.Row(name: outline.name, kind: outline.kind, usage: row.usage,
                                                         complete: false, items: row.items))
                }
                rows.sort { left, right in
                    let lhs = left.usage?.allocated ?? -1, rhs = right.usage?.allocated ?? -1
                    return lhs == rhs ? left.name < right.name : lhs > rhs
                }
                deliver(SweepPreviewSnapshot(rootPath: rootPath, rootName: name, rootKind: root.kind,
                                             usage: sum.usage, items: sum.items, rows: Array(rows.prefix(Self.childrenLimit)),
                                             currentPath: snapshot.current ?? rootPath))
            }
        }
        let lanes = try scheduler.result(checking: checking, report: progressConsumer)
        timing?("kernel_traversal")
        return try reduce(consume lanes, root: root, index: index, timing: timing, checking: checking)
    }
}
