import Combine
import Foundation
import HalcyonCore
import HalcyonPlatform

struct ExtensionRecord: Identifiable, Equatable, Sendable {
    var id: URL { candidate.source }
    let candidate: ExtensionCandidate
    let state: ExtensionState
    let isIncludedInPanel: Bool
    /// Scheduling facts for the page. Always `.none` unless `state` is `.enabled` and the module is active,
    /// so an untrusted, changed, disabled or invalid record never carries an earlier run's data.
    var activity: ExtensionActivity = .none
}

/// What the scheduler is actually doing for one enabled extension. The menu-bar summary reads only
/// `ExtensionRecord.state`; these fields exist for the Extensions page.
struct ExtensionActivity: Equatable, Sendable {
    enum RunReason: Equatable, Sendable {
        /// First run after approval, enabling, activation or a definition change.
        case initial
        /// The user pressed Run Now (or Retry).
        case manual
        /// The manifest interval came due.
        case schedule
        /// An output action; carries the action's title as the extension wrote it.
        case action(title: String)
    }

    /// Waiting for a free run slot (at most 4 at once) or for this extension's previous process to exit.
    var isQueued = false
    /// Why the current run started; nil unless `state` is `.enabled(.running)`.
    var runReason: RunReason?
    /// Wall-clock start of the current run; nil unless running.
    var runStartedAt: Date?
    /// Wall-clock time the scheduler will next start this extension; nil for manual-only manifests,
    /// disabled or inactive extensions. Fixed when scheduled, never recomputed on publish.
    var nextRunAt: Date?
    /// The last finished `.succeeded` or `.failed` result, kept only while a new run is in progress
    /// so the card keeps its layout. Nil otherwise.
    var previous: ExtensionRunState?

    static let none = ExtensionActivity()
}

enum ExtensionState: Sendable, Equatable {
    case invalid([ExtensionValidationIssue])
    case untrusted
    case changed
    case disabled
    case enabled(ExtensionRunState)
}

enum ExtensionRunState: Sendable, Equatable {
    case idle
    case running
    case succeeded(ExtensionOutput, at: Date, duration: TimeInterval)
    case failed(String, at: Date)
}

enum ExtensionsModelError: LocalizedError {
    case inactive, unavailable, notEnabled, busy, confirmationOutdated, actionUnavailable, templateUnavailable

    var errorDescription: String? {
        switch self {
        case .inactive: String(localized: "扩展模块未启用。")
        case .unavailable: String(localized: "此扩展已移除或无效。")
        case .notEnabled: String(localized: "此扩展未启用，或需要确认信任。")
        case .busy: String(localized: "此扩展正在运行或排队，或同时运行的扩展已达上限。")
        case .confirmationOutdated: String(localized: "扩展信息已更新，请核对后重新确认。")
        case .actionUnavailable: String(localized: "此动作已不在当前扩展输出中。")
        case .templateUnavailable: String(localized: "找不到随清晏分发的扩展示例模板。")
        }
    }
}

@MainActor
final class ExtensionsModel: ObservableObject {
    struct Timing: Sendable {
        let now: @MainActor () -> ContinuousClock.Instant
        let sleepUntil: @Sendable (ContinuousClock.Instant) async throws -> Void

        static let continuous = Self(
            now: { ContinuousClock().now },
            sleepUntil: { try await ContinuousClock().sleep(until: $0, tolerance: .milliseconds(100)) })
    }

    @Published private(set) var extensions: [ExtensionRecord] = []
    @Published private(set) var isActive = false
    @Published private(set) var scanError: String?
    @Published private(set) var monitorError: String?

    var panelExtensions: [ExtensionRecord] {
        guard isActive else { return [] }
        return extensions.filter {
            guard case .enabled = $0.state else { return false }
            return $0.isIncludedInPanel
        }
    }

    private let defaults: UserDefaults
    private let paths: ExtensionPaths
    private let locale: ExtensionLocale
    private let version: String
    private let snapshot: @MainActor () -> HardwareSnapshot?
    private let timing: Timing
    private let execute: @Sendable (ExtensionDefinition, ExtensionPaths, ExtensionRequest) async throws -> ExtensionOutput
    private var trusted: [String: String]
    private var enabled: Set<String>
    private var includedInPanel: Set<String>

    private var candidates: [ExtensionCandidate] = []
    private var candidatesByPath: [String: ExtensionCandidate] = [:]
    private var recent: [String: ExtensionRunState] = [:]
    private var nextRun: [String: ContinuousClock.Instant] = [:]
    private var nextRunWallClock: [String: Date] = [:]
    private var pending: [PendingRun] = []
    private var running: [String: Running] = [:]
    private var monitor: ExtensionDirectoryMonitor?
    private var timer: Task<Void, Never>?
    private var timerDeadline: ContinuousClock.Instant?
    private var activation: UInt64 = 0
    private var scanSerial: UInt64 = 0
    private var lastAppliedScan: UInt64 = 0

    private struct PendingRun: Equatable, Sendable {
        let key: String
        let reason: ExtensionActivity.RunReason
    }

    private struct Running: Sendable {
        let definition: ExtensionDefinition
        let task: Task<ExtensionOutput, any Error>
        var reason: ExtensionActivity.RunReason?
        var startedAt: Date?
        var cancelled = false
    }

    init(
        defaults: UserDefaults = .standard, paths: ExtensionPaths = .standard,
        locale: ExtensionLocale = .current,
        version: String = Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String ?? "unknown",
        timing: Timing = .continuous,
        execute: @escaping @Sendable (ExtensionDefinition, ExtensionPaths, ExtensionRequest) async throws -> ExtensionOutput = {
            try await ExtensionExecution.run($0, paths: $1, request: $2)
        },
        snapshot: @escaping @MainActor () -> HardwareSnapshot? = { nil }
    ) {
        self.defaults = defaults
        self.paths = paths
        self.locale = locale
        self.version = version
        self.snapshot = snapshot
        self.timing = timing
        self.execute = execute
        trusted = defaults.dictionary(forKey: SettingsKey.extensionsTrusted) as? [String: String] ?? [:]
        enabled = Set(defaults.stringArray(forKey: SettingsKey.extensionsEnabled) ?? [])
        includedInPanel = Set(defaults.stringArray(forKey: SettingsKey.extensionsInPanel) ?? [])
    }

    #if DEBUG
    /// UI snapshots only: publishes fixed records as if the module had scanned them. Starts no
    /// scan, monitor, timer or process, and writes nothing to `defaults`.
    func showSnapshot(
        records: [ExtensionRecord], isActive: Bool, scanError: String? = nil, monitorError: String? = nil
    ) {
        extensions = records
        self.isActive = isActive
        self.scanError = scanError
        self.monitorError = monitorError
    }
    #endif

    deinit {
        timer?.cancel()
        monitor?.stop()
        for run in running.values { run.task.cancel() }
    }

    func setActive(_ active: Bool) {
        guard active != isActive else { return }
        activation &+= 1
        isActive = active
        if active {
            let generation = activation
            Task { [weak self] in
                guard let self, self.activation == generation else { return }
                try? await self.refresh(runEnabled: true)
            }
        } else {
            monitor?.stop()
            monitor = nil
            monitorError = nil
            timer?.cancel()
            timer = nil
            timerDeadline = nil
            pending.removeAll()
            nextRun.removeAll()
            nextRunWallClock.removeAll()
            for key in Array(running.keys) { cancelRun(at: key) }
            publish()
        }
    }

    func stopAndWait() async {
        setActive(false)
        for task in running.values.map(\.task) { _ = await task.result }
    }

    func reload() async {
        try? await refresh(runEnabled: true)
    }

    func prepareExtensionsFolder() async throws -> URL {
        let paths = self.paths
        return try await Task.detached(priority: .utility) { try paths.prepareRoot() }.value
    }

    func createExampleExtension() async throws -> URL {
        guard let template = Bundle.main.url(forResource: "ExtensionTemplate", withExtension: nil) else {
            throw ExtensionsModelError.templateUnavailable
        }
        let paths = self.paths
        let locale = self.locale
        let copy = try await Task.detached(priority: .utility) {
            let current = try ExtensionCatalog.scan(paths: paths, locale: locale)
            return try ExtensionTemplate.copy(from: template, into: paths.rootDirectory,
                                              reservedIDs: Set(current.compactMap(\.declaredID)))
        }.value
        if isActive { try? await refresh(runEnabled: false) }
        return copy
    }

    /// The caller passes the exact definition shown in the consent prompt, not merely its ID.
    func approve(_ shown: ExtensionDefinition) async throws {
        try await refresh(runEnabled: false)
        let key = shown.source.standardizedFileURL.path
        guard let current = candidatesByPath[key]?.definition, current == shown,
              trusted[current.manifest.id] != current.fingerprint else {
            throw ExtensionsModelError.confirmationOutdated
        }
        let id = current.manifest.id
        if trusted.updateValue(current.fingerprint, forKey: id) == nil {
            enabled.insert(id)
            storeEnabled()
        }
        defaults.set(trusted, forKey: SettingsKey.extensionsTrusted)
        publish()
        if enabled.contains(id), let task = requestInitialRun(at: key) { _ = await task.result }
    }

    func setEnabled(_ value: Bool, at source: URL) async throws {
        guard isActive else { throw ExtensionsModelError.inactive }
        if value { try await refresh(runEnabled: false) }
        let key = source.standardizedFileURL.path
        guard let definition = candidatesByPath[key]?.definition else { throw ExtensionsModelError.unavailable }
        let id = definition.manifest.id
        if value, trusted[id] != definition.fingerprint { throw ExtensionsModelError.notEnabled }
        guard enabled.contains(id) != value else { return }
        if value {
            enabled.insert(id)
        } else {
            enabled.remove(id)
            cancelRun(at: key)
            recent.removeValue(forKey: key)
            nextRun.removeValue(forKey: key)
            nextRunWallClock.removeValue(forKey: key)
            pending.removeAll { $0.key == key }
        }
        storeEnabled()
        publish()
        if value, let task = requestInitialRun(at: key) { _ = await task.result }
        rearmTimer()
    }

    func setIncludedInPanel(_ value: Bool, at source: URL) throws {
        let key = source.standardizedFileURL.path
        guard let id = candidatesByPath[key]?.definition?.manifest.id else { throw ExtensionsModelError.unavailable }
        guard includedInPanel.contains(id) != value else { return }
        if value { includedInPanel.insert(id) } else { includedInPanel.remove(id) }
        defaults.set(includedInPanel.sorted(), forKey: SettingsKey.extensionsInPanel)
        publish()
    }

    func runNow(at source: URL) async throws -> ExtensionOutput {
        try await runRequested(at: source, action: nil)
    }

    /// Only call after showing the latest action's confirmation when required by the UI.
    func runAction(_ action: ExtensionOutputAction, at source: URL) async throws -> ExtensionOutput {
        try await runRequested(at: source, action: action)
    }

    private func runRequested(at source: URL, action: ExtensionOutputAction?) async throws -> ExtensionOutput {
        guard isActive else { throw ExtensionsModelError.inactive }
        let key = source.standardizedFileURL.path
        guard let definition = candidatesByPath[key]?.definition else { throw ExtensionsModelError.unavailable }
        guard allowsRun(definition) else { throw ExtensionsModelError.notEnabled }
        guard canStart(definition, at: key) else { throw ExtensionsModelError.busy }
        if let action {
            guard case .succeeded(let output, _, _) = recent[key],
                  output.items.contains(where: { $0.action == action }) else {
                throw ExtensionsModelError.actionUnavailable
            }
        }
        pending.removeAll { $0.key == key }
        let reason: ExtensionActivity.RunReason
        if let action {
            reason = .action(title: action.title)
        } else {
            reason = .manual
        }
        let task = start(definition, at: key, reason: reason, action: action?.id)
        rearmTimer()
        return try await withTaskCancellationHandler { try await task.value } onCancel: { task.cancel() }
    }

    private func refresh(runEnabled: Bool) async throws {
        guard isActive else { throw ExtensionsModelError.inactive }
        let generation = activation
        scanSerial &+= 1
        let serial = scanSerial
        let paths = self.paths
        let locale = self.locale
        if monitor == nil {
            let prepared = await Task.detached(priority: .utility) { try? paths.prepareRoot() }.value
            guard isActive, activation == generation else { throw ExtensionsModelError.inactive }
            if prepared != nil { startMonitoring(generation: generation) }
        }
        let scanned = await Task.detached(priority: .utility) {
            Result { try ExtensionCatalog.scan(paths: paths, locale: locale) }
        }.value
        guard isActive, activation == generation else { throw ExtensionsModelError.inactive }
        if serial > lastAppliedScan {
            lastAppliedScan = serial
            switch scanned {
            case .failure(let error):
                scanError = error.localizedDescription
                apply([], runEnabled: false)
                throw error
            case .success(let found):
                scanError = nil
                apply(found, runEnabled: runEnabled)
            }
        } else if runEnabled {
            for candidate in candidates where candidate.definition.map(allowsRun) == true {
                _ = requestInitialRun(at: candidate.source.standardizedFileURL.path)
            }
        }
        if case .failure(let error) = scanned { throw error }
    }

    private func startMonitoring(generation: UInt64) {
        guard monitor == nil else { return }
        do {
            monitor = try ExtensionDirectoryMonitor(directory: paths.rootDirectory) { [weak self] in
                Task { @MainActor [weak self] in
                    guard let self, self.activation == generation else { return }
                    try? await self.refresh(runEnabled: false)
                }
            }
            monitorError = nil
        } catch {
            monitorError = error.localizedDescription
        }
    }

    private func apply(_ discovered: [ExtensionCandidate], runEnabled: Bool) {
        let old = candidatesByPath
        candidates = discovered
        candidatesByPath = Dictionary(uniqueKeysWithValues: discovered.map { ($0.source.standardizedFileURL.path, $0) })
        for (key, known) in old where known.definition != candidatesByPath[key]?.definition {
            cancelRun(at: key)
            recent.removeValue(forKey: key)
            nextRun.removeValue(forKey: key)
            nextRunWallClock.removeValue(forKey: key)
            pending.removeAll { $0.key == key }
        }
        pending.removeAll { pendingRun in
            !(candidatesByPath[pendingRun.key]?.definition.map(allowsRun) ?? false)
        }
        publish()
        for candidate in discovered {
            guard let definition = candidate.definition, allowsRun(definition) else { continue }
            let key = candidate.source.standardizedFileURL.path
            if runEnabled || old[key]?.definition != definition { _ = requestInitialRun(at: key) }
        }
        rearmTimer()
    }

    private func cancelRun(at key: String) {
        guard var run = running[key], !run.cancelled else { return }
        run.cancelled = true
        run.reason = nil
        run.startedAt = nil
        running[key] = run
        run.task.cancel()
    }

    private func allowsRun(_ definition: ExtensionDefinition) -> Bool {
        let id = definition.manifest.id
        return enabled.contains(id) && trusted[id] == definition.fingerprint
    }

    // A rename can change the discovery key while the previous process group is winding down.
    private func canStart(_ definition: ExtensionDefinition, at key: String) -> Bool {
        running.count < 4 && running[key] == nil
            && !running.values.contains { $0.definition.manifest.id == definition.manifest.id }
    }

    @discardableResult
    private func requestInitialRun(at key: String) -> Task<ExtensionOutput, any Error>? {
        guard let definition = candidatesByPath[key]?.definition, allowsRun(definition), isActive else { return nil }
        if let activeRun = running[key], !activeRun.cancelled { return activeRun.task }
        if !canStart(definition, at: key) {
            if enqueue(key, reason: .initial) { publish() }
            return nil
        }
        pending.removeAll { $0.key == key }
        let task = start(definition, at: key, reason: .initial, action: nil)
        rearmTimer()
        return task
    }

    private func start(
        _ definition: ExtensionDefinition, at key: String, reason: ExtensionActivity.RunReason, action: String?
    ) -> Task<ExtensionOutput, any Error> {
        let trigger: ExtensionTrigger
        switch reason {
        case .schedule:
            trigger = .schedule
        case .initial, .manual:
            trigger = .manual
        case .action:
            trigger = .action
        }
        let request = ExtensionRequest(
            trigger: trigger, action: action, locale: locale, halcyonVersion: version,
            readings: definition.manifest.readings ? snapshot().map(ExtensionReadings.init(snapshot:)) : nil)
        let paths = self.paths
        let started = timing.now()
        let wallStartedAt = Date()
        if definition.manifest.interval > 0 {
            nextRun[key] = started.advanced(by: .seconds(definition.manifest.interval))
            nextRunWallClock[key] = wallStartedAt.addingTimeInterval(TimeInterval(definition.manifest.interval))
        } else {
            nextRun.removeValue(forKey: key)
            nextRunWallClock.removeValue(forKey: key)
        }
        let task = Task { [weak self, execute] in
            let result: Result<ExtensionOutput, any Error>
            do { result = .success(try await execute(definition, paths, request)) }
            catch {
                if case ExtensionExecutionError.definitionChanged = error {
                    try? await self?.refresh(runEnabled: false)
                }
                result = .failure(error)
            }
            self?.complete(at: key, started: started, result: result)
            return try result.get()
        }
        running[key] = .init(definition: definition, task: task, reason: reason, startedAt: wallStartedAt)
        publish()
        return task
    }

    private func complete(
        at key: String, started: ContinuousClock.Instant, result: Result<ExtensionOutput, any Error>
    ) {
        guard let run = running.removeValue(forKey: key) else { return }
        if !run.cancelled, isActive, candidatesByPath[key]?.definition == run.definition, allowsRun(run.definition) {
            let now = Date()
            switch result {
            case .success(let output):
                let elapsed = started.duration(to: timing.now()).components
                recent[key] = .succeeded(output, at: now,
                    duration: Double(elapsed.seconds) + Double(elapsed.attoseconds) / 1e18)
            case .failure(is CancellationError):
                break
            case .failure(let error):
                recent[key] = .failed(error.localizedDescription, at: now)
            }
        }
        publish()
        if isActive { drainPending() }
        rearmTimer()
    }

    private func enqueue(_ key: String, reason: ExtensionActivity.RunReason) -> Bool {
        guard !pending.contains(where: { $0.key == key }) else { return false }
        pending.append(.init(key: key, reason: reason))
        return true
    }

    private func drainPending() {
        let waiting = pending
        var remaining = waiting
        for queued in waiting {
            guard let definition = candidatesByPath[queued.key]?.definition, allowsRun(definition) else {
                remaining.removeAll { $0.key == queued.key }
                pending = remaining
                continue
            }
            guard canStart(definition, at: queued.key) else { continue }
            remaining.removeAll { $0.key == queued.key }
            pending = remaining
            _ = start(definition, at: queued.key, reason: queued.reason, action: nil)
        }
        pending = remaining
        publish()
    }

    private func rearmTimer() {
        guard isActive, let earliest = nextRun.values.min() else {
            timer?.cancel()
            timer = nil
            timerDeadline = nil
            return
        }
        guard timerDeadline != earliest else { return }
        timer?.cancel()
        timerDeadline = earliest
        let sleepUntil = timing.sleepUntil
        timer = Task { [weak self] in
            do { try await sleepUntil(earliest) }
            catch { return }
            guard let self, self.timerDeadline == earliest else { return }
            self.timer = nil
            self.timerDeadline = nil
            self.runScheduled(at: self.timing.now())
        }
    }

    private func runScheduled(at now: ContinuousClock.Instant) {
        guard isActive else { return }
        let wallNow = Date()
        let dueEntries = nextRun.filter { $0.value <= now }
        for (key, _) in dueEntries {
            guard let definition = candidatesByPath[key]?.definition, allowsRun(definition),
                  definition.manifest.interval > 0 else {
                nextRun.removeValue(forKey: key)
                nextRunWallClock.removeValue(forKey: key)
                pending.removeAll { $0.key == key }
                continue
            }
            nextRun[key] = now.advanced(by: .seconds(definition.manifest.interval))
            nextRunWallClock[key] = wallNow.addingTimeInterval(TimeInterval(definition.manifest.interval))
            guard running[key] == nil else { continue }
            if canStart(definition, at: key) {
                _ = start(definition, at: key, reason: .schedule, action: nil)
            } else {
                _ = enqueue(key, reason: .schedule)
            }
        }
        publish()
        rearmTimer()
    }

    private func storeEnabled() { defaults.set(enabled.sorted(), forKey: SettingsKey.extensionsEnabled) }

    private func publish() {
        let updated = candidates.map { candidate in
            let key = candidate.source.standardizedFileURL.path
            let included = candidate.declaredID.map { includedInPanel.contains($0) } ?? false
            let activeRun = running[key].flatMap { $0.cancelled ? nil : $0 }
            let state: ExtensionState
            if let definition = candidate.definition {
                let id = definition.manifest.id
                if let fingerprint = trusted[id] {
                    if fingerprint != definition.fingerprint { state = .changed }
                    else if !enabled.contains(id) { state = .disabled }
                    else if isActive, activeRun != nil { state = .enabled(.running) }
                    else { state = .enabled(recent[key] ?? .idle) }
                } else { state = .untrusted }
            } else { state = .invalid(candidate.issues) }

            var activity = ExtensionActivity.none
            if isActive, case .enabled = state {
                activity.isQueued = activeRun == nil && pending.contains { $0.key == key }
                // A queued run starts as soon as a slot frees, so the next interval is not yet a promise.
                activity.nextRunAt = activity.isQueued ? nil : nextRunWallClock[key]
                if let activeRun {
                    activity.runReason = activeRun.reason
                    activity.runStartedAt = activeRun.startedAt
                    if let previous = recent[key] {
                        switch previous {
                        case .succeeded(_, _, _), .failed(_, _):
                            activity.previous = previous
                        case .idle, .running:
                            break
                        }
                    }
                }
            }
            return ExtensionRecord(
                candidate: candidate, state: state, isIncludedInPanel: included, activity: activity)
        }
        if extensions != updated { extensions = updated }
    }
}
