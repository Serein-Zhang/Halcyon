import Darwin
import Foundation
import HalcyonCore
import HalcyonPlatform

/// Each process owns at most one write-ahead journal session. The lock also prevents another
/// Halcyon instance or an older watchdog from restoring adjustments made by a new instance.
@MainActor
final class ThermalRecoverySession {
    static let watchdogArgument = "--thermal-recovery-watchdog"
    static let brightnessCap: Float = 0.45

    private struct SavedJournal: Codable {
        let session: UUID
        let payload: Data
    }

    private final class Lock {
        private let fd: Int32

        init(_ url: URL, wait: Bool) throws {
            let descriptor = open(url.path, O_CREAT | O_CLOEXEC | O_NOFOLLOW | O_RDWR, S_IRUSR | S_IWUSR)
            guard descriptor >= 0 else { throw CocoaError(.fileWriteNoPermission) }
            while flock(descriptor, wait ? LOCK_EX : LOCK_EX | LOCK_NB) != 0 {
                if wait && errno == EINTR { continue }
                close(descriptor)
                throw CocoaError(.fileWriteNoPermission)
            }
            fd = descriptor
        }

        deinit { close(fd) }
    }

    private var lock: Lock?
    private var session = UUID()
    private var journal = ThermalRecoveryJournal()
    private var watchdog: (process: Process, pipe: Pipe)?

    var activeWorkloads: Int { journal.processes.count }
    var dimmed: Bool { journal.brightness != nil }
    var hasPendingChanges: Bool { !journal.isEmpty }

    /// Only a recovery entry point. The pipe carries the owning session ID, then blocks on EOF.
    /// Empty journals have already been recovered by the parent and cause no system operations.
    static func watchdogMain() {
        let input = FileHandle.standardInput
        guard let token = try? input.read(upToCount: 36), token.count == 36,
            let text = String(data: token, encoding: .utf8), let session = UUID(uuidString: text)
        else { return }
        do {
            guard try input.read(upToCount: 1)?.isEmpty != false else { return }
            try ThermalRecoverySession().recoverOnDisk(wait: true, only: session)
        } catch {
            // The untouched journal remains available to the next Halcyon launch.
        }
    }

    func recoverAtLaunch() throws {
        try recoverOnDisk(wait: false, only: nil)
    }

    func background(_ identities: [ThermalProcessIdentity]) throws {
        var failed = false
        for identity in identities where !journal.processes.contains(where: { $0.pid == identity.pid }) {
            guard ThermalProcessRecovery.canBackground(identity) else {
                failed = true
                continue
            }
            try begin()
            let before = journal
            var intent = before
            intent.processes.append(identity)
            try commit(intent)
            if ThermalProcessRecovery.background(identity) {
                try watchChanges()
            } else {
                try commit(before)
                failed = true
            }
        }
        finishIfClean()
        if failed { throw CocoaError(.fileWriteUnknown) }
    }

    func dim() throws {
        guard !dimmed else { return }
        guard let read = ThermalBuiltInDisplay.read() else { throw CocoaError(.fileReadUnknown) }
        let cap = Self.brightnessCap
        // A reading already at or very close to the cap must be left untouched.
        guard read.brightness > cap + 0.01 else { return }
        try begin()
        try commit(ThermalRecoveryJournal(
            processes: journal.processes, brightness: ThermalBrightnessRecord(
                displayUUID: read.uuid, original: read.brightness, applied: cap)))
        guard ThermalBuiltInDisplay.set(cap, replacing: read) else {
            // A failing private write is not a reliable indication of whether the panel changed.
            try restore(workloads: false, display: true)
            throw CocoaError(.fileWriteUnknown)
        }
        try watchChanges()
    }

    /// Do not dim a second time in the same hot episode if macOS or the user took over.
    func releaseDisplayIfChanged() throws {
        guard let record = journal.brightness else { return }
        guard let read = ThermalBuiltInDisplay.read() else { throw CocoaError(.fileReadUnknown) }
        guard read.uuid == record.displayUUID else { throw CocoaError(.fileReadUnknown) }
        if !record.shouldRestore(displayUUID: read.uuid, current: read.brightness) {
            try commit(ThermalRecoveryJournal(processes: journal.processes))
            finishIfClean()
        }
    }

    func restore(workloads: Bool, display: Bool, onlyPID: pid_t? = nil) throws {
        guard lock != nil else { return }
        let pending = Self.restore(journal, workloads: workloads, display: display, onlyPID: onlyPID)
        if pending != journal { try commit(pending) }
        finishIfClean()
        if (display && pending.brightness != nil)
            || (workloads && pending.processes.contains(where: { onlyPID == nil || $0.pid == onlyPID }))
        {
            throw CocoaError(.fileWriteUnknown)
        }
    }

    func shutdown() {
        try? restore(workloads: true, display: true)
        // If restoration needed a retry, EOF tells the watchdog and the journal remains intact.
        finish()
    }

    private func begin() throws {
        guard lock == nil else { return }
        let directory = try Self.directory()
        try FileManager.default.createDirectory(
            at: directory, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
        let acquired = try Lock(directory.appendingPathComponent("lock"), wait: false)
        if let (_, pending) = try Self.read(in: directory), !pending.isEmpty {
            throw CocoaError(.fileWriteUnknown)
        }
        lock = acquired
        session = UUID()
    }

    private func watchChanges() throws {
        if let watchdog, watchdog.process.isRunning { return }
        do {
            guard let url = Bundle.main.executableURL else { throw CocoaError(.fileNoSuchFile) }
            let process = Process()
            let pipe = Pipe()
            guard fcntl(pipe.fileHandleForWriting.fileDescriptor, F_SETNOSIGPIPE, 1) == 0
            else { throw CocoaError(.fileWriteUnknown) }
            process.executableURL = url
            process.arguments = [Self.watchdogArgument]
            process.standardInput = pipe
            process.standardOutput = FileHandle.nullDevice
            process.standardError = FileHandle.nullDevice
            try process.run()
            try pipe.fileHandleForWriting.write(contentsOf: Data(session.uuidString.utf8))
            watchdog = (process, pipe)
        } catch {
            // Never leave a newly applied setting active if its crash recovery could not start.
            try? restore(workloads: true, display: true)
            throw error
        }
    }

    private func finishIfClean() {
        if journal.isEmpty { finish() }
    }

    private func finish() {
        lock = nil
        try? watchdog?.pipe.fileHandleForWriting.close()
        watchdog = nil
    }

    private func commit(_ updated: ThermalRecoveryJournal) throws {
        try Self.write(updated, session: session, in: Self.directory())
        journal = updated
    }

    private func recoverOnDisk(wait: Bool, only: UUID?) throws {
        let directory = try Self.directory()
        guard FileManager.default.fileExists(atPath: Self.journalURL(in: directory).path) else { return }
        let acquired = try Lock(directory.appendingPathComponent("lock"), wait: wait)
        try withExtendedLifetime(acquired) {
            guard let (session, saved) = try Self.read(in: directory),
                only == nil || only == session, !saved.isEmpty
            else { return }
            let remaining = Self.restore(saved, workloads: true, display: true, onlyPID: nil)
            if remaining != saved { try Self.write(remaining, session: session, in: directory) }
            guard remaining.isEmpty else { throw CocoaError(.fileWriteUnknown) }
        }
    }

    private static func restore(
        _ saved: ThermalRecoveryJournal, workloads: Bool, display: Bool, onlyPID: pid_t?
    ) -> ThermalRecoveryJournal {
        var remaining = saved
        remaining.resolve(
            workloads: workloads, display: display, onlyPID: onlyPID,
            restoreProcess: ThermalProcessRecovery.restore
        ) { record in
            guard let read = ThermalBuiltInDisplay.read(), read.uuid == record.displayUUID else { return false }
            return !record.shouldRestore(displayUUID: read.uuid, current: read.brightness)
                || ThermalBuiltInDisplay.set(record.original, replacing: read)
        }
        return remaining
    }

    private static func directory() throws -> URL {
        let support = try FileManager.default.url(for: .applicationSupportDirectory, in: .userDomainMask,
            appropriateFor: nil, create: false)
        return support.appendingPathComponent("Halcyon/Thermal Recovery", isDirectory: true)
    }

    private static func journalURL(in directory: URL) -> URL {
        directory.appendingPathComponent("journal.json")
    }

    private static func read(in directory: URL) throws -> (UUID, ThermalRecoveryJournal)? {
        let url = journalURL(in: directory)
        guard FileManager.default.fileExists(atPath: url.path) else { return nil }
        let handle = try FileHandle(forReadingFrom: url)
        defer { try? handle.close() }
        guard let data = try handle.read(upToCount: 65_537), data.count <= 65_536 else {
            throw CocoaError(.fileReadCorruptFile)
        }
        let saved = try JSONDecoder().decode(SavedJournal.self, from: data)
        return (saved.session, try ThermalRecoveryJournal.decode(saved.payload))
    }

    private static func write(_ journal: ThermalRecoveryJournal, session: UUID, in directory: URL) throws {
        let payload = try JSONEncoder().encode(journal)
        let data = try JSONEncoder().encode(SavedJournal(session: session, payload: payload))
        try data.write(to: journalURL(in: directory), options: .atomic)
    }
}
