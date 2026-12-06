import CryptoKit
import Darwin
import Darwin.sys.vnode
import Foundation
import os

/// One pool per walk. Busy lanes keep depth- and focus-partitioned DFS stacks; idle lanes
/// take work from shared queues. A directory never waits for its descendants.
struct SweepScanKernel: Sendable {
    static let bufferSize = 256 * 1024
    static let directoryDepth = 96
    static let visibleDepth = 3
    static let shallowDepth = min(5, max(3, visibleDepth + 1))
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
    var visibleDepthPolicy = SweepVisibleDepthPolicy()
    var control: SweepScanControl? = nil
    var hardLinkLimit = 65_536
    var physicalRootPath: String? = nil
    var privacy: SweepScanPrivacy? = nil

    struct Summary: Sendable {
        var items = 0
        var entries = 0
        var usage = SweepUsage.zero
        var protected = false
        var running = false
        var trashOnly = false
        var incomplete = false
        var uncacheable = false
        var hasSize = false

        mutating func merge(_ other: Self) {
            items += min(Int.max - items, other.items)
            let entriesSum = entries.addingReportingOverflow(max(0, other.entries))
            entries = entriesSum.overflow ? .max : max(0, entriesSum.partialValue)
            usage.add(other.usage)
            protected = protected || other.protected
            running = running || other.running
            trashOnly = trashOnly || other.trashOnly
            incomplete = incomplete || other.incomplete
            uncacheable = uncacheable || other.uncacheable
            hasSize = hasSize || other.hasSize
        }

        mutating func addEntries(_ count: Int) {
            let sum = entries.addingReportingOverflow(max(0, count))
            entries = sum.overflow ? .max : max(0, sum.partialValue)
        }
        func delta(since prior: Self) -> Self {
            Summary(
                items: max(0, items - prior.items),
                entries: max(0, entries - prior.entries),
                usage: SweepUsage(allocated: max(0, usage.allocated - prior.usage.allocated),
                                  logical: max(0, usage.logical - prior.usage.logical)),
                protected: protected && !prior.protected,
                running: running && !prior.running,
                trashOnly: trashOnly && !prior.trashOnly,
                incomplete: incomplete && !prior.incomplete,
                uncacheable: uncacheable && !prior.uncacheable,
                hasSize: hasSize && !prior.hasSize)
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
        private let childLock = OSAllocatedUnfairLock(initialState: [Outline]())

        init(parent: Outline?, name: String, path: String, kind: SweepNode.Kind, policy: SweepPathPolicy,
             showChildren: Bool) {
            self.parent = parent
            self.name = name
            self.path = path
            self.kind = kind
            self.policy = policy
            self.showChildren = showChildren
        }

        func addDirectoryChild(_ child: Outline) {
            childLock.withLock { $0.append(child) }
        }

        var directoryChildren: [Outline] { childLock.withLock { $0 } }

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

    struct PartialLeaf: Sendable {
        let outline: Outline
        let summary: Summary
    }

    struct PartialDirectory: Sendable {
        let direct: Summary
        let leaves: [PartialLeaf]
        let unrankedLeaves: [PartialLeaf]
        let omitted: Summary
        let finished: Bool
        let unavailable: Bool
    }

    struct Snapshot: Sendable {
        var top: [Outline: Summary] = [:]
        var partial: [Outline: PartialDirectory] = [:]
        var hidden: [Outline: Summary] = [:]
        var outstanding: [Outline: Int] = [:]
        var failures: Set<Outline> = []
        var current: String?
        var stage: SweepScanStage?

        mutating func merge(_ other: Self) {
            for (node, summary) in other.top { top[node, default: .init()].merge(summary) }
            partial.merge(other.partial) { _, fresh in fresh }
            for (node, summary) in other.hidden { hidden[node, default: .init()].merge(summary) }
            outstanding.merge(other.outstanding) { _, fresh in fresh }
            failures.formUnion(other.failures)
            if let current = other.current { self.current = current }
            if let stage = other.stage { self.stage = stage }
        }
    }

    final class Scheduler: @unchecked Sendable {
        private let changed = NSCondition()
        private let shareLimit: Int
        private let shallowDepth: Int
        private let rootPath: String
        private let control: SweepScanControl?
        private var shallowReady: [Job] = []
        private var deepReady: [Job] = []
        private var focusedShallowReady: [Job] = []
        private var focusedDeepReady: [Job] = []
        private var focusPath: String?
        private var focusGeneration: UInt64 = 0
        private var shallowOutstanding = 0
        private var bucketOutstanding: [Outline: Int] = [:]
        private var bucketFailures: Set<Outline> = []
        private var active = 0
        private var lanes: [Lane] = []
        private var pending = Snapshot()
        private var firstSnapshot: Snapshot?
        private let needsFirst = OSAllocatedUnfairLock(initialState: true)
        let stopped = OSAllocatedUnfairLock(initialState: false)
        let workers: Int
        let descriptors: DescriptorBudget
        let reportsProgress: Bool

        init(_ root: Job, workers: Int, reportsProgress: Bool, control: SweepScanControl?) {
            self.workers = workers
            self.reportsProgress = reportsProgress
            self.control = control
            rootPath = URL(fileURLWithPath: root.bucket.path, isDirectory: true).standardizedFileURL.path
            shallowDepth = SweepScanKernel.shallowDepth
            shareLimit = workers * 32
            descriptors = DescriptorBudget(workers: workers)
            bucketOutstanding[root.bucket] = 1
            pending.outstanding[root.bucket] = 1
            if root.route.depth < shallowDepth { shallowOutstanding = 1 }
            pending.stage = shallowOutstanding > 0 ? .shallow : .deep
            if let focus = control?.snapshot() {
                focusPath = focus.path
                focusGeneration = focus.generation
            }
            if root.route.depth < shallowDepth { shallowReady = [root] }
            else { deepReady = [root] }
        }

        private var readyCount: Int {
            shallowReady.count + deepReady.count + focusedShallowReady.count + focusedDeepReady.count
        }

        private func matchesFocus(_ job: Job, _ path: String) -> Bool {
            let jobPath = job.route.path(from: rootPath)
            return Self.isPathPrefix(jobPath, of: path) || Self.isPathPrefix(path, of: jobPath)
        }

        private static func isPathPrefix(_ prefix: String, of path: String) -> Bool {
            path == prefix || path.hasPrefix(prefix == "/" ? "/" : prefix + "/")
        }

        private func partition(_ shallow: inout [Job], _ deep: inout [Job],
                               focusedShallow: inout [Job], focusedDeep: inout [Job], path: String?) {
            var previous = shallow
            previous.append(contentsOf: deep)
            previous.append(contentsOf: focusedShallow)
            previous.append(contentsOf: focusedDeep)
            shallow.removeAll(keepingCapacity: true)
            deep.removeAll(keepingCapacity: true)
            focusedShallow.removeAll(keepingCapacity: true)
            focusedDeep.removeAll(keepingCapacity: true)
            for job in previous {
                let focused = path.map { matchesFocus(job, $0) } ?? false
                if job.route.depth < shallowDepth {
                    if focused { focusedShallow.append(job) } else { shallow.append(job) }
                } else if focused {
                    focusedDeep.append(job)
                } else {
                    deep.append(job)
                }
            }
        }

        private func applyFocus(_ focus: SweepScanControl.Snapshot?, localShallow: inout [Job],
                                localDeep: inout [Job], focusedLocalShallow: inout [Job],
                                focusedLocalDeep: inout [Job], localGeneration: inout UInt64) {
            if let focus, focus.generation != focusGeneration {
                focusGeneration = focus.generation
                focusPath = focus.path
                partition(&shallowReady, &deepReady, focusedShallow: &focusedShallowReady,
                          focusedDeep: &focusedDeepReady, path: focus.path)
                changed.broadcast()
            }
            if localGeneration != focusGeneration {
                partition(&localShallow, &localDeep, focusedShallow: &focusedLocalShallow,
                          focusedDeep: &focusedLocalDeep, path: focusPath)
                localGeneration = focusGeneration
            }
        }

        func next(localShallow: inout [Job], localDeep: inout [Job],
                  focusedLocalShallow: inout [Job], focusedLocalDeep: inout [Job],
                  localGeneration: inout UInt64, afterWorking: Bool) -> Job? {
            changed.lock()
            defer { changed.unlock() }
            if afterWorking { active -= 1 }
            var focus = control?.snapshot()
            applyFocus(focus, localShallow: &localShallow, localDeep: &localDeep,
                       focusedLocalShallow: &focusedLocalShallow, focusedLocalDeep: &focusedLocalDeep,
                       localGeneration: &localGeneration)
            while true {
                if stopped.withLock({ $0 }) { return nil }
                let focused = focusedLocalShallow.popLast() ?? focusedShallowReady.popLast()
                    ?? focusedLocalDeep.popLast() ?? focusedDeepReady.popLast()
                let job: Job?
                if let focused {
                    job = focused
                } else if shallowOutstanding > 0 {
                    job = localShallow.popLast() ?? shallowReady.popLast()
                } else {
                    job = localDeep.popLast() ?? deepReady.popLast()
                }
                if let job {
                    active += 1
                    return job
                }
                guard active > 0 else {
                    changed.broadcast()
                    return nil
                }
                _ = changed.wait(until: Date(timeIntervalSinceNow: 0.035))
                focus = control?.snapshot()
                applyFocus(focus, localShallow: &localShallow, localDeep: &localDeep,
                           focusedLocalShallow: &focusedLocalShallow, focusedLocalDeep: &focusedLocalDeep,
                           localGeneration: &localGeneration)
            }
        }

        func offer(_ children: inout [Job], localShallow: inout [Job], localDeep: inout [Job],
                   focusedLocalShallow: inout [Job], focusedLocalDeep: inout [Job]) {
            guard !children.isEmpty else { return }
            changed.lock()
            if stopped.withLock({ $0 }) {
                changed.unlock()
                children.removeAll(keepingCapacity: false)
                return
            }
            if let focus = control?.snapshot(), focus.generation != focusGeneration {
                focusGeneration = focus.generation
                focusPath = focus.path
                partition(&shallowReady, &deepReady, focusedShallow: &focusedShallowReady,
                          focusedDeep: &focusedDeepReady, path: focus.path)
                changed.broadcast()
            }
            for job in children {
                if let outline = job.outline, let parent = outline.parent { parent.addDirectoryChild(outline) }
                bucketOutstanding[job.bucket, default: 0] += 1
                pending.outstanding[job.bucket] = bucketOutstanding[job.bucket]
                if job.route.depth < shallowDepth { shallowOutstanding += 1 }
            }
            let shared = workers > 1 ? min(children.count, max(0, shareLimit - readyCount)) : 0
            if shared > 0 {
                for job in children.suffix(shared) {
                    if let focusPath, matchesFocus(job, focusPath) {
                        if job.route.depth < shallowDepth { focusedShallowReady.append(job) }
                        else { focusedDeepReady.append(job) }
                    } else if job.route.depth < shallowDepth {
                        shallowReady.append(job)
                    } else {
                        deepReady.append(job)
                    }
                }
                children.removeLast(shared)
            }
            for job in children {
                let focused = focusPath.map { matchesFocus(job, $0) } ?? false
                if job.route.depth < shallowDepth {
                    if focused { focusedLocalShallow.append(job) } else { localShallow.append(job) }
                } else if focused {
                    focusedLocalDeep.append(job)
                } else {
                    localDeep.append(job)
                }
            }
            pending.stage = shallowOutstanding > 0 ? .shallow : .deep
            changed.broadcast()
            changed.unlock()
            children.removeAll(keepingCapacity: true)
        }

        func finishJob(_ job: Job, incomplete: Bool) {
            changed.lock()
            let remaining = max(0, bucketOutstanding[job.bucket, default: 1] - 1)
            bucketOutstanding[job.bucket] = remaining
            pending.outstanding[job.bucket] = remaining
            if incomplete { bucketFailures.insert(job.bucket); pending.failures.insert(job.bucket) }
            if job.route.depth < shallowDepth { shallowOutstanding = max(0, shallowOutstanding - 1) }
            pending.stage = shallowOutstanding > 0 ? .shallow : .deep
            changed.broadcast()
            changed.unlock()
        }

        func publishDirectory(_ directory: PartialDirectory, outline: Outline, current: String?, first: Bool = false) {
            var snapshot = Snapshot()
            snapshot.partial[outline] = directory
            snapshot.current = current
            publish(&snapshot, first: first)
        }

        func publishHidden(_ summary: Summary, bucket: Outline, current: String?, first: Bool = false) {
            var snapshot = Snapshot()
            snapshot.hidden[bucket] = summary
            snapshot.current = current
            publish(&snapshot, first: first)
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
                pending.outstanding.merge(bucketOutstanding) { _, fresh in fresh }
                pending.failures.formUnion(bucketFailures)
                firstSnapshot = pending
                pending = Snapshot()
            }
            changed.broadcast()
            changed.unlock()
            snapshot.top.removeAll(keepingCapacity: true)
            snapshot.partial.removeAll(keepingCapacity: true)
            snapshot.hidden.removeAll(keepingCapacity: true)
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
            shallowReady.removeAll(keepingCapacity: false)
            deepReady.removeAll(keepingCapacity: false)
            focusedShallowReady.removeAll(keepingCapacity: false)
            focusedDeepReady.removeAll(keepingCapacity: false)
            changed.broadcast()
            changed.unlock()
        }

        func result(checking: () throws -> Void, report: ((Snapshot) -> Void)?) throws -> [Lane] {
            var error: Error?
            var highWater = Snapshot()
            var nextReport = ContinuousClock.now + .milliseconds(750)
            var reportedStage: SweepScanStage?
            var reportedFirst = false
            var reportedFocusGeneration = control?.snapshot().generation ?? 0
            changed.lock()
            while lanes.count < workers {
                _ = changed.wait(until: Date(timeIntervalSinceNow: 0.035))
                if error == nil {
                    do { try checking() }
                    catch let cancelled {
                        error = cancelled
                        stopped.withLock { $0 = true }
                        shallowReady.removeAll(keepingCapacity: false)
                        deepReady.removeAll(keepingCapacity: false)
                        focusedShallowReady.removeAll(keepingCapacity: false)
                        focusedDeepReady.removeAll(keepingCapacity: false)
                        changed.broadcast()
                    }
                }
                let stage: SweepScanStage = shallowOutstanding > 0 ? .shallow : .deep
                let focusGeneration = control?.snapshot().generation ?? reportedFocusGeneration
                let focusChanged = focusGeneration != reportedFocusGeneration
                let stageChanged = reportedStage != stage
                if let report, error == nil,
                   firstSnapshot != nil || .now >= nextReport || focusChanged || stageChanged {
                    var progress: Snapshot
                    var first = false
                    if let firstSnapshot {
                        progress = firstSnapshot
                        self.firstSnapshot = nil
                        reportedFirst = true
                        first = true
                    } else {
                        progress = pending
                        pending = Snapshot()
                    }
                    if !first {
                        progress.outstanding.merge(bucketOutstanding) { _, fresh in fresh }
                        progress.failures.formUnion(bucketFailures)
                    }
                    progress.stage = stage
                    nextReport = .now + .milliseconds(750)
                    reportedStage = stage
                    reportedFocusGeneration = focusGeneration
                    changed.unlock()
                    highWater.merge(progress)
                    report(highWater)
                    changed.lock()
                }
            }
            // A small scan may finish before any lane claims the first frame. Preserve a claimed
            // frame's accounting; otherwise publish the accumulated lower bound at completion.
            var unreported: Snapshot? = nil
            if !reportedFirst {
                if let firstSnapshot {
                    unreported = firstSnapshot
                } else {
                    var progress = pending
                    progress.outstanding.merge(bucketOutstanding) { _, fresh in fresh }
                    progress.failures.formUnion(bucketFailures)
                    progress.stage = shallowOutstanding > 0 ? .shallow : .deep
                    unreported = progress
                }
            }
            firstSnapshot = nil
            pending = Snapshot()
            changed.unlock()
            if error == nil, let report, let unreported {
                highWater.merge(unreported)
                report(highWater)
            }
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
        let scheduler = Scheduler(seed, workers: workerCount, reportsProgress: report != nil, control: control)
        for _ in 0..<workerCount {
            let thread = Thread {
                let buffer = UnsafeMutableRawPointer.allocate(byteCount: Self.bufferSize, alignment: 8)
                _ = buffer.bindMemory(to: CChar.self, capacity: Self.bufferSize)
                var lane = Lane()
                var localShallow: [Job] = []
                var localDeep: [Job] = []
                var focusedLocalShallow: [Job] = []
                var focusedLocalDeep: [Job] = []
                var focusGeneration: UInt64 = 0
                var worked = false
                while !scheduler.stopped.withLock({ $0 }) {
                    guard let job = scheduler.next(localShallow: &localShallow, localDeep: &localDeep,
                                                   focusedLocalShallow: &focusedLocalShallow,
                                                   focusedLocalDeep: &focusedLocalDeep,
                                                   localGeneration: &focusGeneration, afterWorking: worked) else { break }
                    let incomplete = autoreleasepool {
                        scan(job, scheduler: scheduler, buffer: buffer, lane: &lane,
                             localShallow: &localShallow, localDeep: &localDeep,
                             focusedLocalShallow: &focusedLocalShallow, focusedLocalDeep: &focusedLocalDeep)
                    }
                    scheduler.finishJob(job, incomplete: incomplete)
                    worked = true
                }
                localShallow.removeAll(keepingCapacity: false)
                localDeep.removeAll(keepingCapacity: false)
                focusedLocalShallow.removeAll(keepingCapacity: false)
                focusedLocalDeep.removeAll(keepingCapacity: false)
                scheduler.finish(lane)
            }
            thread.qualityOfService = .userInitiated
            thread.start()
        }
        let kernel = self
        let progressConsumer: ((Snapshot) -> Void)? = report.map { deliver in
            { snapshot in
                deliver(SweepPreviewSnapshot(stage: snapshot.stage ?? .deep, currentPath: snapshot.current ?? rootPath) {
                    kernel.makePreviewTree(snapshot, root: root)
                })
            }
        }
        let lanes = try scheduler.result(checking: checking, report: progressConsumer)
        timing?("kernel_traversal")
        return try reduce(consume lanes, root: root, index: index, timing: timing, checking: checking)
    }
}
