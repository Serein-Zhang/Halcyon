import AppKit
import Combine
import HalcyonCore
import HalcyonPlatform
import SwiftUI

@MainActor
final class ThermalAssistController: ObservableObject {
    struct Application: Identifiable {
        let id: pid_t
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

    private let recovery = ThermalRecoverySession()
    private let isPreview: Bool
    private weak var samples: SampledValue<HardwareSnapshot?>?
    private var lifecycle: Set<AnyCancellable> = []
    private var sampleObserver: AnyCancellable?
    private var freshnessObserver: AnyCancellable?
    private var policy = ThermalAssistPolicy()
    private var selectedIdentities: [pid_t: ThermalProcessIdentity] = [:]
    private var attemptedWorkloads: Set<pid_t> = []
    private var displayAttempted = false
    private var minimumSampleDate = Date.distantPast
    private var needsStartupRecovery = false

    private init(isPreview: Bool = false) { self.isPreview = isPreview }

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
            .receive(on: DispatchQueue.main)
            .sink { [weak self] _ in MainActor.assumeIsolated { self?.prepareForSleep() } }
            .store(in: &lifecycle)
        workspace.publisher(for: NSWorkspace.didWakeNotification)
            .receive(on: DispatchQueue.main)
            .sink { [weak self] _ in MainActor.assumeIsolated { self?.minimumSampleDate = Date() } }
            .store(in: &lifecycle)
        workspace.publisher(for: NSWorkspace.didTerminateApplicationNotification)
            .receive(on: DispatchQueue.main)
            .sink { [weak self] note in
                MainActor.assumeIsolated {
                    guard let self, let app = note.userInfo?[NSWorkspace.applicationUserInfoKey] as? NSRunningApplication,
                        self.selected.contains(app.processIdentifier)
                    else { return }
                    self.setSelected(app.processIdentifier, false)
                    self.refreshOptions()
                }
            }
            .store(in: &lifecycle)
    }

    func refreshOptions() {
        guard !isPreview else { return }
        applications = NSWorkspace.shared.runningApplications.compactMap { app in
            guard app.activationPolicy == .regular, !app.isTerminated,
                app.bundleURL?.pathExtension == "app", let name = app.localizedName,
                ThermalProcessRecovery.identity(of: app.processIdentifier) != nil
            else { return nil }
            return Application(id: app.processIdentifier, name: name)
        }
        .sorted { $0.name.localizedStandardCompare($1.name) == .orderedAscending }
        let available = ThermalBuiltInDisplay.read() != nil
        if displayAvailable != available { displayAvailable = available }
        if !available && displayEnabled { setDisplayEnabled(false) }
        if needsStartupRecovery { recoverAtLaunch() }
    }

    func setSelected(_ pid: pid_t, _ isSelected: Bool) {
        guard !isPreview else { return }
        issue = nil
        if isSelected {
            guard selectedIdentities[pid] == nil, applications.contains(where: { $0.id == pid }),
                selected.count < 256, let identity = ThermalProcessRecovery.identity(of: pid)
            else { return }
            selectedIdentities[pid] = identity
            selected.insert(pid)
            evaluate()
        } else if selectedIdentities.removeValue(forKey: pid) != nil {
            selected.remove(pid)
            attemptedWorkloads.remove(pid)
            restore(workloads: true, display: false, onlyPID: pid)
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
            guard displayAvailable, canStart() else { return }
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

    private func recoverAtLaunch() {
        do {
            try recovery.recoverAtLaunch()
            if needsStartupRecovery { issue = nil }
            needsStartupRecovery = false
        } catch {
            needsStartupRecovery = true
            issue = String(localized: "上一次的降温控制尚未恢复。可重新连接内置屏后再试。")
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
        freshnessObserver = Timer.publish(every: 5, tolerance: 2, on: .main, in: .common)
            .autoconnect().sink { [weak self] _ in
                MainActor.assumeIsolated {
                    if let self, self.currentTemperature == nil { self.evaluate() }
                }
            }
    }

    private var currentTemperature: Double? {
        guard let sample = samples?.value, sample.sampledAt >= minimumSampleDate,
            (-1...15).contains(Date().timeIntervalSince(sample.sampledAt))
        else { return nil }
        return sample.temperature?.celsius
    }

    private func prepareForSleep() {
        minimumSampleDate = .distantFuture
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
        if workloadEnabled && attemptedWorkloads.count < selectedIdentities.count {
            let targets = selectedIdentities.values.filter { attemptedWorkloads.insert($0.pid).inserted }
            do {
                try recovery.background(targets)
            } catch {
                issue = String(localized: "部分应用无法降载。清晏没有暂停或退出这些应用。")
            }
        } else if !workloadEnabled && recovery.activeWorkloads > 0 {
            restore(workloads: true, display: false)
        }
        if displayEnabled {
            do {
                if recovery.dimmed {
                    try recovery.releaseDisplayIfChanged()
                } else if !displayAttempted {
                    displayAttempted = true
                    try recovery.dim()
                }
            } catch {
                if ThermalBuiltInDisplay.read() == nil { displayAvailable = false }
                displayEnabled = false
                issue = String(localized: "无法调节内置屏亮度。该功能已关闭。")
                restore(workloads: false, display: true)
            }
        } else if recovery.dimmed {
            restore(workloads: false, display: true)
        }
        publishAppliedState()
        updateObservers()
    }

    private func restore(workloads: Bool, display: Bool, onlyPID: pid_t? = nil) {
        do {
            try recovery.restore(workloads: workloads, display: display, onlyPID: onlyPID)
        } catch {
            issue = String(localized: "暂未恢复降温控制；清晏会继续尝试。")
        }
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
