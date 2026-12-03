import AppKit
import Darwin
import Combine
import Foundation
import HalcyonCore
import Testing

@testable import HalcyonApp
@testable import HalcyonPlatform

@Suite(.serialized)
struct ThermalRecoverySessionTests {
    @Test
    @MainActor
    func systemWriteWaitsForJournalAndReadyWatchdog() throws {
        let directory = try thermalRecoveryTestDirectory()
        defer { try? FileManager.default.removeItem(at: directory) }
        let identity = thermalRecoveryTestIdentity(301)
        var events: [String] = []
        var watchdog: ControlledRecoveryWatchdog?
        var journalWasPresentAtSystemWrite = false
        let dependencies = ThermalRecoverySession.Dependencies(
            directory: { directory },
            canBackground: { _ in true },
            background: { _ in
                events.append("system-write")
                journalWasPresentAtSystemWrite = watchdog?.isRunning == true
                    && FileManager.default.fileExists(
                        atPath: directory.appendingPathComponent("journal.json").path)
                return true
            },
            restoreProcess: { _ in true },
            readDisplay: { nil },
            setDisplay: { _, _, _ in .targetUnavailable },
            startWatchdog: { token, onTermination in
                #expect(UUID(uuidString: token.uuidString) == token)
                events.append("watchdog-ready")
                let ready = ControlledRecoveryWatchdog(onTermination: onTermination)
                watchdog = ready
                return ready
            })
        let session = ThermalRecoverySession(dependencies: dependencies)
        defer { session.shutdown() }

        try session.background([identity])

        #expect(events == ["watchdog-ready", "system-write"])
        #expect(journalWasPresentAtSystemWrite)
        #expect(session.pendingWorkloadPIDs == [pid_t(identity.pid)])
    }

    @Test
    @MainActor
    func unavailableWatchdogPreventsTheSystemWriteAndRollsBackIntent() throws {
        let directory = try thermalRecoveryTestDirectory()
        defer { try? FileManager.default.removeItem(at: directory) }
        var systemWrites = 0
        var watchdogReady = false
        let dependencies = ThermalRecoverySession.Dependencies(
            directory: { directory },
            canBackground: { _ in true },
            background: { _ in systemWrites += 1; return true },
            restoreProcess: { _ in true },
            readDisplay: { nil },
            setDisplay: { _, _, _ in .targetUnavailable },
            startWatchdog: { _, onTermination in
                guard watchdogReady else { throw ThermalRecoverySessionError.watchdogNotReady }
                return ControlledRecoveryWatchdog(onTermination: onTermination)
            })
        let session = ThermalRecoverySession(dependencies: dependencies)
        defer { session.shutdown() }

        #expect(throws: ThermalRecoverySessionError.self) {
            try session.background([thermalRecoveryTestIdentity(302)])
        }

        #expect(systemWrites == 0)
        #expect(!session.hasPendingChanges)
        watchdogReady = true
        try session.background([thermalRecoveryTestIdentity(302)])
        #expect(systemWrites == 1)
        #expect(session.pendingWorkloadPIDs == [302])
    }

    @Test
    @MainActor
    func watchdogExitTriggersRecoveryAndRebuildWithoutWaitingForAnotherWrite() throws {
        let directory = try thermalRecoveryTestDirectory()
        defer { try? FileManager.default.removeItem(at: directory) }
        var recoveryAttempts = 0
        var watchdogs: [ControlledRecoveryWatchdog] = []
        let dependencies = ThermalRecoverySession.Dependencies(
            directory: { directory },
            canBackground: { _ in true },
            background: { _ in true },
            restoreProcess: { _ in
                recoveryAttempts += 1
                return recoveryAttempts > 1
            },
            readDisplay: { nil },
            setDisplay: { _, _, _ in .targetUnavailable },
            startWatchdog: { _, onTermination in
                let watchdog = ControlledRecoveryWatchdog(onTermination: onTermination)
                watchdogs.append(watchdog)
                return watchdog
            })
        let session = ThermalRecoverySession(dependencies: dependencies)
        defer { session.shutdown() }
        try session.background([thermalRecoveryTestIdentity(303)])

        watchdogs[0].exitUnexpectedly()

        #expect(recoveryAttempts == 1)
        #expect(watchdogs.count == 2)
        #expect(watchdogs[1].isRunning)
        #expect(session.hasPendingChanges)

        watchdogs[1].exitUnexpectedly()

        #expect(recoveryAttempts == 2)
        #expect(!session.hasPendingChanges)
    }

    @Test
    func displayWriteGateDoesNotOverwriteUserChangesAndLatchesRealFailures() {
        let gate = ThermalDisplayWriteGate()
        let display = ThermalBuiltInDisplay.Reading(uuid: UUID(), brightness: 0.8)
        var apiCalls = 0

        let takeover = gate.write(
            0.45, replacing: display,
            current: ThermalBuiltInDisplay.Reading(uuid: display.uuid, brightness: 0.7)
        ) {
            apiCalls += 1
            return 0
        }
        #expect(takeover == .userTookOver)
        #expect(apiCalls == 0)
        #expect(gate.canWrite)

        let failed = gate.write(0.45, replacing: display, current: display) {
            apiCalls += 1
            return -1
        }
        #expect(failed == .failed)
        #expect(!gate.canWrite)

        let blocked = gate.write(0.45, replacing: display, current: display) {
            apiCalls += 1
            return 0
        }
        #expect(blocked == .disabled)
        #expect(apiCalls == 1)

        let restored = gate.write(
            0.8,
            replacing: ThermalBuiltInDisplay.Reading(uuid: display.uuid, brightness: 0.45),
            current: ThermalBuiltInDisplay.Reading(uuid: display.uuid, brightness: 0.45),
            forRecovery: true
        ) {
            apiCalls += 1
            return 0
        }
        #expect(restored == .written)
        #expect(!gate.canWrite)
    }

    @Test
    @MainActor
    func unreadableDisplayKeepsItsRecoveryRecord() throws {
        let directory = try thermalRecoveryTestDirectory()
        defer { try? FileManager.default.removeItem(at: directory) }
        let displayID = UUID()
        var reading: ThermalBuiltInDisplay.Reading? = .init(uuid: displayID, brightness: 0.8)
        let dependencies = ThermalRecoverySession.Dependencies(
            directory: { directory },
            canBackground: { _ in false },
            background: { _ in false },
            restoreProcess: { _ in true },
            readDisplay: { reading },
            setDisplay: { _, _, _ in .written },
            startWatchdog: { _, onTermination in ControlledRecoveryWatchdog(onTermination: onTermination) })
        let session = ThermalRecoverySession(dependencies: dependencies)
        defer { session.shutdown() }

        #expect(try session.dim() == .written)
        reading = nil

        #expect(try session.releaseDisplayIfChanged() == .targetUnavailable)
        #expect(session.hasPendingChanges)
        #expect(session.dimmed)
    }

    @Test
    @MainActor
    func corruptJournalIsReportedAndPreservedWithoutWritingState() throws {
        let directory = try thermalRecoveryTestDirectory()
        defer { try? FileManager.default.removeItem(at: directory) }
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        let journalURL = directory.appendingPathComponent("journal.json")
        let originalData = Data("{incomplete".utf8)
        try originalData.write(to: journalURL)
        var systemWrites = 0
        let dependencies = ThermalRecoverySession.Dependencies(
            directory: { directory },
            canBackground: { _ in true },
            background: { _ in systemWrites += 1; return true },
            restoreProcess: { _ in true },
            readDisplay: { nil },
            setDisplay: { _, _, _ in .targetUnavailable },
            startWatchdog: { _, onTermination in ControlledRecoveryWatchdog(onTermination: onTermination) })
        let session = ThermalRecoverySession(dependencies: dependencies)

        do {
            try session.recoverAtLaunch()
            Issue.record("Expected the malformed recovery journal to remain pending.")
        } catch let error as ThermalRecoverySessionError {
            if case .unreadableJournal = error {} else { Issue.record("Unexpected recovery error.") }
        }
        #expect(throws: (any Error).self) {
            try session.background([thermalRecoveryTestIdentity(304)])
        }

        #expect(systemWrites == 0)
        #expect(try Data(contentsOf: journalURL) == originalData)
    }

    @Test
    @MainActor
    func staleDisplayedProcessIdentityCannotBeSelectedAfterPIDReuse() throws {
        let directory = try thermalRecoveryTestDirectory()
        defer { try? FileManager.default.removeItem(at: directory) }
        let oldIdentity = thermalRecoveryTestIdentity(305, seconds: 1)
        let currentIdentity = thermalRecoveryTestIdentity(305, seconds: 2)
        let displayed = ThermalAssistController.Application(
            id: pid_t(oldIdentity.pid), identity: oldIdentity, name: "stale app")
        let recovery = ThermalRecoverySession(dependencies: emptyRecoveryDependencies(directory))
        let now = ContinuousClock().now
        let ticks = PassthroughSubject<Date, Never>()
        let controller = ThermalAssistController(
            recovery: recovery,
            processIdentity: { _ in currentIdentity },
            applicationProvider: { [displayed] },
            readDisplay: { nil },
            canWriteDisplay: { false },
            now: { now },
            freshnessPublisher: { ticks.eraseToAnyPublisher() })

        controller.refreshOptions()
        controller.setSelected(displayed, true)

        #expect(controller.applications.isEmpty)
        #expect(controller.selected.isEmpty)
        #expect(!controller.isSelected(displayed))
    }

    @Test
    @MainActor
    func wakeRequiresFreshMonotonicSampleStartedAfterWake() throws {
        let directory = try thermalRecoveryTestDirectory()
        defer { try? FileManager.default.removeItem(at: directory) }
        var now = ContinuousClock().now
        let samples = SampledValue<HardwareSnapshot?>(thermalRecoveryHotSample(startedAt: now))
        let modules = ThermalRecoveryModuleState()
        let ticks = PassthroughSubject<Date, Never>()
        let controller = ThermalAssistController(
            recovery: ThermalRecoverySession(dependencies: emptyRecoveryDependencies(directory)),
            readDisplay: { nil },
            canWriteDisplay: { false },
            now: { now },
            freshnessPublisher: { ticks.eraseToAnyPublisher() })
        controller.start(samples: samples, modules: modules.$enabled)
        controller.setWorkloadEnabled(true)
        #expect(controller.hot)

        let sleep = now.advanced(by: .seconds(1))
        now = sleep
        controller.prepareForSleep(at: sleep)
        #expect(!controller.hot)

        let wake = sleep.advanced(by: .seconds(10))
        now = wake.advanced(by: .seconds(2))
        controller.finishWake(at: wake)
        #expect(!controller.hot)

        samples.modify {
            $0 = thermalRecoveryHotSample(
                startedAt: wake.advanced(by: .seconds(-1)),
                sampledAt: Date(timeIntervalSince1970: 4_000_000_000))
        }
        controller.setThreshold(86)
        #expect(!controller.hot)

        samples.modify {
            $0 = thermalRecoveryHotSample(
                startedAt: wake.advanced(by: .seconds(1)),
                sampledAt: Date(timeIntervalSince1970: 0))
        }
        controller.setThreshold(87)
        #expect(controller.hot)
    }

    @Test
    @MainActor
    func cancelledWorkloadRetriesRecoveryWhileTemperatureRemainsHigh() throws {
        let directory = try thermalRecoveryTestDirectory()
        defer { try? FileManager.default.removeItem(at: directory) }
        var restoreAttempts = 0
        let now = ContinuousClock().now
        let identity = thermalRecoveryTestIdentity(306)
        let application = ThermalAssistController.Application(
            id: pid_t(identity.pid), identity: identity, name: "test app")
        let recovery = ThermalRecoverySession(dependencies: .init(
            directory: { directory },
            canBackground: { _ in true },
            background: { _ in true },
            restoreProcess: { _ in
                restoreAttempts += 1
                return restoreAttempts > 1
            },
            readDisplay: { nil },
            setDisplay: { _, _, _ in .targetUnavailable },
            startWatchdog: { _, onTermination in ControlledRecoveryWatchdog(onTermination: onTermination) }))
        let samples = SampledValue<HardwareSnapshot?>(thermalRecoveryHotSample(startedAt: now))
        let modules = ThermalRecoveryModuleState()
        let ticks = PassthroughSubject<Date, Never>()
        let controller = ThermalAssistController(
            recovery: recovery,
            processIdentity: { $0 == pid_t(identity.pid) ? identity : nil },
            applicationProvider: { [application] },
            readDisplay: { nil },
            canWriteDisplay: { false },
            now: { now },
            freshnessPublisher: { ticks.eraseToAnyPublisher() })
        controller.start(samples: samples, modules: modules.$enabled)
        controller.refreshOptions()
        controller.setSelected(application, true)
        controller.setWorkloadEnabled(true)
        #expect(controller.hot)
        #expect(controller.activeWorkloads == 1)

        controller.setSelected(application, false)

        #expect(controller.hot)
        #expect(restoreAttempts == 2)
        #expect(controller.activeWorkloads == 0)
        #expect(recovery.pendingWorkloadPIDs.isEmpty)
        recovery.shutdown()
    }

    @Test
    @MainActor
    func batchFailureDoesNotSkipLaterSelectedApplications() throws {
        let directory = try thermalRecoveryTestDirectory()
        defer { try? FileManager.default.removeItem(at: directory) }
        let now = ContinuousClock().now
        let first = thermalRecoveryTestIdentity(307)
        let second = thermalRecoveryTestIdentity(308)
        var readinessChecks: [Int32: Int] = [:]
        var successfulWrites: [Int32] = []
        let applications = [first, second].map {
            ThermalAssistController.Application(id: pid_t($0.pid), identity: $0, name: "app \($0.pid)")
        }
        let recovery = ThermalRecoverySession(dependencies: .init(
            directory: { directory },
            canBackground: { identity in
                readinessChecks[identity.pid, default: 0] += 1
                return identity.pid != first.pid
            },
            background: { identity in
                successfulWrites.append(identity.pid)
                return true
            },
            restoreProcess: { _ in true },
            readDisplay: { nil },
            setDisplay: { _, _, _ in .targetUnavailable },
            startWatchdog: { _, onTermination in ControlledRecoveryWatchdog(onTermination: onTermination) }))
        let samples = SampledValue<HardwareSnapshot?>(thermalRecoveryHotSample(startedAt: now))
        let modules = ThermalRecoveryModuleState()
        let ticks = PassthroughSubject<Date, Never>()
        let controller = ThermalAssistController(
            recovery: recovery,
            processIdentity: { pid in applications.first(where: { $0.id == pid })?.identity },
            applicationProvider: { applications },
            readDisplay: { nil },
            canWriteDisplay: { false },
            now: { now },
            freshnessPublisher: { ticks.eraseToAnyPublisher() })
        controller.start(samples: samples, modules: modules.$enabled)
        controller.refreshOptions()
        for application in applications { controller.setSelected(application, true) }
        controller.setWorkloadEnabled(true)

        #expect(controller.hot)
        #expect(readinessChecks[first.pid] == 1)
        #expect(readinessChecks[second.pid] == 1)
        #expect(successfulWrites == [second.pid])
        controller.setThreshold(86)
        #expect(readinessChecks[first.pid] == 1)
        #expect(successfulWrites == [second.pid])
        recovery.shutdown()
    }

    @Test
    @MainActor
    func displayTakeoverLeavesFeatureEnabledButRealFailureDisablesIt() throws {
        let directory = try thermalRecoveryTestDirectory()
        defer { try? FileManager.default.removeItem(at: directory) }
        let now = ContinuousClock().now
        let display = ThermalBuiltInDisplay.Reading(uuid: UUID(), brightness: 0.8)
        var setterCalls = 0
        var writable = true
        let takeoverSession = ThermalRecoverySession(dependencies: .init(
            directory: { directory.appendingPathComponent("takeover", isDirectory: true) },
            canBackground: { _ in false },
            background: { _ in false },
            restoreProcess: { _ in true },
            readDisplay: { display },
            setDisplay: { _, _, recovery in
                if !recovery { setterCalls += 1 }
                return recovery ? .written : .userTookOver
            },
            startWatchdog: { _, onTermination in ControlledRecoveryWatchdog(onTermination: onTermination) }))
        let ticks = PassthroughSubject<Date, Never>()
        let takeoverController = ThermalAssistController(
            recovery: takeoverSession,
            readDisplay: { display },
            canWriteDisplay: { true },
            now: { now },
            freshnessPublisher: { ticks.eraseToAnyPublisher() })
        let takeoverSamples = SampledValue<HardwareSnapshot?>(thermalRecoveryHotSample(startedAt: now))
        let takeoverModules = ThermalRecoveryModuleState()
        takeoverController.start(samples: takeoverSamples, modules: takeoverModules.$enabled)
        takeoverController.refreshOptions()
        takeoverController.setDisplayEnabled(true)

        #expect(takeoverController.displayEnabled)
        #expect(takeoverController.displayAvailable)
        #expect(setterCalls == 1)
        takeoverController.setThreshold(86)
        #expect(setterCalls == 1)

        let failureDirectory = directory.appendingPathComponent("failure", isDirectory: true)
        let failureSession = ThermalRecoverySession(dependencies: .init(
            directory: { failureDirectory },
            canBackground: { _ in false },
            background: { _ in false },
            restoreProcess: { _ in true },
            readDisplay: { display },
            setDisplay: { _, _, recovery in
                if recovery { return .written }
                writable = false
                return .failed
            },
            startWatchdog: { _, onTermination in ControlledRecoveryWatchdog(onTermination: onTermination) }))
        let failureModules = ThermalRecoveryModuleState()
        let failureTicks = PassthroughSubject<Date, Never>()
        let failureController = ThermalAssistController(
            recovery: failureSession,
            readDisplay: { display },
            canWriteDisplay: { writable },
            now: { now },
            freshnessPublisher: { failureTicks.eraseToAnyPublisher() })
        let failureSamples = SampledValue<HardwareSnapshot?>(thermalRecoveryHotSample(startedAt: now))
        failureController.start(samples: failureSamples, modules: failureModules.$enabled)
        failureController.refreshOptions()
        failureController.setDisplayEnabled(true)
        #expect(!failureController.displayEnabled)
        failureController.refreshOptions()
        #expect(!failureController.displayAvailable)
        failureController.setDisplayEnabled(true)
        #expect(!failureController.displayEnabled)

        takeoverSession.shutdown()
        failureSession.shutdown()
    }
}

@MainActor
private final class ControlledRecoveryWatchdog: ThermalRecoveryWatchdog {
    private let onTermination: @MainActor @Sendable () -> Void
    private(set) var isRunning = true

    init(onTermination: @escaping @MainActor @Sendable () -> Void) {
        self.onTermination = onTermination
    }

    func close() { isRunning = false }

    func exitUnexpectedly() {
        isRunning = false
        onTermination()
    }
}

@MainActor
private final class ThermalRecoveryModuleState: ObservableObject {
    @Published var enabled: Set<AppModule> = [.fanControl]
}

private func thermalRecoveryTestDirectory() throws -> URL {
    FileManager.default.temporaryDirectory
        .appendingPathComponent("thermal-recovery-\(UUID().uuidString)", isDirectory: true)
}

private func thermalRecoveryTestIdentity(_ pid: Int32, seconds: UInt64 = 1) -> ThermalProcessIdentity {
    ThermalProcessIdentity(pid: pid, uid: 501, seconds: seconds, microseconds: 100)
}

private func thermalRecoveryHotSample(
    startedAt: ContinuousClock.Instant, sampledAt: Date = Date(timeIntervalSince1970: 0),
    celsius: Double = 90
) -> HardwareSnapshot {
    HardwareSnapshot(
        model: "TestMac", pressure: .nominal,
        temperature: TemperatureReading(label: "CPU", celsius: celsius),
        fans: .fanless, sampledAt: sampledAt, samplingStartedAt: startedAt)
}

@MainActor
private func emptyRecoveryDependencies(_ directory: URL) -> ThermalRecoverySession.Dependencies {
    ThermalRecoverySession.Dependencies(
        directory: { directory },
        canBackground: { _ in false },
        background: { _ in false },
        restoreProcess: { _ in true },
        readDisplay: { nil },
        setDisplay: { _, _, _ in .targetUnavailable },
        startWatchdog: { _, onTermination in ControlledRecoveryWatchdog(onTermination: onTermination) })
}
