import AppKit
import Combine
import Foundation
import HalcyonCore
import HalcyonPlatform
import SwiftUI

@MainActor
final class ThermalAssistController: ObservableObject {
    struct Application: Identifiable {
        let id: pid_t
        let identity: ThermalProcessIdentity
        let name: String
    }

    static let shared = ThermalAssistController()

    @Published private(set) var applications: [Application] = []
    @Published private(set) var selected: Set<pid_t> = []
    @Published private(set) var workloadEnabled = false
    @Published private(set) var displayEnabled = false
    @Published private(set) var displayAvailable = false
    @Published private(set) var threshold = ThermalAssistPolicy.defaultThreshold
    @Published private(set) var activeWorkloads = 0
    @Published private(set) var displayDimmed = false
    @Published private(set) var hot = false
    @Published private(set) var issue: String?

    private let recovery: ThermalRecoverySession
    private let isPreview: Bool
    private let processIdentity: (pid_t) -> ThermalProcessIdentity?
    private let applicationProvider: () -> [Application]
    private let readDisplay: () -> ThermalBuiltInDisplay.Reading?
    private let canWriteDisplay: () -> Bool
    private let now: () -> ContinuousClock.Instant
    private let freshnessPublisher: () -> AnyPublisher<Date, Never>
    private weak var samples: SampledValue<HardwareSnapshot?>?
    private var lifecycle: Set<AnyCancellable> = []
    private var sampleObserver: AnyCancellable?
    private var freshnessObserver: AnyCancellable?
    private var policy = ThermalAssistPolicy()
    private var selectedIdentities: [pid_t: ThermalProcessIdentity] = [:]
    private var attemptedWorkloads: Set<pid_t> = []
    private var cancelledWorkloadRestores: Set<pid_t> = []
    private var displayAttempted = false
    private var isSleeping = false
    private var wakeBoundary: ContinuousClock.Instant?
    private var sleepBoundary: ContinuousClock.Instant?
    private var needsStartupRecovery = false

    init(
        isPreview: Bool = false,
        recovery: ThermalRecoverySession? = nil,
        processIdentity: @escaping (pid_t) -> ThermalProcessIdentity? = {
            ThermalProcessRecovery.identity(of: $0)
        },
        applicationProvider: (() -> [Application])? = nil,
        readDisplay: @escaping () -> ThermalBuiltInDisplay.Reading? = { ThermalBuiltInDisplay.read() },
        canWriteDisplay: @escaping () -> Bool = { ThermalBuiltInDisplay.canWrite },
        now: @escaping () -> ContinuousClock.Instant = { ContinuousClock().now },
        freshnessPublisher: (() -> AnyPublisher<Date, Never>)? = nil
    ) {
        self.isPreview = isPreview
        self.recovery = recovery ?? ThermalRecoverySession()
        self.processIdentity = processIdentity
        self.applicationProvider = applicationProvider ?? Self.runningApplications
        self.readDisplay = readDisplay
        self.canWriteDisplay = canWriteDisplay
        self.now = now
        self.freshnessPublisher = freshnessPublisher ?? {
            Timer.publish(every: 5, tolerance: 2, on: .main, in: .common)
                .autoconnect().eraseToAnyPublisher()
        }
    }

    static func preview() -> ThermalAssistController {
        let controller = ThermalAssistController(isPreview: true)
        controller.displayAvailable = true
        return controller
    }

    func start(samples: SampledValue<HardwareSnapshot?>, modules: Published<Set<AppModule>>.Publisher) {
        self.samples = samples
        recoverAtLaunch()
        modules.removeDuplicates().sink { [weak self] enabled in
            MainActor.assumeIsolated {
                if !enabled.contains(.fanControl) { self?.disableBoth() }
            }
        }
        .store(in: &lifecycle)
        NotificationCenter.default.publisher(for: NSApplication.willTerminateNotification)
            .sink { [weak self] _ in MainActor.assumeIsolated { self?.recovery.shutdown() } }
            .store(in: &lifecycle)
        let workspace = NSWorkspace.shared.notificationCenter
        workspace.publisher(for: NSWorkspace.willSleepNotification)
            .map { _ in ContinuousClock().now }
            .receive(on: DispatchQueue.main)
            .sink { [weak self] instant in
                MainActor.assumeIsolated { self?.prepareForSleep(at: instant) }
            }
            .store(in: &lifecycle)
        workspace.publisher(for: NSWorkspace.didWakeNotification)
            .map { _ in ContinuousClock().now }
            .receive(on: DispatchQueue.main)
            .sink { [weak self] instant in
                MainActor.assumeIsolated { self?.finishWake(at: instant) }
            }
            .store(in: &lifecycle)
        workspace.publisher(for: NSWorkspace.didTerminateApplicationNotification)
            .receive(on: DispatchQueue.main)
            .sink { [weak self] note in
                MainActor.assumeIsolated {
                    guard let self,
                        let app = note.userInfo?[NSWorkspace.applicationUserInfoKey] as? NSRunningApplication
                    else { return }
                    let pid = app.processIdentifier
                    if let identity = self.selectedIdentities[pid],
                        self.processIdentity(pid) == identity
                    {
                        self.removeSelection(pid, restoring: true)
                    }
                    self.refreshOptions()
                }
            }
            .store(in: &lifecycle)
    }

    func refreshOptions() {
        guard !isPreview else { return }
        applications = applicationProvider().filter { processIdentity($0.id) == $0.identity }
            .sorted { $0.name.localizedStandardCompare($1.name) == .orderedAscending }

        let stalePIDs = selectedIdentities.compactMap { pid, identity in
            processIdentity(pid) == identity ? nil : pid
        }
        for pid in stalePIDs { removeSelection(pid, restoring: true) }

        let writable = canWriteDisplay()
        let available = writable && readDisplay() != nil
        if displayAvailable != available { displayAvailable = available }
        if !writable && displayEnabled {
            displayEnabled = false
            displayAttempted = false
            restore(workloads: false, display: true)
        }
        if needsStartupRecovery { recoverAtLaunch() }
    }

    func isSelected(_ application: Application) -> Bool {
        selectedIdentities[application.id] == application.identity
    }

    func setSelected(_ application: Application, _ isSelected: Bool) {
        guard !isPreview else { return }
        issue = nil
        let pid = application.id
        if isSelected {
            guard selectedIdentities[pid] == nil,
                applications.contains(where: { $0.id == pid && $0.identity == application.identity }),
                processIdentity(pid) == application.identity,
                selected.count < 256
            else { return }
            selectedIdentities[pid] = application.identity
            selected.insert(pid)
            evaluate()
        } else if selectedIdentities[pid] == application.identity {
            removeSelection(pid, restoring: true)
            evaluate()
        }
    }

    func setWorkloadEnabled(_ enabled: Bool) {
        guard !isPreview, enabled != workloadEnabled else { return }
        issue = nil
        if enabled {
            guard canStart() else { return }
        }
        workloadEnabled = enabled
        if !enabled {
            attemptedWorkloads.removeAll(keepingCapacity: true)
            restore(workloads: true, display: false)
        }
        updateObservers()
        evaluate()
    }

    func setDisplayEnabled(_ enabled: Bool) {
        guard !isPreview, enabled != displayEnabled else { return }
        issue = nil
        if enabled {
            guard displayAvailable, canWriteDisplay(), canStart() else { return }
        }
        displayEnabled = enabled
        if !enabled {
            displayAttempted = false
            restore(workloads: false, display: true)
        }
        updateObservers()
        evaluate()
    }

    func setThreshold(_ value: Int) {
        guard !isPreview, ThermalAssistPolicy.thresholdRange.contains(value), value != threshold else { return }
        threshold = value
        evaluate()
    }

    private static func runningApplications() -> [Application] {
        NSWorkspace.shared.runningApplications.compactMap { app in
            guard app.activationPolicy == .regular, !app.isTerminated,
                app.bundleURL?.pathExtension == "app", let name = app.localizedName,
                let identity = ThermalProcessRecovery.identity(of: app.processIdentifier)
            else { return nil }
            return Application(id: app.processIdentifier, identity: identity, name: name)
        }
    }

    private func recoverAtLaunch() {
        do {
            try recovery.recoverAtLaunch()
            if needsStartupRecovery { issue = nil }
            needsStartupRecovery = false
        } catch {
            needsStartupRecovery = true
            if let recoveryError = error as? ThermalRecoverySessionError,
                case .unreadableJournal = recoveryError
            {
                issue = String(localized: "上一次的降温控制记录无法读取；原记录已保留，新调整保持关闭。")
            } else {
                issue = String(localized: "暂未恢复降温控制；清晏会继续尝试。")
            }
        }
    }

    private func canStart() -> Bool {
        if needsStartupRecovery { recoverAtLaunch() }
        return !needsStartupRecovery
    }

    private func disableBoth() {
        guard workloadEnabled || displayEnabled else { return }
        workloadEnabled = false
        displayEnabled = false
        evaluate()
    }

    private func updateObservers() {
        guard workloadEnabled || displayEnabled || recovery.hasPendingChanges else {
            sampleObserver = nil
            freshnessObserver = nil
            return
        }
        guard sampleObserver == nil, let samples else { return }
        // SampledValue publishes before it replaces its storage; evaluate on the following main turn.
        sampleObserver = samples.objectWillChange.receive(on: DispatchQueue.main)
            .sink { [weak self] _ in MainActor.assumeIsolated { self?.evaluate() } }
        freshnessObserver = freshnessPublisher().sink { [weak self] _ in
            MainActor.assumeIsolated {
                if let self,
                    self.currentTemperature == nil || !self.cancelledWorkloadRestores.isEmpty
                {
                    self.evaluate()
                }
            }
        }
    }

    private var currentTemperature: Double? {
        guard !isSleeping, let sample = samples?.value else { return nil }
        let current = now()
        guard sample.samplingStartedAt <= current,
            sample.samplingStartedAt.duration(to: current) <= .seconds(15)
        else { return nil }
        if let wakeBoundary {
            guard sample.samplingStartedAt >= wakeBoundary else { return nil }
        } else if let sleepBoundary, sample.samplingStartedAt >= sleepBoundary {
            return nil
        }
        return sample.temperature?.celsius
    }

    func prepareForSleep(at instant: ContinuousClock.Instant) {
        sleepBoundary = instant
        isSleeping = true
        evaluate()
    }

    func finishWake(at instant: ContinuousClock.Instant) {
        isSleeping = false
        wakeBoundary = instant
        evaluate()
    }

    private func evaluate() {
        let enabled = workloadEnabled || displayEnabled
        policy.update(celsius: enabled ? currentTemperature : nil, threshold: threshold)
        if hot != policy.isHot { hot = policy.isHot }
        guard hot else {
            attemptedWorkloads.removeAll(keepingCapacity: true)
            displayAttempted = false
            if recovery.hasPendingChanges { restore(workloads: true, display: true) }
            updateObservers()
            return
        }

        retryCancelledWorkloads()
        if workloadEnabled {
            var failed = false
            for (pid, identity) in selectedIdentities.sorted(by: { $0.key < $1.key })
                where !attemptedWorkloads.contains(pid)
            {
                attemptedWorkloads.insert(pid)
                do {
                    try recovery.background([identity])
                } catch {
                    if let recoveryError = error as? ThermalRecoverySessionError,
                        case .watchdogNotReady = recoveryError
                    {
                        attemptedWorkloads.remove(pid)
                    }
                    failed = true
                }
            }
            if failed {
                issue = String(localized: "部分应用无法降载。清晏没有暂停或退出这些应用。")
            }
        } else if recovery.activeWorkloads > 0 {
            restore(workloads: true, display: false)
        }

        if displayEnabled {
            do {
                if recovery.dimmed {
                    if try recovery.releaseDisplayIfChanged() == .userTookOver {
                        displayAttempted = true
                    }
                } else if !displayAttempted {
                    switch try recovery.dim() {
                    case .written, .alreadyAtCap, .userTookOver:
                        displayAttempted = true
                    case .targetUnavailable:
                        displayAttempted = false
                    case .failed, .disabled:
                        displayAttempted = true
                        displayAvailable = false
                        displayEnabled = false
                        issue = String(localized: "无法调节内置屏亮度。该功能已关闭。")
                        restore(workloads: false, display: true)
                    }
                }
            } catch {
                displayEnabled = false
                issue = String(localized: "暂未恢复降温控制；清晏会继续尝试。")
                restore(workloads: false, display: true)
            }
        } else if recovery.dimmed {
            restore(workloads: false, display: true)
        }
        publishAppliedState()
        updateObservers()
    }

    private func retryCancelledWorkloads() {
        for pid in cancelledWorkloadRestores.sorted() {
            restore(workloads: true, display: false, onlyPID: pid)
        }
        refreshCancelledWorkloadRestores()
    }

    private func removeSelection(_ pid: pid_t, restoring: Bool) {
        guard selectedIdentities.removeValue(forKey: pid) != nil else { return }
        selected.remove(pid)
        attemptedWorkloads.remove(pid)
        if restoring {
            cancelledWorkloadRestores.insert(pid)
            restore(workloads: true, display: false, onlyPID: pid)
        }
        refreshCancelledWorkloadRestores()
    }

    private func refreshCancelledWorkloadRestores() {
        cancelledWorkloadRestores = Set(
            cancelledWorkloadRestores.filter { recovery.pendingWorkloadPIDs.contains($0) })
    }

    private func restore(workloads: Bool, display: Bool, onlyPID: pid_t? = nil) {
        do {
            try recovery.restore(workloads: workloads, display: display, onlyPID: onlyPID)
        } catch {
            issue = String(localized: "暂未恢复降温控制；清晏会继续尝试。")
        }
        refreshCancelledWorkloadRestores()
        publishAppliedState()
    }

    private func publishAppliedState() {
        if activeWorkloads != recovery.activeWorkloads { activeWorkloads = recovery.activeWorkloads }
        if displayDimmed != recovery.dimmed { displayDimmed = recovery.dimmed }
    }
}

private struct ThermalAssistControllerKey: EnvironmentKey {
    static let defaultValue: ThermalAssistController? = nil
}

extension EnvironmentValues {
    var thermalAssistController: ThermalAssistController? {
        get { self[ThermalAssistControllerKey.self] }
        set { self[ThermalAssistControllerKey.self] = newValue }
    }
}
