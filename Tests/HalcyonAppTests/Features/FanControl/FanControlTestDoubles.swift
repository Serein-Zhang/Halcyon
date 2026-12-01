import AppKit
import Foundation
import HalcyonPlatform
import SwiftUI
import Testing

@testable import HalcyonApp
@testable import HalcyonCore
@testable import HalcyonUI

enum FanSnapshotState: String, CaseIterable {
    case readyAuto = "ready-auto"
    case notInstalled = "not-installed"
    case outdated, unreachable, unsupported
    case controllingBoost = "controlling-boost"
    /// Controlling on a model that is not verified: the page adds the beta caution.
    case controllingBeta = "controlling-beta"
    case controllingCurve = "controlling-curve"
    case fallback, failed, installing, applying
}

@MainActor
final class FanMenuBarFixture {
    let state: PanelState
    private let model: AppModel
    private let draft: FanControlDraft
    private let defaults: UserDefaults
    private let suite: String
    private let variant: FanSnapshotState
    private let suspension: SnapshotSuspension?
    private let login = LaunchAtLoginController()
    private let alerts: TemperatureAlertController
    private let preferences: SensorPreferences
    private let automation: AutomationRulesController
    private let updater = Updater(infoDictionary: [:])
    private let access = ProAccess(
        storage: FanSnapshotLicenseStorage(), publicKey: ProAccess.publicKey,
        now: { Date(timeIntervalSince1970: 1_800_000_000) })
    private let theme: ThemeManager
    private let sweepService = UnavailableSweepService()
    private let dailyToolsService = UnavailableDailyToolsService()

    init(
        _ variant: FanSnapshotState, fanCount: Int = 2, hasSample: Bool = true,
        favorites: Bool = false, fanControlEnabled: Bool = true, curveSensorName: String? = nil
    ) async throws {
        var curve = variant == .controllingCurve
            ? FanCurve.template(name: "Quiet airflow under sustained CPU load") : nil
        if curveSensorName != nil { curve?.sensorID = "hid:PMU tdie1" }
        let mode: FanMode
        let reply: HelperControlState
        switch variant {
        case .controllingBoost, .controllingBeta:
            mode = .boost(.strong)
            reply = .holding([0: 4400, 1: 4400])
        case .controllingCurve:
            mode = .curve(try #require(curve?.id))
            let rpm = [4180, 4620, 5070, 5540]
            reply = .holding(Dictionary(uniqueKeysWithValues: rpm.prefix(fanCount).enumerated().map {
                ($0.offset, $0.element)
            }))
        case .fallback:
            mode = .boost(.strong)
            reply = .fallback("风扇模式被系统或其他风扇软件改动，已交回系统自动")
        case .failed:
            mode = .boost(.strong)
            reply = .failed("未能确认风扇已交回系统自动控制：风扇 1 未能交回系统自动")
        default:
            mode = .automatic
            reply = .automatic
        }
        let storedMode = try JSONEncoder().encode(mode)
        let suite = "halcyon.fan-menubar-snapshot.\(UUID().uuidString)"
        let defaults = try #require(UserDefaults(suiteName: suite))
        self.suite = suite
        self.defaults = defaults
        self.variant = variant
        defaults.set(storedMode, forKey: SettingsKey.lastMode)
        defaults.set(TemperatureUnit.celsius.rawValue, forKey: SettingsKey.temperatureUnit)
        defaults.set(SamplingInterval.twoSeconds.rawValue, forKey: SettingsKey.samplingInterval)
        defaults.set(favorites ? ["hid:PMU tdie1", "hid:NAND"] : [], forKey: SettingsKey.favoriteSensorIDs)

        let installStatus: HelperInstallStatus = switch variant {
        case .notInstalled, .installing: .notInstalled
        case .outdated: .outdated
        default: .installed
        }
        let suspension = variant == .installing || variant == .applying ? SnapshotSuspension() : nil
        self.suspension = suspension
        state = PanelState(
            client: SnapshotHelperClient(
                status: reply, unreachable: variant == .unreachable,
                suspension: variant == .applying ? suspension : nil),
            installer: SnapshotHelperInstaller(
                installation: installStatus, suspension: variant == .installing ? suspension : nil),
            defaults: defaults)
        draft = FanControlDraft(store: FixedRPMPresetStore(defaults: defaults))
        model = AppModel(settings: AppSettings(defaults: defaults))
        alerts = TemperatureAlertController(defaults: defaults)
        preferences = SensorPreferences(defaults: defaults)
        automation = AutomationRulesController(defaults: defaults, controlRefusal: { nil })
        theme = ThemeManager(defaults: defaults, applyAppearance: { _ in })
        if let curve {
            do {
                try #require(state.saveCurve(curve))
            } catch {
                defaults.removePersistentDomain(forName: suite)
                throw error
            }
            draft.curveDraft = curve
        }
        let allModules = Set(AppModule.allCases)
        model.applyModules(fanControlEnabled ? allModules : allModules.subtracting([.fanControl]))
        model.mainWindowVisible = true
        model.mainWindowIsOpen = true
        model.popoverVisible = true
        if hasSample {
            let end = Date(timeIntervalSince1970: 1_800_000_000)
            for index in 0..<90 {
                let sample = Self.sample(
                    fanCount: fanCount, at: end.addingTimeInterval(Double(index - 89) * 2), index: index,
                    model: variant == .controllingBeta ? "Mac15,7" : FanController.verifiedModel,
                    sensorName: curveSensorName ?? "PMU tdie1")
                model.record(sample)
                if index == 89 { state.snapshot = sample }
            }
            if variant == .unsupported {
                // Only the inventory changes: the extra fan is slower and cannot affect the readout.
                state.snapshot = Self.sample(fanCount: 5, at: end, index: 89)
            }
        }
        await state.checkHelper()
    }

    func removeDefaults() {
        defaults.removePersistentDomain(forName: suite)
    }

    func hosted<Content: View>(_ content: Content) -> some View {
        content.font(DesignTokens.TypeSize.bodyFont)
            .environmentObject(state)
            .environmentObject(model)
            .environmentObject(draft)
            .environmentObject(login)
            .environmentObject(alerts)
            .environmentObject(preferences)
            .environmentObject(automation)
            .environmentObject(updater)
            .environmentObject(access)
            .environmentObject(theme)
            .environment(\.halcyonTheme, theme.descriptor)
            .environment(\.appActions, AppActions())
            .environment(\.sweepService, sweepService)
            .environment(\.dailyToolsService, dailyToolsService)
            .environment(\.chartRendersFinalSample, true)
            .defaultAppStorage(defaults)
    }

    func captureWhileInFlight(_ capture: () throws -> Void) async throws {
        guard let suspension else {
            try capture()
            return
        }
        let task = Task {
            defer { suspension.operationFinished() }
            if variant == .installing {
                state.installRequest = InstallRequest(mode: .boost(.full))
                await state.confirmInstall(presets: [])
            } else {
                await state.select(.boost(.full), presets: [])
            }
        }
        let entered = await suspension.waitUntilEntered()
        let outcome = Result {
            try #require(entered, "\(variant.rawValue) ended before reaching the helper double")
            try #require(state.isBusy)
            if variant == .installing { try #require(state.helper == .installing) }
            try capture()
        }
        suspension.release()
        await task.value
        try outcome.get()
    }

    static func sample(
        fanCount: Int = 2, fanRPM: Double = 1995, cpu: Double = 0.32,
        at date: Date = Date(timeIntervalSince1970: 1_800_000_000), index: Int = 0,
        fanReadings: FanReadings? = nil, model: String = FanController.verifiedModel,
        sensorName: String = "PMU tdie1"
    ) -> HardwareSnapshot {
        let wave = sin(Double(index) / 13) * 0.8 + sin(Double(index) / 5) * 0.2
        var system = SystemMetrics()
        system.cpuUsage = cpu
        system.memoryTotalBytes = 32 * 1_073_741_824
        system.memoryUsedBytes = 18 * 1_073_741_824
        system.networkDownloadBytesPerSecond = 2_400_000
        system.networkUploadBytesPerSecond = 380_000
        return HardwareSnapshot(
            model: model, pressure: .nominal,
            temperature: TemperatureReading(label: "PMU tdie", celsius: 61 + wave * 3),
            fans: fanReadings ?? (
                fanCount == 0 ? .fanless : .available((0..<fanCount).map { id in
                    FanReading(
                        id: id, rpm: max(0, fanRPM - Double(id * 20) + wave * Double(80 + id * 12)),
                        minimumRPM: 1200, maximumRPM: 6000, targetRPM: 2000)
                })),
            sensors: [
                TemperatureSensor(
                    id: "hid:PMU tdie1", name: sensorName, source: "PMU tdie1", group: .soc,
                    celsius: 61 + wave * 3),
                TemperatureSensor(
                    id: "hid:NAND", name: "NAND CH0 temp", source: "NAND CH0 temp", group: .storage,
                    celsius: 39),
            ],
            power: PowerReadings(systemWatts: 32 + wave * 3, adapterInputWatts: 48),
            cpuUsage: cpu, system: system, sampledAt: date)
    }
}

private enum FanSnapshotError: Error { case unreachable, unexpectedRequest }

private struct SnapshotHelperClient: HelperControlling {
    let status: HelperControlState
    let unreachable: Bool
    let suspension: SnapshotSuspension?

    func send(_ request: HelperRequest) async throws -> HelperReply {
        switch request {
        case .status:
            if unreachable { throw FanSnapshotError.unreachable }
            return HelperReply(state: status)
        case .fixed(let targets):
            guard let suspension else { throw FanSnapshotError.unexpectedRequest }
            await suspension.enter()
            return HelperReply(state: .applying(targets))
        case .automatic:
            throw FanSnapshotError.unexpectedRequest
        }
    }

    func connectionGeneration() async -> Int { 1 }
}

private struct SnapshotHelperInstaller: HelperInstalling {
    let installation: HelperInstallStatus
    let suspension: SnapshotSuspension?

    func status() async -> HelperInstallStatus { installation }

    func install() async throws {
        guard let suspension else { throw FanSnapshotError.unexpectedRequest }
        await suspension.enter()
    }

    func uninstall() async throws { throw FanSnapshotError.unexpectedRequest }
}

/// A one-shot rendezvous, not a timing guess. If selection never reaches the helper, the task's
/// completion still wakes the test so it can report the failed precondition instead of hanging.
@MainActor
private final class SnapshotSuspension {
    private var entryWaiter: CheckedContinuation<Bool, Never>?
    private var heldOperation: CheckedContinuation<Void, Never>?
    private var finished = false

    func enter() async {
        await withCheckedContinuation { continuation in
            heldOperation = continuation
            entryWaiter?.resume(returning: true)
            entryWaiter = nil
        }
    }

    func waitUntilEntered() async -> Bool {
        if heldOperation != nil { return true }
        if finished { return false }
        return await withCheckedContinuation { entryWaiter = $0 }
    }

    func release() {
        heldOperation?.resume()
        heldOperation = nil
    }

    func operationFinished() {
        finished = true
        entryWaiter?.resume(returning: false)
        entryWaiter = nil
    }
}

private final class FanSnapshotLicenseStorage: LicenseStorage {
    private var values: [String: Data] = [:]
    func read(_ account: String) throws -> Data? { values[account] }
    func write(_ data: Data, account: String) throws { values[account] = data }
    func delete(_ account: String) throws { values.removeValue(forKey: account) }
}

enum FanMenuBarAppearance: String, CaseIterable {
    case light, dark

    @MainActor
    func render<Content: View>(_ content: Content, size: NSSize? = nil, to url: URL) throws {
        let appearance = try #require(NSAppearance(named: self == .dark ? .darkAqua : .aqua))
        let hosting = NSHostingView(
            rootView: content
                .environment(\.colorScheme, self == .dark ? .dark : .light)
                .frame(width: size?.width, height: size?.height, alignment: .topLeading)
                .background(DesignTokens.Colors.canvas))
        if size != nil { hosting.sizingOptions = [] }
        let window = NSWindow(
            contentRect: NSRect(origin: .zero, size: size ?? NSSize(width: 520, height: 500)),
            styleMask: [.borderless], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        window.appearance = appearance
        window.contentView = hosting
        defer {
            window.contentView = nil
            window.close()
        }
        let target = size ?? hosting.fittingSize
        window.setContentSize(target)
        hosting.frame = NSRect(origin: .zero, size: target)
        hosting.wantsLayer = true
        hosting.layoutSubtreeIfNeeded()
        RunLoop.main.run(until: Date().addingTimeInterval(0.1))
        hosting.layoutSubtreeIfNeeded()
        try #require(hosting.bounds.size == target)
        let bitmap = try #require(NSBitmapImageRep(
            bitmapDataPlanes: nil, pixelsWide: Int(ceil(target.width * 2)),
            pixelsHigh: Int(ceil(target.height * 2)), bitsPerSample: 8, samplesPerPixel: 4,
            hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB, bytesPerRow: 0,
            bitsPerPixel: 0))
        bitmap.size = target
        appearance.performAsCurrentDrawingAppearance {
            hosting.cacheDisplay(in: hosting.bounds, to: bitmap)
        }
        let data = try #require(bitmap.representation(using: .png, properties: [:]))
        try data.write(to: url)
    }
}

@MainActor
func fanMenuBarSnapshotDirectory() throws -> URL {
    let path = try #require(ProcessInfo.processInfo.environment["HALCYON_UI_SNAPSHOT_DIR"])
    let directory = URL(fileURLWithPath: path, isDirectory: true)
    try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
    _ = NSApplication.shared
    return directory
}
