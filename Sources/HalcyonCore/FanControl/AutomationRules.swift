import Foundation
import HalcyonPlatform

// MARK: - Rules

/// When a rule applies. Temperatures are in °C, CPU load in percent of the whole machine and
/// durations in seconds. `AutomationRuleTracker` decides when each kind starts and ends.
package enum AutomationCondition: Codable, Hashable, Sendable {
    /// The battery reports external power.
    case externalPower
    /// The battery reports running on its own charge.
    case battery
    /// CPU load at or above `percent` for `seconds` without a break.
    case cpu(percent: Double, seconds: TimeInterval)
    /// A temperature sensor, or the hottest chip die (`FanCurve.primarySensorID`), at or above
    /// `celsius` for `seconds` without a break.
    case temperature(sensorID: String, celsius: Double, seconds: TimeInterval)

    /// The sensor a temperature condition reads.
    package var sensorID: String? {
        guard case .temperature(let id, _, _) = self else { return nil }
        return id
    }

    /// How long a CPU or temperature condition must be met before it holds.
    package var duration: TimeInterval? {
        switch self {
        case .externalPower, .battery: nil
        case .cpu(_, let seconds), .temperature(_, _, let seconds): seconds
        }
    }
}

/// One condition and the fan mode it asks for while it holds.
package struct AutomationRule: Codable, Identifiable, Hashable, Sendable {
    package let id: UUID
    package var isEnabled: Bool
    package var condition: AutomationCondition
    /// System automatic, a boost level, a saved preset or a saved curve; never one-off custom
    /// targets.
    package var action: FanMode
    package init(id: UUID, isEnabled: Bool, condition: AutomationCondition, action: FanMode) {
        self.id = id
        self.isEnabled = isEnabled
        self.condition = condition
        self.action = action
    }
}

/// The master switch and the rules in priority order, saved together under `storageKey`.
package struct AutomationRuleSet: Codable, Equatable, Sendable {
    static let storageKey = "halcyon.automation.rules.v1"
    /// Nothing saved yet: no rules, with the switch on so the first rule added takes part.
    static let empty = AutomationRuleSet(isEnabled: true, rules: [])

    package var isEnabled: Bool
    package var rules: [AutomationRule]

    /// The rules that take part, highest priority first; none while the switch is off.
    package var activeRules: [AutomationRule] { isEnabled ? rules.filter(\.isEnabled) : [] }
}

/// Limits that keep a rule meaningful, and edits that respect them.
package enum AutomationRuleEditing {
    package static let cpuRange: ClosedRange<Double> = 0...100
    /// Sensors include batteries and storage, not just the hot CPU die.
    package static let temperatureRange: ClosedRange<Double> = -20...125
    package static let durationRange: ClosedRange<TimeInterval> = 0...86_400

    package static func isValid(_ rule: AutomationRule) -> Bool {
        if case .custom(let targets) = rule.action,
            targets.isEmpty || targets.contains(where: { $0.key < 0 || $0.value < 0 })
        {
            return false
        }
        switch rule.condition {
        case .externalPower, .battery:
            return true
        case .cpu(let percent, let seconds):
            return cpuRange.contains(percent) && durationRange.contains(seconds)
        case .temperature(let sensorID, let celsius, let seconds):
            return !sensorID.isEmpty && temperatureRange.contains(celsius)
                && durationRange.contains(seconds)
        }
    }

    /// False for a preset or curve that is no longer saved: it can be neither applied nor
    /// restored.
    package static func exists(_ mode: FanMode, presetIDs: Set<UUID>, curveIDs: Set<UUID>) -> Bool {
        switch mode {
        case .automatic, .boost, .custom: true
        case .preset(let id): presetIDs.contains(id)
        case .curve(let id): curveIDs.contains(id)
        }
    }

    /// The rules with `rule` saved in place or appended; nil when it is invalid.
    static func saving(_ rule: AutomationRule, in set: AutomationRuleSet) -> AutomationRuleSet? {
        guard isValid(rule) else { return nil }
        var updated = set
        if let index = updated.rules.firstIndex(where: { $0.id == rule.id }) {
            updated.rules[index] = rule
        } else {
            updated.rules.append(rule)
        }
        return updated
    }

    static func deleting(id: UUID, in set: AutomationRuleSet) -> AutomationRuleSet? {
        guard set.rules.contains(where: { $0.id == id }) else { return nil }
        var updated = set
        updated.rules.removeAll { $0.id == id }
        return updated
    }

    /// The rule moved `offset` places up (negative, higher priority) or down; nil past either end.
    static func moving(id: UUID, by offset: Int, in set: AutomationRuleSet) -> AutomationRuleSet? {
        guard offset != 0, let index = set.rules.firstIndex(where: { $0.id == id }),
            set.rules.indices.contains(index + offset)
        else { return nil }
        var updated = set
        let rule = updated.rules.remove(at: index)
        updated.rules.insert(rule, at: index + offset)
        return updated
    }
}

struct AutomationRuleStore {
    let defaults: UserDefaults

    init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
    }

    /// The saved rules, or `.empty` when none were saved. Data this version cannot read or trust
    /// throws `SavedListError.unreadable` and is never overwritten.
    func load() throws -> AutomationRuleSet {
        guard let stored = defaults.object(forKey: AutomationRuleSet.storageKey) else { return .empty }
        guard let data = stored as? Data,
            let saved = try? JSONDecoder().decode(AutomationRuleSet.self, from: data),
            Set(saved.rules.map(\.id)).count == saved.rules.count,
            saved.rules.allSatisfy({ AutomationRuleEditing.isValid($0) })
        else { throw SavedListError.unreadable }
        return saved
    }

    func write(_ set: AutomationRuleSet) throws {
        // Refuse to replace data that has become unreadable since the last load.
        _ = try load()
        let data = try JSONEncoder().encode(set)
        defaults.set(data, forKey: AutomationRuleSet.storageKey)
        guard defaults.data(forKey: AutomationRuleSet.storageKey) == data else {
            throw SavedListError.writeNotAccepted
        }
    }
}

// MARK: - Conditions

/// What one sample says about the inputs rules watch. Unreadable inputs stay nil or absent:
/// never zero, and never evidence for or against a condition.
struct AutomationObservation: Equatable, Sendable {
    /// The battery's `ExternalConnected`; nil without a battery reading, e.g. on a desktop Mac.
    var externalPower: Bool?
    /// Whole-machine CPU load, 0…100.
    var cpuPercent: Double?
    /// Readings by sensor id; `FanCurve.primarySensorID` is the hottest chip die.
    var celsius: [String: Double]

    init(externalPower: Bool? = nil, cpuPercent: Double? = nil, celsius: [String: Double] = [:]) {
        self.externalPower = externalPower
        self.cpuPercent = cpuPercent
        self.celsius = celsius
    }

    /// The inputs in `snapshot` for rules that read the sensors in `sensorIDs`.
    init(snapshot: HardwareSnapshot, sensorIDs: some Sequence<String>) {
        externalPower = snapshot.power.battery?.externalConnected
        cpuPercent = snapshot.cpuUsage.flatMap { (0...1).contains($0) ? $0 * 100 : nil }
        var celsius: [String: Double] = [:]
        for id in sensorIDs {
            celsius[id] = FanCurve.reading(id, in: snapshot)
        }
        self.celsius = celsius
    }
}

/// A condition's progress after the latest sample.
package enum AutomationConditionState: Equatable, Sendable {
    /// Not met, or unreadable.
    case idle
    /// Met without a break since `since`; holds once the rule's duration has passed.
    case rising(since: Date)
    case holding
    /// Still holding, but below the release level without a break since `since`.
    case releasing(since: Date)

    /// The rule asks for its action.
    var holds: Bool {
        switch self {
        case .holding, .releasing: true
        case .idle, .rising: false
        }
    }
}

/// Follows one rule's condition from sample to sample.
///
/// Power conditions start and end with the power source itself. CPU and temperature conditions
/// start once the value stays at or above the threshold for the rule's duration, and end only
/// after it stays below a lower release level — 10 points (CPU) or 5 °C under the threshold —
/// for 30 seconds, so a value hovering at the threshold does not switch the fans back and forth.
/// An unreadable value is no evidence either way: it starts or ends nothing and restarts any
/// count in progress.
package struct AutomationRuleTracker: Equatable, Sendable {
    package static let cpuReleaseMargin = 10.0
    package static let temperatureReleaseMargin = 5.0
    package static let releaseDuration: TimeInterval = 30

    let condition: AutomationCondition
    private(set) var state: AutomationConditionState = .idle

    init(condition: AutomationCondition) {
        self.condition = condition
    }

    var holds: Bool { state.holds }

    mutating func update(_ observation: AutomationObservation, at now: Date) {
        switch condition {
        case .externalPower:
            follow(external: observation.externalPower, wanted: true)
        case .battery:
            follow(external: observation.externalPower, wanted: false)
        case .cpu(let percent, let seconds):
            follow(
                observation.cpuPercent, threshold: percent,
                release: percent - Self.cpuReleaseMargin, duration: seconds, at: now)
        case .temperature(let sensorID, let celsius, let seconds):
            follow(
                observation.celsius[sensorID], threshold: celsius,
                release: celsius - Self.temperatureReleaseMargin, duration: seconds, at: now)
        }
    }

    /// Nothing was seen “without a break” across a gap: counts in progress start over.
    mutating func restartCounts() {
        switch state {
        case .rising: state = .idle
        case .releasing: state = .holding
        case .idle, .holding: break
        }
    }

    private mutating func follow(external: Bool?, wanted: Bool) {
        guard let external else { return }
        state = external == wanted ? .holding : .idle
    }

    private mutating func follow(
        _ value: Double?, threshold: Double, release: Double, duration: TimeInterval, at now: Date
    ) {
        guard let value, value.isFinite else {
            restartCounts()
            return
        }
        if state.holds {
            guard value < release else {
                state = .holding
                return
            }
            if case .releasing(let since) = state {
                if now.timeIntervalSince(since) >= Self.releaseDuration { state = .idle }
            } else {
                state = .releasing(since: now)
            }
        } else {
            guard value >= threshold else {
                state = .idle
                return
            }
            let since: Date
            if case .rising(let start) = state { since = start } else { since = now }
            state = now.timeIntervalSince(since) >= duration ? .holding : .rising(since: since)
        }
    }
}

// MARK: - Engine

/// A selection the engine asks for.
struct AutomationCommand: Equatable, Sendable {
    let mode: FanMode
    /// The rule whose action `mode` is; nil when `mode` restores the user's own mode.
    let ruleID: UUID?
}

/// How a command ended, judged once `PanelState.select` has returned.
enum AutomationOutcome: Equatable, Sendable {
    /// The helper confirmed the mode.
    case applied
    /// The user selected a mode while the request was in flight; their choice stands.
    case userSelected
    /// Refused or not confirmed. The same mode is not asked for again within `retryInterval`.
    case failed
}

/// The app's side of a step.
struct AutomationContext: Sendable {
    /// The mode in effect, whoever selected it.
    var currentMode: FanMode
    /// The user selected a mode by hand since the previous step.
    var userSelected = false
    /// Pro, helper and model allow a selection, and no other selection is in progress.
    var canSelect = true
    var presetIDs: Set<UUID> = []
    var curveIDs: Set<UUID> = []

    func exists(_ mode: FanMode) -> Bool {
        AutomationRuleEditing.exists(mode, presetIDs: presetIDs, curveIDs: curveIDs)
    }
}

/// Decides, sample by sample, which mode the rules want. Pure: each sample brings its own time,
/// and the caller carries out the returned command and reports how it ended.
///
/// - The first rule in list order whose condition holds wins; a rule whose preset or curve was
///   deleted never wins.
/// - When rules first take over, the mode in effect — the user's own choice — is kept as the
///   baseline and restored once no rule holds. Handing over between rules keeps that baseline.
/// - A manual selection always wins: the baseline is dropped, since nothing of the rules' is left
///   to undo, and every rule holding at that moment stays quiet until its condition ends. Rules
///   whose conditions start later act as usual.
struct AutomationEngine: Sendable {
    /// A longer wait between samples (sleep, a stalled sampler, a clock change) breaks every
    /// “without a break”.
    static let maximumSampleGap: TimeInterval = 20
    /// A refused or unconfirmed mode is not asked for again sooner.
    static let retryInterval: TimeInterval = 30

    enum Phase: Equatable, Sendable {
        /// The user's mode is in effect.
        case idle
        /// Rules hold the fans, or are trying to; `baseline` returns once none holds.
        case engaged(baseline: FanMode)
    }

    private struct Failure: Sendable {
        let mode: FanMode
        let at: Date
    }

    private(set) var phase: Phase = .idle
    /// The rule whose action is wanted after the latest step.
    private(set) var winner: UUID?
    private(set) var trackers: [UUID: AutomationRuleTracker] = [:]
    /// Rules the user overrode while they held; each waits until its condition ends.
    private(set) var suppressed: Set<UUID> = []
    private var lastSample: Date?
    private var failure: Failure?

    var baseline: FanMode? {
        guard case .engaged(let baseline) = phase else { return nil }
        return baseline
    }

    /// Feeds one sample taken at `now` and returns the selection to make, if any. The phase is
    /// updated before the command is returned, so the user's mode is kept however it ends.
    mutating func step(
        _ observation: AutomationObservation, rules: AutomationRuleSet,
        context: AutomationContext, at now: Date
    ) -> AutomationCommand? {
        track(observation, rules: rules, at: now)
        if context.userSelected {
            yieldToUser()
            return nil
        }
        let winning = rules.activeRules.first { rule in
            trackers[rule.id]?.holds == true && !suppressed.contains(rule.id)
                && context.exists(rule.action)
        }
        winner = winning?.id
        let target: FanMode
        if let winning {
            target = winning.action
        } else if let baseline {
            target = context.exists(baseline) ? baseline : .automatic
        } else {
            return nil
        }
        if context.currentMode == target {
            failure = nil
            if winning == nil {
                phase = .idle
            } else if baseline == nil {
                // The rule asks for the mode the user already chose; it stays afterwards.
                phase = .engaged(baseline: context.currentMode)
            }
            return nil
        }
        guard context.canSelect else { return nil }
        if let failure, failure.mode == target {
            let waited = now.timeIntervalSince(failure.at)
            if waited >= 0, waited < Self.retryInterval { return nil }
        }
        if baseline == nil { phase = .engaged(baseline: context.currentMode) }
        return AutomationCommand(mode: target, ruleID: winning?.id)
    }

    /// Reports how `command`, returned by the step at `now`, ended.
    mutating func finish(_ command: AutomationCommand, outcome: AutomationOutcome, at now: Date) {
        switch outcome {
        case .applied:
            failure = nil
            if command.ruleID == nil { phase = .idle }
        case .userSelected:
            yieldToUser()
        case .failed:
            failure = Failure(mode: command.mode, at: now)
        }
    }

    private mutating func yieldToUser() {
        phase = .idle
        winner = nil
        failure = nil
        suppressed = Set(trackers.filter { $0.value.holds }.keys)
    }

    private mutating func track(
        _ observation: AutomationObservation, rules: AutomationRuleSet, at now: Date
    ) {
        if let lastSample {
            let gap = now.timeIntervalSince(lastSample)
            if gap < 0 || gap > Self.maximumSampleGap {
                for id in trackers.keys { trackers[id]?.restartCounts() }
            }
        }
        lastSample = now
        var updated: [UUID: AutomationRuleTracker] = [:]
        for rule in rules.activeRules {
            // An edited condition starts over.
            var tracker =
                trackers[rule.id].flatMap { $0.condition == rule.condition ? $0 : nil }
                ?? AutomationRuleTracker(condition: rule.condition)
            tracker.update(observation, at: now)
            updated[rule.id] = tracker
        }
        trackers = updated
        // A quieted rule may act again once its condition has ended.
        suppressed = suppressed.filter { updated[$0]?.holds == true }
    }
}
