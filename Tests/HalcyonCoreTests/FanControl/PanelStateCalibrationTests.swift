import HalcyonTestSupport
import Foundation
import HalcyonPlatform
import Testing

@testable import HalcyonCore

private struct CalibrationUnreachable: LocalizedError {
    var errorDescription: String? { "无法连接后台助手：后台助手 3 秒内没有响应。" }
}

/// Records protocol traffic and returns inert replies; it never accesses fan hardware.
private actor CalibrationFakeHelper: HelperControlling {
    private(set) var requests: [HelperRequest] = []
    private var state: HelperControlState = .automatic
    private var scriptedReplies: [HelperReply] = []
    private var failing = false

    func send(_ request: HelperRequest) async throws -> HelperReply {
        requests.append(request)
        if failing { throw CalibrationUnreachable() }
        if !scriptedReplies.isEmpty {
            let reply = scriptedReplies.removeFirst()
            state = reply.state
            return reply
        }
        switch request {
        case .status: break
        case .automatic: state = .automatic
        case .fixed(let targets): state = .holding(targets)
        }
        return HelperReply(state: state)
    }

    func connectionGeneration() -> Int { 1 }
    func script(_ reply: HelperReply) { scriptedReplies.append(reply) }
    func setFailing(_ failing: Bool) { self.failing = failing }
}

private enum CalibrationQuitEvent: Equatable {
    case automaticStarted
    case completed
}

private actor CalibrationQuitEventLatch {
    private var event: CalibrationQuitEvent?
    private var waiter: CheckedContinuation<CalibrationQuitEvent, Never>?
    private(set) var didComplete = false

    func signal(_ event: CalibrationQuitEvent) {
        if event == .completed { didComplete = true }
        guard self.event == nil else { return }
        if let waiter {
            self.waiter = nil
            waiter.resume(returning: event)
        } else {
            self.event = event
        }
    }

    func waitForFirstEvent() async -> CalibrationQuitEvent {
        if let event {
            self.event = nil
            return event
        }
        return await withCheckedContinuation { waiter = $0 }
    }
}

/// Gates the first fixed reply and the automatic hand-back without contacting a real helper.
private actor CalibrationGatedHelper: HelperControlling {
    private let quitEventLatch: CalibrationQuitEventLatch
    private var pendingFixed: (CheckedContinuation<HelperReply, Never>, [Int: Int])?
    private var pendingAutomatic: CheckedContinuation<HelperReply, Never>?
    private var fixedStarted: CheckedContinuation<Void, Never>?
    private(set) var requests: [HelperRequest] = []
    private var firstFixedReplyReleased = false
    private(set) var automaticStartedAfterFixedReply: Bool?

    init(quitEventLatch: CalibrationQuitEventLatch) {
        self.quitEventLatch = quitEventLatch
    }

    func send(_ request: HelperRequest) async throws -> HelperReply {
        requests.append(request)
        switch request {
        case .status:
            return HelperReply(state: .automatic)
        case .fixed(let targets):
            return await withCheckedContinuation { continuation in
                pendingFixed = (continuation, targets)
                fixedStarted?.resume()
                fixedStarted = nil
            }
        case .automatic:
            automaticStartedAfterFixedReply = firstFixedReplyReleased
            return await withCheckedContinuation { continuation in
                pendingAutomatic = continuation
                Task { await quitEventLatch.signal(.automaticStarted) }
            }
        }
    }

    func connectionGeneration() -> Int { 1 }

    func waitUntilFixedStarts() async {
        if pendingFixed != nil { return }
        await withCheckedContinuation { fixedStarted = $0 }
    }

    func releaseFixed() {
        guard let (continuation, targets) = pendingFixed else { return }
        pendingFixed = nil
        firstFixedReplyReleased = true
        continuation.resume(returning: HelperReply(state: .holding(targets)))
    }

    func releaseAutomatic() {
        guard let continuation = pendingAutomatic else { return }
        pendingAutomatic = nil
        continuation.resume(returning: HelperReply(state: .automatic))
    }
}

private actor CalibrationFakeInstaller: HelperInstalling {
    private let installStatus: HelperInstallStatus

    init(_ installStatus: HelperInstallStatus) {
        self.installStatus = installStatus
    }

    func status() -> HelperInstallStatus { installStatus }
    func install() async throws {}
    func uninstall() async throws {}
}

private let calibrationFans = [
    FanReading(id: 0, rpm: 3800, minimumRPM: 2317, maximumRPM: 7826),
    FanReading(id: 1, rpm: 3800, minimumRPM: 2317, maximumRPM: 7826),
]

private func calibrationScratchDefaults() -> IsolatedDefaults {
    IsolatedDefaults(prefix: "halcyon.tests.panel-calibration")
}

private func savedModeData(_ defaults: UserDefaults) -> Data? {
    defaults.data(forKey: SettingsKey.lastMode)
}

@MainActor
private func makeCalibrationState(
    client: any HelperControlling,
    installer: CalibrationFakeInstaller,
    defaults: UserDefaults,
    inventory: FanReadings = .available(calibrationFans)
) -> PanelState {
    let state = PanelState(client: client, installer: installer, defaults: defaults)
    state.snapshot = HardwareSnapshot(
        model: FanController.verifiedModel, pressure: .nominal,
        temperature: TemperatureReading(label: "PMU tdie 最高读数", celsius: 85),
        fans: inventory)
    return state
}

private enum CalibrationStartingMode: CaseIterable, Equatable {
    case curve
    case preset
    case automatic
}

@Test @MainActor
func calibrationRestoresTheModeThatWasActiveWhenItStarted() async throws {
    for startingMode in CalibrationStartingMode.allCases {
        let isolatedDefaults = calibrationScratchDefaults()
        defer { isolatedDefaults.remove() }
        let defaults = isolatedDefaults.defaults
        if startingMode == .automatic {
            defaults.set(try JSONEncoder().encode(FanMode.automatic), forKey: SettingsKey.lastMode)
        }

        let client = CalibrationFakeHelper()
        let state = makeCalibrationState(
            client: client, installer: CalibrationFakeInstaller(.installed), defaults: defaults)
        await state.checkHelper()

        let originalMode: FanMode
        let presets: [FixedRPMPreset]
        let restoreRequest: HelperRequest
        switch startingMode {
        case .automatic:
            originalMode = .automatic
            presets = []
            restoreRequest = .automatic
        case .preset:
            let preset = FixedRPMPreset(
                id: UUID(), name: "测试预设", targets: [0: 5000, 1: 5200])
            originalMode = .preset(preset.id)
            presets = [preset]
            restoreRequest = .fixed(preset.targets)
            await state.select(originalMode, presets: presets)
        case .curve:
            let curve = FanCurve.template(name: "测试曲线")
            #expect(state.saveCurve(curve))
            originalMode = .curve(curve.id)
            presets = []
            restoreRequest = .fixed(try #require(curve.targets(at: 85, for: calibrationFans)))
            await state.select(originalMode, presets: presets)
        }

        #expect(state.mode == originalMode)
        let savedBeforeCalibration = savedModeData(defaults)
        let requestsBeforeBegin = await client.requests
        #expect(state.beginCalibration() == nil)
        #expect(state.isCalibrating)
        #expect(await client.requests == requestsBeforeBegin)
        #expect(savedModeData(defaults) == savedBeforeCalibration)

        #expect(await state.applyCalibration(fraction: 0.5, presets: presets))
        // Only the effective mode changes during calibration; the saved mode stays the user's.
        #expect(state.mode == .custom(try #require(state.calibrationTargets)))
        #expect(savedModeData(defaults) == savedBeforeCalibration)
        let targets = try #require(state.calibrationTargets)
        let requestsDuringCalibration = await client.requests
        #expect(requestsDuringCalibration.last == .fixed(targets))
        #expect(
            calibrationFans.allSatisfy { fan in
                guard let range = FixedRPMPresetEditing.range(for: fan),
                    let target = targets[fan.id]
                else { return false }
                return range.contains(target)
            })

        await state.endCalibration(presets: presets)
        #expect(!state.isCalibrating)
        #expect(state.mode == originalMode)
        #expect(savedModeData(defaults) == savedBeforeCalibration)
        let requestsAfterEnd = await client.requests
        #expect(requestsAfterEnd.last == restoreRequest)
    }
}

@Test @MainActor
func manualModeSelectionDuringCalibrationIsNotOverwrittenByEnd() async throws {
    let isolatedDefaults = calibrationScratchDefaults()
    defer { isolatedDefaults.remove() }
    let defaults = isolatedDefaults.defaults
    let client = CalibrationFakeHelper()
    let state = makeCalibrationState(
        client: client, installer: CalibrationFakeInstaller(.installed), defaults: defaults)
    await state.checkHelper()
    await state.select(.boost(.balanced), presets: [])

    #expect(state.beginCalibration() == nil)
    #expect(await state.applyCalibration(fraction: 0.4, presets: []))
    await state.select(.boost(.full), presets: [])
    #expect(!state.isCalibrating)
    #expect(state.mode == .boost(.full))

    let requestsAfterManualSelection = await client.requests
    await state.endCalibration(presets: [])
    #expect(await client.requests == requestsAfterManualSelection)
    #expect(state.mode == .boost(.full))
    #expect(
        defaults.data(forKey: SettingsKey.lastMode)
            .flatMap { try? JSONDecoder().decode(FanMode.self, from: $0) } == .boost(.full))
}

@Test @MainActor
func failedOriginalModeRestorationFallsBackToSystemAutomatic() async throws {
    let isolatedDefaults = calibrationScratchDefaults()
    defer { isolatedDefaults.remove() }
    let defaults = isolatedDefaults.defaults
    let client = CalibrationFakeHelper()
    let state = makeCalibrationState(
        client: client, installer: CalibrationFakeInstaller(.installed), defaults: defaults)
    await state.checkHelper()
    await state.select(.boost(.balanced), presets: [])
    #expect(state.beginCalibration() == nil)
    #expect(await state.applyCalibration(fraction: 0.4, presets: []))
    let calibrationTargets = try #require(state.calibrationTargets)
    await client.script(
        HelperReply(
            state: .holding(calibrationTargets), error: "无法恢复校准前的模式"))

    await state.endCalibration(presets: [])

    #expect(state.mode == .automatic)
    #expect(state.status == .automatic)
    let requests = await client.requests
    #expect(Array(requests.suffix(2)) == [.fixed([0: 5100, 1: 5100]), .automatic])
}

@Test @MainActor
func calibrationRefusalExplainsMissingHelperOrFans() async throws {
    let uninstalledIsolatedDefaults = calibrationScratchDefaults()
    defer { uninstalledIsolatedDefaults.remove() }
    let uninstalledDefaults = uninstalledIsolatedDefaults.defaults
    let uninstalled = makeCalibrationState(
        client: CalibrationFakeHelper(), installer: CalibrationFakeInstaller(.notInstalled),
        defaults: uninstalledDefaults)
    await uninstalled.checkHelper()
    #expect(uninstalled.calibrationRefusal != nil)

    let unreachableIsolatedDefaults = calibrationScratchDefaults()
    defer { unreachableIsolatedDefaults.remove() }
    let unreachableDefaults = unreachableIsolatedDefaults.defaults
    let unreachableClient = CalibrationFakeHelper()
    await unreachableClient.setFailing(true)
    let unreachable = makeCalibrationState(
        client: unreachableClient, installer: CalibrationFakeInstaller(.installed),
        defaults: unreachableDefaults)
    await unreachable.checkHelper()
    #expect(unreachable.calibrationRefusal != nil)

    let fanlessIsolatedDefaults = calibrationScratchDefaults()
    defer { fanlessIsolatedDefaults.remove() }
    let fanlessDefaults = fanlessIsolatedDefaults.defaults
    let fanless = makeCalibrationState(
        client: CalibrationFakeHelper(), installer: CalibrationFakeInstaller(.installed),
        defaults: fanlessDefaults, inventory: .fanless)
    await fanless.checkHelper()
    #expect(fanless.calibrationRefusal != nil)
}

@Test @MainActor
func nonAutomaticAutomationSelectionIsRejectedDuringCalibration() async throws {
    let isolatedDefaults = calibrationScratchDefaults()
    defer { isolatedDefaults.remove() }
    let defaults = isolatedDefaults.defaults
    let client = CalibrationFakeHelper()
    let state = makeCalibrationState(
        client: client, installer: CalibrationFakeInstaller(.installed), defaults: defaults)
    await state.checkHelper()
    await state.select(.boost(.balanced), presets: [])
    #expect(state.beginCalibration() == nil)
    #expect(await state.applyCalibration(fraction: 0.4, presets: []))
    let requestsBeforeAutomation = await client.requests

    await state.select(.boost(.full), presets: [], origin: .automation)

    #expect(state.isCalibrating)
    #expect(state.mode == .custom(try #require(state.calibrationTargets)))
    #expect(await client.requests == requestsBeforeAutomation)
    await state.endCalibration(presets: [])
}

@Test @MainActor
func quittingDuringCalibrationWaitsForTheFixedReplyAndAutomaticHandBack() async throws {
    let isolatedDefaults = calibrationScratchDefaults()
    defer { isolatedDefaults.remove() }
    let defaults = isolatedDefaults.defaults
    let quitEventLatch = CalibrationQuitEventLatch()
    let client = CalibrationGatedHelper(quitEventLatch: quitEventLatch)
    let state = makeCalibrationState(
        client: client, installer: CalibrationFakeInstaller(.installed), defaults: defaults)
    await state.checkHelper()
    #expect(state.beginCalibration() == nil)

    let calibrationRequest = Task { await state.applyCalibration(fraction: 0.4, presets: []) }
    await client.waitUntilFixedStarts()
    let targets = try #require(state.calibrationTargets)
    #expect(await client.requests == [.status, .fixed(targets)])

    let quit = try #require(state.restoreForQuit())
    let quitCompletion = Task {
        _ = await quit.value
        await quitEventLatch.signal(.completed)
    }
    await client.releaseFixed()
    _ = await calibrationRequest.value

    #expect(await quitEventLatch.waitForFirstEvent() == .automaticStarted)
    #expect(await client.requests == [.status, .fixed(targets), .automatic])
    #expect(await client.automaticStartedAfterFixedReply == true)
    #expect(await quitEventLatch.didComplete == false)

    await client.releaseAutomatic()
    #expect(await quit.value == nil)
    await quitCompletion.value
    #expect(await quitEventLatch.didComplete)
}
