import Foundation
import Testing
import HalcyonPlatform
@testable import HalcyonApp

@Suite
struct SweepBoostModelTests {
    @Test
    @MainActor
    func startsIdleWithoutSnapshotOrSelection() {
        let model = SweepBoostModel()

        #expect(model.phase == .idle)
        #expect(model.snapshot == nil)
        #expect(model.selection.isEmpty)
        #expect(model.reports == nil)
        #expect(model.apps.isEmpty)
        #expect(!model.canQuitSelection)
    }

    @Test
    @MainActor
    func nilMeasurementMarksUnavailableAndClearsSelection() async {
        let app = boostApp("Alpha", pid: 501, startSeconds: 100, cpu: 30, memory: 100)
        let probe = SweepBoostModelProbe(measurements: [
            .value(boostSnapshot([app], measuredAt: Date(timeIntervalSince1970: 100))),
            .value(nil),
        ])
        let model = makeModel(using: probe)

        let firstRefresh = model.refresh()
        #expect(firstRefresh != nil)
        await firstRefresh?.value
        model.setSelected(true, for: app)
        #expect(model.selection == [app.identity])

        let secondRefresh = model.refresh()
        #expect(secondRefresh != nil)
        await secondRefresh?.value

        #expect(model.phase == .unavailable)
        #expect(model.snapshot == nil)
        #expect(model.selection.isEmpty)
        #expect(model.selectedApps.isEmpty)
    }

    @Test
    @MainActor
    func refreshRetainsOnlyExactProcessIdentities() async {
        let replaced = boostApp("Old", pid: 601, startSeconds: 100, cpu: 60, memory: 200)
        let retained = boostApp("Retained", pid: 602, startSeconds: 110, cpu: 30, memory: 100)
        let samePIDDifferentLaunch = boostApp("New", pid: 601, startSeconds: 200, cpu: 10, memory: 50)
        let probe = SweepBoostModelProbe(measurements: [
            .value(boostSnapshot([replaced, retained], measuredAt: Date(timeIntervalSince1970: 100))),
            .value(boostSnapshot([samePIDDifferentLaunch, retained], measuredAt: Date(timeIntervalSince1970: 200))),
        ])
        let model = makeModel(using: probe)

        let firstRefresh = model.refresh()
        #expect(firstRefresh != nil)
        await firstRefresh?.value
        model.setSelected(true, for: replaced)
        model.setSelected(true, for: retained)

        let secondRefresh = model.refresh()
        #expect(secondRefresh != nil)
        await secondRefresh?.value

        #expect(model.selection == [retained.identity])
        #expect(model.selectedApps == [retained])
        #expect(replaced.identity.pid == samePIDDifferentLaunch.identity.pid)
        #expect(replaced.identity != samePIDDifferentLaunch.identity)
    }

    @Test
    @MainActor
    func changingSortReordersSnapshotWithoutMeasuringAgain() async {
        let highCPU = boostApp("High CPU", pid: 701, startSeconds: 100, cpu: 90, memory: 10)
        let highMemory = boostApp("High memory", pid: 702, startSeconds: 110, cpu: 50, memory: 30)
        let middleMemory = boostApp("Middle memory", pid: 703, startSeconds: 120, cpu: 20, memory: 20)
        let probe = SweepBoostModelProbe(measurements: [
            .value(boostSnapshot([highCPU, highMemory, middleMemory], measuredAt: Date(timeIntervalSince1970: 100))),
        ])
        let model = makeModel(using: probe)

        let refresh = model.refresh()
        #expect(refresh != nil)
        await refresh?.value
        #expect(model.apps == [highCPU, highMemory, middleMemory])

        model.sort = .memory

        #expect(model.apps == [highMemory, middleMemory, highCPU])
        #expect(probe.measureCalls == [.cpu])
    }

    @Test
    @MainActor
    func quitSelectedDoesNothingWhenSelectionIsEmpty() async {
        let probe = SweepBoostModelProbe(measurements: [])
        let model = makeModel(using: probe)

        await model.quitSelected(confirmed: [])

        #expect(probe.quitCalls.isEmpty)
        #expect(probe.measureCalls.isEmpty)
        #expect(model.reports == nil)
    }

    @Test
    @MainActor
    func quitSelectedUsesOnlyTheIntersectionOfSelectionAndConfirmation() async throws {
        let first = boostApp("First", pid: 751, startSeconds: 100, cpu: 90, memory: 300)
        let unselected = boostApp("Unselected", pid: 752, startSeconds: 110, cpu: 50, memory: 200)
        let selected = boostApp("Selected", pid: 753, startSeconds: 120, cpu: 10, memory: 100)
        let measuredAt = Date(timeIntervalSince1970: 100)
        let reports = [SweepBoostQuitReport(id: selected.identity, name: selected.name, outcome: .exited)]
        let probe = SweepBoostModelProbe(
            measurements: [
                .value(boostSnapshot([first, unselected, selected], measuredAt: measuredAt)),
                .value(boostSnapshot([], measuredAt: measuredAt.addingTimeInterval(1))),
            ],
            reports: reports)
        let model = makeModel(using: probe)

        let initialRefresh = model.refresh()
        #expect(initialRefresh != nil)
        await initialRefresh?.value
        model.setSelected(true, for: first)
        model.setSelected(true, for: selected)

        await model.quitSelected(confirmed: [unselected.identity])
        #expect(probe.quitCalls.isEmpty)
        #expect(probe.measureCalls == [.cpu])
        #expect(model.selection == [first.identity, selected.identity])

        await model.quitSelected(confirmed: [unselected.identity, selected.identity])
        try await probe.waitForMeasureCalls(2)
        await waitForPhase(model, .ready)

        #expect(probe.quitCalls == [[selected]])
        #expect(model.reports == reports)
        #expect(model.selection.isEmpty)
        #expect(probe.measureCalls == [.cpu, .cpu])
    }

    @Test
    @MainActor
    func quitDoesNotRefreshAfterPageStopsDuringQuit() async throws {
        let app = boostApp("Selected", pid: 851, startSeconds: 100, cpu: 30, memory: 100)
        let measuredAt = Date(timeIntervalSince1970: 100)
        let reports = [SweepBoostQuitReport(id: app.identity, name: app.name, outcome: .exited)]
        let probe = SweepBoostModelProbe(
            measurements: [.value(boostSnapshot([app], measuredAt: measuredAt))],
            reports: reports,
            suspendsQuit: true)
        let model = makeModel(using: probe)

        let initialRefresh = model.refresh()
        #expect(initialRefresh != nil)
        await initialRefresh?.value
        model.setSelected(true, for: app)

        let quitting = Task { await model.quitSelected(confirmed: [app.identity]) }
        try await probe.waitForQuitCalls(1)
        #expect(probe.measureCalls == [.cpu])

        model.stopMeasuring()
        probe.resumeNextQuit()
        await quitting.value

        #expect(probe.measureCalls == [.cpu])
        #expect(model.reports == reports)
        #expect(model.phase == .ready)
    }

    @Test
    @MainActor
    func quitSelectedUsesSnapshotOrderReportsResultsClearsSelectionAndRefreshesOnce() async throws {
        let first = boostApp("First", pid: 801, startSeconds: 100, cpu: 90, memory: 300)
        let second = boostApp("Second", pid: 802, startSeconds: 110, cpu: 50, memory: 200)
        let third = boostApp("Third", pid: 803, startSeconds: 120, cpu: 10, memory: 100)
        let measuredAt = Date(timeIntervalSince1970: 100)
        let reports = [
            SweepBoostQuitReport(id: first.identity, name: first.name, outcome: .exited),
            SweepBoostQuitReport(id: third.identity, name: third.name, outcome: .stillRunning),
        ]
        let probe = SweepBoostModelProbe(
            measurements: [
                .value(boostSnapshot([first, second, third], measuredAt: measuredAt)),
                .value(boostSnapshot([second], measuredAt: measuredAt.addingTimeInterval(1))),
            ],
            reports: reports)
        let model = makeModel(using: probe)

        let initialRefresh = model.refresh()
        #expect(initialRefresh != nil)
        await initialRefresh?.value
        model.setSelected(true, for: third)
        model.setSelected(true, for: first)

        await model.quitSelected(confirmed: [first.identity, third.identity])
        try await probe.waitForMeasureCalls(2)
        await waitForPhase(model, .ready)

        #expect(probe.quitCalls == [[first, third]])
        #expect(model.reports == reports)
        #expect(model.selection.isEmpty)
        #expect(probe.measureCalls == [.cpu, .cpu])
        #expect(model.apps == [second])
    }

    @Test
    @MainActor
    func cancellingReturnedMeasurementRestoresPhaseAndDiscardsResult() async throws {
        let original = boostApp("Original", pid: 951, startSeconds: 100, cpu: 30, memory: 100)
        let stale = boostApp("Stale", pid: 952, startSeconds: 200, cpu: 80, memory: 200)
        let originalSnapshot = boostSnapshot([original], measuredAt: Date(timeIntervalSince1970: 100))
        let probe = SweepBoostModelProbe(measurements: [.value(originalSnapshot), .suspended])
        let model = makeModel(using: probe)

        let initialRefresh = model.refresh()
        #expect(initialRefresh != nil)
        await initialRefresh?.value
        let measuring = model.refresh()
        #expect(measuring != nil)
        try await probe.waitForMeasureCalls(2)

        measuring?.cancel()
        await waitForPhase(model, .ready)
        #expect(model.snapshot == originalSnapshot)

        probe.resumeNextMeasurement(with: boostSnapshot([stale], measuredAt: Date(timeIntervalSince1970: 200)))
        await measuring?.value

        #expect(model.phase == .ready)
        #expect(model.snapshot == originalSnapshot)
    }

    @Test
    @MainActor
    func measuringDisablesQuitWhilePreservingCurrentSelection() async throws {
        let app = boostApp("Selected", pid: 901, startSeconds: 100, cpu: 30, memory: 100)
        let probe = SweepBoostModelProbe(measurements: [
            .value(boostSnapshot([app], measuredAt: Date(timeIntervalSince1970: 100))),
            .suspended,
        ])
        let model = makeModel(using: probe)

        let initialRefresh = model.refresh()
        #expect(initialRefresh != nil)
        await initialRefresh?.value
        model.setSelected(true, for: app)

        let measuring = model.refresh()
        #expect(measuring != nil)
        try await probe.waitForMeasureCalls(2)

        #expect(model.phase == .measuring)
        #expect(!model.canQuitSelection)
        #expect(model.selectedApps == [app])

        probe.resumeNextMeasurement(with: boostSnapshot([app], measuredAt: Date(timeIntervalSince1970: 200)))
        await measuring?.value
        #expect(model.phase == .ready)
    }

    @Test
    @MainActor
    func stoppingMeasurementDiscardsResultAndRestoresPreviousPhase() async throws {
        let original = boostApp("Original", pid: 1001, startSeconds: 100, cpu: 30, memory: 100)
        let stale = boostApp("Stale", pid: 1002, startSeconds: 200, cpu: 80, memory: 200)
        let originalSnapshot = boostSnapshot([original], measuredAt: Date(timeIntervalSince1970: 100))
        let probe = SweepBoostModelProbe(measurements: [.value(originalSnapshot), .suspended])
        let model = makeModel(using: probe)

        let initialRefresh = model.refresh()
        #expect(initialRefresh != nil)
        await initialRefresh?.value
        let measuring = model.refresh()
        #expect(measuring != nil)
        try await probe.waitForMeasureCalls(2)
        #expect(model.phase == .measuring)
        #expect(!model.canQuitSelection)

        model.stopMeasuring()
        #expect(model.phase == .ready)
        #expect(model.snapshot == originalSnapshot)

        probe.resumeNextMeasurement(with: boostSnapshot([stale], measuredAt: Date(timeIntervalSince1970: 200)))
        await measuring?.value

        #expect(model.phase == .ready)
        #expect(model.snapshot == originalSnapshot)
        #expect(model.apps == [original])
    }

    @Test
    @MainActor
    func stoppingMeasurementWithoutSnapshotRestoresIdleAndDiscardsResult() async throws {
        let stale = boostApp("Stale", pid: 1101, startSeconds: 200, cpu: 80, memory: 200)
        let probe = SweepBoostModelProbe(measurements: [.suspended])
        let model = makeModel(using: probe)

        let measuring = model.refresh()
        #expect(measuring != nil)
        try await probe.waitForMeasureCalls(1)
        model.stopMeasuring()
        #expect(model.phase == .idle)

        probe.resumeNextMeasurement(with: boostSnapshot([stale], measuredAt: Date(timeIntervalSince1970: 200)))
        await measuring?.value

        #expect(model.phase == .idle)
        #expect(model.snapshot == nil)
    }

    @Test
    @MainActor
    func refreshIfStaleSkipsFreshSnapshotAndMeasuresOldSnapshot() async throws {
        let app = boostApp("Measured", pid: 1201, startSeconds: 100, cpu: 30, memory: 100)
        let initialTime = Date(timeIntervalSince1970: 1_000)
        let probe = SweepBoostModelProbe(measurements: [
            .value(boostSnapshot([app], measuredAt: initialTime)),
            .value(boostSnapshot([app], measuredAt: initialTime.addingTimeInterval(40))),
        ])
        let model = makeModel(using: probe)

        let initialRefresh = model.refresh()
        #expect(initialRefresh != nil)
        await initialRefresh?.value

        model.refreshIfStale(maximumAge: 30, now: initialTime.addingTimeInterval(20))
        #expect(probe.measureCalls == [.cpu])

        model.refreshIfStale(maximumAge: 30, now: initialTime.addingTimeInterval(40))
        try await probe.waitForMeasureCalls(2)
        await waitForPhase(model, .ready)

        #expect(probe.measureCalls == [.cpu, .cpu])
        #expect(model.snapshot?.measuredAt == initialTime.addingTimeInterval(40))
    }
}

@MainActor
private final class SweepBoostModelProbe {
    enum Measurement {
        case value(SweepBoostSnapshot?)
        case suspended
    }

    private var measurements: [Measurement]
    private let reports: [SweepBoostQuitReport]
    private let suspendsQuit: Bool
    private var pendingMeasurements: [CheckedContinuation<SweepBoostSnapshot?, Never>] = []
    private var pendingQuits: [CheckedContinuation<[SweepBoostQuitReport], Never>] = []

    private(set) var measureCalls: [SweepBoostSort] = []
    private(set) var quitCalls: [[SweepBoostApp]] = []

    init(
        measurements: [Measurement],
        reports: [SweepBoostQuitReport] = [],
        suspendsQuit: Bool = false
    ) {
        self.measurements = measurements
        self.reports = reports
        self.suspendsQuit = suspendsQuit
    }

    func measure(sort: SweepBoostSort) async -> SweepBoostSnapshot? {
        measureCalls.append(sort)
        guard !measurements.isEmpty else { return nil }
        switch measurements.removeFirst() {
        case .value(let snapshot):
            return snapshot
        case .suspended:
            return await withCheckedContinuation { continuation in
                pendingMeasurements.append(continuation)
            }
        }
    }

    func quit(apps: [SweepBoostApp]) async -> [SweepBoostQuitReport] {
        quitCalls.append(apps)
        guard suspendsQuit else { return reports }
        return await withCheckedContinuation { continuation in
            pendingQuits.append(continuation)
        }
    }

    func waitForMeasureCalls(_ minimum: Int) async throws {
        for _ in 0..<10_000 {
            if measureCalls.count >= minimum { return }
            await Task.yield()
        }
        try #require(measureCalls.count >= minimum)
    }

    func waitForQuitCalls(_ minimum: Int) async throws {
        for _ in 0..<10_000 {
            if quitCalls.count >= minimum { return }
            await Task.yield()
        }
        try #require(quitCalls.count >= minimum)
    }

    func resumeNextMeasurement(with snapshot: SweepBoostSnapshot?) {
        precondition(!pendingMeasurements.isEmpty)
        pendingMeasurements.removeFirst().resume(returning: snapshot)
    }

    func resumeNextQuit() {
        precondition(!pendingQuits.isEmpty)
        pendingQuits.removeFirst().resume(returning: reports)
    }
}

@MainActor
private func makeModel(using probe: SweepBoostModelProbe) -> SweepBoostModel {
    SweepBoostModel(
        measure: { sort in await probe.measure(sort: sort) },
        quit: { apps in await probe.quit(apps: apps) })
}

@MainActor
private func waitForPhase(_ model: SweepBoostModel, _ phase: SweepBoostModel.Phase) async {
    for _ in 0..<10_000 {
        if model.phase == phase { return }
        await Task.yield()
    }
    #expect(model.phase == phase)
}

private func boostSnapshot(_ apps: [SweepBoostApp], measuredAt: Date) -> SweepBoostSnapshot {
    SweepBoostSnapshot(apps: apps, excludedApplicationCount: 0, measuredAt: measuredAt)
}

private func boostApp(
    _ name: String,
    pid: Int32,
    startSeconds: UInt64,
    cpu: Double?,
    memory: UInt64?
) -> SweepBoostApp {
    let identity = ProcessIdentity(pid: pid, startSeconds: startSeconds, startMicroseconds: 0)
    let sample = ProcessSample(
        pid: pid,
        identity: identity,
        name: name,
        ownerUID: 501,
        cpuPercent: cpu,
        memoryBytes: memory,
        availability: .readable)
    let application = DailyQuittableApplication(
        id: pid,
        name: name,
        bundleIdentifier: "com.example.app\(pid).\(startSeconds)",
        launchDate: Date(timeIntervalSince1970: TimeInterval(startSeconds)))
    return SweepBoostApp(identity: identity, sample: sample, application: application)
}
