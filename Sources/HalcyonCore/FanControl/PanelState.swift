import Combine
import Foundation
import HalcyonPlatform

package protocol HelperControlling: Sendable {
    func send(_ request: HelperRequest) async throws -> HelperReply
    func connectionGeneration() async -> Int
}

package protocol HelperInstalling: Sendable {
    func status() async -> HelperInstallStatus
    func install() async throws
    func uninstall() async throws
}

extension FanHelperClient: HelperControlling {}

package struct LiveHelperInstaller: HelperInstalling {
    package func status() async -> HelperInstallStatus { HelperInstallation.status() }
    package func install() async throws { try await HelperInstallation.install() }
    package func uninstall() async throws { try await HelperInstallation.uninstall() }
    package init() {}
}
private struct HelperUnavailableError: LocalizedError {
    var errorDescription: String? { String(localized: "后台助手不可用。") }
}

package enum HelperAvailability: Equatable {
    case checking, notInstalled, outdated, unreachable, ready, installing
}

/// A mode waiting for the helper to be installed; presenting it opens the install sheet.
package struct InstallRequest: Identifiable, Equatable {
    package let id = UUID()
    package let mode: FanMode
    package init(mode: FanMode) {
        self.mode = mode
    }
}

/// Manual requests represent user intent; automation only changes the effective mode.
package enum SelectionOrigin: Equatable {
    case manual
    case automation
    /// A step of a fan-curve calibration the user started; like automation it never changes the
    /// saved mode, and only `applyCalibration` uses it.
    case calibration
}

package enum ControlStatus: Equatable {
    case automatic
    case applying(FanMode)
    case controlling(FanMode, targets: [Int: Int])
    case fallback(String)
    case failed(String)
    case unavailable(String)

    package func title(presets: [FixedRPMPreset], curves: [FanCurve] = []) -> String {
        switch self {
        case .automatic: String(localized: "系统自动")
        case .applying(let mode), .controlling(let mode, _):
            mode.title(presets: presets, curves: curves)
        case .fallback: String(localized: "已交回系统")
        case .failed: String(localized: "需要注意")
        case .unavailable: String(localized: "控制不可用")
        }
    }

    package func detail(presets: [FixedRPMPreset], curves: [FanCurve] = []) -> String {
        switch self {
        case .automatic: String(localized: "macOS 正在根据温度和负载调节风扇")
        case .applying: String(localized: "正在切换…")
        case .controlling(_, let targets):
            String(localized: "清晏正在控制 · \(DisplayFormat.targets(targets))")
        case .fallback(let reason), .failed(let reason), .unavailable(let reason): reason
        }
    }

    /// The failed reason and restart advice remain distinct so compact surfaces can prioritize the action.
    package var failureParts: (reason: String, suggestion: String)? {
        guard case .failed(let fullText) = self else { return nil }
        let suggestion = String(localized: "建议重启 Mac")
        let renderedSuggestion = DisplayText.sentences(suggestion)
        let reason =
            fullText.hasSuffix(renderedSuggestion)
            ? String(fullText.dropLast(renderedSuggestion.count))
                .trimmingCharacters(in: .whitespacesAndNewlines)
            : fullText
        return (reason: reason, suggestion: suggestion)
    }

    /// True while Halcyon has asked the helper to hold the fans.
    package var isHalcyonControlling: Bool {
        switch self {
        case .applying, .controlling: true
        case .automatic, .fallback, .failed, .unavailable: false
        }
    }
}

/// The smoothed reading an active curve follows. Shown as its output, while the temperature shown
/// stays the raw reading.
package struct FanCurveInput: Equatable {
    package let curveID: UUID
    package let sensorID: String
    package let celsius: Double
}

/// The selected fan mode and what the resident helper reports. Only `select`, the install flow and
/// an active curve change the fans; the helper itself enforces every safety rule.
@MainActor
package final class PanelState: ObservableObject {
    package static let unreachableMessage = String(
        localized: "无法连接后台助手。请在「系统设置 › 通用 › 登录项与扩展」中允许「清晏」在后台运行。")
    static let curveSensorUnreadableMessage = String(localized: "曲线使用的传感器读不到，暂时无法切换。")
    static let curveSensorLostMessage = String(localized: "曲线使用的传感器读不到。")
    private static let recheckInterval: TimeInterval = 10

    package let snapshotUpdates = SampledValue<HardwareSnapshot?>(nil)
    package var snapshot: HardwareSnapshot? {
        get { snapshotUpdates.value }
        set {
            guard newValue != nil || snapshot != nil else { return }
            // Keep old EnvironmentObject readers working on systems without Observation tracking.
            if #unavailable(macOS 14) { objectWillChange.send() }
            snapshotUpdates.modify { $0 = newValue }
            updateControlSupport()
        }
    }
    /// From the newest sample that established the fan inventory. Until one has, Apple silicon
    /// counts as beta; an Intel build never controls fans.
    @Published package private(set) var controlSupport: ControlSupport =
        FanController.isNativeAppleSilicon ? .beta : .unsupported(FanController.appleSiliconOnly)
    @Published package private(set) var mode: FanMode
    @Published package private(set) var status: ControlStatus = .automatic
    @Published package private(set) var helper: HelperAvailability = .checking
    @Published package var installRequest: InstallRequest?
    @Published package private(set) var message: String?
    /// Changes even for a repeated or refused manual request, so automation yields to the user.
    @Published private(set) var manualSelectionToken: UInt64 = 0
    @Published package private(set) var isBusy = false
    /// Saved fan curves, in the order they were created.
    @Published package private(set) var curves: [FanCurve] = []
    @Published package private(set) var curveReadFailed = false
    @Published package private(set) var curveWriteFailed = false
    @Published package private(set) var curveInput: FanCurveInput?
    /// True from `beginCalibration` until the calibration ends, the user selects a mode, the
    /// helper is removed or Halcyon quits. Rules do not select meanwhile.
    @Published package private(set) var isCalibrating = false
    /// The targets the running calibration last asked for.
    @Published package private(set) var calibrationTargets: [Int: Int]?
    /// The mode to hand back to when the calibration ends.
    private var calibrationOrigin: FanMode?

    private let curveStore: FanCurveStore
    private var isQuitting = false
    private var automationSelectionInFlight = false
    private var manualSelectionWaiters: [CheckedContinuation<Void, Never>] = []
    private let client: (any HelperControlling)?
    private let installer: (any HelperInstalling)?
    private let defaults: UserDefaults
    /// Why Halcyon may not take the fans now (license), or nil. Handing them back to the system
    /// is never refused.
    private let controlAllowed: @MainActor () -> String?
    private let now: () -> Date
    /// Bumped by every request that changes control; replies to reads started earlier are dropped.
    private var revision = 0
    private var resumed = false
    private var lastFixedTargets: [Int: Int]?
    private var fixedGeneration: Int?
    private var lastRecheck: Date?
    private var governor = FanCurveGovernor()
    /// The newest control request. Each waits for the one before it, so the helper receives them
    /// in the order they were made even when a curve update and a click overlap.
    private var controlQueue: Task<Void, Never>?
    package init(
        client: (any HelperControlling)? = nil, installer: (any HelperInstalling)? = nil,
        defaults: UserDefaults = .standard, now: @escaping () -> Date = { Date() },
        controlAllowed: @escaping @MainActor () -> String? = { nil }
    ) {
        self.client = client
        self.installer = installer
        self.defaults = defaults
        self.now = now
        self.controlAllowed = controlAllowed
        curveStore = FanCurveStore(defaults: defaults)
        mode =
            defaults.data(forKey: SettingsKey.lastMode)
            .flatMap { try? JSONDecoder().decode(FanMode.self, from: $0) } ?? .automatic
        // Preserve an existing manual choice for the new automatic/last-mode hotkey.
        if mode != .automatic, defaults.object(forKey: SettingsKey.lastNonAutomaticMode) == nil,
            let saved = defaults.data(forKey: SettingsKey.lastMode)
        {
            defaults.set(saved, forKey: SettingsKey.lastNonAutomaticMode)
        }
        loadCurves()
    }

    static func status(for reply: HelperReply, mode: FanMode) -> ControlStatus {
        switch reply.state {
        case .automatic: .automatic
        // A curve re-targets as its sensor moves; fans settling on a new target are still
        // following the curve, not switching modes.
        case .applying(let targets):
            mode.curveID == nil ? .applying(mode) : .controlling(mode, targets: targets)
        case .holding(let targets): .controlling(mode, targets: targets)
        case .fallback(let reason):
            .fallback(HelperReason.localized(reason, fallbackCauseOnly: true))
        case .failed(let reason):
            .failed(
                DisplayText.sentences(HelperReason.localized(reason), String(localized: "建议重启 Mac"))
            )
        case .unsupported(let reason): .unavailable(HelperReason.localized(reason))
        }
    }

    /// The temperature a curve's output follows: the smoothed reading while that curve, with that
    /// sensor, is in control, otherwise the raw reading.
    package func outputCelsius(for curve: FanCurve) -> Double? {
        if let curveInput, curveInput.curveID == curve.id, curveInput.sensorID == curve.sensorID {
            return curveInput.celsius
        }
        return curve.reading(in: snapshot)
    }

    /// Raw SMC keys the active curve reads. The sampler skips raw keys unless asked, and a curve
    /// whose sensor goes unread hands the fans back.
    package var curveSMCKeys: Set<String> {
        guard let id = mode.curveID, let key = curves.first(where: { $0.id == id })?.smcKey else {
            return []
        }
        return [key]
    }

    /// Hardware groups the active curve reads beyond what every sample reads: the IOHID sensors
    /// when it follows one. The primary temperature is always read; raw keys are `curveSMCKeys`.
    package var curveSamplingGroups: SamplingGroups {
        guard let id = mode.curveID, let curve = curves.first(where: { $0.id == id }),
            curve.sensorID.hasPrefix("hid:")
        else { return [] }
        return [.auxiliarySensors]
    }

    // MARK: Helper

    /// Reads whether the helper is installed and, if so, what it is doing.
    package func checkHelper() async {
        guard let installer, let client else {
            helper = .notInstalled
            return
        }
        let seen = revision
        let installed = await installer.status()
        guard seen == revision else { return }
        switch installed {
        case .notInstalled:
            helper = .notInstalled
        case .outdated:
            helper = .outdated
        case .installed:
            do {
                let reply = try await client.send(.status)
                guard seen == revision else { return }
                helper = .ready
                absorb(reply)
            } catch {
                guard seen == revision else { return }
                markUnreachable()
            }
        }
    }

    package func confirmInstall(presets: [FixedRPMPreset]) async {
        guard let installer else {
            installRequest = nil
            message = String(localized: "后台助手不可用。")
            return
        }
        guard !isBusy else { return }
        isBusy = true
        defer { isBusy = false }
        revision &+= 1
        helper = .installing
        message = nil
        do {
            try await installer.install()
        } catch {
            message = error.localizedDescription
            installRequest = nil
            await checkHelper()
            return
        }
        await checkHelper()
        let pending = installRequest?.mode
        // Close the sheet either way; a helper that is not ready explains itself on the page.
        installRequest = nil
        if helper == .ready, let pending {
            manualSelectionToken &+= 1
            await change(to: pending, presets: presets, origin: .manual)
        }
    }

    package func uninstallHelper() async {
        guard let installer else {
            message = String(localized: "后台助手不可用。")
            return
        }
        guard !isBusy else { return }
        isBusy = true
        defer { isBusy = false }
        message = nil
        manualSelectionToken &+= 1
        clearCalibration()
        if helper == .ready { await change(to: .automatic, presets: [], origin: .manual) }
        revision &+= 1
        do {
            try await installer.uninstall()
            remember(.automatic)
            lastFixedTargets = nil
            status = .automatic
            message = nil
        } catch {
            message = error.localizedDescription
        }
        await checkHelper()
    }

    // MARK: Modes

    package func select(
        _ mode: FanMode, presets: [FixedRPMPreset], origin: SelectionOrigin = .manual
    ) async {
        if origin == .manual {
            // The user's choice ends a running calibration; nothing is restored over it.
            clearCalibration()
            manualSelectionToken &+= 1
            let token = manualSelectionToken
            if isBusy && automationSelectionInFlight {
                // A shortcut may arrive while an automatic rule is awaiting the helper. Let the
                // newest manual request run afterwards instead of silently losing the user's
                // choice; older queued requests are superseded.
                await withCheckedContinuation { manualSelectionWaiters.append($0) }
                guard token == manualSelectionToken else { return }
            }
        }
        // Rules wait while a calibration runs; a hand-back to the system (e.g. when Pro access
        // ends) ends it instead. A calibration step needs one in progress.
        if origin == .automation, isCalibrating {
            guard mode == .automatic else { return }
            clearCalibration()
        }
        if origin == .calibration, !isCalibrating { return }
        guard !isBusy else { return }
        isBusy = true
        automationSelectionInFlight = origin != .manual
        defer {
            automationSelectionInFlight = false
            isBusy = false
            let waiters = manualSelectionWaiters
            manualSelectionWaiters.removeAll()
            for waiter in waiters { waiter.resume() }
        }
        await change(to: mode, presets: presets, origin: origin)
    }

    /// Called after every sample: follows the helper's state, moves the fans along an active curve,
    /// and re-sends the last targets once when a new connection finds the helper idle, i.e. after
    /// the helper restarted. Skipped while a selection is in progress; the next sample catches up.
    package func refresh(presets: [FixedRPMPreset]) async {
        guard !isBusy, !isQuitting else { return }
        switch helper {
        case .ready:
            guard let client else {
                markUnreachable()
                return
            }
            let seen = revision
            let reply: HelperReply
            do {
                reply = try await client.send(.status)
            } catch {
                if seen == revision { markUnreachable() }
                return
            }
            guard seen == revision else { return }
            absorb(reply)
            let generation = await client.connectionGeneration()
            guard seen == revision, helper == .ready, !isBusy, !isQuitting else { return }
            if let id = mode.curveID, reply.state.isHeld {
                // After a hand-back the curve waits for 「重新应用」, like every other mode.
                await followCurve(id)
                return
            }
            clearCurveInput()
            if generation != fixedGeneration, mode != .automatic, reply.state == .automatic,
                let targets = lastFixedTargets
            {
                // Retry once per connection; a refusal stays visible until the user selects again.
                fixedGeneration = generation
                if let refusal = controlAllowed() {
                    message = refusal
                    return
                }
                revision &+= 1
                let resent = revision
                do {
                    let again = try await sendControl(.fixed(targets))
                    guard resent == revision else { return }
                    message = again.error.map { HelperReason.localized($0) }
                    absorb(again)
                } catch {
                    if resent == revision { markUnreachable() }
                }
            }
        case .unreachable:
            let time = now()
            if let lastRecheck, time.timeIntervalSince(lastRecheck) < Self.recheckInterval {
                return
            }
            lastRecheck = time
            await checkHelper()
        case .checking, .notInstalled, .outdated, .installing:
            break
        }
    }

    /// Resumes the persisted mode once, after the first sample with fans. Never asks to install.
    package func resumeAtLaunch(presets: [FixedRPMPreset]) async {
        guard !resumed else { return }
        resumed = true
        guard mode != .automatic else { return }
        let seen = revision
        if helper == .checking { await checkHelper() }
        // Anything the user did meanwhile wins over the saved mode.
        guard seen == revision else { return }
        switch helper {
        case .ready:
            // The persisted choice is already manual; replaying it is not a new user action.
            await select(mode, presets: presets, origin: .automation)
        case .notInstalled, .outdated:
            status = .unavailable(String(localized: "需要安装后台助手才能恢复上次的模式。"))
        case .unreachable, .checking, .installing:
            break
        }
    }

    /// Called when the Fan Control module is turned off. While Halcyon controls the fans it first
    /// hands them back to System Auto as a user request; when that is not confirmed (the status is
    /// neither `.automatic` nor `.fallback`) it returns the reason and the module should stay on.
    /// Otherwise it does not contact the helper: it gives up the launch resume and remembers System
    /// Auto, so turning the module on again never resumes an old manual mode.
    package func prepareForModuleOff(presets: [FixedRPMPreset]) async -> String? {
        if status.isHalcyonControlling {
            await select(.automatic, presets: presets)
            switch status {
            case .automatic, .fallback: break
            default: return message ?? status.detail(presets: presets, curves: curves)
            }
        }
        resumed = true
        if mode != .automatic { remember(.automatic) }
        return nil
    }

    // MARK: Calibration

    /// Why a fan-curve calibration cannot start now, or nil. Pro access is checked only when one
    /// starts, since checking may start the trial.
    package var calibrationRefusal: String? {
        if case .unsupported(let reason) = controlSupport { return HelperReason.localized(reason) }
        let fans = snapshot?.fanList ?? []
        guard !fans.isEmpty else { return String(localized: "读不到风扇，无法校准。") }
        guard FanTargetMath.targets(fraction: 0, for: fans) != nil else {
            return String(localized: "当前读不到风扇转速范围，暂时无法校准。")
        }
        switch helper {
        case .ready: break
        case .notInstalled, .outdated: return String(localized: "需要安装或更新后台助手才能校准。")
        case .unreachable: return Self.unreachableMessage
        case .checking, .installing: return String(localized: "正在检查后台助手…")
        }
        if isQuitting { return String(localized: "清晏正在退出。") }
        if isCalibrating { return String(localized: "校准已在进行。") }
        if isBusy { return String(localized: "正在切换风扇模式，请稍候。") }
        return nil
    }

    /// Starts a calibration and remembers the mode in use, to hand back to when it ends. Changes
    /// no fan by itself. Returns why it cannot start, or nil once it has.
    package func beginCalibration() -> String? {
        if let refusal = calibrationRefusal ?? controlAllowed() { return refusal }
        calibrationOrigin = mode
        calibrationTargets = nil
        isCalibrating = true
        return nil
    }

    /// Holds every fan at `fraction` (0…1) of its range through the fixed-target path, without
    /// changing the saved mode. True when the helper confirmed the targets.
    @discardableResult
    package func applyCalibration(fraction: Double, presets: [FixedRPMPreset]) async -> Bool {
        guard isCalibrating, fraction.isFinite, (0...1).contains(fraction),
            let targets = FanTargetMath.targets(fraction: fraction, for: snapshot?.fanList ?? [])
        else { return false }
        calibrationTargets = targets
        await select(.custom(targets), presets: presets, origin: .calibration)
        return calibrationInEffect
    }

    /// True while the helper holds, or is settling on, the calibration's latest targets.
    package var calibrationInEffect: Bool {
        guard isCalibrating, let calibrationTargets else { return false }
        switch status {
        case .applying(.custom(let targets)), .controlling(.custom(let targets), _):
            return targets == calibrationTargets
        default:
            return false
        }
    }

    /// Ends a calibration and hands the fans back to the mode in use before it, or to System Auto
    /// when that mode cannot be restored. Does nothing once the user has selected a mode, the
    /// helper was removed or Halcyon is quitting, which hand the fans back themselves.
    package func endCalibration(presets: [FixedRPMPreset]) async {
        guard isCalibrating else { return }
        let origin = calibrationOrigin ?? .automatic
        clearCalibration()
        let token = manualSelectionToken
        if isBusy && automationSelectionInFlight {
            // A calibration step is still awaiting the helper; restore right after it.
            await withCheckedContinuation { manualSelectionWaiters.append($0) }
        }
        guard token == manualSelectionToken, !isQuitting else { return }
        await select(origin, presets: presets, origin: .automation)
        guard token == manualSelectionToken, origin != .automatic else { return }
        let restored = mode == origin && status.isHalcyonControlling
        if !restored { await select(.automatic, presets: presets, origin: .automation) }
    }

    private func clearCalibration() {
        guard isCalibrating || calibrationOrigin != nil || calibrationTargets != nil else { return }
        isCalibrating = false
        calibrationOrigin = nil
        calibrationTargets = nil
    }

    // MARK: Curves

    /// Saves a new or edited curve. False when its name is empty or taken, its points are invalid,
    /// or the saved curves could not be read or written. Edits to the active curve take effect from
    /// the next sample, within the governor's limits.
    @discardableResult
    package func saveCurve(_ curve: FanCurve) -> Bool {
        guard let updated = FanCurveEditing.saving(curve, in: curves) else { return false }
        return writeCurves(updated)
    }

    /// Deletes a curve, first handing the fans back to the system when it is the current mode.
    /// False when the curve stays, e.g. because another action was in progress or storage refused.
    @discardableResult
    package func deleteCurve(id: UUID, presets: [FixedRPMPreset]) async -> Bool {
        if mode.curveID == id { await select(.automatic, presets: presets) }
        guard mode.curveID != id, curves.contains(where: { $0.id == id }) else { return false }
        return writeCurves(curves.filter { $0.id != id })
    }

    package func loadCurves() {
        do {
            curves = try curveStore.load()
            curveReadFailed = false
            curveWriteFailed = false
        } catch {
            curveReadFailed = true
        }
    }

    // MARK: Quit

    /// Hands the fans back before quitting; the task's value is the failure, if any. The saved mode
    /// stays, so the next launch resumes it. Nil while a quit is already in progress.
    package func restoreForQuit() -> Task<String?, Never>? {
        guard !isQuitting else { return nil }
        isQuitting = true
        let calibrationMayOwnFans = calibrationTargets != nil
        clearCalibration()
        revision &+= 1
        guard calibrationMayOwnFans || (helper == .ready && status.isHalcyonControlling) else {
            return Task<String?, Never> { nil }
        }
        return Task<String?, Never> {
            do {
                let reply = try await sendControl(.automatic)
                absorb(reply)
                switch reply.state {
                case .automatic, .fallback, .unsupported: return nil
                case .failed(let reason): return HelperReason.localized(reason)
                case .applying, .holding: return String(localized: "后台助手仍在控制风扇。")
                }
            } catch {
                markUnreachable()
                return error.localizedDescription
            }
        }
    }

    package func keepOpenAfterFailedQuit() {
        isQuitting = false
    }

    // MARK: Private

    private func change(
        to requested: FanMode, presets: [FixedRPMPreset], origin: SelectionOrigin
    ) async {
        guard !isQuitting else { return }
        revision &+= 1
        guard requested != .automatic else {
            message = nil
            if helper == .ready {
                guard await send(.automatic, for: .automatic, persist: origin == .manual) else {
                    return
                }
            } else if helper == .notInstalled {
                remember(.automatic, persist: origin == .manual)
                status = .automatic
            } else {
                // A disconnected or outdated helper may still own the fans. Do not claim a
                // successful hand-back or replace the saved mode without confirmation.
                message = Self.unreachableMessage
                return
            }
            lastFixedTargets = nil
            clearCurveInput()
            return
        }
        if case .unsupported(let reason) = controlSupport {
            message = HelperReason.localized(reason)
            return
        }
        if let refusal = controlAllowed() {
            message = refusal
            return
        }
        let fans = snapshot?.fanList ?? []
        let targets: [Int: Int]?
        var followed: FanCurveInput?
        if let id = requested.curveID {
            guard let curve = curves.first(where: { $0.id == id }) else {
                message = String(localized: "找不到这条曲线。")
                return
            }
            // Re-applying the curve in control keeps its smoothing; otherwise it starts from the
            // raw reading.
            guard curve.reading(in: snapshot) != nil, let celsius = outputCelsius(for: curve) else {
                message = Self.curveSensorUnreadableMessage
                return
            }
            followed = FanCurveInput(curveID: id, sensorID: curve.sensorID, celsius: celsius)
            targets = curve.targets(at: celsius, for: fans)
        } else {
            targets = requested.targets(for: fans, presets: presets)
        }
        guard let targets else {
            message = String(localized: "当前读不到风扇转速范围，暂时无法切换。")
            return
        }
        if helper == .checking { await checkHelper() }
        switch helper {
        case .notInstalled, .outdated, .unreachable:
            if origin == .manual {
                installRequest = InstallRequest(mode: requested)
            } else {
                message = Self.unreachableMessage
            }
        case .ready:
            guard await send(.fixed(targets), for: requested, persist: origin == .manual) else {
                return
            }
            if let followed {
                governor = FanCurveGovernor(applied: targets, celsius: followed.celsius, at: now())
                curveInput = followed
            } else {
                clearCurveInput()
            }
        case .checking, .installing:
            break
        }
    }

    /// Moves the fans along the active curve, from its smoothed reading, when the governor says
    /// this sample warrants it. Curve updates never change the saved mode.
    private func followCurve(_ id: UUID) async {
        guard let curve = curves.first(where: { $0.id == id }) else { return }
        let fans = snapshot?.fanList ?? []
        let decision = governor.decide(celsius: curve.reading(in: snapshot), at: now()) {
            curve.targets(at: $0, for: fans)
        }
        let input = governor.smoothed.map {
            FanCurveInput(curveID: id, sensorID: curve.sensorID, celsius: $0)
        }
        if curveInput != input { curveInput = input }
        switch decision {
        case .hold:
            break
        case .send(let targets):
            guard let celsius = governor.smoothed else { return }
            revision &+= 1
            let sent = revision
            do {
                let reply = try await sendControl(.fixed(targets))
                guard sent == revision else { return }
                message = reply.error.map { HelperReason.localized($0) }
                absorb(reply)
                guard reply.error == nil else { return }
                lastFixedTargets = targets
                governor.didApply(targets, celsius: celsius, at: now())
                fixedGeneration = await client?.connectionGeneration()
            } catch {
                if sent == revision { markUnreachable() }
            }
        case .release:
            revision &+= 1
            let sent = revision
            governor = FanCurveGovernor()
            clearCurveInput()
            guard await send(.automatic, for: .automatic, persist: false), sent == revision else {
                return
            }
            lastFixedTargets = nil
            message = Self.curveSensorLostMessage
        }
    }

    /// Sends a control request. Success adopts `requested` as the mode; an error reply keeps the
    /// current mode and shows the helper's reason. True when the helper accepted the request.
    @discardableResult
    private func send(_ request: HelperRequest, for requested: FanMode, persist: Bool) async -> Bool
    {
        let reply: HelperReply
        do {
            reply = try await sendControl(request)
        } catch {
            markUnreachable()
            message = error.localizedDescription
            return false
        }
        if let error = reply.error {
            message = HelperReason.localized(error)
            absorb(reply)
            return false
        }
        guard reply.protocolVersion == FanHelper.protocolVersion else {
            absorb(reply)
            message = String(localized: "后台助手需要更新。")
            return false
        }
        switch (request, reply.state) {
        case (.automatic, .automatic):
            break
        case (.fixed(let expected), .applying(let actual)),
            (.fixed(let expected), .holding(let actual)):
            guard expected == actual else {
                absorb(reply)
                message = String(localized: "后台助手返回的目标转速与请求不一致。")
                return false
            }
        default:
            absorb(reply)
            switch reply.state {
            case .fallback(let reason), .failed(let reason), .unsupported(let reason):
                message = HelperReason.localized(reason)
            case .automatic, .applying, .holding:
                message = String(localized: "后台助手未确认所请求的风扇模式。")
            }
            return false
        }
        // Rule-driven transitions and curve safety releases must never overwrite the user's
        // last manually selected mode; only the effective mode changes.
        remember(requested, persist: persist)
        message = nil
        absorb(reply)
        if case .fixed(let targets) = request {
            lastFixedTargets = targets
            fixedGeneration = await client?.connectionGeneration()
        }
        return true
    }

    /// Every request that changes control goes through here, in order; status reads do not.
    private func sendControl(_ request: HelperRequest) async throws -> HelperReply {
        let previous = controlQueue
        guard let client else { throw HelperUnavailableError() }
        let sending = Task { () async throws -> HelperReply in
            _ = await previous?.value
            return try await client.send(request)
        }
        controlQueue = Task { _ = try? await sending.value }
        return try await sending.value
    }

    private func absorb(_ reply: HelperReply) {
        let newStatus = Self.status(for: reply, mode: mode)
        if status != newStatus { status = newStatus }
        if reply.protocolVersion != FanHelper.protocolVersion { helper = .outdated }
    }

    private func markUnreachable() {
        helper = .unreachable
        status = .unavailable(Self.unreachableMessage)
        lastRecheck = now()
        clearCurveInput()
    }

    /// Publishes only a real change; every assignment to a published property redraws the views.
    private func clearCurveInput() {
        if curveInput != nil { curveInput = nil }
    }

    /// A sample without a fan inventory keeps the last answer.
    private func updateControlSupport() {
        guard let snapshot else { return }
        let fanCount: Int
        switch snapshot.fans {
        case .available(let fans): fanCount = fans.count
        case .fanless: fanCount = 0
        case .unsupported, .unavailable, .notSampled: return
        }
        let support = FanController.controlSupport(
            model: snapshot.model, fanCount: fanCount,
            isAppleSilicon: FanController.isNativeAppleSilicon)
        if support != controlSupport { controlSupport = support }
    }

    private func remember(_ mode: FanMode, persist: Bool = true) {
        self.mode = mode
        guard persist, let data = try? JSONEncoder().encode(mode) else { return }
        defaults.set(data, forKey: SettingsKey.lastMode)
        if mode != .automatic { defaults.set(data, forKey: SettingsKey.lastNonAutomaticMode) }
    }

    private func writeCurves(_ updated: [FanCurve]) -> Bool {
        guard !curveReadFailed else { return false }
        do {
            try curveStore.write(updated)
            curves = updated
            curveWriteFailed = false
            return true
        } catch SavedListError.unreadable {
            curveReadFailed = true
            return false
        } catch {
            curveWriteFailed = true
            return false
        }
    }
}

/// Translates known helper wire messages at the presentation boundary. Unknown details are kept
/// verbatim; the daemon and the app must continue to exchange the original protocol strings.
package enum HelperReason {
    private static let patterns: [NSRegularExpression] = [
        #"^风扇索引 (-?[0-9]+) 无效，此 Mac 报告了 ([0-9]+) 台风扇。$"#,  // localization-ignore: helper wire pattern
        #"^风扇 ([0-9]+) 读不到模式键（(.+)），无法控制。$"#,  // localization-ignore: helper wire pattern
        #"^风扇 ([0-9]+) 的目标 ([0-9]+) RPM 不在 ([0-9]+)–([0-9]+) RPM 范围内。$"#,  // localization-ignore: helper wire pattern
        #"^系统热压力偏高（(.+)），现在只能设定接近最高的转速。$"#,  // localization-ignore: helper wire pattern
        #"^风扇 ([0-9]+) 的模式为未知值（([^=（）]+)=([0-9]+)），未覆盖该模式(。?)$"#,  // localization-ignore: helper wire pattern
        #"^风扇 ([0-9]+) 未能交回系统自动$"#,  // localization-ignore: helper wire pattern
        #"^风扇 ([0-9]+) 未能进入手动模式$"#,  // localization-ignore: helper wire pattern
        #"^系统热压力升高（(.+)），已交回系统自动$"#,  // localization-ignore: helper wire pattern
        #"^芯片温度持续达到 ([0-9]+) °C，已交回系统自动$"#,  // localization-ignore: helper wire pattern
        #"^未能重新设定风扇转速（(.+)），已交回系统自动$"#,  // localization-ignore: helper wire pattern
        #"^风扇 ([0-9]+) 未能在 ([0-9]+) 秒内达到 ([0-9]+) RPM（实测 ([0-9]+)）$"#,  // localization-ignore: helper wire pattern
        #"^风扇 ([0-9]+) 转速异常（实测 ([0-9]+) RPM）$"#,  // localization-ignore: helper wire pattern
        #"^风扇 ([0-9]+) 仍为手动模式（([^=（）]+)=([0-9]+)）$"#,  // localization-ignore: helper wire pattern
        #"^风扇 ([0-9]+) 没有可信的硬件转速范围（([^/（）]+)/([^（）]+)）。$"#,  // localization-ignore: helper wire pattern
        #"^风扇 ([0-9]+) 未处于预期的(自动|手动)模式（([^=（）]+)=([0-9]+)）。$"#,  // localization-ignore: helper wire pattern
        #"^(.+) 未返回可信的转速读数。$"#,  // localization-ignore: helper wire pattern
        #"^(.+) 的类型、长度或属性不符合已知控制协议。$"#,  // localization-ignore: helper wire pattern
        #"^无法读取 (.+)：(.+)$"#,  // localization-ignore: helper wire pattern
        #"^无法写入 (.+)：(.+)$"#,  // localization-ignore: helper wire pattern
        #"^此 Mac 报告了 ([0-9]+) 台风扇，超出已知的机型，暂不支持风扇控制。$"#,  // localization-ignore: helper wire pattern
    ].map { try! NSRegularExpression(pattern: $0) }

    package static func localized(
        _ reason: String, bundle: Bundle = .main, fallbackCauseOnly: Bool = false
    ) -> String {
        switch reason {
        case "风扇控制不可用。": return String(localized: "风扇控制不可用。", bundle: bundle)  // localization-ignore: helper wire match
        case "后台助手无法识别这个请求。": return String(localized: "后台助手无法识别这个请求。", bundle: bundle)  // localization-ignore: helper wire match
        case "此前未能确认风扇已交回系统自动控制，重启 Mac 前不再接管风扇。":  // localization-ignore: helper wire match
            return String(localized: "此前未能确认风扇已交回系统自动控制，重启 Mac 前不再接管风扇。", bundle: bundle)
        case "没有指定要控制的风扇。": return String(localized: "没有指定要控制的风扇。", bundle: bundle)  // localization-ignore: helper wire match
        case "无法读取风扇状态": return String(localized: "无法读取风扇状态", bundle: bundle)  // localization-ignore: helper wire match
        case "风扇模式被系统或其他风扇软件改动，已交回系统自动":  // localization-ignore: helper wire match
            if fallbackCauseOnly {
                return String(localized: "风扇模式被 macOS 或其他风扇应用改动。", bundle: bundle)
            }
            return String(localized: "风扇模式被系统或其他风扇软件改动，已交回系统自动", bundle: bundle)
        case "风扇控制只支持 Apple 芯片的 Mac，监测功能不受影响。":  // localization-ignore: helper wire match
            return String(localized: "风扇控制只支持 Apple 芯片的 Mac，监测功能不受影响。", bundle: bundle)
        case "此 Mac 没有风扇，监测功能不受影响。":  // localization-ignore: helper wire match
            return String(localized: "此 Mac 没有风扇，监测功能不受影响。", bundle: bundle)
        default: break
        }
        let failedPrefix = "未能确认风扇已交回系统自动控制："  // localization-ignore: helper wire prefix
        if reason.hasPrefix(failedPrefix) {
            let problems = reason.dropFirst(failedPrefix.count).components(separatedBy: "；")  // localization-ignore: helper wire separator
                .map { localized($0, bundle: bundle) }.joined(
                    separator: String(localized: "；", bundle: bundle))
            return String(localized: "未能确认风扇已交回系统自动控制：\(problems)", bundle: bundle)
        }
        let wakePrefix = "唤醒后未能恢复："  // localization-ignore: helper wire prefix
        if reason.hasPrefix(wakePrefix) {
            let detail = localized(String(reason.dropFirst(wakePrefix.count)), bundle: bundle)
            return String(localized: "唤醒后未能恢复：\(detail)", bundle: bundle)
        }
        let range = NSRange(reason.startIndex..., in: reason)
        for (index, pattern) in patterns.enumerated() {
            guard let match = pattern.firstMatch(in: reason, range: range) else { continue }
            let values = (1..<match.numberOfRanges).map { group -> String in
                guard let range = Range(match.range(at: group), in: reason) else { return "" }
                return String(reason[range])
            }
            switch index {
            case 0:
                return String(
                    localized: "风扇索引 \(values[0]) 无效，此 Mac 报告了 \(values[1]) 台风扇。", bundle: bundle)
            case 1:
                return String(
                    localized: "风扇 \(values[0]) 读不到模式键（\(values[1])），无法控制。", bundle: bundle)
            case 2:
                return String(
                    localized:
                        "风扇 \(values[0]) 的目标 \(values[1]) RPM 不在 \(values[2])–\(values[3]) RPM 范围内。",
                    bundle: bundle)
            case 3:
                return String(
                    localized: "系统热压力偏高（\(pressure(values[0], bundle: bundle))），现在只能设定接近最高的转速。",
                    bundle: bundle)
            case 4:
                if values[3].isEmpty {
                    return String(
                        localized: "风扇 \(values[0]) 的模式为未知值（\(values[1])=\(values[2])），未覆盖该模式",
                        bundle: bundle)
                }
                return String(
                    localized: "风扇 \(values[0]) 的模式为未知值（\(values[1])=\(values[2])），未覆盖该模式。",
                    bundle: bundle)
            case 5: return String(localized: "风扇 \(values[0]) 未能交回系统自动", bundle: bundle)
            case 6: return String(localized: "风扇 \(values[0]) 未能进入手动模式", bundle: bundle)
            case 7:
                let localizedPressure = pressure(values[0], bundle: bundle)
                if fallbackCauseOnly {
                    return String(localized: "系统热压力升高（\(localizedPressure)）。", bundle: bundle)
                }
                return String(localized: "系统热压力升高（\(localizedPressure)），已交回系统自动", bundle: bundle)
            case 8:
                if fallbackCauseOnly {
                    return String(localized: "芯片温度持续达到 \(values[0]) °C。", bundle: bundle)
                }
                return String(localized: "芯片温度持续达到 \(values[0]) °C，已交回系统自动", bundle: bundle)
            case 9:
                let localizedReason = localized(values[0], bundle: bundle)
                if fallbackCauseOnly {
                    return String(localized: "未能重新设定风扇转速（\(localizedReason)）。", bundle: bundle)
                }
                return String(localized: "未能重新设定风扇转速（\(localizedReason)），已交回系统自动", bundle: bundle)
            case 10:
                return String(
                    localized:
                        "风扇 \(values[0]) 未能在 \(values[1]) 秒内达到 \(values[2]) RPM（实测 \(values[3])）",
                    bundle: bundle)
            case 11:
                return String(
                    localized: "风扇 \(values[0]) 转速异常（实测 \(values[1]) RPM）", bundle: bundle)
            case 12:
                return String(
                    localized: "风扇 \(values[0]) 仍为手动模式（\(values[1])=\(values[2])）", bundle: bundle)
            case 13:
                return String(
                    localized: "风扇 \(values[0]) 没有可信的硬件转速范围（\(values[1])/\(values[2])）。",
                    bundle: bundle)
            case 14:
                if values[1] == "自动" {  // localization-ignore: helper wire match
                    return String(
                        localized: "风扇 \(values[0]) 未处于预期的自动模式（\(values[2])=\(values[3])）。",
                        bundle: bundle)
                }
                return String(
                    localized: "风扇 \(values[0]) 未处于预期的手动模式（\(values[2])=\(values[3])）。",
                    bundle: bundle)
            case 15: return String(localized: "\(values[0]) 未返回可信的转速读数。", bundle: bundle)
            case 16: return String(localized: "\(values[0]) 的类型、长度或属性不符合已知控制协议。", bundle: bundle)
            case 17:
                return String(
                    localized: "无法读取 \(values[0])：\(localized(values[1], bundle: bundle))",
                    bundle: bundle)
            case 18:
                return String(
                    localized: "无法写入 \(values[0])：\(localized(values[1], bundle: bundle))",
                    bundle: bundle)
            case 19:
                return String(
                    localized: "此 Mac 报告了 \(values[0]) 台风扇，超出已知的机型，暂不支持风扇控制。", bundle: bundle)
            default: break
            }
        }
        return reason
    }

    private static func pressure(_ value: String, bundle: Bundle) -> String {
        switch value {
        case "正常": return String(localized: "正常", bundle: bundle)  // localization-ignore: helper wire match
        case "轻度": return String(localized: "轻度", bundle: bundle)  // localization-ignore: helper wire match
        case "严重": return String(localized: "严重", bundle: bundle)  // localization-ignore: helper wire match
        case "危急": return String(localized: "危急", bundle: bundle)  // localization-ignore: helper wire match
        case "未知": return String(localized: "未知", bundle: bundle)  // localization-ignore: helper wire match
        default: return value
        }
    }
}

extension HelperControlState {
    /// The helper is holding, or settling on, targets Halcyon sent.
    fileprivate var isHeld: Bool {
        switch self {
        case .applying, .holding: true
        case .automatic, .fallback, .failed, .unsupported: false
        }
    }
}
