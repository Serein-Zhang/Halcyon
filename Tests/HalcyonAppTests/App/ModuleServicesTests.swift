import Foundation
import HalcyonPlatform
import Testing

@testable import HalcyonCore
@testable import HalcyonApp

@Suite
struct ModuleServicesTests {
    @Test
    func unavailableSweepNeverReturnsAnEmptySuccess() async {
        let service = UnavailableSweepService()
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

    @Test @MainActor
    func unavailableToolsReportEveryToolToEachSubscriberAndRejectAllCommands() async {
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
        for effect: DailyToolEffect in [.keepAwake(.system), .hideDesktopIcons, .cleanKeyboard] {
            await #expect(throws: ModuleServiceError.unavailable) {
                try await service.activate(effect, until: nil)
            }
            await #expect(throws: ModuleServiceError.unavailable) {
                try await service.deactivate(effect.tool)
            }
        }
        for action in DailyToolAction.allCases {
            await #expect(throws: ModuleServiceError.unavailable) {
                try await service.perform(DailyToolActionRequest(action))
            }
        }
    }

    @Test
    func aggregateAndUnknownNodesRemainUnselectableAndUnknown() {
        let root = URL(fileURLWithPath: "/fixture", isDirectory: true)
        let unknown = SweepNode(
            id: .item(root.appendingPathComponent("unknown")), name: "Unknown",
            kind: .file, usage: nil, safety: .safe)
        let aggregate = SweepNode(
            id: .aggregate(parent: root), name: "", kind: .aggregate,
            usage: SweepUsage(allocated: 20, logical: 40), isComplete: false,
            itemCount: 2, safety: .protectedReadOnly)

        #expect(unknown.usage == nil)
        #expect(unknown.url != nil)
        #expect(aggregate.url == nil)
        #expect(!aggregate.canClean)
        #expect(aggregate.usage?.allocated == 20)
    }

    @Test @MainActor
    func readyScanConsumesProgressAndRealResult() async {
        let coverage = SweepScanCoverage(permissionDenied: 1, otherUnreadable: 2, skippedMounts: 3)
        let result = sweepFixtureResult(coverage: coverage)
        let progress = SweepScanProgress(
            usage: SweepUsage(allocated: 120, logical: 240), items: 3)
        let service = ScriptedSweepService(events: [.progress(progress), .finished(result)])
        let model = SweepViewModel()
        await model.start(
            .folder(URL(fileURLWithPath: "/Snapshot Volume", isDirectory: true)),
            service: service).value

        guard case .finished(let actual) = model.phase else {
            Issue.record("A completed scan did not produce a result")
            return
        }
        #expect(actual.id == result.id)
        #expect(actual.root == result.root)
        #expect(actual.coverage == coverage)
        // The finished result replaces the progress snapshot and its partial tree.
        #expect(model.scanProgress == nil)
        #expect(!model.isScanning)
    }

    @Test @MainActor
    func dismissingDirectDeletionConfirmationLeavesTheSelectedFileUntouched() async throws {
        let fixtureRoot = URL(fileURLWithPath: FileManager.default.currentDirectoryPath)
            .appendingPathComponent(".build", isDirectory: true)
            .appendingPathComponent("sweep-app-confirm-\(UUID().uuidString)", isDirectory: true)
        let file = fixtureRoot.appendingPathComponent("fixture.bin")
        try FileManager.default.createDirectory(at: fixtureRoot, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: fixtureRoot) }
        try Data(repeating: 0x5A, count: 4_096).write(to: file)

        let service = ConfirmationOnlySweepService()
        let model = SweepViewModel()
        await model.start(.folder(fixtureRoot), service: service).value
        guard case .finished(let result) = model.phase,
            let node = result.root.children.first(where: { $0.url == file })
        else {
            Issue.record("The live scan did not expose its fixture file")
            return
        }
        #expect(node.canClean)
        model.setSelected(true, node: node)
        await model.requestDirectDeletion(using: service)

        guard let prompt = model.pendingDirectDeletion else {
            Issue.record("Direct deletion did not request a second confirmation")
            return
        }
        #expect(prompt.count == 1)
        #expect(prompt.allocatedBytes >= 0)
        model.dismissDirectDeletion()
        #expect(model.pendingDirectDeletion?.count == nil)
        #expect(FileManager.default.fileExists(atPath: file.path))
    }

    @Test @MainActor
    func permissionRefusalAndIncompleteStreamsAreRealFailures() async {
        let model = SweepViewModel()
        await model.start(
            .startupVolume,
            service: ScriptedSweepService(
                availability: .needsPermission(detail: "Permission required"), events: [])
        ).value
        guard case .failed(let permissionMessage) = model.phase else {
            Issue.record("Permission refusal was not surfaced")
            return
        }
        #expect(permissionMessage == "Permission required")

        await model.start(.startupVolume, service: ScriptedSweepService(events: [])).value
        guard case .failed(let incompleteMessage) = model.phase else {
            Issue.record("An incomplete stream was not surfaced")
            return
        }
        #expect(incompleteMessage == SweepFailure.scanEndedWithoutResult.userMessage)
    }

    @Test @MainActor
    func cancellingScanTerminatesStreamAndRejectsLateResults() async {
        let service = SuspendedSweepService()
        let model = SweepViewModel()
        let work = model.start(.startupVolume, service: service)
        for await _ in service.started { break }
        #expect(model.isScanning)
        model.cancelScan()
        await work.value
        if case .cancelled = model.phase {
        } else {
            Issue.record("The cancelled scan did not enter the cancelled state")
        }
        let result = service.continuation.yield(.finished(sweepFixtureResult()))
        if case .terminated = result {
        } else {
            Issue.record("Cancelled stream still accepts events")
        }
        if case .cancelled = model.phase {
        } else {
            Issue.record("A late result replaced the cancelled state")
        }
    }

    @Test @MainActor
    func readyScanFailuresDoNotBecomeAnEmptyResult() async {
        let model = SweepViewModel()
        await model.start(
            .startupVolume,
            service: ScriptedSweepService(events: [], failure: FixtureFailure.denied)
        ).value
        guard case .failed(let message) = model.phase else {
            Issue.record("A scan failure became an empty result")
            return
        }
        #expect(message == FixtureFailure.denied.localizedDescription)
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
        #expect(await service.requests == [.activate(.keepAwake(.system), deadline)])
        let failingService = ScriptedDailyToolsService(snapshots: [], failure: .denied)
        let recoverableState = DailyToolState.failed("Readback refused", canRestore: true)
        let recoveryModel = DailyToolsViewModel(states: [.keepAwake: recoverableState])
        let deactivation = try #require(
            recoveryModel.change(.keepAwake, active: false, until: nil, service: failingService))
        await deactivation.value
        #expect(recoveryModel.errors[.keepAwake] == FixtureFailure.denied.localizedDescription)
        #expect(recoveryModel.states[.keepAwake] == recoverableState)
    }

    @Test @MainActor
    func toolSnapshotsIncludeActualExpiryAndFailureAndDetectDisconnection() async throws {
        let expiry = Date(timeIntervalSince1970: 1_800_000_000)
        let snapshot: [DailyTool: DailyToolState] = [
            .keepAwake: .active(effect: .keepAwake(.display), until: expiry),
            .hideDesktopIcons: .inactive, .cleanKeyboard: .failed("Readback refused"),
        ]
        let model = DailyToolsViewModel()
        await model.observe(ScriptedDailyToolsService(snapshots: [snapshot]))
        #expect(model.states == snapshot)
        #expect(model.observationError != nil)
        #expect(
            model.change(
                .hideDesktopIcons, active: true, until: nil,
                service: ScriptedDailyToolsService(snapshots: [])) == nil)
        let recovery = ScriptedDailyToolsService(snapshots: [])
        let request = try #require(model.change(.keepAwake, active: false, until: nil, service: recovery))
        await request.value
        #expect(await recovery.requests == [.deactivate(.keepAwake)])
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

private final class ScriptedSweepService: SweepService, @unchecked Sendable {
    let availability: ModuleBackendAvailability
    let events: [SweepScanEvent]
    let failure: FixtureFailure?

    init(
        availability: ModuleBackendAvailability = .ready, events: [SweepScanEvent],
        failure: FixtureFailure? = nil
    ) {
        self.availability = availability
        self.events = events
        self.failure = failure
    }

    func scan(_ scope: SweepScope) -> AsyncThrowingStream<SweepScanEvent, Error> {
        AsyncThrowingStream { continuation in
            for event in events { continuation.yield(event) }
            if let failure {
                continuation.finish(throwing: failure)
            } else {
                continuation.finish()
            }
        }
    }

    func prepareSelection(scanID: UUID, paths: Set<URL>) async throws -> SweepSelection {
        preconditionFailure("Selection preparation was not expected in this scan fixture")
    }

    func prepareDirectDeletion(_ selection: SweepSelection) async throws -> SweepConfirmation {
        preconditionFailure("Direct deletion was not expected in this scan fixture")
    }

    func clean(_ selection: SweepSelection, using method: SweepCleanupMethod) throws -> SweepBatch {
        preconditionFailure("Cleanup was not expected in this scan fixture")
    }

    func undo(_ receipt: SweepUndoReceipt) throws -> SweepBatch {
        preconditionFailure("Undo was not expected in this scan fixture")
    }
}

private final class ConfirmationOnlySweepService: SweepService, @unchecked Sendable {
    private let live = LiveSweepService()

    var availability: ModuleBackendAvailability { live.availability }

    func scan(_ scope: SweepScope) -> AsyncThrowingStream<SweepScanEvent, Error> {
        live.scan(scope)
    }

    func prepareSelection(scanID: UUID, paths: Set<URL>) async throws -> SweepSelection {
        try await live.prepareSelection(scanID: scanID, paths: paths)
    }

    func prepareDirectDeletion(_ selection: SweepSelection) async throws -> SweepConfirmation {
        try await live.prepareDirectDeletion(selection)
    }

    func clean(_ selection: SweepSelection, using method: SweepCleanupMethod) throws -> SweepBatch {
        throw ModuleServiceError.unavailable
    }

    func undo(_ receipt: SweepUndoReceipt) throws -> SweepBatch {
        throw ModuleServiceError.unavailable
    }
}

private final class SuspendedSweepService: SweepService, @unchecked Sendable {
    let availability: ModuleBackendAvailability = .ready
    let stream: AsyncThrowingStream<SweepScanEvent, Error>
    let continuation: AsyncThrowingStream<SweepScanEvent, Error>.Continuation
    let started: AsyncStream<Void>
    private let startedContinuation: AsyncStream<Void>.Continuation

    init() {
        let (stream, continuation) = AsyncThrowingStream<SweepScanEvent, Error>.makeStream()
        self.stream = stream
        self.continuation = continuation
        continuation.onTermination = { _ in continuation.finish() }
        (started, startedContinuation) = AsyncStream.makeStream()
    }

    func scan(_ scope: SweepScope) -> AsyncThrowingStream<SweepScanEvent, Error> {
        startedContinuation.yield(())
        return stream
    }

    func prepareSelection(scanID: UUID, paths: Set<URL>) async throws -> SweepSelection {
        preconditionFailure("Selection preparation was not expected in this scan fixture")
    }

    func prepareDirectDeletion(_ selection: SweepSelection) async throws -> SweepConfirmation {
        preconditionFailure("Direct deletion was not expected in this scan fixture")
    }

    func clean(_ selection: SweepSelection, using method: SweepCleanupMethod) throws -> SweepBatch {
        preconditionFailure("Cleanup was not expected in this scan fixture")
    }

    func undo(_ receipt: SweepUndoReceipt) throws -> SweepBatch {
        preconditionFailure("Undo was not expected in this scan fixture")
    }
}

private func sweepFixtureResult(
    id: UUID = UUID(),
    coverage: SweepScanCoverage = SweepScanCoverage()
) -> SweepScanResult {
    let rootURL = URL(fileURLWithPath: "/Snapshot Volume", isDirectory: true)
    let cacheURL = rootURL.appendingPathComponent("Caches", isDirectory: true)
    let cache = SweepNode(
        id: .item(cacheURL), name: "Caches", kind: .folder,
        usage: SweepUsage(allocated: 2_000_000_000, logical: 2_400_000_000),
        itemCount: 2, safety: .safe)
    let protectedURL = rootURL.appendingPathComponent("System", isDirectory: true)
    let protected = SweepNode(
        id: .item(protectedURL), name: "System", kind: .folder,
        usage: SweepUsage(allocated: 4_800_000_000, logical: 5_000_000_000),
        safety: .protectedReadOnly)
    let unknownURL = rootURL.appendingPathComponent("Private", isDirectory: true)
    let unknown = SweepNode(
        id: .item(unknownURL), name: "Private", kind: .folder, usage: nil,
        isComplete: false, safety: .protectedReadOnly)
    let aggregate = SweepNode(
        id: .aggregate(parent: rootURL), name: "", kind: .aggregate,
        usage: SweepUsage(allocated: 1_000_000, logical: 1_200_000),
        isComplete: false, itemCount: 2, safety: .protectedReadOnly)
    let root = SweepNode(
        id: .item(rootURL), name: "Snapshot Volume", kind: .folder,
        usage: SweepUsage(allocated: 12_800_000_000, logical: 14_000_000_000),
        isComplete: false, itemCount: 5, children: [cache, protected, unknown, aggregate],
        safety: .protectedReadOnly)
    return SweepScanResult(id: id, root: root, coverage: coverage)
}

private actor ScriptedDailyToolsService: DailyToolsService {
    enum Request: Equatable {
        case activate(DailyToolEffect, Date?)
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

    func activate(_ effect: DailyToolEffect, until: Date?) async throws {
        requests.append(.activate(effect, until))
        if let failure { throw failure }
    }

    func deactivate(_ tool: DailyTool) async throws {
        requests.append(.deactivate(tool))
        if let failure { throw failure }
    }

    nonisolated var actionProgress: DailyToolActionProgress { DailyToolActionProgress() }

    nonisolated func actionAvailability(_ action: DailyToolAction) -> DailyToolActionAvailability {
        action == .lockScreen
            ? .unavailable(reason: String(localized: "锁定屏幕需要辅助功能权限。"), permission: .accessibility)
            : .ready
    }

    func perform(_ request: DailyToolActionRequest) async throws -> DailyToolActionResult {
        if let failure { throw failure }
        return .completed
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

    func activate(_ effect: DailyToolEffect, until: Date?) async throws {
        await withCheckedContinuation { continuation in
            command = continuation
            startedContinuation.yield(())
        }
        throw FixtureFailure.denied
    }

    func deactivate(_ tool: DailyTool) async throws { throw FixtureFailure.denied }

    nonisolated var actionProgress: DailyToolActionProgress { DailyToolActionProgress() }

    nonisolated func actionAvailability(_ action: DailyToolAction) -> DailyToolActionAvailability {
        .unavailable(reason: FixtureFailure.denied.localizedDescription)
    }

    func perform(_ request: DailyToolActionRequest) async throws -> DailyToolActionResult {
        throw FixtureFailure.denied
    }

    func releaseCommand() {
        command?.resume()
        command = nil
    }
}

/// Test-only, deterministic ready backends for offscreen screenshots. No real file or setting IO.
enum ModuleSnapshotFixtures {
    static let toolNow = Date(timeIntervalSince1970: 1_800_000_000)
    static let expiry = toolNow.addingTimeInterval(3_600)
    static let result = sweepFixtureResult(
        coverage: SweepScanCoverage(
            permissionDenied: 1, otherUnreadable: 1, skippedMounts: 1,
            unreadableExamples: [URL(fileURLWithPath: "/Snapshot Volume/Private")]))
    static let toolStates: [DailyTool: DailyToolState] = [
        .keepAwake: .active(effect: .keepAwake(.display), until: expiry),
        .hideDesktopIcons: .inactive,
        .cleanKeyboard: .unavailable(
            reason: String(localized: "键盘清洁需要输入监控权限。"), permission: .inputMonitoring),
    ]
    static let sweepService: any SweepService = ScriptedSweepService(events: [
        .progress(SweepScanProgress(
            usage: SweepUsage(allocated: 12_800_000_000, logical: 14_000_000_000), items: 5)),
        .finished(result),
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
