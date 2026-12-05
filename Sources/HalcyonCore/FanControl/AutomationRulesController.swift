import Combine
import Foundation
import HalcyonPlatform

/// What the rules are doing, for the section's hint.
package enum AutomationStatus: Equatable, Sendable {
    /// The master switch is off and nothing waits to be restored.
    case off
    /// No rule holds.
    case watching
    /// The rule's action is the mode in effect; `baseline` returns once no rule holds.
    case applied(rule: UUID, baseline: FanMode)
    /// The rule holds but its action is not in effect: control is unavailable, a refused request
    /// waits to retry, or a curve's sensor has not been read yet.
    case pending(rule: UUID)
    /// The user selected a mode while rules held; those rules wait until their conditions end.
    case paused
    /// No rule holds, and the user's own mode is not back yet.
    case restoring(FanMode)
}

/// A temperature sensor seen since launch. Raw SMC sensors are only sampled on request, so a
/// condition can pick one seen earlier, e.g. on the sensors page.
package struct AutomationSensor: Equatable, Sendable {
    package let id: String
    package let name: String
    package let source: String
    package let group: TemperatureSensorGroup
    package init(id: String, name: String, source: String, group: TemperatureSensorGroup) {
        self.id = id
        self.name = name
        self.source = source
        self.group = group
    }
}

/// Runs the saved rules against every sample and keeps them editable.
///
/// AppDelegate calls `evaluate` after each sample, once `PanelState` has refreshed, and adds
/// `referencedSMCKeys` to the keys the sampler reads. Rules require Pro, a ready helper and a
/// supported Mac; they never ask to install the helper.
///
/// Rules select through `PanelState.select(_:presets:origin: .automation)`, which changes only the
/// mode in effect and never `SettingsKey.lastMode`. The saved mode therefore stays the user's
/// last manual choice: a relaunch resumes the user's mode rather than a rule's, and a rule that
/// still holds takes over again from fresh readings.
@MainActor
package final class AutomationRulesController: ObservableObject {
    /// The master switch and the rules in priority order, as saved.
    @Published package private(set) var configuration: AutomationRuleSet = .empty
    @Published package private(set) var readFailed = false
    @Published package private(set) var writeFailed = false
    @Published package private(set) var status: AutomationStatus = .watching
    /// Why rules cannot select now (Pro, helper or model), or nil.
    @Published package private(set) var blockedReason: String?
    /// Why the latest selection a rule asked for did not take effect, while it still matters.
    @Published package private(set) var failure: String?
    /// The condition of every rule taking part, as of the latest sample.
    @Published package private(set) var conditions: [UUID: AutomationConditionState] = [:]
    /// Rules the user overrode; each waits until its condition ends.
    @Published package private(set) var pausedRules: Set<UUID> = []
    /// Temperature sensors seen since launch, by id.
    @Published package private(set) var sensors: [String: AutomationSensor] = [:]

    private let store: AutomationRuleStore
    private let controlRefusal: @MainActor () -> String?
    private var engine = AutomationEngine()
    /// `PanelState.manualSelectionToken` as of the previous sample; nil before the first.
    private var seenToken: UInt64?
    private var isEvaluating = false
    /// Raw SMC keys of saved curves, refreshed every sample.
    private var curveKeys: [UUID: String] = [:]
    private var observedMode: FanMode = .automatic

    /// `controlRefusal` says why rules may not control the fans, or nil. The default reads Pro
    /// without starting the trial; selecting does that, as for any request.
    package init(
        defaults: UserDefaults = .standard,
        controlRefusal: @escaping @MainActor () -> String? = {
            ProAccess.shared.canControlFans
                ? nil : String(localized: "试用已结束，自动规则需要清晏 Pro。")
        }
    ) {
        store = AutomationRuleStore(defaults: defaults)
        self.controlRefusal = controlRefusal
        load()
    }

    /// Raw SMC keys the rules need read: sensors their conditions watch, sensors of curves their
    /// actions follow, and the sensor of the user's curve waiting to be restored. The sampler
    /// reads raw keys only on request, and a curve cannot start without its reading.
    package var referencedSMCKeys: Set<String> {
        var keys: Set<String> = []
        var curveIDs: [UUID] = []
        for rule in configuration.activeRules {
            if let key = rule.condition.sensorID.flatMap(Self.smcKey) { keys.insert(key) }
            if let id = rule.action.curveID { curveIDs.append(id) }
        }
        if let id = engine.baseline?.curveID { curveIDs.append(id) }
        for id in curveIDs {
            if let key = curveKeys[id] { keys.insert(key) }
        }
        return keys
    }

    /// Hardware groups the rules need read beyond what every sample reads: CPU load and battery
    /// state their conditions watch, and IOHID sensors their conditions watch, the curves their
    /// actions follow, or the user's curve waiting to be restored read.
    package func samplingGroups(curves: [FanCurve]) -> SamplingGroups {
        var groups: SamplingGroups = []
        var curveIDs: Set<UUID> = []
        for rule in configuration.activeRules {
            switch rule.condition {
            case .cpu:
                groups.insert(.systemMetrics)
            case .externalPower, .battery:
                groups.insert(.battery)
            case .temperature(let sensorID, _, _):
                if sensorID.hasPrefix("hid:") { groups.insert(.auxiliarySensors) }
            }
            if let id = rule.action.curveID { curveIDs.insert(id) }
        }
        if let id = engine.baseline?.curveID { curveIDs.insert(id) }
        if curves.contains(where: { curveIDs.contains($0.id) && $0.sensorID.hasPrefix("hid:") }) {
            groups.insert(.auxiliarySensors)
        }
        return groups
    }

    // MARK: Evaluation

    /// Runs the rules against one sample, already given to `state`. Selects at most once, and
    /// only while control is available.
    package func evaluate(snapshot: HardwareSnapshot, state: PanelState, presets: [FixedRPMPreset]) async {
        guard !isEvaluating else { return }
        isEvaluating = true
        defer { isEvaluating = false }
        catalog(snapshot.sensors)
        curveKeys = Dictionary(
            state.curves.compactMap { curve in curve.smcKey.map { (curve.id, $0) } },
            uniquingKeysWith: { first, _ in first })
        // Every manual request bumps the token, refused and repeated ones too; rules never do.
        let token = state.manualSelectionToken
        let userSelected = seenToken.map { $0 != token } ?? false
        seenToken = token
        let blocked = blockReason(state)
        let now = snapshot.sampledAt
        let context = AutomationContext(
            currentMode: state.mode, userSelected: userSelected,
            canSelect: blocked == nil && !state.isBusy,
            presetIDs: Set(presets.map(\.id)), curveIDs: Set(state.curves.map(\.id)))
        let observation = AutomationObservation(
            snapshot: snapshot,
            sensorIDs: configuration.activeRules.compactMap(\.condition.sensorID))
        // The engine keeps the user's mode before it returns a command, so it survives however
        // the request below ends.
        let command = engine.step(observation, rules: configuration, context: context, at: now)
        publish(mode: state.mode, blocked: blocked)
        guard let command else { return }
        guard Self.canStart(command.mode, snapshot: snapshot, curves: state.curves) else {
            // Its raw key is read from the next sample on; asking now would only be refused.
            // Not a failure: the engine holds no request in flight, so the next step asks again
            // without the retry wait, or returns to idle if the condition has ended meanwhile.
            setFailure(PanelState.curveSensorUnreadableMessage)
            return
        }
        // `.automation` changes only the mode in effect, never the saved last mode (see above).
        await state.select(command.mode, presets: presets, origin: .automation)
        let outcome: AutomationOutcome
        if state.manualSelectionToken != token {
            // The user selected while this request was in flight. Their choice stands: the rule's
            // request does not count as applied, and nothing is restored over it later.
            seenToken = state.manualSelectionToken
            outcome = .userSelected
        } else if Self.isInEffect(command.mode, state: state) {
            outcome = .applied
        } else {
            outcome = .failed
        }
        engine.finish(command, outcome: outcome, at: now)
        if outcome == .failed {
            setFailure(state.message ?? String(localized: "后台助手未确认所请求的风扇模式。"))
        }
        publish(mode: state.mode, blocked: blockReason(state))
    }

    // MARK: Editing

    /// Turns every rule on or off together. Off hands back to the user's mode at the next sample.
    @discardableResult
    package func setEnabled(_ enabled: Bool) -> Bool {
        var updated = configuration
        updated.isEnabled = enabled
        return write(updated)
    }

    /// Saves a new or edited rule. False when the rule is invalid or storage refused it.
    @discardableResult
    package func save(_ rule: AutomationRule) -> Bool {
        guard let updated = AutomationRuleEditing.saving(rule, in: configuration) else { return false }
        return write(updated)
    }

    @discardableResult
    package func setRuleEnabled(id: UUID, _ enabled: Bool) -> Bool {
        guard var rule = configuration.rules.first(where: { $0.id == id }) else { return false }
        rule.isEnabled = enabled
        return save(rule)
    }

    @discardableResult
    package func delete(id: UUID) -> Bool {
        guard let updated = AutomationRuleEditing.deleting(id: id, in: configuration) else {
            return false
        }
        return write(updated)
    }

    /// Moves a rule up (negative `offset`, higher priority) or down.
    @discardableResult
    package func move(id: UUID, by offset: Int) -> Bool {
        guard let updated = AutomationRuleEditing.moving(id: id, by: offset, in: configuration) else {
            return false
        }
        return write(updated)
    }

    package func load() {
        do {
            let loaded = try store.load()
            if configuration != loaded { configuration = loaded }
            if readFailed { readFailed = false }
            if writeFailed { writeFailed = false }
        } catch {
            readFailed = true
        }
        publish(mode: observedMode, blocked: blockedReason)
    }

    // MARK: Private

    private func write(_ updated: AutomationRuleSet) -> Bool {
        guard !readFailed else { return false }
        do {
            try store.write(updated)
            configuration = updated
            if writeFailed { writeFailed = false }
            publish(mode: observedMode, blocked: blockedReason)
            return true
        } catch SavedListError.unreadable {
            readFailed = true
            return false
        } catch {
            writeFailed = true
            return false
        }
    }

    private func blockReason(_ state: PanelState) -> String? {
        if state.isCalibrating { return String(localized: "正在校准风扇曲线，规则暂停。") }
        if let refusal = controlRefusal() { return refusal }
        if case .unsupported(let reason) = state.controlSupport { return HelperReason.localized(reason) }
        switch state.helper {
        case .ready: return nil
        case .checking: return String(localized: "正在检查后台助手…")
        case .notInstalled: return String(localized: "安装后台助手后，规则才会生效。")
        case .outdated: return String(localized: "更新后台助手后，规则才会生效。")
        case .unreachable: return PanelState.unreachableMessage
        case .installing: return String(localized: "正在安装后台助手…")
        }
    }

    /// Publishes only real changes; every assignment to a published property redraws the views.
    private func publish(mode: FanMode, blocked: String?) {
        observedMode = mode
        if blockedReason != blocked { blockedReason = blocked }
        var states: [UUID: AutomationConditionState] = [:]
        for rule in configuration.activeRules {
            if let tracker = engine.trackers[rule.id], tracker.condition == rule.condition {
                states[rule.id] = tracker.state
            }
        }
        if conditions != states { conditions = states }
        let paused = configuration.isEnabled ? engine.suppressed : []
        if pausedRules != paused { pausedRules = paused }
        let updated = makeStatus(mode: mode)
        if status != updated { status = updated }
        switch updated {
        case .pending, .restoring: break
        case .off, .watching, .applied, .paused: if failure != nil { failure = nil }
        }
    }

    private func makeStatus(mode: FanMode) -> AutomationStatus {
        if let id = engine.winner, let rule = configuration.activeRules.first(where: { $0.id == id }) {
            if let baseline = engine.baseline, rule.action == mode {
                return .applied(rule: id, baseline: baseline)
            }
            return .pending(rule: id)
        }
        if let baseline = engine.baseline { return .restoring(baseline) }
        guard configuration.isEnabled else { return .off }
        return pausedRules.isEmpty ? .watching : .paused
    }

    private func setFailure(_ text: String) {
        if failure != text { failure = text }
    }

    private func catalog(_ seen: [TemperatureSensor]) {
        guard seen.contains(where: { sensors[$0.id] == nil }) else { return }
        var updated = sensors
        for sensor in seen where updated[sensor.id] == nil {
            updated[sensor.id] = AutomationSensor(
                id: sensor.id, name: sensor.name, source: sensor.source, group: sensor.group)
        }
        sensors = updated
    }

    /// Confirmed rather than merely requested: the mode changed, nothing was refused, and the
    /// helper reports the matching state. An unchanged mode next to a refusal is not success.
    private static func isInEffect(_ mode: FanMode, state: PanelState) -> Bool {
        guard state.mode == mode, state.message == nil else { return false }
        return mode == .automatic ? state.status == .automatic : state.status.isHalcyonControlling
    }

    /// A curve starts from its sensor's reading. A raw key nobody asked for yet is first read
    /// from the next sample, so such a curve waits instead of being refused.
    private static func canStart(_ mode: FanMode, snapshot: HardwareSnapshot, curves: [FanCurve])
        -> Bool
    {
        guard let id = mode.curveID, let curve = curves.first(where: { $0.id == id }) else {
            return true
        }
        return curve.reading(in: snapshot) != nil
    }

    nonisolated private static func smcKey(_ sensorID: String) -> String? {
        let prefix = "smc:"
        guard sensorID.hasPrefix(prefix) else { return nil }
        return String(sensorID.dropFirst(prefix.count))
    }
}
