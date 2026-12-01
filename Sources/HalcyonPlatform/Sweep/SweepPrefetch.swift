import Darwin
import Dispatch
import Foundation
import IOKit
import os

struct SweepTraversalVolume: Equatable, Sendable {
    let devicePart: Int32
    let typePart: Int32

    init(_ info: borrowing statfs) {
        devicePart = info.f_fsid.val.0
        typePart = info.f_fsid.val.1
    }

    static func read(_ fd: Int32) throws -> statfs {
        var info = statfs()
        guard fstatfs(fd, &info) == 0 else { throw sweepErrno(errno) }
        return info
    }
}

enum SweepTraversalIO {
    case readdir, bulk, prefetchedBulk

    init(volume: inout statfs) {
        guard Self.isLocalAPFS(&volume) else {
            self = .readdir
            return
        }
        self = Self.hasEmbeddedSolidStateStorage(&volume) ? .prefetchedBulk : .bulk
    }

    static func isLocalAPFS(_ volume: inout statfs) -> Bool {
        volume.f_flags & UInt32(MNT_LOCAL) != 0 && withUnsafeBytes(of: &volume.f_fstypename) {
            $0.starts(with: [97, 112, 102, 115, 0])
        }
    }

    static func hasEmbeddedSolidStateStorage(_ volume: inout statfs) -> Bool {
        let media = withUnsafeBytes(of: &volume.f_mntfromname) { bytes -> io_service_t in
            guard bytes.starts(with: [47, 100, 101, 118, 47, 100, 105, 115, 107]), bytes.contains(0),
                  let name = bytes.baseAddress?.assumingMemoryBound(to: CChar.self).advanced(by: 5),
                  let match = IOBSDNameMatching(kIOMainPortDefault, 0, name) else { return 0 }
            return IOServiceGetMatchingService(kIOMainPortDefault, match)
        }
        guard media != 0 else { return false }
        var entry = media
        defer { IOObjectRelease(entry) }
        for _ in 0..<32 {
            if IOObjectConformsTo(entry, "IOBlockStorageDevice") != 0 {
                // An embedded NVMe device is not a virtual disk or an Intel Fusion drive.
                // Other media are deliberately scanned serially when backing storage is unclear.
                guard IOObjectConformsTo(entry, "IOEmbeddedNVMeBlockDevice") != 0,
                      let characteristics = IORegistryEntryCreateCFProperty(
                        entry, "Device Characteristics" as CFString, kCFAllocatorDefault, 0
                      )?.takeRetainedValue() as? [String: Any],
                      let connection = IORegistryEntryCreateCFProperty(
                        entry, "Protocol Characteristics" as CFString, kCFAllocatorDefault, 0
                      )?.takeRetainedValue() as? [String: Any] else { return false }
                return characteristics["Medium Type"] as? String == "Solid State"
                    && connection["Physical Interconnect"] as? String == "Apple Fabric"
                    && connection["Physical Interconnect Location"] as? String == "Internal"
            }
            var parents: io_iterator_t = 0
            guard IORegistryEntryGetParentIterator(entry, kIOServicePlane, &parents) == KERN_SUCCESS else { return false }
            defer { IOObjectRelease(parents) }
            let parent = IOIteratorNext(parents)
            guard parent != 0 else { return false }
            let second = IOIteratorNext(parents)
            if second != 0 { IOObjectRelease(second) }
            guard second == 0, IOIteratorIsValid(parents) != 0 else {
                IOObjectRelease(parent)
                return false
            }
            IOObjectRelease(entry)
            entry = parent
        }
        return false
    }
}

/// Fixed workers share directory jobs across the whole walk. An ordered reducer
/// waiting for a child can run that job itself, so no worker is held idle by its
/// own unfinished descendants.
final class SweepPrefetch: @unchecked Sendable {
    private static let assistKey = "com.serein.halcyon.sweep.worker-assisting"
    private static let workerReservations = OSAllocatedUnfairLock(initialState: 0)
    private static let reservedDescriptors = OSAllocatedUnfairLock(initialState: 0)

    final class DescriptorPermit: Sendable {
        private let limit: Int
        fileprivate init(limit: Int) { self.limit = limit }
        deinit { SweepPrefetch.reservedDescriptors.withLock { $0 -= 1 } }

        func reserveSibling() throws -> DescriptorPermit { try SweepPrefetch.reserveDescriptor(limit: limit) }
    }
    typealias Work = @Sendable (SweepOwnedDirectory, SweepIdentity, String, @escaping @Sendable () throws -> Void) throws -> SweepParallelResult

    final class Ticket: @unchecked Sendable {
        fileprivate let anchor: SweepDirectoryListing.Anchor
        fileprivate let name: [CChar]
        fileprivate let work: Work
        fileprivate let completion = DispatchSemaphore(value: 0)
        fileprivate let discarded = OSAllocatedUnfairLock(initialState: false)
        fileprivate var running = false
        fileprivate var done = false
        fileprivate var result: SweepParallelOutcome?
        // All mutable members are protected by the pool condition. A result is
        // used by just one ordered consumer after it has been removed here.
        fileprivate init(anchor: SweepDirectoryListing.Anchor, name: [CChar], work: @escaping Work) {
            self.anchor = anchor
            self.name = name
            self.work = work
        }
    }

    private let changed = NSCondition()
    private let cancelled = OSAllocatedUnfairLock(initialState: false)
    private let device: Int64
    let walkVolume: SweepTraversalVolume
    private let queueLimit: Int
    private let reservedWorkers: Int
    private let descriptorLimit: Int?
    var hasWorkers: Bool { reservedWorkers != 0 }
    private var ready: [Ticket] = []
    private var liveWorkers = 0
    private var stopping = false
    private let sample = OSAllocatedUnfairLock<SweepWalkActivity?>(initialState: nil)

    init(device: Int64, volume: SweepTraversalVolume) {
        self.device = device
        self.walkVolume = volume
        var resources = rlimit()
        let available = getrlimit(RLIMIT_NOFILE, &resources) == 0 ? Int(clamping: resources.rlim_cur) : 0
        // The app normally inherits a smaller soft limit than a development
        // shell. Limit the actual speculative descriptors, not worst-case
        // depth per worker, so normal directories can still benefit.
        let free = available - min(available / 2, 256)
        descriptorLimit = available < 8_192 ? free : nil
        let limit = min(14, max(0, ProcessInfo.processInfo.activeProcessorCount - 1), free / 12)
        let workers = Self.workerReservations.withLock { reserved in
            let count = max(0, limit - reserved)
            reserved += count
            return count
        }
        reservedWorkers = workers
        queueLimit = workers * 32
        liveWorkers = workers
        ready.reserveCapacity(queueLimit)
        for _ in 0..<workers {
            let worker = Thread { [self] in run() }
            worker.qualityOfService = .userInitiated
            worker.stackSize = 2 * 1024 * 1024
            worker.start()
        }
    }

    func reserveDescriptor() throws -> DescriptorPermit? {
        guard let descriptorLimit else { return nil }
        return try Self.reserveDescriptor(limit: descriptorLimit)
    }

    private static func reserveDescriptor(limit: Int) throws -> DescriptorPermit {
        guard Self.reservedDescriptors.withLock({ reserved in
            guard reserved < limit else { return false }
            reserved += 1
            return true
        }) else { throw SweepParallelBudget.descriptors }
        return DescriptorPermit(limit: limit)
    }

    func schedule(anchor: SweepDirectoryListing.Anchor, name: UnsafePointer<CChar>, length: UInt16,
                  work: @escaping Work) -> Ticket? {
        changed.lock()
        defer { changed.unlock() }
        guard !stopping, ready.count < queueLimit else { return nil }
        let ticket = Ticket(anchor: anchor, name: Array(UnsafeBufferPointer(start: name, count: Int(length) + 1)),
                            work: work)
        ready.append(ticket)
        changed.signal()
        return ticket
    }

    func take(_ ticket: Ticket, checking: () throws -> Void, waiting: () throws -> Void) throws -> SweepParallelOutcome? {
        while true {
            try checking()
            changed.lock()
            if ticket.done {
                let result = ticket.result
                ticket.result = nil
                changed.unlock()
                return result
            }
            if !ticket.running {
                // Claim the child first rather than making a worker block on its
                // own dependency. Its queue record is removed by identity.
                if let index = ready.lastIndex(where: { $0 === ticket }) { ready.remove(at: index) }
                ticket.running = true
                changed.unlock()
                execute(ticket)
                continue
            }
            // Work on an unstarted branch rather than waiting behind its head.
            // Allow one unrelated assistance stack per thread; direct child
            // claims are still safe and bounded by the filesystem depth limit.
            if !ready.isEmpty {
                let dictionary = Thread.current.threadDictionary
                if dictionary[Self.assistKey] == nil {
                    let other = ready.removeLast()
                    other.running = true
                    changed.unlock()
                    dictionary[Self.assistKey] = true
                    execute(other)
                    dictionary.removeObject(forKey: Self.assistKey)
                    try waiting()
                    continue
                }
            }
            changed.unlock()
            if ticket.completion.wait(timeout: .now() + .milliseconds(25)) != .success {
                try waiting()
            }
        }
    }

    private func run() {
        while true {
            changed.lock()
            while ready.isEmpty, !stopping { changed.wait() }
            if stopping {
                liveWorkers -= 1
                changed.broadcast()
                changed.unlock()
                return
            }
            let ticket = ready.removeLast()
            ticket.running = true
            changed.unlock()
            execute(ticket)
        }
    }

    private func execute(_ ticket: Ticket) {
        let result: SweepParallelOutcome? = ticket.anchor.withDescriptor { parent in
            guard !cancelled.withLock({ $0 }), !ticket.discarded.withLock({ $0 }) else { return nil }
            do {
                let permit = try reserveDescriptor()
                let fd = ticket.name.withUnsafeBufferPointer { openat(parent, $0.baseAddress!, sweepDirectoryFlags) }
                if fd < 0 {
                    if errno == EMFILE || errno == ENFILE { throw SweepParallelBudget.descriptors }
                    return nil
                }
                let owner = SweepOwnedDirectory(fd, permit: permit)
                guard let currentVolume = try? SweepTraversalVolume.read(fd), SweepTraversalVolume(currentVolume) == walkVolume,
                      let identity = try? SweepIdentity.read(fd), identity.isDirectory, identity.device == device else {
                    return nil
                }
                let name = ticket.name.withUnsafeBufferPointer { String(cString: $0.baseAddress!) }
                return .ready(try ticket.work(owner, identity, name, { [cancelled] in
                    if Task.isCancelled || cancelled.withLock({ $0 }) || ticket.discarded.withLock({ $0 }) {
                        throw CancellationError()
                    }
                }))
            } catch let exhausted as SweepParallelBudget {
                return .orderedOnly(exhausted)
            } catch {
                return nil
            }
        }
        changed.lock()
        ticket.result = result
        ticket.done = true
        changed.unlock()
        ticket.completion.signal()
    }

    func discard(_ ticket: Ticket) {
        ticket.discarded.withLock { $0 = true }
        changed.lock()
        if let index = ready.lastIndex(where: { $0 === ticket }) { ready.remove(at: index) }
        changed.unlock()
    }

    func report(_ activity: SweepWalkActivity) {
        sample.withLock { $0 = activity }
    }

    var activity: SweepWalkActivity? { sample.withLock { $0 } }

    func drain() {
        cancelled.withLock { $0 = true }
        changed.lock()
        stopping = true
        ready.removeAll()
        changed.broadcast()
        while liveWorkers != 0 { changed.wait() }
        changed.unlock()
        Self.workerReservations.withLock { $0 -= reservedWorkers }
    }
}
