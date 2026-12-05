import AppKit
import Combine
import Foundation
import HalcyonCore
import HalcyonPlatform

@MainActor
final class FanAutoTuneController: ObservableObject {
    @Published var preference: FanAutoTunePreference = .balanced {
        didSet {
            guard preference != oldValue else { return }
            recomputeOutcome()
        }
    }
    @Published private(set) var outcome: FanAutoTuneOutcome?
    @Published private(set) var hardware: FanAutoTuneHardware?
    @Published private(set) var usedArchive = false
    @Published private(set) var calibration: FanCalibrationStatus = .idle
    @Published private(set) var calibrationResult: FanCalibrationResult?
    @Published private(set) var calibrationRefusal: String?
    @Published private(set) var startRefusal: String?

    private enum CalibrationEvent: Sendable {
        case snapshot(HardwareSnapshot?)
        case tick
        case stop
        case terminate
    }

    private let state: PanelState
    private let presets: @MainActor () -> [FixedRPMPreset]
    private let recentHistory: @MainActor () -> [TelemetrySample]
    private let archivedHistory: (@MainActor (Date, Date) async throws -> [TelemetryArchivePoint])?
    private let now: () -> Date

    private var cachedSamples: [FanAutoTuneSample]?
    private var reloadGeneration: UInt64 = 0
    private var calibrationTask: Task<Void, Never>?
    private var calibrationEvents: AsyncStream<CalibrationEvent>.Continuation?
    private var calibrationStopRequested = false
    private var snapshotObserver: AnyCancellable?
    private var terminationObserver: AnyCancellable?

    init(
        state: PanelState,
        presets: @escaping @MainActor () -> [FixedRPMPreset],
        recentHistory: @escaping @MainActor () -> [TelemetrySample],
        archivedHistory: (@MainActor (Date, Date) async throws -> [TelemetryArchivePoint])?,
        now: @escaping () -> Date = Date.init
    ) {
        self.state = state
        self.presets = presets
        self.recentHistory = recentHistory
        self.archivedHistory = archivedHistory
        self.now = now
    }

    var comparison: FanAutoTuneComparison? {
        if state.status.isHalcyonControlling,
            let id = state.mode.curveID,
            let curve = state.curves.first(where: { $0.id == id })
        {
            return FanAutoTuneComparison(title: curve.name, points: curve.points, isMeasured: false)
        }

        let evidence: FanAutoTuneEvidence?
        switch outcome {
        case .some(.proposal(let proposal)): evidence = proposal.evidence
        case .some(.insufficient(_, let storedEvidence)): evidence = storedEvidence
        case .none: evidence = nil
        }
        guard let points = evidence?.observedCurve, points.count >= 2 else { return nil }
        return FanAutoTuneComparison(
            title: String(localized: "过去实测转速"), points: points, isMeasured: true)
    }

    var curves: [FanCurve] { state.curves }

    func reload() async {
        reloadGeneration &+= 1
        let generation = reloadGeneration
        outcome = nil
        hardware = nil
        cachedSamples = nil
        usedArchive = false
        if calibrationTask == nil { calibrationRefusal = state.calibrationRefusal }

        guard let snapshot = state.snapshot else { return }
        let currentHardware = FanAutoTuneHardware(model: snapshot.model, readings: snapshot.fanList)
        hardware = currentHardware

        let recent = recentHistory()
        let currentTime = now()
        let archiveStart = currentTime.addingTimeInterval(-7 * 24 * 60 * 60)
        let archiveEnd = recent.min { $0.date < $1.date }?.date ?? currentTime
        var archived: [TelemetryArchivePoint] = []
        if let archivedHistory, archiveStart < archiveEnd {
            do {
                archived = try await archivedHistory(archiveStart, archiveEnd)
            } catch {
                archived = []
            }
        }

        guard generation == reloadGeneration else { return }
        usedArchive = !archived.isEmpty
        cachedSamples = FanAutoTuneSample.series(
            recent: recent, archived: archived, hardware: currentHardware)
        recomputeOutcome()
    }

    func startCalibration() {
        guard calibrationTask == nil else { return }
        let (events, continuation) = AsyncStream<CalibrationEvent>.makeStream(
            bufferingPolicy: .bufferingNewest(2))
        calibrationEvents = continuation
        calibrationStopRequested = false
        startRefusal = nil
        calibration = .idle
        calibrationTask = Task { @MainActor [weak self] in
            guard let self else {
                continuation.finish()
                return
            }
            await self.driveCalibration(events: events, continuation: continuation)
        }
    }

    func stopCalibration() {
        guard calibrationTask != nil else { return }
        calibrationStopRequested = true
        calibrationEvents?.yield(.stop)
    }

    func save(named name: String) -> Bool {
        guard case .some(.proposal(let proposal)) = outcome else { return false }
        return state.saveCurve(proposal.curve(named: name))
    }

    private func recomputeOutcome() {
        guard let hardware, let cachedSamples else { return }
        outcome = FanAutoTuner.propose(
            hardware: hardware, samples: cachedSamples, calibration: calibrationResult,
            preference: preference)
    }

    private func driveCalibration(
        events: AsyncStream<CalibrationEvent>,
        continuation: AsyncStream<CalibrationEvent>.Continuation
    ) async {
        snapshotObserver = state.snapshotUpdates.objectWillChange.sink { [weak self] in
            Task { @MainActor [weak self] in
                guard let self else { return }
                self.calibrationEvents?.yield(.snapshot(self.state.snapshot))
            }
        }
        terminationObserver = NotificationCenter.default.publisher(
            for: NSApplication.willTerminateNotification
        ).sink { [weak self] _ in
            MainActor.assumeIsolated {
                guard let self else { return }
                self.calibrationStopRequested = true
                self.calibrationEvents?.yield(.terminate)
            }
        }
        defer {
            snapshotObserver?.cancel()
            snapshotObserver = nil
            terminationObserver?.cancel()
            terminationObserver = nil
            calibrationEvents = nil
            calibrationStopRequested = false
            calibrationTask = nil
            continuation.finish()
        }

        guard !calibrationStopRequested else { return }
        var machine = FanCalibration()
        let clock = ContinuousClock()
        let clockStart = clock.now
        let startedAt = now()
        func calibrationTime() -> Date {
            let elapsed = clockStart.duration(to: clock.now).components
            return startedAt.addingTimeInterval(
                Double(elapsed.seconds) + Double(elapsed.attoseconds) / 1e18)
        }
        let sensorTimeout = machine.plan.sensorTimeout
        func freshReading(_ snapshot: HardwareSnapshot?, at time: Date) -> Double? {
            guard let snapshot else { return nil }
            let age = time.timeIntervalSince(snapshot.sampledAt)
            guard age >= 0, age < sensorTimeout else { return nil }
            return FanCurve.reading(FanCurve.primarySensorID, in: snapshot)
        }
        let initialSnapshot = state.snapshot
        var lastSnapshotAt = initialSnapshot?.sampledAt
        var command = machine.begin(
            celsius: freshReading(initialSnapshot, at: startedAt), at: startedAt)
        guard case .apply = command else {
            calibration = machine.status
            return
        }
        if let refusal = state.beginCalibration() {
            startRefusal = refusal
            calibrationRefusal = state.calibrationRefusal
            return
        }
        startRefusal = nil
        calibrationRefusal = state.calibrationRefusal
        calibration = machine.status
        // Progress and safety deadlines must advance even if the telemetry producer stops.
        let watchdog = Task {
            while !Task.isCancelled {
                do { try await Task.sleep(for: .seconds(1), clock: clock) } catch { return }
                continuation.yield(.tick)
            }
        }
        defer { watchdog.cancel() }
        var iterator = events.makeAsyncIterator()

        while true {
            if calibrationStopRequested, machine.status.isRunning {
                command = machine.cancel()
                calibration = machine.status
            }

            switch command {
            case .apply(let fraction):
                guard state.isCalibrating else {
                    _ = machine.cancel()
                    calibration = machine.status
                    calibrationRefusal = state.calibrationRefusal
                    return
                }
                let accepted = await state.applyCalibration(fraction: fraction, presets: presets())
                calibrationRefusal = state.calibrationRefusal
                if !state.isCalibrating {
                    _ = machine.cancel()
                    calibration = machine.status
                    return
                }
                if calibrationStopRequested {
                    command = machine.cancel()
                    calibration = machine.status
                } else if !accepted {
                    command = machine.helperRejectedControl()
                    calibration = machine.status
                } else {
                    command = .hold
                }

            case .restore:
                if state.isCalibrating {
                    await state.endCalibration(presets: presets())
                    if let failure = state.message {
                        startRefusal = failure
                        calibration = .stopped(.controlLost)
                        calibrationRefusal = state.calibrationRefusal
                        return
                    }
                }
                calibration = machine.status
                calibrationRefusal = state.calibrationRefusal
                if case .finished(let result) = machine.status {
                    calibrationResult = result
                    recomputeOutcome()
                }
                return

            case .hold:
                guard state.isCalibrating else {
                    _ = machine.cancel()
                    calibration = machine.status
                    calibrationRefusal = state.calibrationRefusal
                    return
                }
                guard let event = await iterator.next() else {
                    command = machine.cancel()
                    calibration = machine.status
                    continue
                }

                switch event {
                case .stop, .terminate:
                    calibrationRefusal = state.calibrationRefusal
                    if !state.isCalibrating {
                        _ = machine.cancel()
                        calibration = machine.status
                        return
                    }
                    command = machine.cancel()
                    calibration = machine.status

                case .tick:
                    command = machine.observe(
                        celsius: nil, controlInEffect: state.calibrationInEffect,
                        at: calibrationTime())
                    calibration = machine.status

                case .snapshot(let snapshot):
                    calibrationRefusal = state.calibrationRefusal
                    guard state.isCalibrating else {
                        _ = machine.cancel()
                        calibration = machine.status
                        return
                    }
                    if let sampledAt = snapshot?.sampledAt {
                        guard lastSnapshotAt.map({ sampledAt > $0 }) ?? true else { continue }
                        lastSnapshotAt = sampledAt
                    }
                    command = machine.observe(
                        celsius: freshReading(snapshot, at: now()),
                        controlInEffect: state.calibrationInEffect,
                        at: calibrationTime())
                    calibration = machine.status
                }
            }
        }
    }
}
