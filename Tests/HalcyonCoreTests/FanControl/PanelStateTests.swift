import Foundation
import HalcyonPlatform
import Testing

@testable import HalcyonCore

private struct Unreachable: LocalizedError {
    var errorDescription: String? { "无法连接后台助手：后台助手 3 秒内没有响应。" }
}

private struct InstallFailure: LocalizedError {
    let message: String
    var errorDescription: String? { message }
}

/// Stands in for the resident helper: `.fixed` holds the targets and `.automatic` releases them,
/// unless a reply is scripted.
private actor FakeHelperClient: HelperControlling {
    private(set) var requests: [HelperRequest] = []
    private var state: HelperControlState = .automatic
    private var scripted: [HelperReply] = []
    private var failing = false
    private var generation = 1

    func send(_ request: HelperRequest) async throws -> HelperReply {
        requests.append(request)
        if failing { throw Unreachable() }
        if !scripted.isEmpty { return scripted.removeFirst() }
        switch request {
        case .status: break
        case .automatic: state = .automatic
        case .fixed(let targets): state = .holding(targets)
        }
        return HelperReply(state: state)
    }

    func connectionGeneration() -> Int { generation }

    func script(_ reply: HelperReply) { scripted.append(reply) }
    func setState(_ state: HelperControlState) { self.state = state }
    func setFailing(_ failing: Bool) { self.failing = failing }
    /// A new connection, e.g. after the helper restarted.
    func reconnect() { generation += 1 }
}

private actor FakeInstaller: HelperInstalling {
    private var current: HelperInstallStatus
    private let failure: String?
    private(set) var installs = 0

    init(_ status: HelperInstallStatus, failure: String? = nil) {
        current = status
        self.failure = failure
    }

    func status() -> HelperInstallStatus { current }

    func install() throws {
        installs += 1
        if let failure { throw InstallFailure(message: failure) }
        current = .installed
    }

    func uninstall() { current = .notInstalled }
}

/// How the helper answers the hand-back when the app quits.
enum QuitReply: CaseIterable, Sendable {
    case automatic, failed, unreachable
}

/// Two fans with the Mac17,9 range 2317…7826 RPM.
private let fans = [
    FanReading(id: 0, rpm: 3800, minimumRPM: 2317, maximumRPM: 7826),
    FanReading(id: 1, rpm: 3800, minimumRPM: 2317, maximumRPM: 7826),
]
private let fullTargets = [0: 7800, 1: 7800]

private func scratchDefaults() throws -> (UserDefaults, String) {
    let suite = "halcyon.tests.panel.\(UUID().uuidString)"
    return (try #require(UserDefaults(suiteName: suite)), suite)
}

private func persistedMode(_ defaults: UserDefaults) -> FanMode? {
    defaults.data(forKey: SettingsKey.lastMode)
        .flatMap { try? JSONDecoder().decode(FanMode.self, from: $0) }
}

@MainActor
private func makeState(
    _ client: FakeHelperClient, _ installer: FakeInstaller, _ defaults: UserDefaults,
    model: String = FanController.verifiedModel, inventory: FanReadings = .available(fans),
    now: @escaping () -> Date = { Date() },
    controlAllowed: @escaping @MainActor () -> String? = { nil }
) -> PanelState {
    let state = PanelState(
        client: client, installer: installer, defaults: defaults, now: now,
        controlAllowed: controlAllowed)
    state.snapshot = HardwareSnapshot(
        model: model, pressure: .nominal, temperature: nil, fans: inventory)
    return state
}

/// A sample whose primary reading, the hottest chip die, is `celsius`.
@MainActor
private func sample(_ state: PanelState, celsius: Double?) {
    state.snapshot = HardwareSnapshot(
        model: FanController.verifiedModel, pressure: .nominal,
        temperature: celsius.map { TemperatureReading(label: "PMU tdie 最高读数", celsius: $0) },
        fans: .available(fans))
}

/// Seconds since the reference date, advanced by hand.
private final class TestClock {
    var now = Date(timeIntervalSinceReferenceDate: 0)
    func advance(to seconds: TimeInterval) { now = Date(timeIntervalSinceReferenceDate: seconds) }
}

/// A ready helper holding the template curve, selected at time zero at `celsius` (85 °C: 62.5 %,
/// 5,800 RPM).
@MainActor
private func curveInControl(
    _ client: FakeHelperClient, _ defaults: UserDefaults, _ clock: TestClock,
    at celsius: Double = 85
) async throws -> (PanelState, FanCurve) {
    let state = makeState(client, FakeInstaller(.installed), defaults, now: { clock.now })
    let curve = FanCurve.template(name: "安静")
    #expect(state.saveCurve(curve))
    await state.checkHelper()
    sample(state, celsius: celsius)
    await state.select(.curve(curve.id), presets: [])
    let targets = try #require(curve.targets(at: celsius, for: fans))
    try #require(state.status == .controlling(.curve(curve.id), targets: targets))
    return (state, curve)
}

@Test @MainActor
func selectingWithoutTheHelperOnlyAsksToInstall() async throws {
    let (defaults, suite) = try scratchDefaults()
    defer { defaults.removePersistentDomain(forName: suite) }
    let client = FakeHelperClient()
    let state = makeState(client, FakeInstaller(.notInstalled), defaults)
    await state.checkHelper()
    #expect(state.helper == .notInstalled)

    await state.select(.boost(.full), presets: [])
    #expect(state.installRequest?.mode == .boost(.full))
    #expect(state.mode == .automatic)
    #expect(persistedMode(defaults) == nil)
    let requests = await client.requests
    #expect(requests.isEmpty)
}

@Test @MainActor
func fullSpeedThroughAReadyHelperIsHeldAndRemembered() async throws {
    let (defaults, suite) = try scratchDefaults()
    defer { defaults.removePersistentDomain(forName: suite) }
    let client = FakeHelperClient()
    let state = makeState(client, FakeInstaller(.installed), defaults)
    await state.checkHelper()
    #expect(state.helper == .ready)
    #expect(state.status == .automatic)

    await state.select(.boost(.full), presets: [])
    let requests = await client.requests
    #expect(requests == [.status, .fixed(fullTargets)])
    #expect(state.mode == .boost(.full))
    #expect(persistedMode(defaults) == .boost(.full))
    #expect(state.status == .controlling(.boost(.full), targets: fullTargets))
    #expect(state.status.isHalcyonControlling)
    #expect(state.message == nil)
    #expect(!state.isBusy)
}

@Test @MainActor
func automaticHandsTheFansBackAndIsRemembered() async throws {
    let (defaults, suite) = try scratchDefaults()
    defer { defaults.removePersistentDomain(forName: suite) }
    let client = FakeHelperClient()
    let state = makeState(client, FakeInstaller(.installed), defaults)
    await state.checkHelper()
    await state.select(.boost(.full), presets: [])

    await state.select(.automatic, presets: [])
    let requests = await client.requests
    #expect(requests == [.status, .fixed(fullTargets), .automatic])
    #expect(state.mode == .automatic)
    #expect(persistedMode(defaults) == .automatic)
    #expect(state.status == .automatic)
}

@Test @MainActor
func anErrorReplyKeepsTheModeAndShowsTheReason() async throws {
    let (defaults, suite) = try scratchDefaults()
    defer { defaults.removePersistentDomain(forName: suite) }
    let client = FakeHelperClient()
    let state = makeState(client, FakeInstaller(.installed), defaults)
    await state.checkHelper()
    await state.select(.boost(.balanced), presets: [])
    let balanced = [0: 5100, 1: 5100]

    let reason = "系统热压力升高（严重），暂不切换。"
    await client.script(HelperReply(state: .holding(balanced), error: reason))
    await state.select(.boost(.full), presets: [])
    #expect(state.mode == .boost(.balanced))
    #expect(persistedMode(defaults) == .boost(.balanced))
    #expect(state.message == reason)
    #expect(state.status == .controlling(.boost(.balanced), targets: balanced))
}

@Test @MainActor
func launchResumesTheSavedModeOnceThroughAReadyHelper() async throws {
    let (defaults, suite) = try scratchDefaults()
    defer { defaults.removePersistentDomain(forName: suite) }
    defaults.set(try JSONEncoder().encode(FanMode.boost(.balanced)), forKey: SettingsKey.lastMode)
    let client = FakeHelperClient()
    let state = makeState(client, FakeInstaller(.installed), defaults)
    #expect(state.mode == .boost(.balanced))

    await state.resumeAtLaunch(presets: [])
    await state.resumeAtLaunch(presets: [])
    let requests = await client.requests
    #expect(requests == [.status, .fixed([0: 5100, 1: 5100])])
    #expect(state.status == .controlling(.boost(.balanced), targets: [0: 5100, 1: 5100]))
    #expect(state.manualSelectionToken == 0)
    #expect(state.installRequest == nil)
}

@Test @MainActor
func launchWithoutTheHelperNeitherSendsNorAsksToInstall() async throws {
    let (defaults, suite) = try scratchDefaults()
    defer { defaults.removePersistentDomain(forName: suite) }
    defaults.set(try JSONEncoder().encode(FanMode.boost(.balanced)), forKey: SettingsKey.lastMode)
    let client = FakeHelperClient()
    let state = makeState(client, FakeInstaller(.notInstalled), defaults)

    await state.resumeAtLaunch(presets: [])
    let requests = await client.requests
    #expect(requests.isEmpty)
    #expect(state.installRequest == nil)
    #expect(state.status == .unavailable(String(localized: "需要安装后台助手才能恢复上次的模式。")))
    #expect(state.mode == .boost(.balanced))
}

@Test @MainActor
func fallbackKeepsTheModeAndSelectingAgainResends() async throws {
    let (defaults, suite) = try scratchDefaults()
    defer { defaults.removePersistentDomain(forName: suite) }
    let client = FakeHelperClient()
    let state = makeState(client, FakeInstaller(.installed), defaults)
    await state.checkHelper()
    await state.select(.boost(.full), presets: [])

    let reason = "芯片温度持续达到 95 °C，已交回系统自动"
    await client.setState(.fallback(reason))
    await state.refresh(presets: [])
    let temperature = "95"
    #expect(state.status == .fallback(String(localized: "芯片温度持续达到 \(temperature) °C。")))
    #expect(!state.status.isHalcyonControlling)
    #expect(state.mode == .boost(.full))

    await state.select(.boost(.full), presets: [])
    let requests = await client.requests
    #expect(requests == [.status, .fixed(fullTargets), .status, .fixed(fullTargets)])
    #expect(state.status == .controlling(.boost(.full), targets: fullTargets))
}

@Test(arguments: QuitReply.allCases) @MainActor
func quittingHandsTheFansBackButKeepsTheSavedMode(reply: QuitReply) async throws {
    let (defaults, suite) = try scratchDefaults()
    defer { defaults.removePersistentDomain(forName: suite) }
    let client = FakeHelperClient()
    let state = makeState(client, FakeInstaller(.installed), defaults)
    await state.checkHelper()
    await state.select(.boost(.full), presets: [])

    let reason = "未能确认风扇已交回系统自动控制：风扇 1 仍为手动"
    switch reply {
    case .automatic: break
    case .failed: await client.script(HelperReply(state: .failed(reason)))
    case .unreachable: await client.setFailing(true)
    }
    let quit = try #require(state.restoreForQuit())
    #expect(state.restoreForQuit() == nil)
    let failure = await quit.value
    switch reply {
    case .automatic: #expect(failure == nil)
    case .failed: #expect(failure == HelperReason.localized(reason))
    case .unreachable: #expect(failure == Unreachable().localizedDescription)
    }
    let requests = await client.requests
    #expect(requests.last == .automatic)
    #expect(state.mode == .boost(.full))
    #expect(persistedMode(defaults) == .boost(.full))
}

@Test @MainActor
func aRestartedHelperGetsTheLastTargetsAgain() async throws {
    let (defaults, suite) = try scratchDefaults()
    defer { defaults.removePersistentDomain(forName: suite) }
    let client = FakeHelperClient()
    let state = makeState(client, FakeInstaller(.installed), defaults)
    await state.checkHelper()
    await state.select(.boost(.full), presets: [])

    // A new connection finds the restarted helper idle.
    await client.reconnect()
    await client.setState(.automatic)
    await state.refresh(presets: [])
    var requests = await client.requests
    #expect(requests == [.status, .fixed(fullTargets), .status, .fixed(fullTargets)])
    #expect(state.status == .controlling(.boost(.full), targets: fullTargets))

    // Released on the same connection: nothing is sent again.
    await client.setState(.automatic)
    await state.refresh(presets: [])
    requests = await client.requests
    #expect(requests == [.status, .fixed(fullTargets), .status, .fixed(fullTargets), .status])
    #expect(state.status == .automatic)
}

@Test @MainActor
func installingAppliesTheModeThatAskedForIt() async throws {
    let (defaults, suite) = try scratchDefaults()
    defer { defaults.removePersistentDomain(forName: suite) }
    let client = FakeHelperClient()
    let installer = FakeInstaller(.notInstalled)
    let state = makeState(client, installer, defaults)
    await state.checkHelper()
    await state.select(.boost(.strong), presets: [])
    #expect(state.installRequest?.mode == .boost(.strong))

    await state.confirmInstall(presets: [])
    let installs = await installer.installs
    let requests = await client.requests
    #expect(installs == 1)
    #expect(state.installRequest == nil)
    #expect(state.helper == .ready)
    #expect(requests == [.status, .fixed([0: 6400, 1: 6400])])
    #expect(state.mode == .boost(.strong))
    #expect(state.status == .controlling(.boost(.strong), targets: [0: 6400, 1: 6400]))
    #expect(!state.isBusy)
}

@Test @MainActor
func aFailedInstallExplainsWhyAndClosesTheSheet() async throws {
    let (defaults, suite) = try scratchDefaults()
    defer { defaults.removePersistentDomain(forName: suite) }
    let client = FakeHelperClient()
    let state = makeState(client, FakeInstaller(.notInstalled, failure: "已取消管理员授权。"), defaults)
    await state.checkHelper()
    await state.select(.boost(.full), presets: [])

    await state.confirmInstall(presets: [])
    let requests = await client.requests
    #expect(state.message == "已取消管理员授权。")
    #expect(state.installRequest == nil)
    #expect(state.helper == .notInstalled)
    #expect(state.mode == .automatic)
    #expect(requests.isEmpty)
}

@Test @MainActor
func fanlessMacsAndUnreachableHelpersSendNothing() async throws {
    let (defaults, suite) = try scratchDefaults()
    defer { defaults.removePersistentDomain(forName: suite) }
    let client = FakeHelperClient()
    let state = makeState(
        client, FakeInstaller(.installed), defaults, model: "Mac17,3", inventory: .fanless)
    let support = FanController.controlSupport(
        model: "Mac17,3", fanCount: 0, isAppleSilicon: FanController.isNativeAppleSilicon)
    guard case .unsupported(let reason) = support else {
        Issue.record("Expected a fanless Mac to be unsupported, got \(support)")
        return
    }
    #expect(state.controlSupport == support)
    await state.checkHelper()
    await state.select(.boost(.full), presets: [])
    #expect(state.message == HelperReason.localized(reason))
    #expect(state.mode == .automatic)
    #expect(state.installRequest == nil)

    await client.setFailing(true)
    let unreachable = makeState(client, FakeInstaller(.installed), defaults)
    await unreachable.checkHelper()
    #expect(unreachable.helper == .unreachable)
    #expect(unreachable.status == .unavailable(PanelState.unreachableMessage))
    await unreachable.select(.boost(.full), presets: [])
    #expect(unreachable.installRequest?.mode == .boost(.full))
    let requests = await client.requests
    #expect(requests == [.status, .status])
}

@Test @MainActor
func betaMacsAreControlledAndSupportFollowsTheSampledFans() async throws {
    let (defaults, suite) = try scratchDefaults()
    defer { defaults.removePersistentDomain(forName: suite) }
    let client = FakeHelperClient()
    let state = makeState(client, FakeInstaller(.installed), defaults)
    #expect(state.controlSupport == .verified)

    let three = (0..<3).map { FanReading(id: $0, rpm: 3800, minimumRPM: 2317, maximumRPM: 7826) }
    state.snapshot = HardwareSnapshot(
        model: "Mac15,9", pressure: .nominal, temperature: nil, fans: .available(three))
    #expect(state.controlSupport == .beta)
    // A sample without a fan inventory keeps the last answer.
    state.snapshot = HardwareSnapshot(
        model: "Mac15,9", pressure: .nominal, temperature: nil, fans: .unavailable)
    #expect(state.controlSupport == .beta)

    state.snapshot = HardwareSnapshot(
        model: "Mac15,9", pressure: .nominal, temperature: nil, fans: .available(three))
    await state.checkHelper()
    await state.select(.boost(.full), presets: [])
    let targets = [0: 7800, 1: 7800, 2: 7800]
    let requests = await client.requests
    #expect(requests == [.status, .fixed(targets)])
    #expect(state.status == .controlling(.boost(.full), targets: targets))
}

/// What the license allows, changed by hand.
@MainActor
private final class ControlGate {
    var refusal: String?
}

@Test @MainActor
func aRefusedLicenseSendsNothingButStillHandsTheFansBack() async throws {
    let (defaults, suite) = try scratchDefaults()
    defer { defaults.removePersistentDomain(forName: suite) }
    let trialEnded = "试用已结束，风扇控制需要清晏 Pro。"
    let gate = ControlGate()
    let client = FakeHelperClient()
    let state = makeState(
        client, FakeInstaller(.installed), defaults, controlAllowed: { gate.refusal })
    await state.checkHelper()
    await state.select(.boost(.full), presets: [])

    gate.refusal = trialEnded
    await state.select(.boost(.balanced), presets: [])
    #expect(state.message == trialEnded)
    #expect(state.mode == .boost(.full))
    // A restarted helper is not given the targets again.
    await client.reconnect()
    await client.setState(.automatic)
    await state.refresh(presets: [])
    #expect(state.status == .automatic)
    await state.select(.automatic, presets: [])
    let requests = await client.requests
    #expect(requests == [.status, .fixed(fullTargets), .status, .automatic])
    #expect(state.mode == .automatic)

    // Without the helper, a refused mode does not ask to install it either.
    let fresh = makeState(
        client, FakeInstaller(.notInstalled), defaults, controlAllowed: { gate.refusal })
    await fresh.checkHelper()
    await fresh.select(.boost(.full), presets: [])
    #expect(fresh.installRequest == nil)
    #expect(fresh.message == trialEnded)
}

@Test @MainActor
func aHelperSpeakingAnotherProtocolNeedsUpdating() async throws {
    let (defaults, suite) = try scratchDefaults()
    defer { defaults.removePersistentDomain(forName: suite) }
    let client = FakeHelperClient()
    // The helper from before multi-model control.
    await client.script(HelperReply(protocolVersion: 1, state: .automatic))
    let state = makeState(client, FakeInstaller(.installed), defaults)
    await state.checkHelper()
    #expect(state.helper == .outdated)

    // Choosing a mode asks to reinstall it instead of sending anything.
    await state.select(.boost(.full), presets: [])
    #expect(state.installRequest?.mode == .boost(.full))
    let requests = await client.requests
    #expect(requests == [.status])
}

@Test @MainActor
func helperStatesMapToControlStatus() {
    let targets = [0: 4100, 1: 4701]
    let mode = FanMode.custom(targets)
    func mapped(_ state: HelperControlState) -> ControlStatus {
        PanelState.status(for: HelperReply(state: state), mode: mode)
    }
    #expect(mapped(.automatic) == .automatic)
    #expect(mapped(.applying(targets)) == .applying(mode))
    #expect(mapped(.holding(targets)) == .controlling(mode, targets: targets))
    #expect(mapped(.fallback("已交回")) == .fallback("已交回"))
    let automaticFallback = mapped(.fallback("系统热压力升高（严重），已交回系统自动"))
    #expect(automaticFallback == .fallback(String(localized: "系统热压力升高（严重）。")))
    let suggestion = String(localized: "建议重启 Mac")
    let failed = mapped(.failed("未能确认。"))
    #expect(failed == .failed(DisplayText.sentences("未能确认。", suggestion)))
    #expect(failed.failureParts?.reason == "未能确认。")
    #expect(failed.failureParts?.suggestion == suggestion)
    #expect(mapped(.unsupported("不支持")) == .unavailable("不支持"))

    let preset = FixedRPMPreset(id: UUID(), name: "安静", targets: targets)
    #expect(ControlStatus.automatic.title(presets: []) == String(localized: "系统自动"))
    #expect(ControlStatus.automatic.detail(presets: []) == String(localized: "macOS 正在根据温度和负载调节风扇"))
    #expect(ControlStatus.applying(.preset(preset.id)).title(presets: [preset]) == "安静")
    #expect(ControlStatus.applying(.boost(.full)).detail(presets: []) == String(localized: "正在切换…"))
    #expect(
        ControlStatus.controlling(mode, targets: targets).detail(presets: [])
            == String(localized: "清晏正在控制 · \(DisplayFormat.targets(targets))"))
    #expect(ControlStatus.fallback("r").title(presets: []) == String(localized: "已交回系统"))
    #expect(ControlStatus.failed("r").title(presets: []) == String(localized: "需要注意"))
    #expect(ControlStatus.unavailable("r").title(presets: []) == String(localized: "控制不可用"))
    #expect(ControlStatus.unavailable("r").detail(presets: []) == "r")

    // A curve settling on a new target is still the curve in control.
    let curve = FanCurve.template(name: "夜间")
    let following = PanelState.status(
        for: HelperReply(state: .applying(targets)), mode: .curve(curve.id))
    #expect(following == .controlling(.curve(curve.id), targets: targets))
    #expect(following.title(presets: [], curves: [curve]) == "夜间")
    #expect(following.title(presets: [], curves: []) == String(localized: "曲线"))
}

@Test func helperReasonsLocalizeKnownMessagesAndPreserveUnknownDetails() {
    let fan = "1"
    let key = "F0md"
    let zero = "0"
    let severe = String(localized: "严重")
    let unknown = "vendor detail 具体内容"
    #expect(HelperReason.localized(unknown) == unknown)
    #expect(
        HelperReason.localized("风扇 1 仍为手动模式（F0md=0）")
            == String(localized: "风扇 \(fan) 仍为手动模式（\(key)=\(zero)）"))
    #expect(
        HelperReason.localized("系统热压力升高（严重），已交回系统自动")
            == String(localized: "系统热压力升高（\(severe)），已交回系统自动"))
    let nested = String(localized: "无法写入 \(key)：\(unknown)")
    #expect(
        HelperReason.localized("唤醒后未能恢复：无法写入 F0md：\(unknown)")
            == String(localized: "唤醒后未能恢复：\(nested)"))
    let problem = String(localized: "风扇 \(fan) 仍为手动模式（\(key)=\(zero)）")
    let joined = [problem, unknown].joined(separator: String(localized: "；"))
    #expect(
        HelperReason.localized("未能确认风扇已交回系统自动控制：风扇 1 仍为手动模式（F0md=0）；\(unknown)")
            == String(localized: "未能确认风扇已交回系统自动控制：\(joined)"))
}

@Test func helperWireReasonsUseTheEnglishCatalog() throws {
    let project = URL(fileURLWithPath: #filePath)
        .deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
        .deletingLastPathComponent()
    let english = try #require(
        Bundle(url: project.appendingPathComponent("Resources/App/Localization/en.lproj")))
    let cases: [(String, String)] = [
        ("风扇控制不可用。", "Fan control is unavailable."),
        ("没有指定要控制的风扇。", "No fans were specified for control."),
        (
            "风扇索引 -1 无效，此 Mac 报告了 1 台风扇。",
            "Fan index -1 is invalid. This Mac reports a fan count of 1."
        ),
        (
            "风扇 1 读不到模式键（F0md／F0Md），无法控制。",
            "Fan 1 can’t be controlled because its mode key (F0md／F0Md) can’t be read."
        ),
        (
            "风扇 1 的目标 2000 RPM 不在 2317–7826 RPM 范围内。",
            "Fan 1 target 2000 RPM is outside the supported 2317–7826 RPM range."
        ),
        (
            "系统热压力偏高（严重），现在只能设定接近最高的转速。",
            "Thermal pressure is elevated (Serious). Only speeds near the maximum can be set right now."
        ),
        (
            "风扇 1 的模式为未知值（F0md=2），未覆盖该模式。",
            "Fan 1 has an unknown mode (F0md=2); it was not overridden."
        ),
        ("风扇 1 未能交回系统自动", "Fan 1 couldn’t be returned to System Auto"),
        ("风扇 1 未能进入手动模式", "Fan 1 couldn’t enter manual mode"),
        (
            "系统热压力升高（严重），已交回系统自动",
            "Thermal pressure rose (Serious). Fans have returned to System Auto"
        ),
        (
            "芯片温度持续达到 95 °C，已交回系统自动",
            "The chip remained at or above 95 °C. Fans have returned to System Auto"
        ),
        (
            "未能重新设定风扇转速（无法写入 F0Tg：vendor detail），已交回系统自动",
            "Fan speeds couldn’t be reapplied (Can’t write F0Tg: vendor detail). Fans have returned to System Auto"
        ),
        (
            "风扇 1 未能在 20 秒内达到 5000 RPM（实测 3000）",
            "Fan 1 didn’t reach its target within 20 s (target: 5000 RPM, actual: 3000 RPM)"
        ),
        ("风扇 1 转速异常（实测 400 RPM）", "Fan 1 speed is abnormal (actual: 400 RPM)"),
        ("风扇 1 仍为手动模式（F0md=1）", "Fan 1 is still in manual mode (F0md=1)"),
        ("风扇 1 没有可信的硬件转速范围（F0Mn/F0Mx）。", "Fan 1 has no reliable hardware speed range (F0Mn/F0Mx)."),
        ("风扇 1 未处于预期的自动模式（F0md=1）。", "Fan 1 is not in the expected automatic mode (F0md=1)."),
        ("风扇 1 未处于预期的手动模式（F0md=0）。", "Fan 1 is not in the expected manual mode (F0md=0)."),
        ("F0Ac 未返回可信的转速读数。", "F0Ac did not return a reliable fan speed reading."),
        (
            "F0md 的类型、长度或属性不符合已知控制协议。",
            "F0md has a type, length, or attributes inconsistent with the known control protocol."
        ),
        ("无法读取 F0md：vendor detail", "Can’t read F0md: vendor detail"),
        ("无法写入 F0md：vendor detail", "Can’t write F0md: vendor detail"),
        (
            "此 Mac 报告了 5 台风扇，超出已知的机型，暂不支持风扇控制。",
            "This Mac reports 5 fans, more than the known supported models. Fan control is unavailable."
        ),
        (
            "唤醒后未能恢复：无法读取 F0md：vendor detail",
            "Couldn’t restore control after waking: Can’t read F0md: vendor detail"
        ),
        (
            "未能确认风扇已交回系统自动控制：风扇 1 仍为手动模式（F0md=1）；vendor detail",
            "Couldn’t confirm that the fans returned to System Auto: Fan 1 is still in manual mode (F0md=1); vendor detail"
        ),
        ("未识别的原始错误", "未识别的原始错误"),
    ]
    for (wire, expected) in cases {
        #expect(HelperReason.localized(wire, bundle: english) == expected)
    }

    let fallbackCases: [(String, String)] = [
        (
            "风扇模式被系统或其他风扇软件改动，已交回系统自动",
            "The fan mode was changed by macOS or another fan app."
        ),
        ("系统热压力升高（严重），已交回系统自动", "Thermal pressure rose (Serious)."),
        ("芯片温度持续达到 95 °C，已交回系统自动", "The chip remained at or above 95 °C."),
        (
            "未能重新设定风扇转速（无法写入 F0Tg：vendor detail），已交回系统自动",
            "Fan speeds couldn’t be reapplied (Can’t write F0Tg: vendor detail)."
        ),
    ]
    for (wire, expected) in fallbackCases {
        #expect(HelperReason.localized(wire, bundle: english, fallbackCauseOnly: true) == expected)
    }
}

@Test @MainActor
func aSavedCurveResumesAtLaunchAndQuittingKeepsIt() async throws {
    let (defaults, suite) = try scratchDefaults()
    defer { defaults.removePersistentDomain(forName: suite) }
    let curve = FanCurve.template(name: "安静")
    defaults.set(try JSONEncoder().encode([curve]), forKey: FanCurve.storageKey)
    defaults.set(try JSONEncoder().encode(FanMode.curve(curve.id)), forKey: SettingsKey.lastMode)
    let client = FakeHelperClient()
    let state = makeState(client, FakeInstaller(.installed), defaults)
    #expect(state.curves == [curve])
    sample(state, celsius: 85)

    await state.resumeAtLaunch(presets: [])
    #expect(state.status == .controlling(.curve(curve.id), targets: [0: 5800, 1: 5800]))
    let quit = try #require(state.restoreForQuit())
    let failure = await quit.value
    #expect(failure == nil)
    let requests = await client.requests
    #expect(requests == [.status, .fixed([0: 5800, 1: 5800]), .automatic])
    #expect(persistedMode(defaults) == .curve(curve.id))
}

/// Hottest-die readings 2 s apart over a minute, jittering between 66 and 70 °C as on Mac17,9 at
/// a steady load.
private let jitter: [Double] = [
    68, 70, 66, 69, 67, 70, 66, 68, 69, 66, 70, 67, 68, 66, 70,
    69, 67, 66, 70, 68, 67, 69, 66, 70, 68, 66, 69, 70, 67, 68,
]

@Test(arguments: [66.0, 68.0, 70.0]) @MainActor
func aJitteringReadingMovesTheFansAtMostTwiceAMinute(selectedAt start: Double) async throws {
    let (defaults, suite) = try scratchDefaults()
    defer { defaults.removePersistentDomain(forName: suite) }
    let client = FakeHelperClient()
    let clock = TestClock()
    let (state, curve) = try await curveInControl(client, defaults, clock, at: start)
    // Curve updates must not rewrite the saved mode.
    defaults.removeObject(forKey: SettingsKey.lastMode)

    for (index, celsius) in jitter.enumerated() {
        clock.advance(to: Double(index + 1) * 2)
        sample(state, celsius: celsius)
        await state.refresh(presets: [])
    }
    let requests = await client.requests
    #expect(requests.dropFirst(2).filter { $0 != .status }.count <= 2)
    #expect(state.mode == .curve(curve.id))
    #expect(defaults.data(forKey: SettingsKey.lastMode) == nil)
}

@Test @MainActor
func aRisingReadingIsFollowedWithinOneSample() async throws {
    let (defaults, suite) = try scratchDefaults()
    defer { defaults.removePersistentDomain(forName: suite) }
    let client = FakeHelperClient()
    let clock = TestClock()
    let (state, curve) = try await curveInControl(client, defaults, clock, at: 66)
    var seconds = 0.0
    var lastSend = 0.0
    var sent = try #require(curve.targets(at: 66, for: fans))

    /// One sample 2 s after the last; true when it sent new targets.
    @MainActor func step(_ celsius: Double) async -> Bool {
        seconds += 2
        clock.advance(to: seconds)
        sample(state, celsius: celsius)
        let before = await client.requests.count
        await state.refresh(presets: [])
        let requests = await client.requests
        guard requests.count > before + 1, case .fixed(let targets)? = requests.last else {
            return false
        }
        sent = targets
        lastSend = seconds
        return true
    }

    // Settled at 66 °C, a jump to 80 °C is answered at the first sample.
    for _ in 0..<15 {
        let moved = await step(66)
        #expect(!moved)
    }
    let followed = await step(80)
    #expect(followed)
    // While it keeps climbing, the fans never trail the curve's output by 300 RPM for longer than
    // the spacing between requests.
    for celsius in stride(from: 82.0, through: 96, by: 2) {
        _ = await step(celsius)
        let input = try #require(state.curveInput)
        let output = try #require(curve.targets(at: input.celsius, for: fans))
        let behind = (output[0] ?? 0) - (sent[0] ?? 0)
        #expect(
            behind < FanCurveGovernor.riseThreshold
                || seconds - lastSend < FanCurveGovernor.minimumInterval)
    }
}

@Test @MainActor
func aCurveWhoseSensorStaysUnreadHandsTheFansBack() async throws {
    let (defaults, suite) = try scratchDefaults()
    defer { defaults.removePersistentDomain(forName: suite) }
    let client = FakeHelperClient()
    let clock = TestClock()
    let (state, curve) = try await curveInControl(client, defaults, clock)

    clock.advance(to: 4)
    sample(state, celsius: nil)
    await state.refresh(presets: [])
    #expect(state.mode.curveID != nil)
    clock.advance(to: 10)
    await state.refresh(presets: [])

    let requests = await client.requests
    #expect(requests == [.status, .fixed([0: 5800, 1: 5800]), .status, .status, .automatic])
    #expect(state.mode == .automatic)
    #expect(persistedMode(defaults) == .curve(curve.id))
    #expect(state.status == .automatic)
    #expect(state.message == PanelState.curveSensorLostMessage)
}

@Test @MainActor
func aCurveWaitsForReapplyingAfterTheHelperHandsBack() async throws {
    let (defaults, suite) = try scratchDefaults()
    defer { defaults.removePersistentDomain(forName: suite) }
    let client = FakeHelperClient()
    let clock = TestClock()
    let (state, curve) = try await curveInControl(client, defaults, clock)

    let reason = "系统热压力升高（严重），已交回系统自动"
    await client.setState(.fallback(reason))
    clock.advance(to: 20)
    sample(state, celsius: 95)
    await state.refresh(presets: [])
    #expect(state.status == .fallback(HelperReason.localized(reason, fallbackCauseOnly: true)))
    #expect(state.mode == .curve(curve.id))

    // 「重新应用」 evaluates the curve at the current reading: 92.5 % at 95 °C.
    await state.select(.curve(curve.id), presets: [])
    let requests = await client.requests
    #expect(
        requests == [
            .status, .fixed([0: 5800, 1: 5800]), .status, .fixed([0: 7400, 1: 7400]),
        ])
    #expect(state.status == .controlling(.curve(curve.id), targets: [0: 7400, 1: 7400]))
}

@Test @MainActor
func aCurveInUseIsHandedBackBeforeItIsDeleted() async throws {
    let (defaults, suite) = try scratchDefaults()
    defer { defaults.removePersistentDomain(forName: suite) }
    let client = FakeHelperClient()
    let (state, curve) = try await curveInControl(client, defaults, TestClock())

    #expect(await state.deleteCurve(id: curve.id, presets: []))
    let requests = await client.requests
    #expect(requests.last == .automatic)
    #expect(state.mode == .automatic)
    #expect(state.curves.isEmpty)
    #expect(try FanCurveStore(defaults: defaults).load().isEmpty)
}

@Test @MainActor
func automatedSelectionsPreserveTheLastManualModeAndDoNotCountAsManual() async throws {
    let (defaults, suite) = try scratchDefaults()
    defer { defaults.removePersistentDomain(forName: suite) }
    let client = FakeHelperClient()
    let state = makeState(client, FakeInstaller(.installed), defaults)
    await state.checkHelper()
    await state.select(.boost(.balanced), presets: [])
    let token = state.manualSelectionToken

    await state.select(.boost(.full), presets: [], origin: .automation)
    #expect(state.mode == .boost(.full))
    #expect(persistedMode(defaults) == .boost(.balanced))
    #expect(state.manualSelectionToken == token)

    await state.select(.automatic, presets: [], origin: .automation)
    #expect(state.mode == .automatic)
    #expect(persistedMode(defaults) == .boost(.balanced))
    #expect(state.manualSelectionToken == token)

    await state.select(.automatic, presets: [])
    #expect(state.manualSelectionToken == token + 1)
    #expect(
        defaults.data(forKey: SettingsKey.lastNonAutomaticMode)
            .flatMap { try? JSONDecoder().decode(FanMode.self, from: $0) } == .boost(.balanced))
    #expect(persistedMode(defaults) == .automatic)
}

@Test @MainActor
func rejectedOrUnconfirmedManualSelectionDoesNotReplaceTheSavedMode() async throws {
    let (defaults, suite) = try scratchDefaults()
    defer { defaults.removePersistentDomain(forName: suite) }
    let client = FakeHelperClient()
    let state = makeState(client, FakeInstaller(.installed), defaults)
    await state.checkHelper()
    await state.select(.boost(.balanced), presets: [])
    let token = state.manualSelectionToken
    await client.script(HelperReply(state: .failed("无法确认交回")))
    await state.select(.automatic, presets: [])
    #expect(state.mode == .boost(.balanced))
    #expect(persistedMode(defaults) == .boost(.balanced))
    #expect(state.manualSelectionToken == token + 1)
    #expect(state.message == "无法确认交回")
}

@Test @MainActor
func aPreviousManualModeIsMigratedForTheToggleShortcut() async throws {
    let (defaults, suite) = try scratchDefaults()
    defer { defaults.removePersistentDomain(forName: suite) }
    let prior = FanMode.boost(.strong)
    defaults.set(try JSONEncoder().encode(prior), forKey: SettingsKey.lastMode)
    let state = makeState(FakeHelperClient(), FakeInstaller(.notInstalled), defaults)
    await state.checkHelper()
    await state.select(.automatic, presets: [])
    let data = try #require(defaults.data(forKey: SettingsKey.lastNonAutomaticMode))
    #expect(try JSONDecoder().decode(FanMode.self, from: data) == prior)
    #expect(persistedMode(defaults) == .automatic)
}

@Test @MainActor
func automationNeverPromptsForHelperInstallation() async throws {
    let (defaults, suite) = try scratchDefaults()
    defer { defaults.removePersistentDomain(forName: suite) }
    let client = FakeHelperClient()
    let state = makeState(client, FakeInstaller(.notInstalled), defaults)
    await state.checkHelper()
    await state.select(.boost(.full), presets: [], origin: .automation)
    #expect(state.installRequest == nil)
    #expect(state.mode == .automatic)
    #expect(state.manualSelectionToken == 0)
    #expect(await client.requests.isEmpty)
}

@Test @MainActor
func helperReplyForDifferentTargetsDoesNotConfirmASelection() async throws {
    let (defaults, suite) = try scratchDefaults()
    defer { defaults.removePersistentDomain(forName: suite) }
    let client = FakeHelperClient()
    let state = makeState(client, FakeInstaller(.installed), defaults)
    await state.checkHelper()
    await state.select(.boost(.balanced), presets: [])
    await client.script(HelperReply(state: .holding([0: 5100, 1: 5100])))
    await state.select(.boost(.full), presets: [])
    #expect(state.mode == .boost(.balanced))
    #expect(persistedMode(defaults) == .boost(.balanced))
    #expect(state.message != nil)
}

/// Allows a manual action to arrive while an automated fixed request is in flight.
private actor DelayedFixedClient: HelperControlling {
    private var pending: (CheckedContinuation<HelperReply, Never>, [Int: Int])?
    private var started: CheckedContinuation<Void, Never>?
    private(set) var requests: [HelperRequest] = []

    func send(_ request: HelperRequest) async throws -> HelperReply {
        requests.append(request)
        switch request {
        case .status, .automatic:
            return HelperReply(state: .automatic)
        case .fixed(let targets):
            return await withCheckedContinuation { continuation in
                pending = (continuation, targets)
                started?.resume()
                started = nil
            }
        }
    }

    func connectionGeneration() -> Int { 1 }

    func waitUntilFixedStarts() async {
        if pending != nil { return }
        await withCheckedContinuation { started = $0 }
    }

    func completeFixed() {
        guard let (continuation, targets) = pending else { return }
        pending = nil
        continuation.resume(returning: HelperReply(state: .holding(targets)))
    }
}

@Test @MainActor
func aManualRequestDuringAutomationRunsAfterTheRule() async throws {
    let (defaults, suite) = try scratchDefaults()
    defer { defaults.removePersistentDomain(forName: suite) }
    let client = DelayedFixedClient()
    let state = PanelState(client: client, installer: FakeInstaller(.installed), defaults: defaults)
    state.snapshot = HardwareSnapshot(
        model: FanController.verifiedModel, pressure: .nominal, temperature: nil,
        fans: .available(fans))
    await state.checkHelper()
    let rule = Task { await state.select(.boost(.full), presets: [], origin: .automation) }
    await client.waitUntilFixedStarts()
    let manual = Task { await state.select(.automatic, presets: []) }
    for _ in 0..<1_000 {
        if state.manualSelectionToken != 0 { break }
        await Task.yield()
    }
    #expect(state.manualSelectionToken == 1)
    await client.completeFixed()
    await rule.value
    await manual.value
    #expect(state.mode == .automatic)
    #expect(persistedMode(defaults) == .automatic)
    #expect(await client.requests == [.status, .fixed(fullTargets), .automatic])
}

@Test @MainActor
func aRefusedControlDoesNotRequestHelperInstallation() async throws {
    let (defaults, suite) = try scratchDefaults()
    defer { defaults.removePersistentDomain(forName: suite) }
    let refusal = "试用已结束，风扇控制需要清晏 Pro。"
    let state = PanelState(defaults: defaults, controlAllowed: { refusal })
    state.snapshot = HardwareSnapshot(
        model: FanController.verifiedModel, pressure: .nominal, temperature: nil,
        fans: .available(fans))
    await state.checkHelper()
    await state.select(.boost(.full), presets: [])
    #expect(state.helper == .notInstalled)
    #expect(state.installRequest == nil)
    #expect(state.message == refusal)
    #expect(state.mode == .automatic)
}

@Test @MainActor
func disablingFanControlHandsBackAndForgetsTheManualMode() async throws {
    let (defaults, suite) = try scratchDefaults()
    defer { defaults.removePersistentDomain(forName: suite) }
    let client = FakeHelperClient()
    let state = makeState(client, FakeInstaller(.installed), defaults)
    await state.checkHelper()
    await state.select(.boost(.full), presets: [])
    #expect(state.status.isHalcyonControlling)

    let failure = await state.prepareForModuleOff(presets: [])
    #expect(failure == nil)
    #expect(state.status == .automatic)
    #expect(state.mode == .automatic)
    #expect(persistedMode(defaults) == .automatic)
    let requests = await client.requests
    #expect(requests == [.status, .fixed(fullTargets), .automatic])
}

@Test @MainActor
func disablingFanControlFailsWhenHandBackIsUnconfirmed() async throws {
    let (defaults, suite) = try scratchDefaults()
    defer { defaults.removePersistentDomain(forName: suite) }
    let client = FakeHelperClient()
    let state = makeState(client, FakeInstaller(.installed), defaults)
    await state.checkHelper()
    await state.select(.boost(.full), presets: [])
    #expect(state.status.isHalcyonControlling)
    await client.setFailing(true)

    let failure = await state.prepareForModuleOff(presets: [])
    #expect(failure != nil)
    #expect(state.status != .automatic)
    #expect(state.mode == .boost(.full))
    #expect(persistedMode(defaults) == .boost(.full))
    let requests = await client.requests
    #expect(requests == [.status, .fixed(fullTargets), .automatic])
}

@Test @MainActor
func disablingFanControlAbandonsStartupRestoration() async throws {
    let (defaults, suite) = try scratchDefaults()
    defer { defaults.removePersistentDomain(forName: suite) }
    defaults.set(try JSONEncoder().encode(FanMode.boost(.full)), forKey: SettingsKey.lastMode)
    let client = FakeHelperClient()
    let state = makeState(client, FakeInstaller(.installed), defaults)
    await state.checkHelper()

    let failure = await state.prepareForModuleOff(presets: [])
    #expect(failure == nil)
    #expect(state.mode == .automatic)
    #expect(persistedMode(defaults) == .automatic)
    await state.resumeAtLaunch(presets: [])
    let requests = await client.requests
    #expect(requests == [.status])
}
