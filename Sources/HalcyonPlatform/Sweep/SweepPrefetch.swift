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

/// Bounded prefetch and independent sibling walks on verified local SSDs.
final class SweepPrefetch: Sendable {
    static let frameLimit = 16
    typealias Work = @Sendable (Int32, SweepIdentity, String, @escaping @Sendable () throws -> Void) throws -> SweepParallelResult
    private static let inFlight = OSAllocatedUnfairLock(initialState: 0)
    private static let queue = DispatchQueue(label: "com.serein.halcyon.sweep-subtrees", qos: .userInitiated,
                                             attributes: .concurrent)

    final class Directory {
        let identity: SweepIdentity
        var completed: SweepParallelResult?
        private let descriptor: Int32
        private var listing: SweepDirectoryListing?
        private var ownsDescriptor = true

        var fd: Int32 { listing?.fd ?? descriptor }

        init(taking fd: Int32, identity: SweepIdentity) {
            descriptor = fd
            self.identity = identity
        }

        deinit {
            if ownsDescriptor { _ = close(descriptor) }
        }

        func takeListing() throws -> SweepDirectoryListing {
            if let listing { return listing }
            ownsDescriptor = false
            let opened = try SweepDirectoryListing(taking: descriptor, useBulk: true,
                                                   verifiedAPFSDevice: identity.device)
            listing = opened
            return opened
        }
    }

    final class Ticket: @unchecked Sendable {
        private let ready = DispatchSemaphore(value: 0)
        private var result: Directory?
        private var delivered = false
        private var consumed = false

        fileprivate init() {}

        fileprivate func deliver(_ directory: Directory?) {
            result = directory
            delivered = true
            ready.signal()
        }

        func take(checking: () throws -> Void) throws -> Directory? {
            while ready.wait(timeout: .now() + .milliseconds(25)) != .success { try checking() }
            try checking()
            guard delivered, !consumed else { throw SweepFailure.scanEndedWithoutResult }
            consumed = true
            let directory = result
            result = nil
            return directory
        }

        deinit { SweepPrefetch.releaseSlot() }
    }

    private let jobs = DispatchGroup()
    private let cancelled = OSAllocatedUnfairLock(initialState: false)
    private let device: Int64
    private let volume: SweepTraversalVolume
    private let canReadListings: Bool
    private let limit: Int

    init(device: Int64, volume: SweepTraversalVolume, canReadListings: Bool) {
        self.device = device
        self.volume = volume
        self.canReadListings = canReadListings
        var resources = rlimit()
        let available = getrlimit(RLIMIT_NOFILE, &resources) == 0
            ? max(0, Int(clamping: resources.rlim_cur) - 96) : 0
        // Reserve for the ordered stack, the process and a fallback readdir stream.
        limit = min(7, min(max(0, ProcessInfo.processInfo.activeProcessorCount - 1),
                           max(0, available - SweepWalker.maxDepth) / (2 * Self.frameLimit)))
    }

    private static func releaseSlot() {
        inFlight.withLock { $0 -= 1 }
    }

    private func reserveSlot() -> Bool {
        Self.inFlight.withLock { count in
            guard count < limit else { return false }
            count += 1
            return true
        }
    }

    func schedule(parentFD: Int32, name: UnsafePointer<CChar>, work: Work? = nil) -> Ticket? {
        guard reserveSlot() else { return nil }
        let fd = openat(parentFD, name, sweepDirectoryFlags)
        guard fd >= 0 else {
            Self.releaseSlot()
            return nil
        }

        let ticket = Ticket()
        let device = self.device
        let canReadListings = self.canReadListings
        let volume = self.volume
        let childName = work.map { _ in String(cString: name) }
        Self.queue.async(group: jobs) { [cancelled] in
            guard let currentVolume = try? SweepTraversalVolume.read(fd), SweepTraversalVolume(currentVolume) == volume,
                  let identity = try? SweepIdentity.read(fd), identity.isDirectory, identity.device == device else {
                _ = close(fd)
                ticket.deliver(nil)
                return
            }

            let directory = Directory(taking: fd, identity: identity)
            if let work, let childName {
                guard let completed = try? work(fd, identity, childName, {
                    if cancelled.withLock({ $0 }) { throw CancellationError() }
                }) else {
                    ticket.deliver(nil) // The speculative fd's offset is not reusable.
                    return
                }
                directory.completed = completed
            } else if canReadListings {
                guard let listing = try? directory.takeListing(), listing.usesBulk else {
                    ticket.deliver(nil)
                    return
                }
            }
            ticket.deliver(directory)
        }
        return ticket
    }

    func drain() {
        cancelled.withLock { $0 = true }
        jobs.wait()
    }
}
