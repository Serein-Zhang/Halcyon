import Darwin
import Dispatch
import Foundation
import IOKit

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

