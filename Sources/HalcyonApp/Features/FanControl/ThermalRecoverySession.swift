import Darwin
import Foundation
import HalcyonCore
import HalcyonPlatform

@MainActor
protocol ThermalRecoveryWatchdog: AnyObject {
    var isRunning: Bool { get }
    func close()
}

enum ThermalRecoverySessionError: Error {
    case unreadableJournal
    case watchdogNotReady
}

/// Each process owns at most one write-ahead journal session. The lock also prevents another
/// Halcyon instance or an older watchdog from restoring adjustments made by a new instance.
@MainActor
final class ThermalRecoverySession {
    static let watchdogArgument = "--thermal-recovery-watchdog"
    static let brightnessCap: Float = 0.45

    @MainActor
    struct Dependencies {
        let directory: @MainActor () throws -> URL
        let canBackground: (ThermalProcessIdentity) -> Bool
        let background: (ThermalProcessIdentity) -> Bool
        let restoreProcess: (ThermalProcessIdentity) -> Bool
        let readDisplay: () -> ThermalBuiltInDisplay.Reading?
        let setDisplay: (Float, ThermalBuiltInDisplay.Reading, Bool) -> ThermalDisplayWriteResult
        let startWatchdog: @MainActor (UUID, @escaping @MainActor @Sendable () -> Void) throws
            -> any ThermalRecoveryWatchdog

        static var live: Self {
            Self(
                directory: { try ThermalRecoverySession.directory() },
                canBackground: { ThermalProcessRecovery.canBackground($0) },
                background: { ThermalProcessRecovery.background($0) },
                restoreProcess: { ThermalProcessRecovery.restore($0) },
                readDisplay: { ThermalBuiltInDisplay.read() },
                setDisplay: { value, reading, recovery in
                    ThermalBuiltInDisplay.set(value, replacing: reading, forRecovery: recovery)
                },
                startWatchdog: { session, onTermination in
                    try ThermalRecoverySession.launchWatchdog(
                        session: session, onTermination: onTermination)
                })
        }
    }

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

    @MainActor
    private final class ProcessWatchdog: ThermalRecoveryWatchdog {
        let process: Process
        private let input: Pipe
        private let acknowledgement: Pipe

        var isRunning: Bool { process.isRunning }

        init(process: Process, input: Pipe, acknowledgement: Pipe) {
            self.process = process
            self.input = input
            self.acknowledgement = acknowledgement
        }

        func close() {
            try? input.fileHandleForWriting.close()
            try? acknowledgement.fileHandleForReading.close()
        }
    }

    private final class WatchdogTerminationRelay: @unchecked Sendable {
        private let handler: @MainActor @Sendable () -> Void

        init(_ handler: @escaping @MainActor @Sendable () -> Void) {
            self.handler = handler
        }

        func signal() {
            Task { @MainActor in handler() }
        }
    }

    private static let maximumJournalSize = 65_536
    private static let watchdogReadyByte: UInt8 = 0xA5
    private static let watchdogReadyTimeoutNanoseconds: UInt64 = 2_000_000_000

    private let dependencies: Dependencies
    private var lock: Lock?
    private var session = UUID()
    private var journal = ThermalRecoveryJournal()
    private var watchdog: (generation: UUID, handle: any ThermalRecoveryWatchdog)?

    var activeWorkloads: Int { journal.processes.count }
    var pendingWorkloadPIDs: Set<pid_t> { Set(journal.processes.map(\.pid)) }
    var dimmed: Bool { journal.brightness != nil }
    var hasPendingChanges: Bool { !journal.isEmpty }

    init(dependencies: Dependencies? = nil) { self.dependencies = dependencies ?? .live }

    /// Only a recovery entry point. The pipe carries a validated session ID and waits for EOF.
    /// The child acknowledges readiness before the parent performs any system write.
    static func watchdogMain() {
        let input = FileHandle.standardInput
        var token = Data()
        while token.count < 36 {
            guard let bytes = try? input.read(upToCount: 36 - token.count), !bytes.isEmpty else { return }
            token.append(bytes)
        }
        guard let text = String(data: token, encoding: .utf8), let session = UUID(uuidString: text)
        else { return }
        do {
            try FileHandle.standardOutput.write(contentsOf: Data([watchdogReadyByte]))
        } catch {
            return
        }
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
        var firstError: (any Error)?
        for identity in identities {
            do {
                try background(identity)
            } catch {
                if firstError == nil { firstError = error }
            }
        }
        if let firstError { throw firstError }
    }

    func dim() throws -> ThermalDisplayWriteResult {
        guard !dimmed else { return .written }
        guard let reading = dependencies.readDisplay() else { return .targetUnavailable }
        let cap = Self.brightnessCap
        guard reading.brightness > cap + 0.01 else { return .alreadyAtCap }

        try begin()
        let before = journal
        try commit(ThermalRecoveryJournal(
            processes: before.processes,
            brightness: ThermalBrightnessRecord(
                displayUUID: reading.uuid, original: reading.brightness, applied: cap)))
        do {
            try ensureWatchdog()
        } catch {
            try? commit(before)
            finishIfClean()
            if !before.isEmpty { try? restore(workloads: true, display: true) }
            throw error
        }

        let result = dependencies.setDisplay(cap, reading, false)
        switch result {
        case .written:
            return .written
        case .failed:
            try? restore(workloads: false, display: true)
            return .failed
        case .userTookOver, .targetUnavailable, .disabled, .alreadyAtCap:
            try commit(before)
            finishIfClean()
            return result
        }
    }

    /// Do not dim a second time in the same hot episode if macOS or the user took over.
    func releaseDisplayIfChanged() throws -> ThermalDisplayWriteResult {
        guard let record = journal.brightness else { return .alreadyAtCap }
        guard let reading = dependencies.readDisplay(), reading.uuid == record.displayUUID else {
            return .targetUnavailable
        }
        guard !record.shouldRestore(displayUUID: reading.uuid, current: reading.brightness) else {
            return .written
        }
        try commit(ThermalRecoveryJournal(processes: journal.processes))
        finishIfClean()
        return .userTookOver
    }

    func restore(workloads: Bool, display: Bool, onlyPID: pid_t? = nil) throws {
        guard lock != nil else { return }
        let pending = Self.restore(
            journal, workloads: workloads, display: display, onlyPID: onlyPID,
            dependencies: dependencies)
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

    private func background(_ identity: ThermalProcessIdentity) throws {
        if journal.processes.contains(where: { $0 == identity }) { return }
        if journal.processes.contains(where: { $0.pid == identity.pid }) {
            try restore(workloads: true, display: false, onlyPID: pid_t(identity.pid))
            guard !journal.processes.contains(where: { $0.pid == identity.pid }) else {
                throw CocoaError(.fileWriteUnknown)
            }
        }
        guard dependencies.canBackground(identity) else { throw CocoaError(.fileWriteUnknown) }

        try begin()
        let before = journal
        var intent = before
        intent.processes.append(identity)
        try commit(intent)
        do {
            try ensureWatchdog()
        } catch {
            try? commit(before)
            finishIfClean()
            if !before.isEmpty { try? restore(workloads: true, display: true) }
            throw error
        }
        guard dependencies.background(identity) else {
            try commit(before)
            finishIfClean()
            throw CocoaError(.fileWriteUnknown)
        }
    }

    private func begin() throws {
        guard lock == nil else { return }
        let directory = try dependencies.directory()
        try FileManager.default.createDirectory(
            at: directory, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
        let acquired = try Lock(directory.appendingPathComponent("lock"), wait: false)
        if let (_, pending) = try Self.read(in: directory), !pending.isEmpty {
            throw CocoaError(.fileWriteUnknown)
        }
        lock = acquired
        session = UUID()
    }

    private func ensureWatchdog() throws {
        if let current = watchdog {
            if current.handle.isRunning { return }
            current.handle.close()
            self.watchdog = nil
        }

        let generation = UUID()
        let handle = try dependencies.startWatchdog(session) { [weak self] in
            self?.watchdogDidTerminate(generation)
        }
        guard handle.isRunning else {
            handle.close()
            throw ThermalRecoverySessionError.watchdogNotReady
        }
        watchdog = (generation, handle)
    }

    private func watchdogDidTerminate(_ generation: UUID) {
        guard let watchdog, watchdog.generation == generation else { return }
        self.watchdog = nil
        watchdog.handle.close()
        guard lock != nil, !journal.isEmpty else {
            finishIfClean()
            return
        }

        try? restore(workloads: true, display: true)
        guard !journal.isEmpty else { return }
        do {
            try ensureWatchdog()
        } catch {
            // No unprotected adjustment is allowed to remain merely because the child exited.
            try? restore(workloads: true, display: true)
        }
    }

    private func finishIfClean() {
        if journal.isEmpty { finish() }
    }

    private func finish() {
        let current = watchdog
        watchdog = nil
        lock = nil
        current?.handle.close()
    }

    private func commit(_ updated: ThermalRecoveryJournal) throws {
        try Self.write(updated, session: session, in: dependencies.directory())
        journal = updated
    }

    private func recoverOnDisk(wait: Bool, only: UUID?) throws {
        let directory = try dependencies.directory()
        guard let _ = try Self.read(in: directory) else { return }
        let acquired = try Lock(directory.appendingPathComponent("lock"), wait: wait)
        try withExtendedLifetime(acquired) {
            guard let (storedSession, saved) = try Self.read(in: directory),
                only == nil || only == storedSession, !saved.isEmpty
            else { return }
            let remaining = Self.restore(
                saved, workloads: true, display: true, onlyPID: nil, dependencies: dependencies)
            if remaining != saved { try Self.write(remaining, session: storedSession, in: directory) }
            guard remaining.isEmpty else { throw CocoaError(.fileWriteUnknown) }
        }
    }

    private static func restore(
        _ saved: ThermalRecoveryJournal, workloads: Bool, display: Bool, onlyPID: pid_t?,
        dependencies: Dependencies
    ) -> ThermalRecoveryJournal {
        var remaining = saved
        remaining.resolve(
            workloads: workloads, display: display, onlyPID: onlyPID,
            restoreProcess: dependencies.restoreProcess
        ) { record in
            guard let reading = dependencies.readDisplay(), reading.uuid == record.displayUUID else {
                return false
            }
            guard record.shouldRestore(displayUUID: reading.uuid, current: reading.brightness) else {
                return true
            }
            let result = dependencies.setDisplay(record.original, reading, true)
            return result == .written || result == .userTookOver
        }
        return remaining
    }

    private static func launchWatchdog(
        session: UUID, onTermination: @escaping @MainActor @Sendable () -> Void
    ) throws -> any ThermalRecoveryWatchdog {
        guard let url = Bundle.main.executableURL else { throw CocoaError(.fileNoSuchFile) }
        let process = Process()
        let input = Pipe()
        let acknowledgement = Pipe()
        let handles = [
            input.fileHandleForReading, input.fileHandleForWriting,
            acknowledgement.fileHandleForReading, acknowledgement.fileHandleForWriting,
        ]
        for handle in handles {
            let descriptorFlags = fcntl(handle.fileDescriptor, F_GETFD)
            guard descriptorFlags >= 0,
                fcntl(handle.fileDescriptor, F_SETFD, descriptorFlags | FD_CLOEXEC) == 0
            else { throw CocoaError(.fileWriteUnknown) }
        }
        guard fcntl(input.fileHandleForWriting.fileDescriptor, F_SETNOSIGPIPE, 1) == 0
        else { throw CocoaError(.fileWriteUnknown) }

        let relay = WatchdogTerminationRelay(onTermination)
        process.executableURL = url
        process.arguments = [watchdogArgument]
        process.standardInput = input
        process.standardOutput = acknowledgement
        process.standardError = FileHandle.nullDevice
        process.terminationHandler = { _ in relay.signal() }
        try process.run()
        try? input.fileHandleForReading.close()
        try? acknowledgement.fileHandleForWriting.close()

        do {
            try input.fileHandleForWriting.write(contentsOf: Data(session.uuidString.utf8))
            guard waitForReadyAcknowledgement(acknowledgement.fileHandleForReading) else {
                throw ThermalRecoverySessionError.watchdogNotReady
            }
        } catch {
            try? input.fileHandleForWriting.close()
            try? acknowledgement.fileHandleForReading.close()
            if process.isRunning { process.terminate() }
            throw error
        }
        return ProcessWatchdog(process: process, input: input, acknowledgement: acknowledgement)
    }

    private static func waitForReadyAcknowledgement(_ handle: FileHandle) -> Bool {
        let deadline = DispatchTime.now().uptimeNanoseconds &+ watchdogReadyTimeoutNanoseconds
        var descriptor = pollfd(fd: handle.fileDescriptor, events: Int16(POLLIN), revents: 0)
        while true {
            let now = DispatchTime.now().uptimeNanoseconds
            guard now < deadline else { return false }
            let remaining = deadline - now
            let milliseconds = Int32((remaining + 999_999) / 1_000_000)
            let result = poll(&descriptor, 1, milliseconds)
            if result == 0 { return false }
            if result < 0 {
                if errno == EINTR { continue }
                return false
            }
            var byte: UInt8 = 0
            return Darwin.read(handle.fileDescriptor, &byte, 1) == 1 && byte == watchdogReadyByte
        }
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
        let descriptor = open(url.path, O_RDONLY | O_CLOEXEC | O_NOFOLLOW | O_NONBLOCK)
        guard descriptor >= 0 else {
            if errno == ENOENT { return nil }
            throw ThermalRecoverySessionError.unreadableJournal
        }
        defer { close(descriptor) }

        var metadata = stat()
        guard fstat(descriptor, &metadata) == 0, (metadata.st_mode & S_IFMT) == S_IFREG,
            metadata.st_size >= 0, metadata.st_size <= off_t(maximumJournalSize)
        else { throw ThermalRecoverySessionError.unreadableJournal }

        var data = Data()
        while data.count <= maximumJournalSize {
            let capacity = min(4096, maximumJournalSize + 1 - data.count)
            var bytes = [UInt8](repeating: 0, count: capacity)
            let count = Darwin.read(descriptor, &bytes, capacity)
            if count < 0 {
                if errno == EINTR { continue }
                throw ThermalRecoverySessionError.unreadableJournal
            }
            if count == 0 { break }
            data.append(contentsOf: bytes.prefix(Int(count)))
        }
        guard data.count <= maximumJournalSize else {
            throw ThermalRecoverySessionError.unreadableJournal
        }

        do {
            let saved = try JSONDecoder().decode(SavedJournal.self, from: data)
            return (saved.session, try ThermalRecoveryJournal.decode(saved.payload))
        } catch {
            throw ThermalRecoverySessionError.unreadableJournal
        }
    }

    private static func write(_ journal: ThermalRecoveryJournal, session: UUID, in directory: URL) throws {
        let payload = try JSONEncoder().encode(journal)
        let data = try JSONEncoder().encode(SavedJournal(session: session, payload: payload))
        try data.write(to: journalURL(in: directory), options: .atomic)
    }
}
