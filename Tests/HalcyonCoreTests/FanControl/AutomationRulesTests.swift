import Foundation
import HalcyonPlatform
import Testing

@testable import HalcyonCore

// MARK: - Fixtures

/// Two fans with the Mac17,9 range 2317…7826 RPM.
private let ruleFans = [
    FanReading(id: 0, rpm: 3800, minimumRPM: 2317, maximumRPM: 7826),
    FanReading(id: 1, rpm: 3800, minimumRPM: 2317, maximumRPM: 7826),
]

private func rule(_ condition: AutomationCondition, _ action: FanMode, enabled: Bool = true)
    -> AutomationRule
{
    AutomationRule(id: UUID(), isEnabled: enabled, condition: condition, action: action)
}

private func time(_ seconds: TimeInterval) -> Date { Date(timeIntervalSinceReferenceDate: seconds) }

private func cpu(_ percent: Double?) -> AutomationObservation {
    AutomationObservation(cpuPercent: percent)
}

private func power(_ external: Bool?) -> AutomationObservation {
    AutomationObservation(externalPower: external)
}

private func celsius(_ value: Double?, sensor: String) -> AutomationObservation {
    AutomationObservation(celsius: value.map { [sensor: $0] } ?? [:])
}

/// Drives the engine as the controller does. A returned command is carried out with `outcome`;
/// `applied` makes its mode the one in effect. A class, so `#expect` can call it directly.
private final class Driver {
    var engine = AutomationEngine()
    var rules: AutomationRuleSet
    var mode: FanMode
    var canSelect = true
    var presetIDs: Set<UUID> = []
    var curveIDs: Set<UUID> = []

    init(_ rules: [AutomationRule], mode: FanMode = .automatic) {
        self.rules = AutomationRuleSet(isEnabled: true, rules: rules)
        self.mode = mode
    }

    @discardableResult
    func sample(
        _ observation: AutomationObservation, at seconds: TimeInterval, userSelected: Bool = false,
        outcome: AutomationOutcome = .applied
    ) -> AutomationCommand? {
        let context = AutomationContext(
            currentMode: mode, userSelected: userSelected, canSelect: canSelect,
            presetIDs: presetIDs, curveIDs: curveIDs)
        let command = engine.step(observation, rules: rules, context: context, at: time(seconds))
        if let command {
            if outcome == .applied { mode = command.mode }
            engine.finish(command, outcome: outcome, at: time(seconds))
        }
        return command
    }

    /// The user selects `selected` by hand just before the sample at `seconds`.
    @discardableResult
    func userSelects(
        _ selected: FanMode, then observation: AutomationObservation, at seconds: TimeInterval
    ) -> AutomationCommand? {
        mode = selected
        return sample(observation, at: seconds, userSelected: true)
    }
}

// MARK: - Duration

@Test func aCPURuleStartsOnlyAfterItsWholeDuration() {
    let hot = rule(.cpu(percent: 80, seconds: 30), .boost(.full))
    let driver = Driver([hot])
    #expect(driver.sample(cpu(85), at: 0) == nil)
    #expect(driver.sample(cpu(95), at: 10) == nil)
    #expect(driver.sample(cpu(80), at: 29) == nil)
    #expect(driver.engine.trackers[hot.id]?.state == .rising(since: time(0)))
    #expect(driver.sample(cpu(81), at: 30) == AutomationCommand(mode: .boost(.full), ruleID: hot.id))
    #expect(driver.mode == .boost(.full))
}

@Test func aDipOrAnUnreadableSampleRestartsTheCount() {
    let hot = rule(.cpu(percent: 80, seconds: 30), .boost(.full))
    let driver = Driver([hot])
    driver.sample(cpu(90), at: 0)
    driver.sample(cpu(79), at: 10)
    driver.sample(cpu(90), at: 20)
    #expect(driver.sample(cpu(90), at: 40) == nil)
    driver.sample(cpu(nil), at: 45)
    #expect(driver.engine.trackers[hot.id]?.state == .idle)
    driver.sample(cpu(90), at: 50)
    #expect(driver.sample(cpu(90), at: 70) == nil)
    #expect(driver.sample(cpu(90), at: 80)?.ruleID == hot.id)
}

@Test func aGapInSamplingRestartsCounts() {
    let hot = rule(.cpu(percent: 80, seconds: 30), .boost(.full))
    let driver = Driver([hot])
    driver.sample(cpu(90), at: 0)
    driver.sample(cpu(90), at: 20)
    // The Mac slept: 25 seconds without a sample are no evidence the load stayed high.
    #expect(driver.sample(cpu(90), at: 45) == nil)
    #expect(driver.engine.trackers[hot.id]?.state == .rising(since: time(45)))
    #expect(driver.sample(cpu(90), at: 60) == nil)
    #expect(driver.sample(cpu(90), at: 75)?.ruleID == hot.id)
}

// MARK: - Hysteresis

@Test func aCPURuleEndsOnlyAfterThirtySecondsTenPointsBelow() {
    let hot = rule(.cpu(percent: 80, seconds: 10), .boost(.full))
    let driver = Driver([hot], mode: .boost(.balanced))
    driver.sample(cpu(90), at: 0)
    #expect(driver.sample(cpu(90), at: 10)?.mode == .boost(.full))
    // Between the release level and the threshold the rule holds however long it stays there.
    for second in stride(from: 20.0, through: 200, by: 10) {
        #expect(driver.sample(cpu(75), at: second) == nil)
    }
    #expect(driver.sample(cpu(69), at: 210) == nil)
    // Back above 70 %: the release count starts over.
    #expect(driver.sample(cpu(72), at: 230) == nil)
    #expect(driver.sample(cpu(60), at: 240) == nil)
    #expect(driver.sample(cpu(60), at: 260) == nil)
    #expect(driver.engine.trackers[hot.id]?.state == .releasing(since: time(240)))
    #expect(
        driver.sample(cpu(60), at: 270) == AutomationCommand(mode: .boost(.balanced), ruleID: nil))
    #expect(driver.engine.phase == .idle)
}

@Test func aTemperatureRuleEndsOnlyAfterThirtySecondsFiveDegreesBelow() {
    let sensor = "smc:TB0T"
    let warm = rule(.temperature(sensorID: sensor, celsius: 85, seconds: 5), .boost(.strong))
    let driver = Driver([warm])
    driver.sample(celsius(86, sensor: sensor), at: 0)
    #expect(driver.sample(celsius(85, sensor: sensor), at: 5)?.mode == .boost(.strong))
    #expect(driver.sample(celsius(81, sensor: sensor), at: 15) == nil)
    // 80 °C is not below the release level.
    #expect(driver.sample(celsius(80, sensor: sensor), at: 35) == nil)
    #expect(driver.engine.trackers[warm.id]?.state == .holding)
    driver.sample(celsius(79.9, sensor: sensor), at: 40)
    #expect(driver.sample(celsius(79, sensor: sensor), at: 55) == nil)
    #expect(driver.sample(celsius(79, sensor: sensor), at: 69) == nil)
    #expect(
        driver.sample(celsius(79, sensor: sensor), at: 70)
            == AutomationCommand(mode: .automatic, ruleID: nil))
}

@Test func powerRulesStartAndEndWithTheSourceAtOnce() {
    let onBattery = rule(.battery, .boost(.balanced))
    let driver = Driver([onBattery], mode: .boost(.strong))
    #expect(driver.sample(power(true), at: 0) == nil)
    #expect(
        driver.sample(power(false), at: 1)
            == AutomationCommand(mode: .boost(.balanced), ruleID: onBattery.id))
    // An unreadable source is not a change.
    #expect(driver.sample(power(nil), at: 2) == nil)
    #expect(driver.engine.trackers[onBattery.id]?.holds == true)
    #expect(
        driver.sample(power(true), at: 3) == AutomationCommand(mode: .boost(.strong), ruleID: nil))

    let pluggedIn = rule(.externalPower, .boost(.full))
    let plugged = Driver([pluggedIn])
    #expect(plugged.sample(power(nil), at: 0) == nil)
    #expect(plugged.sample(power(true), at: 1)?.ruleID == pluggedIn.id)
    #expect(plugged.sample(power(false), at: 2) == AutomationCommand(mode: .automatic, ruleID: nil))
}

// MARK: - Unreadable values

@Test func unreadableReadingsNeitherStartNorEndARule() {
    let hot = rule(.cpu(percent: 80, seconds: 5), .boost(.full))
    let warm = rule(
        .temperature(sensorID: "hid:PMU tdie1", celsius: 90, seconds: 5), .boost(.strong))
    let driver = Driver([warm, hot])
    // Unreadable is never taken as zero, nor as hot: nothing starts, however long it lasts.
    for second in stride(from: 0.0, through: 60, by: 5) {
        #expect(driver.sample(AutomationObservation(), at: second) == nil)
    }
    #expect(driver.engine.trackers.values.allSatisfy { $0.state == .idle })
    driver.sample(cpu(90), at: 65)
    #expect(driver.sample(cpu(90), at: 70)?.ruleID == hot.id)
    // A rule that holds does not end while its reading is unreadable; zero would have ended it.
    for second in stride(from: 75.0, through: 200, by: 5) {
        #expect(driver.sample(AutomationObservation(), at: second) == nil)
    }
    #expect(driver.engine.trackers[hot.id]?.state == .holding)
    #expect(driver.mode == .boost(.full))
}

@Test func observationsKeepMissingDataMissing() throws {
    let empty = HardwareSnapshot(
        model: FanController.verifiedModel, pressure: .nominal, temperature: nil,
        fans: .available(ruleFans), cpuUsage: nil)
    let unread = AutomationObservation(
        snapshot: empty, sensorIDs: [FanCurve.primarySensorID, "smc:TB0T"])
    #expect(unread.cpuPercent == nil)
    #expect(unread.externalPower == nil)
    #expect(unread.celsius.isEmpty)
    for usage in [Double.nan, -0.1, 1.5] {
        let implausible = HardwareSnapshot(
            model: FanController.verifiedModel, pressure: .nominal, temperature: nil,
            fans: .available(ruleFans), cpuUsage: usage)
        #expect(AutomationObservation(snapshot: implausible, sensorIDs: []).cpuPercent == nil)
    }

    let battery = try #require(BatteryReadings.parse(["ExternalConnected": false]))
    let read = HardwareSnapshot(
        model: FanController.verifiedModel, pressure: .nominal,
        temperature: TemperatureReading(label: "PMU tdie 最高读数", celsius: 71), // localization-ignore: test fixture
        fans: .available(ruleFans),
        sensors: [
            TemperatureSensor(
                id: "smc:TB0T", name: "TB0T", source: "TB0T", group: .smcRaw, celsius: 33)
        ],
        power: PowerReadings(battery: battery), cpuUsage: 0.5)
    let observed = AutomationObservation(
        snapshot: read, sensorIDs: [FanCurve.primarySensorID, "smc:TB0T", "smc:TB1T"])
    #expect(observed.cpuPercent == 50)
    #expect(observed.externalPower == false)
    #expect(observed.celsius == [FanCurve.primarySensorID: 71, "smc:TB0T": 33])
}

// MARK: - Priority and restore

@Test func earlierRulesWinAndTheUsersModeReturnsLast() {
    let preset = UUID()
    let hot = rule(.cpu(percent: 80, seconds: 5), .boost(.full))
    let unplugged = rule(.battery, .boost(.balanced))
    let driver = Driver([hot, unplugged], mode: .preset(preset))
    driver.presetIDs = [preset]
    let busyOnBattery = AutomationObservation(externalPower: false, cpuPercent: 95)
    #expect(
        driver.sample(busyOnBattery, at: 0)
            == AutomationCommand(mode: .boost(.balanced), ruleID: unplugged.id))
    #expect(
        driver.sample(busyOnBattery, at: 5) == AutomationCommand(mode: .boost(.full), ruleID: hot.id))
    #expect(driver.engine.phase == .engaged(baseline: .preset(preset)))
    // The higher rule ends while the lower one holds: its action returns, not the user's mode.
    let calmOnBattery = AutomationObservation(externalPower: false, cpuPercent: 10)
    driver.sample(calmOnBattery, at: 10)
    driver.sample(calmOnBattery, at: 25)
    #expect(
        driver.sample(calmOnBattery, at: 40)
            == AutomationCommand(mode: .boost(.balanced), ruleID: unplugged.id))
    #expect(driver.engine.phase == .engaged(baseline: .preset(preset)))
    #expect(
        driver.sample(AutomationObservation(externalPower: true, cpuPercent: 10), at: 41)
            == AutomationCommand(mode: .preset(preset), ruleID: nil))
    #expect(driver.engine.phase == .idle)
}

@Test func aRuleAskingForTheModeInEffectSendsNothing() {
    let unplugged = rule(.battery, .boost(.full))
    let driver = Driver([unplugged], mode: .boost(.full))
    #expect(driver.sample(power(false), at: 0) == nil)
    #expect(driver.engine.phase == .engaged(baseline: .boost(.full)))
    #expect(driver.sample(power(true), at: 1) == nil)
    #expect(driver.engine.phase == .idle)
}

@Test func deletedPresetsNeverWinAndAMissingBaselineFallsBackToAutomatic() {
    let gone = UUID()
    let preset = UUID()
    let usesGone = rule(.battery, .preset(gone))
    let fallback = rule(.battery, .boost(.strong))
    let driver = Driver([usesGone, fallback], mode: .preset(preset))
    driver.presetIDs = [preset]
    #expect(
        driver.sample(power(false), at: 0)
            == AutomationCommand(mode: .boost(.strong), ruleID: fallback.id))
    // The user's preset is deleted while the rule holds; with nothing to return to, the fans go
    // back to the system.
    driver.presetIDs = []
    #expect(driver.sample(power(true), at: 1) == AutomationCommand(mode: .automatic, ruleID: nil))
}

@Test func turningRulesOffRestoresTheUsersMode() {
    let unplugged = rule(.battery, .boost(.full))
    let driver = Driver([unplugged], mode: .boost(.balanced))
    driver.sample(power(false), at: 0)
    #expect(driver.mode == .boost(.full))
    driver.rules.isEnabled = false
    #expect(
        driver.sample(power(false), at: 1) == AutomationCommand(mode: .boost(.balanced), ruleID: nil))
    #expect(driver.engine.trackers.isEmpty)
}

// MARK: - Manual override

@Test func aManualSelectionQuietsHoldingRulesUntilTheirConditionsEnd() {
    let hot = rule(.cpu(percent: 80, seconds: 5), .boost(.full))
    let unplugged = rule(.battery, .boost(.balanced))
    let driver = Driver([hot, unplugged])
    let busyOnBattery = AutomationObservation(externalPower: false, cpuPercent: 95)
    driver.sample(busyOnBattery, at: 0)
    driver.sample(busyOnBattery, at: 5)
    #expect(driver.mode == .boost(.full))
    // The user picks 「强劲」 while both rules hold.
    #expect(driver.userSelects(.boost(.strong), then: busyOnBattery, at: 6) == nil)
    #expect(driver.engine.phase == .idle)
    #expect(driver.engine.suppressed == [hot.id, unplugged.id])
    for second in stride(from: 10.0, through: 120, by: 10) {
        #expect(driver.sample(busyOnBattery, at: second) == nil)
    }
    // The CPU condition ends. The battery rule still holds but stays quiet, and nothing is
    // restored over the user's choice.
    let calmOnBattery = AutomationObservation(externalPower: false, cpuPercent: 10)
    for second in stride(from: 130.0, through: 160, by: 10) {
        #expect(driver.sample(calmOnBattery, at: second) == nil)
    }
    #expect(driver.engine.suppressed == [unplugged.id])
    #expect(driver.mode == .boost(.strong))
    // A new episode acts again, and the user's choice is what returns afterwards.
    driver.sample(busyOnBattery, at: 170)
    #expect(
        driver.sample(busyOnBattery, at: 175) == AutomationCommand(mode: .boost(.full), ruleID: hot.id))
    #expect(driver.engine.phase == .engaged(baseline: .boost(.strong)))
}

@Test func aSelectionDuringTheSwitchIsTheUsersAndNothingIsRestoredOverIt() {
    let unplugged = rule(.battery, .boost(.full))
    let driver = Driver([unplugged])
    let command = driver.sample(power(false), at: 0, outcome: .userSelected)
    #expect(command?.mode == .boost(.full))
    driver.mode = .boost(.balanced)
    #expect(driver.engine.phase == .idle)
    #expect(driver.sample(power(false), at: 1) == nil)
    #expect(driver.sample(power(true), at: 2) == nil)
    #expect(driver.mode == .boost(.balanced))
}

// MARK: - Failures and permission

@Test func aRefusedSelectionWaitsBeforeAskingAgain() {
    let unplugged = rule(.battery, .boost(.full))
    let driver = Driver([unplugged])
    #expect(driver.sample(power(false), at: 0, outcome: .failed) != nil)
    #expect(driver.mode == .automatic)
    for second in stride(from: 5.0, through: 25, by: 5) {
        #expect(driver.sample(power(false), at: second) == nil)
    }
    #expect(driver.sample(power(false), at: 30)?.mode == .boost(.full))
    #expect(driver.mode == .boost(.full))
}

@Test func rulesWaitWhileControlIsUnavailable() {
    let unplugged = rule(.battery, .boost(.full))
    let driver = Driver([unplugged])
    driver.canSelect = false
    #expect(driver.sample(power(false), at: 0) == nil)
    #expect(driver.engine.winner == unplugged.id)
    #expect(driver.engine.phase == .idle)
    driver.canSelect = true
    #expect(driver.sample(power(false), at: 1)?.mode == .boost(.full))
    #expect(driver.engine.phase == .engaged(baseline: .automatic))
}

// MARK: - Storage

private func ruleDefaults() throws -> (UserDefaults, String) {
    let suite = "halcyon.tests.automation.\(UUID().uuidString)"
    return (try #require(UserDefaults(suiteName: suite)), suite)
}

@Test func rulesRoundTripAndUnreadableDataIsKept() throws {
    let (defaults, suite) = try ruleDefaults()
    defer { defaults.removePersistentDomain(forName: suite) }
    let store = AutomationRuleStore(defaults: defaults)
    #expect(try store.load() == .empty)
    let saved = AutomationRuleSet(
        isEnabled: false,
        rules: [
            rule(.externalPower, .automatic),
            rule(.battery, .preset(UUID())),
            rule(.cpu(percent: 85, seconds: 60), .boost(.full)),
            rule(.temperature(sensorID: "smc:TB0T", celsius: 45, seconds: 10), .curve(UUID()), enabled: false),
        ])
    try store.write(saved)
    #expect(try store.load() == saved)

    let garbage = Data("garbage".utf8)
    defaults.set(garbage, forKey: AutomationRuleSet.storageKey)
    #expect(throws: SavedListError.unreadable) { try store.load() }
    #expect(throws: SavedListError.unreadable) { try store.write(.empty) }
    #expect(defaults.data(forKey: AutomationRuleSet.storageKey) == garbage)
}

@Test func rulesOutsideTheirLimitsAreRefused() {
    let empty = AutomationRuleSet.empty
    let invalid = [
        rule(.cpu(percent: -1, seconds: 30), .boost(.full)),
        rule(.cpu(percent: 80, seconds: -1), .boost(.full)),
        rule(.cpu(percent: .nan, seconds: 30), .boost(.full)),
        rule(.temperature(sensorID: "", celsius: 80, seconds: 30), .boost(.full)),
        rule(.temperature(sensorID: FanCurve.primarySensorID, celsius: 200, seconds: 30), .boost(.full)),
        rule(.battery, .custom([:])),
        rule(.battery, .custom([-1: 3000])),
        rule(.battery, .custom([0: -1])),
    ]
    for candidate in invalid {
        #expect(AutomationRuleEditing.saving(candidate, in: empty) == nil)
    }
    let valid = rule(.battery, .boost(.full))
    #expect(AutomationRuleEditing.saving(valid, in: empty)?.rules == [valid])
    let custom = rule(.battery, .custom([0: 3000, 1: 3000]))
    #expect(AutomationRuleEditing.saving(custom, in: empty)?.rules == [custom])
    let coolSensor = rule(.temperature(sensorID: "hid:battery", celsius: 20, seconds: 1), .automatic)
    #expect(AutomationRuleEditing.saving(coolSensor, in: empty)?.rules == [coolSensor])
    let lowCPU = rule(.cpu(percent: 5, seconds: 0), .automatic)
    #expect(AutomationRuleEditing.saving(lowCPU, in: empty)?.rules == [lowCPU])
}

@Test @MainActor
func rulesKeepTheirOrderAcrossLaunches() throws {
    let (defaults, suite) = try ruleDefaults()
    defer { defaults.removePersistentDomain(forName: suite) }
    let rules = AutomationRulesController(defaults: defaults, controlRefusal: { nil })
    let first = rule(.battery, .boost(.full))
    let second = rule(.externalPower, .automatic)
    let third = rule(.cpu(percent: 90, seconds: 30), .boost(.strong))
    for added in [first, second, third] { #expect(rules.save(added)) }
    #expect(rules.move(id: third.id, by: -2))
    #expect(!rules.move(id: third.id, by: -1))
    #expect(rules.setRuleEnabled(id: second.id, false))
    #expect(rules.delete(id: first.id))
    #expect(rules.setEnabled(false))

    let relaunched = AutomationRulesController(defaults: defaults, controlRefusal: { nil })
    #expect(!relaunched.configuration.isEnabled)
    #expect(relaunched.configuration.rules.map(\.id) == [third.id, second.id])
    #expect(relaunched.configuration.rules.map(\.isEnabled) == [true, false])

    defaults.set(Data("garbage".utf8), forKey: AutomationRuleSet.storageKey)
    let unreadable = AutomationRulesController(defaults: defaults, controlRefusal: { nil })
    #expect(unreadable.readFailed)
    #expect(!unreadable.save(first))
    #expect(defaults.data(forKey: AutomationRuleSet.storageKey) == Data("garbage".utf8))
}

// MARK: - Controller

/// Stands in for the resident helper: `.fixed` holds the targets and `.automatic` releases them,
/// unless a reply is scripted.
private actor RulesHelper: HelperControlling {
    private(set) var requests: [HelperRequest] = []
    private var state: HelperControlState = .automatic
    private var scripted: [HelperReply] = []
    private var duringFixed: (@Sendable () async -> Void)?

    func send(_ request: HelperRequest) async throws -> HelperReply {
        requests.append(request)
        if case .fixed = request, let hook = duringFixed {
            duringFixed = nil
            await hook()
        }
        if !scripted.isEmpty { return scripted.removeFirst() }
        switch request {
        case .status: break
        case .automatic: state = .automatic
        case .fixed(let targets): state = .holding(targets)
        }
        return HelperReply(state: state)
    }

    func connectionGeneration() -> Int { 1 }

    func script(_ reply: HelperReply) { scripted.append(reply) }

    /// Runs `hook` while the next `.fixed` request is in flight.
    func whileFixing(_ hook: @escaping @Sendable () async -> Void) { duringFixed = hook }
}

private actor RulesInstaller: HelperInstalling {
    private let current: HelperInstallStatus

    init(_ status: HelperInstallStatus = .installed) {
        current = status
    }

    func status() -> HelperInstallStatus { current }
    func install() {}
    func uninstall() {}
}

@MainActor
private final class Permission {
    var refusal: String?
}

/// A manual selection started while a rule's request waits for the helper.
@MainActor
private final class ManualSelection {
    var task: Task<Void, Never>?
}

private func snapshot(
    at seconds: TimeInterval, external: Bool? = nil, sensors: [TemperatureSensor] = []
) -> HardwareSnapshot {
    HardwareSnapshot(
        model: FanController.verifiedModel, pressure: .nominal, temperature: nil,
        fans: .available(ruleFans), sensors: sensors,
        power: PowerReadings(
            battery: external.flatMap { BatteryReadings.parse(["ExternalConnected": $0]) }),
        sampledAt: time(seconds))
}

@MainActor
private func controlledState(
    _ helper: RulesHelper, _ defaults: UserDefaults, installed: HelperInstallStatus = .installed
) async -> PanelState {
    let state = PanelState(client: helper, installer: RulesInstaller(installed), defaults: defaults)
    state.snapshot = snapshot(at: 0)
    await state.checkHelper()
    return state
}

/// One sample, the way AppDelegate hands it over.
@MainActor
private func feed(
    _ rules: AutomationRulesController, _ state: PanelState, _ sample: HardwareSnapshot
) async {
    state.snapshot = sample
    await rules.evaluate(snapshot: sample, state: state, presets: [])
}

private func savedMode(_ defaults: UserDefaults) -> FanMode? {
    defaults.data(forKey: SettingsKey.lastMode)
        .flatMap { try? JSONDecoder().decode(FanMode.self, from: $0) }
}

@Test @MainActor
func rulesSelectAsAutomationAndLeaveTheSavedModeAlone() async throws {
    let (defaults, suite) = try ruleDefaults()
    defer { defaults.removePersistentDomain(forName: suite) }
    let helper = RulesHelper()
    let state = await controlledState(helper, defaults)
    await state.select(.boost(.balanced), presets: [])
    let rules = AutomationRulesController(defaults: defaults, controlRefusal: { nil })
    let unplugged = rule(.battery, .boost(.full))
    #expect(rules.save(unplugged))

    await feed(rules, state, snapshot(at: 0, external: true))
    #expect(state.mode == .boost(.balanced))
    #expect(rules.status == .watching)

    await feed(rules, state, snapshot(at: 1, external: false))
    #expect(state.mode == .boost(.full))
    #expect(state.status.isHalcyonControlling)
    #expect(rules.status == .applied(rule: unplugged.id, baseline: .boost(.balanced)))
    #expect(savedMode(defaults) == .boost(.balanced))

    await feed(rules, state, snapshot(at: 2, external: true))
    #expect(state.mode == .boost(.balanced))
    #expect(savedMode(defaults) == .boost(.balanced))
    #expect(rules.status == .watching)
}

@Test @MainActor
func ruleCanSelectAndRestoreACustomFanMode() async throws {
    let (defaults, suite) = try ruleDefaults()
    defer { defaults.removePersistentDomain(forName: suite) }
    let helper = RulesHelper()
    let state = await controlledState(helper, defaults)
    await state.select(.boost(.balanced), presets: [])
    let rules = AutomationRulesController(defaults: defaults, controlRefusal: { nil })
    let targets = [0: 3400, 1: 3600]
    let unplugged = rule(.battery, .custom(targets))
    #expect(rules.save(unplugged))
    await feed(rules, state, snapshot(at: 1, external: false))
    #expect(state.mode == .custom(targets))
    #expect(savedMode(defaults) == .boost(.balanced))
    #expect(await helper.requests.last == .fixed(targets))
    await feed(rules, state, snapshot(at: 2, external: true))
    #expect(state.mode == .boost(.balanced))
}

@Test @MainActor
func rulesNeverSelectWithoutPermission() async throws {
    let (defaults, suite) = try ruleDefaults()
    defer { defaults.removePersistentDomain(forName: suite) }
    let helper = RulesHelper()
    let state = await controlledState(helper, defaults)
    let permission = Permission()
    permission.refusal = "试用已结束，自动规则需要清晏 Pro。" // localization-ignore: injected test fixture
    let rules = AutomationRulesController(defaults: defaults, controlRefusal: { permission.refusal })
    let unplugged = rule(.battery, .boost(.full))
    #expect(rules.save(unplugged))
    let requests = await helper.requests.count

    await feed(rules, state, snapshot(at: 0, external: false))
    #expect(await helper.requests.count == requests)
    #expect(state.mode == .automatic)
    #expect(rules.status == .pending(rule: unplugged.id))
    #expect(rules.blockedReason == "试用已结束，自动规则需要清晏 Pro。") // localization-ignore: injected test fixture

    permission.refusal = nil
    await feed(rules, state, snapshot(at: 1, external: false))
    #expect(state.mode == .boost(.full))
    #expect(rules.blockedReason == nil)
}

@Test @MainActor
func rulesNeverAskToInstallTheHelper() async throws {
    let (defaults, suite) = try ruleDefaults()
    defer { defaults.removePersistentDomain(forName: suite) }
    let helper = RulesHelper()
    let state = await controlledState(helper, defaults, installed: .notInstalled)
    let rules = AutomationRulesController(defaults: defaults, controlRefusal: { nil })
    #expect(rules.save(rule(.battery, .boost(.full))))

    await feed(rules, state, snapshot(at: 0, external: false))
    await feed(rules, state, snapshot(at: 1, external: false))
    #expect(state.installRequest == nil)
    #expect(state.mode == .automatic)
    #expect(await helper.requests.isEmpty)
    #expect(rules.blockedReason != nil)
}

@Test @MainActor
func aManualSelectionPausesRulesUntilTheConditionEnds() async throws {
    let (defaults, suite) = try ruleDefaults()
    defer { defaults.removePersistentDomain(forName: suite) }
    let helper = RulesHelper()
    let state = await controlledState(helper, defaults)
    let rules = AutomationRulesController(defaults: defaults, controlRefusal: { nil })
    let unplugged = rule(.battery, .boost(.full))
    #expect(rules.save(unplugged))

    await feed(rules, state, snapshot(at: 0, external: false))
    #expect(state.mode == .boost(.full))
    await state.select(.boost(.balanced), presets: [])
    await feed(rules, state, snapshot(at: 1, external: false))
    #expect(state.mode == .boost(.balanced))
    #expect(rules.status == .paused)
    #expect(rules.pausedRules == [unplugged.id])
    await feed(rules, state, snapshot(at: 2, external: false))
    #expect(state.mode == .boost(.balanced))

    // Power returns: the condition ends and nothing is restored over the user's choice.
    await feed(rules, state, snapshot(at: 3, external: true))
    #expect(state.mode == .boost(.balanced))
    #expect(rules.status == .watching)
    // Unplugging again is a new episode.
    await feed(rules, state, snapshot(at: 4, external: false))
    #expect(state.mode == .boost(.full))
    #expect(rules.status == .applied(rule: unplugged.id, baseline: .boost(.balanced)))
}

@Test @MainActor
func aSelectionDuringTheRulesSwitchIsNotOverridden() async throws {
    let (defaults, suite) = try ruleDefaults()
    defer { defaults.removePersistentDomain(forName: suite) }
    let helper = RulesHelper()
    let state = await controlledState(helper, defaults)
    let rules = AutomationRulesController(defaults: defaults, controlRefusal: { nil })
    let unplugged = rule(.battery, .boost(.full))
    #expect(rules.save(unplugged))
    let manual = ManualSelection()
    await helper.whileFixing {
        // The user picks 「均衡」 while the rule's request waits for the helper.
        await MainActor.run {
            manual.task = Task { await state.select(.boost(.balanced), presets: []) }
        }
        // Lets that selection reach PanelState before the helper answers.
        await MainActor.run {}
    }

    await feed(rules, state, snapshot(at: 0, external: false))
    #expect(state.manualSelectionToken == 1)
    #expect(rules.status == .paused)
    #expect(rules.pausedRules == [unplugged.id])
    // PanelState runs the user's selection once the rule's request is done.
    _ = await manual.task?.value
    #expect(state.mode == .boost(.balanced))

    let requests = await helper.requests.count
    await feed(rules, state, snapshot(at: 1, external: false))
    await feed(rules, state, snapshot(at: 2, external: true))
    #expect(await helper.requests.count == requests)
    #expect(state.mode == .boost(.balanced))
    #expect(rules.status == .watching)
}

@Test @MainActor
func aRefusedSelectionIsNotReportedAsApplied() async throws {
    let (defaults, suite) = try ruleDefaults()
    defer { defaults.removePersistentDomain(forName: suite) }
    let helper = RulesHelper()
    let state = await controlledState(helper, defaults)
    let rules = AutomationRulesController(defaults: defaults, controlRefusal: { nil })
    let unplugged = rule(.battery, .boost(.full))
    #expect(rules.save(unplugged))
    await helper.script(HelperReply(state: .automatic, error: "温度读不到，已拒绝。")) // localization-ignore: injected test fixture

    await feed(rules, state, snapshot(at: 0, external: false))
    #expect(state.mode == .automatic)
    #expect(rules.status == .pending(rule: unplugged.id))
    #expect(rules.failure == "温度读不到，已拒绝。") // localization-ignore: injected test fixture

    let requests = await helper.requests.count
    await feed(rules, state, snapshot(at: 10, external: false))
    await feed(rules, state, snapshot(at: 20, external: false))
    #expect(await helper.requests.count == requests)
    await feed(rules, state, snapshot(at: 30, external: false))
    #expect(state.mode == .boost(.full))
    #expect(rules.status == .applied(rule: unplugged.id, baseline: .automatic))
    #expect(rules.failure == nil)
}

@Test @MainActor
func aCurveWaitsForItsSensorAndItsKeysAreRead() async throws {
    let (defaults, suite) = try ruleDefaults()
    defer { defaults.removePersistentDomain(forName: suite) }
    let helper = RulesHelper()
    let state = await controlledState(helper, defaults)
    var curve = FanCurve.template(name: "机身") // localization-ignore: user-provided test fixture
    curve.sensorID = "smc:TB1T"
    #expect(state.saveCurve(curve))
    let rules = AutomationRulesController(defaults: defaults, controlRefusal: { nil })
    #expect(rules.save(rule(.battery, .curve(curve.id))))
    #expect(rules.save(rule(.temperature(sensorID: "smc:TB0T", celsius: 45, seconds: 30), .boost(.full))))
    #expect(
        rules.save(
            rule(.temperature(sensorID: "smc:TC0P", celsius: 90, seconds: 30), .boost(.full), enabled: false)))
    let requests = await helper.requests.count

    // The curve's raw key is not sampled yet: the rule waits rather than being refused.
    await feed(rules, state, snapshot(at: 0, external: false))
    #expect(await helper.requests.count == requests)
    #expect(rules.failure == PanelState.curveSensorUnreadableMessage)
    #expect(rules.referencedSMCKeys == ["TB0T", "TB1T"])

    let body = TemperatureSensor(
        id: "smc:TB1T", name: "TB1T", source: "TB1T", group: .smcRaw, celsius: 60)
    await feed(rules, state, snapshot(at: 1, external: false, sensors: [body]))
    #expect(state.mode == .curve(curve.id))
    #expect(rules.failure == nil)

    #expect(rules.setEnabled(false))
    // The curve is no rule's action any more, but it is not the user's mode either.
    #expect(rules.referencedSMCKeys.isEmpty)
}
