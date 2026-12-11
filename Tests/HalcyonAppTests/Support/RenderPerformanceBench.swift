import HalcyonTestSupport
import AppKit
import Darwin
import Foundation
import HalcyonPlatform
import HalcyonUI
import SwiftUI
import Testing

@testable import HalcyonApp
@testable import HalcyonCore

/// Opt-in CPU benchmark for the visible SwiftUI surfaces. The windows never become key, never
/// accept mouse input, sit at the normal window level, and only open on a secondary display so
/// they never cover the user's main screen; with a single display the benchmark refuses to run.
@Suite(.serialized)
struct RenderPerformanceBench {
    @Test(.enabled(if: ProcessInfo.processInfo.environment["HALCYON_RENDER_BENCH"] == "1"))
    @MainActor
    func measuresVisibleSurfacesAtOneHertz() throws {
        _ = NSApplication.shared
        for surface in Surface.allCases {
            let fixture = try RenderBenchFixture()
            defer { withExtendedLifetime(fixture) {} }
            let window = try makeWindow(for: surface, fixture: fixture)
            let openedAt = ProcessInfo.processInfo.systemUptime
            defer {
                window.orderOut(nil)
                window.close()
            }
            window.orderFrontRegardless()
            window.contentView?.layoutSubtreeIfNeeded()
            RunLoop.main.run(until: Date().addingTimeInterval(0.25))
            window.contentView?.layoutSubtreeIfNeeded()

            let screenVisible = NSScreen.screens.contains { screen in
                window.frame.intersects(screen.visibleFrame)
            }
            try #require(window.isVisible)
            try #require(screenVisible)
            try #require(!window.isKeyWindow)

            driveSamples(for: 5, fixture: fixture)
            let result = try measure(surface: surface, fixture: fixture)
            let visibleSeconds = ProcessInfo.processInfo.systemUptime - openedAt
            window.orderOut(nil)
            window.close()
            emit(result)
            FileHandle.standardOutput.write(
                Data("[RenderPerformanceBench] \(surface.rawValue) window visible for \(String(format: "%.2f", visibleSeconds)) s; key=\(window.isKeyWindow)\n".utf8))
        }
    }

    private enum Surface: String, CaseIterable {
        case overview
        case menuBarPanel = "menuBarPanel"
    }

    private struct BenchResult: Encodable {
        let surface: String
        let cpuPercent: Double
        let mainThreadPercent: Double
        let seconds: Int
    }

    @MainActor
    private func measure(surface: Surface, fixture: RenderBenchFixture) throws -> BenchResult {
        let duration: TimeInterval = 30
        let startedAt = ProcessInfo.processInfo.systemUptime
        let processStarted = try processCPUSeconds()
        let mainThreadStarted = try threadCPUSeconds()
        var nextSampleAt = startedAt
        var tick = 0

        while true {
            let now = ProcessInfo.processInfo.systemUptime
            if now >= startedAt + duration { break }
            if now >= nextSampleAt {
                tick += 1
                fixture.pushSample(at: fixture.initialDate.addingTimeInterval(Double(5 + tick)))
                nextSampleAt += 1
            }
            let remaining = min(startedAt + duration, nextSampleAt) - ProcessInfo.processInfo.systemUptime
            if remaining > 0 {
                RunLoop.main.run(until: Date().addingTimeInterval(remaining))
            }
        }

        let elapsed = ProcessInfo.processInfo.systemUptime - startedAt
        let processCPU = try processCPUSeconds() - processStarted
        let mainThreadCPU = try threadCPUSeconds() - mainThreadStarted
        return BenchResult(
            surface: surface.rawValue,
            cpuPercent: processCPU / elapsed * 100,
            mainThreadPercent: mainThreadCPU / elapsed * 100,
            seconds: Int(duration))
    }

    @MainActor
    private func driveSamples(for duration: TimeInterval, fixture: RenderBenchFixture) {
        let startedAt = ProcessInfo.processInfo.systemUptime
        var nextSampleAt = startedAt
        var tick = 0
        while true {
            let now = ProcessInfo.processInfo.systemUptime
            if now >= startedAt + duration { break }
            if now >= nextSampleAt {
                tick += 1
                fixture.pushSample(at: fixture.initialDate.addingTimeInterval(Double(tick)))
                nextSampleAt += 1
            }
            let remaining = min(startedAt + duration, nextSampleAt) - ProcessInfo.processInfo.systemUptime
            if remaining > 0 {
                RunLoop.main.run(until: Date().addingTimeInterval(remaining))
            }
        }
    }

    @MainActor
    private func makeWindow(for surface: Surface, fixture: RenderBenchFixture) throws
        -> RenderBenchWindow
    {
        let host: NSHostingView<AnyView>
        let size: NSSize
        let style: NSWindow.StyleMask
        switch surface {
        case .overview:
            size = NSSize(width: 1180, height: 760)
            style = [.titled, .closable, .miniaturizable, .resizable, .fullSizeContentView]
            let root = fixture.hostedDashboard()
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
                .background(DesignTokens.Colors.canvas)
                .frame(width: size.width, height: size.height, alignment: .topLeading)
            host = NSHostingView(rootView: AnyView(root))
        case .menuBarPanel:
            style = [.borderless]
            let root = fixture.hostedMenuBarPanel()
            host = NSHostingView(rootView: AnyView(root))
            host.layoutSubtreeIfNeeded()
            size = host.fittingSize
        }
        host.wantsLayer = true
        host.layoutSubtreeIfNeeded()
        let window = RenderBenchWindow(
            contentRect: NSRect(origin: .zero, size: size), styleMask: style,
            backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        window.ignoresMouseEvents = true
        window.level = .normal
        window.contentView = host
        window.setContentSize(size)
        host.frame = NSRect(origin: .zero, size: size)
        // A window that is off every screen is occluded and stops rendering, so the benchmark needs
        // a real display; it never uses the main one (the menu bar screen).
        guard let screen = NSScreen.screens.dropFirst().last else {
            throw RenderBenchError.noSecondaryScreen
        }
        window.setFrameOrigin(NSPoint(
            x: screen.visibleFrame.minX + 12,
            y: screen.visibleFrame.minY + 12))
        return window
    }

    private func emit(_ result: BenchResult) {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys]
        guard let data = try? encoder.encode(result),
            let line = String(data: data, encoding: .utf8)
        else { return }
        FileHandle.standardOutput.write(Data((line + "\n").utf8))
        guard let outputPath = ProcessInfo.processInfo.environment["HALCYON_RENDER_BENCH_OUT"],
            !outputPath.isEmpty
        else { return }
        let url = URL(fileURLWithPath: outputPath)
        do {
            try FileManager.default.createDirectory(
                at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
            if !FileManager.default.fileExists(atPath: url.path) {
                FileManager.default.createFile(atPath: url.path, contents: nil)
            }
            let file = try FileHandle(forWritingTo: url)
            try file.seekToEnd()
            try file.write(contentsOf: data + Data([0x0A]))
            try file.close()
        } catch {
            FileHandle.standardError.write(
                Data("[RenderPerformanceBench] could not write output: \(error)\n".utf8))
        }
    }

    private func processCPUSeconds() throws -> Double {
        var usage = rusage()
        guard getrusage(RUSAGE_SELF, &usage) == 0 else {
            throw RenderBenchError.cpuClockReadFailed
        }
        return timevalSeconds(usage.ru_utime) + timevalSeconds(usage.ru_stime)
    }

    private func threadCPUSeconds() throws -> Double {
        var time = timespec()
        guard clock_gettime(CLOCK_THREAD_CPUTIME_ID, &time) == 0 else {
            throw RenderBenchError.cpuClockReadFailed
        }
        return Double(time.tv_sec) + Double(time.tv_nsec) / 1_000_000_000
    }

    private func timevalSeconds(_ value: timeval) -> Double {
        Double(value.tv_sec) + Double(value.tv_usec) / 1_000_000
    }
}

@MainActor
private final class RenderBenchFixture {
    let defaults: UserDefaults
    let model: AppModel
    let state: PanelState
    let draft = FanControlDraft()
    let preferences: SensorPreferences
    let themeManager: ThemeManager
    let initialDate: Date

    private let isolatedDefaults: IsolatedDefaults
    private let battery: BatteryReadings?
    private var walk = RenderBenchWalk(seed: 0x5EED_2026)
    private var index = 450

    init() throws {
        let isolatedDefaults = IsolatedDefaults(prefix: "halcyon.render-bench")
        self.isolatedDefaults = isolatedDefaults
        let defaults = isolatedDefaults.defaults
        self.defaults = defaults
        defaults.set(true, forKey: "halcyon.onboarding.completed.v1")
        defaults.set(SamplingInterval.oneSecond.rawValue, forKey: SettingsKey.samplingInterval)
        let settings = AppSettings(defaults: defaults)
        model = AppModel(settings: settings)
        model.applyModules(Set(AppModule.allCases))
        model.selection = .overview
        model.mainWindowIsOpen = true
        model.mainWindowVisible = true
        model.popoverVisible = true
        state = PanelState(client: nil, installer: nil, defaults: defaults)
        preferences = SensorPreferences(defaults: defaults)
        themeManager = ThemeManager(defaults: defaults, applyAppearance: { _ in })
        battery = BatteryReadings.parse([
            "CurrentCapacity": 82, "MaxCapacity": 100, "IsCharging": true,
            "ExternalConnected": true, "CycleCount": 128, "DesignCapacity": 6000,
            "AppleRawMaxCapacity": 5700, "Voltage": 12000, "Amperage": 1000,
        ])
        initialDate = Date()
        for sampleIndex in 0..<451 {
            let sample = Self.snapshot(
                at: initialDate.addingTimeInterval(Double(sampleIndex - 450) * 2),
                index: sampleIndex, battery: battery, walk: .zero)
            model.record(sample)
            state.snapshot = sample
        }
    }

    func pushSample(at date: Date) {
        index += 1
        let offsets = walk.advance()
        let sample = Self.snapshot(at: date, index: index, battery: battery, walk: offsets)
        model.record(sample)
        state.snapshot = sample
    }

    func hostedDashboard() -> some View {
        DashboardView()
            .font(DesignTokens.TypeSize.bodyFont)
            .environmentObject(state)
            .environmentObject(model)
            .environmentObject(draft)
            .environmentObject(preferences)
            .environment(\.halcyonTheme, themeManager.descriptor)
            .environment(\.appActions, AppActions())
            .environment(\.surfaceIsActive, true)
            .environment(\.readingInterval, SamplingInterval.oneSecond.seconds)
            .defaultAppStorage(defaults)
    }

    func hostedMenuBarPanel() -> some View {
        MenuBarPanel()
            .font(DesignTokens.TypeSize.bodyFont)
            .environmentObject(state)
            .environmentObject(model)
            .environmentObject(draft)
            .environmentObject(preferences)
            .environmentObject(themeManager)
            .environmentObject(
                ExtensionsModel(
                    defaults: defaults,
                    paths: ExtensionPaths(
                        supportDirectory: FileManager.default.temporaryDirectory
                            .appendingPathComponent(
                                "HalcyonRenderBenchExtensions-\(UUID().uuidString)",
                                isDirectory: true))))
            .environment(\.halcyonTheme, themeManager.descriptor)
            .environment(\.appActions, AppActions())
            .environment(\.surfaceIsActive, true)
            .environment(\.readingInterval, SamplingInterval.oneSecond.seconds)
            .defaultAppStorage(defaults)
    }

    private static func snapshot(
        at date: Date, index: Int, battery: BatteryReadings?, walk: RenderBenchOffsets
    ) -> HardwareSnapshot {
        var system = SystemMetrics()
        let wave = sin(Double(index) / 60) * 0.8 + sin(Double(index) / 7) * 0.2
        let cores = (0..<10).map {
            min(1, max(0, 0.15 + Double($0) * 0.035 + wave * 0.08 + walk.cpu))
        }
        system.cpuCoreUsage = cores
        system.cpuUsage = cores.reduce(0, +) / Double(cores.count)
        system.performanceCoreCount = 8
        system.efficiencyCoreCount = 2
        system.loadAverage1 = 2.1
        system.loadAverage5 = 1.8
        system.loadAverage15 = 1.6
        system.memoryTotalBytes = 32 * 1_073_741_824
        system.memoryUsedBytes = 18 * 1_073_741_824
        system.memoryWiredBytes = 4 * 1_073_741_824
        system.memoryCompressedBytes = 2 * 1_073_741_824
        system.memoryCachedBytes = 3 * 1_073_741_824
        system.swapUsedBytes = 512 * 1_048_576
        system.swapTotalBytes = 1_073_741_824
        system.memoryPressure = .normal
        system.diskTotalBytes = 1_000_000_000_000
        system.diskAvailableBytes = 420_000_000_000
        system.diskReadBytesPerSecond = 12_000_000 + wave * 2_000_000
        system.diskWriteBytesPerSecond = 4_000_000 + wave * 1_000_000
        system.networkDownloadBytesPerSecond = 2_000_000 + wave * 500_000
        system.networkUploadBytesPerSecond = 400_000 + wave * 100_000
        system.networkInterfaceName = "en0"
        system.gpuUsagePercent = 26 + wave * 8
        let celsius = 54 + wave * 3 + walk.temperature
        return HardwareSnapshot(
            model: "MacBook Pro · Apple M3 Pro", pressure: .nominal,
            temperature: TemperatureReading(label: "PMU tdie", celsius: celsius),
            fans: .available([
                FanReading(
                    id: 0, rpm: 1800 + wave * 100 + walk.fanRPM,
                    minimumRPM: 1200, maximumRPM: 6000),
                FanReading(
                    id: 1, rpm: 1900 + wave * 100 + walk.fanRPM,
                    minimumRPM: 1200, maximumRPM: 6000),
            ]),
            sensors: (1...6).map { die in
                TemperatureSensor(
                    id: "hid:PMU tdie\(die)", name: "PMU tdie\(die)", source: "PMU tdie\(die)",
                    group: .soc, celsius: 50 + Double(die) * 1.4 + wave * 3 + walk.temperature)
            } + [
                TemperatureSensor(
                    id: "hid:NAND", name: "NAND CH0 temp", source: "NAND CH0 temp",
                    group: .storage, celsius: 39),
                TemperatureSensor(
                    id: "hid:battery", name: "gas gauge battery", source: "gas gauge battery",
                    group: .battery, celsius: 32),
                TemperatureSensor(
                    id: "hid:PMU tcal", name: "PMU tcal", source: "PMU tcal",
                    group: .other, celsius: 51),
                TemperatureSensor(
                    id: "smc:TB0T", name: "TB0T", source: "TB0T", group: .smcRaw, celsius: 31.5),
                TemperatureSensor(
                    id: "smc:Tp01", name: "Tp01", source: "Tp01", group: .smcRaw, celsius: 58.2),
            ],
            power: PowerReadings(
                systemWatts: 32 + wave * 3 + walk.watts,
                adapterInputWatts: 48, battery: battery),
            cpuUsage: system.cpuUsage, system: system, sampledAt: date)
    }
}

private struct RenderBenchOffsets {
    let temperature: Double
    let cpu: Double
    let watts: Double
    let fanRPM: Double

    static let zero = RenderBenchOffsets(temperature: 0, cpu: 0, watts: 0, fanRPM: 0)
}

private struct RenderBenchWalk {
    private var random: UInt64
    private var temperature = 0.0
    private var cpu = 0.0
    private var watts = 0.0
    private var fanRPM = 0.0

    init(seed: UInt64) { random = seed }

    mutating func advance() -> RenderBenchOffsets {
        temperature = min(2, max(-2, temperature + (nextUnit() - 0.5) * 0.3))
        cpu = min(0.04, max(-0.04, cpu + (nextUnit() - 0.5) * 0.012))
        watts = min(2, max(-2, watts + (nextUnit() - 0.5) * 0.5))
        fanRPM = min(120, max(-120, fanRPM + (nextUnit() - 0.5) * 20))
        return RenderBenchOffsets(temperature: temperature, cpu: cpu, watts: watts, fanRPM: fanRPM)
    }

    private mutating func nextUnit() -> Double {
        random = random &* 6_364_136_223_846_793_005 &+ 1_442_695_040_888_963_407
        return Double(random >> 11) / 9_007_199_254_740_992
    }
}

@MainActor
private final class RenderBenchWindow: NSWindow {
    override var canBecomeKey: Bool { false }
    override var canBecomeMain: Bool { false }
}

private enum RenderBenchError: Error {
    case defaultsUnavailable
    case noSecondaryScreen
    case cpuClockReadFailed
}
