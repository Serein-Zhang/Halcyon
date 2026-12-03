import ApplicationServices
import Darwin
import Foundation

/// PID alone is not a process identity. Recheck this tuple immediately before each policy write.
package struct ThermalProcessIdentity: Codable, Equatable {
    package let pid: Int32
    package let uid: UInt32
    package let seconds: UInt64
    package let microseconds: UInt64

    package init(pid: Int32, uid: UInt32, seconds: UInt64, microseconds: UInt64) {
        self.pid = pid
        self.uid = uid
        self.seconds = seconds
        self.microseconds = microseconds
    }
}

package enum ThermalProcessRecovery {
    // XNU's Darwin background class caps the task's base priority at 4 (MAXPRI_THROTTLE).
    private static let throttlePriority: Int32 = 4

    package static func shouldRestore(_ recorded: ThermalProcessIdentity, current: ThermalProcessIdentity?) -> Bool {
        recorded == current
    }

    package static func identity(of pid: pid_t) -> ThermalProcessIdentity? {
        let uid = geteuid()
        guard uid != 0, uid == getuid(), pid > 1, pid != getpid() else { return nil }
        guard let info = processInfo(pid), info.pbi_uid == uid, info.pbi_ruid == uid
        else { return nil }
        return identity(from: info)
    }

    private static func processInfo(_ pid: pid_t) -> proc_bsdinfo? {
        var info = proc_bsdinfo()
        let size = Int32(MemoryLayout<proc_bsdinfo>.size)
        guard proc_pidinfo(pid, PROC_PIDTBSDINFO, 0, &info, size) == size,
            info.pbi_start_tvsec > 0, info.pbi_start_tvusec < 1_000_000
        else { return nil }
        return info
    }

    private static func identity(from info: proc_bsdinfo) -> ThermalProcessIdentity {
        ThermalProcessIdentity(
            pid: Int32(info.pbi_pid), uid: info.pbi_uid, seconds: info.pbi_start_tvsec,
            microseconds: info.pbi_start_tvusec)
    }

    /// Leave already throttled processes alone. The external Darwin policy does not change nice.
    package static func canBackground(_ identity: ThermalProcessIdentity) -> Bool {
        var info = proc_taskinfo()
        let size = Int32(MemoryLayout<proc_taskinfo>.size)
        return proc_pidinfo(identity.pid, PROC_PIDTASKINFO, 0, &info, size) == size
            && info.pti_priority > throttlePriority && self.identity(of: identity.pid) == identity
    }

    package static func background(_ identity: ThermalProcessIdentity) -> Bool {
        guard canBackground(identity) else { return false }
        return setpriority(PRIO_DARWIN_PROCESS, id_t(identity.pid), PRIO_DARWIN_BG) == 0
    }

    /// True means recovery is complete or the original target no longer exists.
    package static func restore(_ recorded: ThermalProcessIdentity) -> Bool {
        guard recorded.uid == geteuid() else { return true }
        guard let info = processInfo(recorded.pid) else {
            // Signal 0 does not deliver a signal. Keep the entry on an inconclusive lookup.
            return kill(recorded.pid, 0) == -1 && errno == ESRCH
        }
        guard info.pbi_ruid == recorded.uid, shouldRestore(recorded, current: identity(from: info))
        else { return true }
        if setpriority(PRIO_DARWIN_PROCESS, id_t(recorded.pid), 0) == 0 { return true }
        return errno == ESRCH
    }
}

package enum ThermalDisplayWriteResult: Equatable {
    case written
    case userTookOver
    case targetUnavailable
    case failed
    case disabled
    case alreadyAtCap
}

/// Owns the per-process fail-closed latch for private display writes. Reads never clear it.
package final class ThermalDisplayWriteGate: @unchecked Sendable {
    private let lock = NSLock()
    private var failed = false

    package var canWrite: Bool {
        lock.lock()
        defer { lock.unlock() }
        return !failed
    }

    package func write(
        _ brightness: Float, replacing expected: ThermalBuiltInDisplay.Reading,
        current: ThermalBuiltInDisplay.Reading?, forRecovery: Bool = false,
        invoke: () -> Int32
    ) -> ThermalDisplayWriteResult {
        lock.lock()
        defer { lock.unlock() }
        guard forRecovery || !failed else { return .disabled }
        guard (0...1).contains(brightness), let current, current.uuid == expected.uuid else {
            return .targetUnavailable
        }
        guard abs(current.brightness - expected.brightness) <= 0.01 else { return .userTookOver }
        guard invoke() == 0 else {
            if !forRecovery { failed = true }
            return .failed
        }
        return .written
    }
}

/// No public brightness write API for the built-in display on Apple silicon. Resolving these
/// symbols at runtime keeps the feature unavailable if the private interface changes or is absent.
package struct ThermalBuiltInDisplay {
    package struct Reading {
        package let uuid: UUID
        package let brightness: Float
    }

    private final class DisplayServices: @unchecked Sendable {
        typealias Get = @convention(c) (CGDirectDisplayID, UnsafeMutablePointer<Float>) -> Int32
        typealias Set = @convention(c) (CGDirectDisplayID, Float) -> Int32
        let handle: UnsafeMutableRawPointer
        let get: Get
        let set: Set

        init?() {
            guard let handle = dlopen(
                "/System/Library/PrivateFrameworks/DisplayServices.framework/DisplayServices",
                RTLD_LAZY | RTLD_LOCAL)
            else { return nil }
            guard let get = dlsym(handle, "DisplayServicesGetBrightness"),
                let set = dlsym(handle, "DisplayServicesSetBrightness")
            else {
                dlclose(handle)
                return nil
            }
            self.handle = handle
            self.get = unsafeBitCast(get, to: Get.self)
            self.set = unsafeBitCast(set, to: Set.self)
        }

        deinit { dlclose(handle) }
    }

    private static let services = DisplayServices()
    private static let writeGate = ThermalDisplayWriteGate()

    package static var canWrite: Bool { services != nil && writeGate.canWrite }

    package static func read() -> Reading? {
        guard let services, let id = displayID(), let uuid = identity(of: id) else { return nil }
        var brightness: Float = -1
        guard services.get(id, &brightness) == 0, (0...1).contains(brightness) else { return nil }
        return Reading(uuid: uuid, brightness: brightness)
    }

    /// Require the screen and its current brightness to still match the prior read. If macOS or
    /// the user has changed the brightness since that read, do not overwrite their adjustment.
    package static func set(
        _ brightness: Float, replacing reading: Reading, forRecovery: Bool = false
    ) -> ThermalDisplayWriteResult {
        guard forRecovery || writeGate.canWrite else { return .disabled }
        guard let services, let id = displayID(), let uuid = identity(of: id), uuid == reading.uuid,
            (0...1).contains(brightness)
        else { return .targetUnavailable }
        var value: Float = -1
        guard services.get(id, &value) == 0, (0...1).contains(value) else { return .targetUnavailable }
        let current = Reading(uuid: uuid, brightness: value)
        return writeGate.write(
            brightness, replacing: reading, current: current, forRecovery: forRecovery
        ) { services.set(id, brightness) }
    }

    private static func identity(of id: CGDirectDisplayID) -> UUID? {
        guard let token = CGDisplayCreateUUIDFromDisplayID(id)?.takeRetainedValue(),
            let string = CFUUIDCreateString(nil, token)
        else { return nil }
        return UUID(uuidString: string as String)
    }

    private static func displayID() -> CGDirectDisplayID? {
        let main = CGMainDisplayID()
        if CGDisplayIsBuiltin(main) != 0 { return main }
        var count: UInt32 = 0
        guard CGGetOnlineDisplayList(0, nil, &count) == .success, count > 1 else { return nil }
        var displays = [CGDirectDisplayID](repeating: 0, count: Int(count))
        guard CGGetOnlineDisplayList(count, &displays, &count) == .success else { return nil }
        return displays.prefix(Int(count)).first { CGDisplayIsBuiltin($0) != 0 }
    }
}
