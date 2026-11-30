import Foundation
import Testing

@testable import HalcyonCore
@testable import HalcyonApp

@Suite
struct ModuleServicesTests {
    @Test
    func unavailableSpaceLensNeverReturnsAnEmptySuccess() async {
        let service = UnavailableSpaceLensService()
        #expect(service.availability == .unavailable(reason: String(localized: "后端尚未接入")))
        do {
            for try await _ in service.scan(.startupVolume) {
                Issue.record("Unavailable backend emitted a scan event")
            }
            Issue.record("Unavailable scan succeeded")
        } catch {
            #expect(error as? ModuleServiceError == .unavailable)
        }
    }

    @Test
    func unavailableToolsReportEveryToolToEachSubscriberAndRejectBothCommands() async {
        let service = UnavailableDailyToolsService()
        #expect(service.availability == .unavailable(reason: String(localized: "后端尚未接入")))
        for _ in 0..<2 {
            var snapshots = 0
            for await states in service.states {
                snapshots += 1
                #expect(Set(states.keys) == Set(DailyTool.allCases))
                for tool in DailyTool.allCases {
                    #expect(states[tool] == .unavailable(reason: String(localized: "后端尚未接入")))
                }
            }
            #expect(snapshots == 1)
        }
        for tool in DailyTool.allCases {
            do {
                try await service.activate(tool, until: nil)
                Issue.record("Unavailable tool activated")
            } catch { #expect(error as? ModuleServiceError == .unavailable) }
            do {
                try await service.deactivate(tool)
                Issue.record("Unavailable tool deactivated")
            } catch { #expect(error as? ModuleServiceError == .unavailable) }
        }
    }

    @Test
    func sizeOrderingKeepsUnknownAfterZeroAndProtectionIntactAtEveryLevel() {
        let small = SpaceLensNode(id: URL(fileURLWithPath: "/small"), name: "Small", size: 0)
        let unknown = SpaceLensNode(
            id: URL(fileURLWithPath: "/unknown"), name: "Unknown", size: nil)
        let large = SpaceLensNode(
            id: URL(fileURLWithPath: "/large"), name: "Large", size: 100,
            children: [unknown, small], isProtected: true)
        let root = SpaceLensNode(
            id: URL(fileURLWithPath: "/"), name: "Root", size: nil,
            children: [unknown, small, large]
        ).sortedBySize()
        #expect(root.children.map(\.id) == [large.id, small.id, unknown.id])
        #expect(root.children[0].children.map(\.id) == [small.id, unknown.id])
        #expect(root.children[0].isProtected)
        #expect(root.size == nil)
    }

    @Test @MainActor
    func readyScanConsumesProgressAndRealResult() async {
        let root = SpaceLensNode(id: URL(fileURLWithPath: "/fixture"), name: "Fixture", size: 120)
        let denied = URL(fileURLWithPath: "/fixture/denied")
        let service = ScriptedSpaceLensService(events: [
            .progress(scannedBytes: 120, items: 3), .finished(root: root, unreadable: [denied]),
        ])
        let model = SpaceLensViewModel()
        await model.start(.folder(root.id), service: service).value
        #expect(model.phase == .finished(root: root, unreadable: [denied]))
        #expect(!model.isScanning)
    }

    @Test @MainActor
    func permissionRefusalAndIncompleteStreamsAreRealFailures() async {
        let model = SpaceLensViewModel()
        await model.start(
            .startupVolume,
            service: ScriptedSpaceLensService(
                availability: .needsPermission(detail: "Permission required"), events: [])
        ).value
        #expect(model.phase == .failed("Permission required"))
        await model.start(.startupVolume, service: ScriptedSpaceLensService(events: [])).value
        #expect(
            model.phase == .failed(ModuleServiceError.scanEndedWithoutResult.localizedDescription))
    }

    @Test @MainActor
    func cancellingScanTerminatesStreamAndRejectsLateResults() async {
        let service = SuspendedSpaceLensService()
        let model = SpaceLensViewModel()
        let work = model.start(.startupVolume, service: service)
        for await _ in service.started { break }
        #expect(model.phase == .scanning(bytes: nil, items: nil))
        service.continuation.yield(.progress(scannedBytes: 42, items: 2))
        model.cancel()
        await work.value
        #expect(model.phase == .cancelled)
        let result = service.continuation.yield(
            .finished(
                root: SpaceLensNode(id: URL(fileURLWithPath: "/late"), name: "Late", size: 42),
                unreadable: []))
        if case .terminated = result {
        } else {
            Issue.record("Cancelled stream still accepts events")
        }
        #expect(model.phase == .cancelled)
    }

    @Test @MainActor
    func readyScanFailuresDoNotBecomeAnEmptyResult() async {
        let model = SpaceLensViewModel()
        await model.start(
            .startupVolume,
            service: ScriptedSpaceLensService(
                events: [], failure: FixtureFailure.denied)
        ).value
        #expect(model.phase == .failed(FixtureFailure.denied.localizedDescription))
    }

    @Test @MainActor
    func toolCommandsNeverInventAReadbackStateAndSurfaceFailures() async throws {
        let model = DailyToolsViewModel(states: [.keepAwake: .inactive])
        let service = ScriptedDailyToolsService(snapshots: [])
        let deadline = Date(timeIntervalSince1970: 1_800_000_000)
        let activation = try #require(
            model.change(.keepAwake, active: true, until: deadline, service: service))
        #expect(model.pendingTools == [.keepAwake])
        #expect(model.states[.keepAwake] == .inactive)
        await activation.value
        #expect(model.states[.keepAwake] == .inactive)
        #expect(model.pendingTools.isEmpty)
        #expect(await service.requests == [.activate(.keepAwake, deadline)])
        let failingService = ScriptedDailyToolsService(snapshots: [], failure: .denied)
        let deactivation = try #require(
            model.change(.keepAwake, active: false, until: nil, service: failingService))
        await deactivation.value
        #expect(model.errors[.keepAwake] == FixtureFailure.denied.localizedDescription)
        #expect(model.states[.keepAwake] == .inactive)
    }

    @Test @MainActor
    func toolSnapshotsIncludeActualExpiryAndFailureAndDetectDisconnection() async {
        let expiry = Date(timeIntervalSince1970: 1_800_000_000)
        let snapshot: [DailyTool: DailyToolState] = [
            .keepAwake: .active(until: expiry), .hideDesktopIcons: .inactive,
            .showHiddenFiles: .failed("Readback refused"),
        ]
        let model = DailyToolsViewModel()
        await model.observe(ScriptedDailyToolsService(snapshots: [snapshot]))
        #expect(model.states == snapshot)
        #expect(model.observationError != nil)
        #expect(
            model.change(
                .hideDesktopIcons, active: true, until: nil,
                service: ScriptedDailyToolsService(snapshots: [])) == nil)
    }

    @Test @MainActor
    func unavailableToolSnapshotsDoNotReportAConnectionFailureOrAllowCommands() async {
        let service = UnavailableDailyToolsService()
        let model = DailyToolsViewModel()
        await model.observe(service)
        #expect(model.observationError == nil)
        #expect(model.change(.keepAwake, active: true, until: nil, service: service) == nil)
        #expect(model.pendingTools.isEmpty)
    }

    @Test @MainActor
    func leavingToolsCancelsCommandsAndIgnoresLateErrors() async throws {
        let service = SuspendedDailyToolsService()
        let model = DailyToolsViewModel(states: [.keepAwake: .inactive])
        let work = try #require(
            model.change(.keepAwake, active: true, until: nil, service: service))
        for await _ in service.started { break }
        model.stop()
        await service.releaseCommand()
        await work.value
        #expect(model.errors.isEmpty)
        #expect(model.pendingTools.isEmpty)
        #expect(model.states[.keepAwake] == .inactive)
    }

    @Test @MainActor
    func newToolObservationDiscardsPreviousServiceReadback() async {
        let model = DailyToolsViewModel(states: ModuleSnapshotFixtures.toolStates)
        await model.observe(ScriptedDailyToolsService(snapshots: []))
        #expect(model.states.isEmpty)
        #expect(model.observationError != nil)
    }

    @Test @MainActor
    func snapshotToolsConsumeTheFirstCompleteReadbackAndEndObservation() async throws {
        let expected = ModuleSnapshotFixtures.toolStates
        let (ended, termination) = AsyncStream<Void>.makeStream()
        let service = ScriptedDailyToolsService(
            snapshots: [
                [.keepAwake: .inactive],
                expected,
                Dictionary(uniqueKeysWithValues: DailyTool.allCases.map { ($0, .inactive) }),
            ], staysOpen: true,
            onTermination: {
                termination.yield(())
                termination.finish()
            })
        let model = try await ModuleSnapshotFixtures.dailyToolsModel(service: service)
        #expect(model.states == expected)
        #expect(model.observationError == nil)
        #expect(model.pendingTools.isEmpty)
        var endings = ended.makeAsyncIterator()
        #expect(await endings.next() != nil)
    }

    @Test
    func keepAwakeDurationsUseTheSuppliedClockAndUntilQuitIsUnbounded() {
        let now = Date(timeIntervalSince1970: 1_800_000_000)
        #expect(KeepAwakeDuration.fifteenMinutes.deadline(from: now) == now.addingTimeInterval(900))
        #expect(
            KeepAwakeDuration.thirtyMinutes.deadline(from: now) == now.addingTimeInterval(1_800))
        #expect(KeepAwakeDuration.oneHour.deadline(from: now) == now.addingTimeInterval(3_600))
        #expect(KeepAwakeDuration.untilQuit.deadline(from: now) == nil)
    }
}

private enum FixtureFailure: LocalizedError, Sendable {
    case denied
    var errorDescription: String? { "Fixture denied" }
}

private final class ScriptedSpaceLensService: SpaceLensService {
    let availability: ModuleBackendAvailability
    let events: [SpaceLensEvent]
    let failure: FixtureFailure?

    init(
        availability: ModuleBackendAvailability = .ready, events: [SpaceLensEvent],
        failure: FixtureFailure? = nil
    ) {
        self.availability = availability
        self.events = events
        self.failure = failure
    }

    func scan(_ scope: SpaceLensScope) -> AsyncThrowingStream<SpaceLensEvent, Error> {
        AsyncThrowingStream { continuation in
            for event in events { continuation.yield(event) }
            continuation.finish(throwing: failure)
        }
    }
}

private final class SuspendedSpaceLensService: SpaceLensService {
    let availability: ModuleBackendAvailability = .ready
    let stream: AsyncThrowingStream<SpaceLensEvent, Error>
    let continuation: AsyncThrowingStream<SpaceLensEvent, Error>.Continuation
    let started: AsyncStream<Void>
    private let startedContinuation: AsyncStream<Void>.Continuation

    init() {
        let (stream, continuation) =
            AsyncThrowingStream<SpaceLensEvent, Error>.makeStream()
        self.stream = stream
        self.continuation = continuation
        continuation.onTermination = { _ in continuation.finish() }
        (started, startedContinuation) = AsyncStream.makeStream()
    }

    func scan(_ scope: SpaceLensScope) -> AsyncThrowingStream<SpaceLensEvent, Error> {
        startedContinuation.yield(())
        return stream
    }
}

private actor ScriptedDailyToolsService: DailyToolsService {
    enum Request: Equatable {
        case activate(DailyTool, Date?)
        case deactivate(DailyTool)
    }
    nonisolated let availability: ModuleBackendAvailability = .ready
    nonisolated let snapshots: [[DailyTool: DailyToolState]]
    nonisolated let staysOpen: Bool
    nonisolated let onTermination: (@Sendable () -> Void)?
    private let failure: FixtureFailure?
    private(set) var requests: [Request] = []

    init(
        snapshots: [[DailyTool: DailyToolState]], failure: FixtureFailure? = nil,
        staysOpen: Bool = false, onTermination: (@Sendable () -> Void)? = nil
    ) {
        self.snapshots = snapshots
        self.failure = failure
        self.staysOpen = staysOpen
        self.onTermination = onTermination
    }

    nonisolated var states: AsyncStream<[DailyTool: DailyToolState]> {
        let onTermination = self.onTermination
        return AsyncStream { continuation in
            continuation.onTermination = { _ in onTermination?() }
            for snapshot in snapshots { continuation.yield(snapshot) }
            if !staysOpen { continuation.finish() }
        }
    }

    func activate(_ tool: DailyTool, until: Date?) async throws {
        requests.append(.activate(tool, until))
        if let failure { throw failure }
    }

    func deactivate(_ tool: DailyTool) async throws {
        requests.append(.deactivate(tool))
        if let failure { throw failure }
    }
}

private actor SuspendedDailyToolsService: DailyToolsService {
    nonisolated let availability: ModuleBackendAvailability = .ready
    nonisolated let started: AsyncStream<Void>
    private let startedContinuation: AsyncStream<Void>.Continuation
    private var command: CheckedContinuation<Void, Never>?

    init() { (started, startedContinuation) = AsyncStream.makeStream() }

    nonisolated var states: AsyncStream<[DailyTool: DailyToolState]> {
        AsyncStream { $0.finish() }
    }

    func activate(_ tool: DailyTool, until: Date?) async throws {
        await withCheckedContinuation { continuation in
            command = continuation
            startedContinuation.yield(())
        }
        throw FixtureFailure.denied
    }

    func deactivate(_ tool: DailyTool) async throws { throw FixtureFailure.denied }

    func releaseCommand() {
        command?.resume()
        command = nil
    }
}

/// Test-only, deterministic ready backends for offscreen screenshots. No real file or setting IO.
enum ModuleSnapshotFixtures {
    static let expiry = Date(timeIntervalSince1970: 1_800_003_600)
    static let unreadable = [URL(fileURLWithPath: "/Snapshot Volume/Private")]
    static let root = SpaceLensNode(
        id: URL(fileURLWithPath: "/Snapshot Volume"), name: "Snapshot Volume", size: 12_800_000_000,
        children: [
            SpaceLensNode(
                id: URL(fileURLWithPath: "/Snapshot Volume/Projects"), name: "Projects",
                size: 8_000_000_000,
                children: [
                    SpaceLensNode(
                        id: URL(fileURLWithPath: "/Snapshot Volume/Projects/Archive"),
                        name: "Archive", size: 2_000_000_000)
                ]),
            SpaceLensNode(
                id: URL(fileURLWithPath: "/Snapshot Volume/System"), name: "System",
                size: 4_800_000_000, isProtected: true),
            SpaceLensNode(
                id: URL(fileURLWithPath: "/Snapshot Volume/Private"), name: "Private", size: nil),
        ])
    static let toolStates: [DailyTool: DailyToolState] = [
        .keepAwake: .active(until: expiry),
        .hideDesktopIcons: .inactive,
        .showHiddenFiles: .failed("Backend could not confirm the setting."),
    ]
    static let spaceLensService: any SpaceLensService = ScriptedSpaceLensService(events: [
        .progress(scannedBytes: 12_800_000_000, items: 5),
        .finished(root: root, unreadable: unreadable),
    ])
    static let dailyToolsService: any DailyToolsService = ScriptedDailyToolsService(
        snapshots: [toolStates], staysOpen: true)

    /// End the fixture subscription before AppKit enters synchronous nested rendering loops.
    @MainActor
    static func dailyToolsModel(
        service: any DailyToolsService = dailyToolsService
    ) async throws -> DailyToolsViewModel {
        var readback: [DailyTool: DailyToolState]?
        for await snapshot in service.states {
            guard DailyTool.allCases.allSatisfy({ snapshot[$0] != nil }) else { continue }
            readback = snapshot
            break
        }
        return DailyToolsViewModel(states: try #require(readback))
    }
}
