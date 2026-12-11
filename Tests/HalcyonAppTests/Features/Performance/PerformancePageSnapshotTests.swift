import HalcyonTestSupport
import AppKit
import Foundation
@testable import HalcyonPlatform
import SwiftUI
import Testing

@testable import HalcyonApp
@testable import HalcyonCore
@testable import HalcyonUI

@Suite(.serialized)
struct PerformancePageSnapshots {
    @Test(.enabled(if: ProcessInfo.processInfo.environment["HALCYON_UI_SNAPSHOT_DIR"] != nil))
    @MainActor
    func renderPerformancePage() throws {
        let directory = URL(fileURLWithPath: try #require(
            ProcessInfo.processInfo.environment["HALCYON_UI_SNAPSHOT_DIR"]), isDirectory: true)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        let isolatedDefaults = IsolatedDefaults(prefix: "halcyon.performance-snapshot")
        defer { isolatedDefaults.remove() }
        let defaults = isolatedDefaults.defaults
        _ = NSApplication.shared

        for variant in ["complete", "unknown", "initial", "disconnected", "reordered"] {
            defaults.removeObject(forKey: PerformanceLayoutConfiguration.defaultsKey)
            defaults.removeObject(forKey: NetworkInterfaceSelection.defaultsKey)
            if variant == "disconnected" {
                defaults.set(
                    NetworkInterfaceSelection.interface("en5").storageValue,
                    forKey: NetworkInterfaceSelection.defaultsKey)
            } else if variant == "reordered" {
                let layout = PerformanceLayoutConfiguration(
                    order: [.cpu, .network, .gpu, .disk, .memory])
                defaults.set(layout.encode(), forKey: PerformanceLayoutConfiguration.defaultsKey)
            }
            let model = AppModel(settings: AppSettings(defaults: defaults))
            model.mainWindowVisible = true
            let state = PanelState(client: nil, installer: nil, defaults: defaults)
            if variant != "initial" {
                let end = Date(timeIntervalSince1970: 1_800_000_000)
                for index in 0..<180 {
                    let sample = Self.fixture(
                        at: end.addingTimeInterval(Double(index - 179) * 2), index: index,
                        unknown: variant == "unknown",
                        disconnectedNetwork: variant == "disconnected")
                    model.record(sample)
                    state.snapshot = sample
                }
            }
            for (name, appearance) in [("light", NSAppearance.Name.aqua), ("dark", .darkAqua)] {
                for width in [1180, 660, 584, 260] {
                    let size = NSSize(width: width, height: 1800)
                    let view = PerformanceView()
                        .font(DesignTokens.TypeSize.bodyFont)
                        .environmentObject(state)
                        .environmentObject(model)
                        .environment(\.chartRendersFinalSample, true)
                        .defaultAppStorage(defaults)
                        .environment(\.colorScheme, appearance == .darkAqua ? .dark : .light)
                        .frame(width: size.width, height: size.height, alignment: .topLeading)
                        .background(DesignTokens.Colors.canvas)
                    let hosting = NSHostingView(rootView: view)
                    hosting.sizingOptions = []
                    let window = NSWindow(contentRect: NSRect(origin: .zero, size: size),
                                          styleMask: [.borderless], backing: .buffered, defer: false)
                    window.appearance = NSAppearance(named: appearance)
                    window.contentView = hosting
                    window.setContentSize(size)
                    hosting.frame = NSRect(origin: .zero, size: size)
                    hosting.wantsLayer = true
                    hosting.layoutSubtreeIfNeeded()
                    RunLoop.main.run(until: Date().addingTimeInterval(0.4))
                    hosting.layoutSubtreeIfNeeded()
                    let bitmap = try #require(NSBitmapImageRep(
                        bitmapDataPlanes: nil, pixelsWide: Int(size.width * 2),
                        pixelsHigh: Int(size.height * 2), bitsPerSample: 8, samplesPerPixel: 4,
                        hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB,
                        bytesPerRow: 0, bitsPerPixel: 0))
                    bitmap.size = size
                    hosting.cacheDisplay(in: hosting.bounds, to: bitmap)
                    let data = try #require(bitmap.representation(using: .png, properties: [:]))
                    try data.write(to: directory.appendingPathComponent(
                        "performance-\(variant)-\(width)-\(name).png"))
                }
            }
        }
    }

    private static func fixture(
        at date: Date, index: Int, unknown: Bool, disconnectedNetwork: Bool = false
    ) -> HardwareSnapshot {
        var system = SystemMetrics()
        let wave = sin(Double(index) / 30) * 0.8 + sin(Double(index) / 7) * 0.2
        // Like the sampler, overall usage is the mean of the cores, so the card stays consistent.
        let cores = (0..<10).map { 0.15 + Double($0) * 0.035 + wave * 0.03 }
        system.cpuCoreUsage = cores
        system.cpuUsage = cores.reduce(0, +) / Double(cores.count)
        if !unknown {
            system.cpuPerformanceLevels = [
                CPUPerformanceLevel(index: 0, name: "Performance", logicalCPUCount: 8),
                CPUPerformanceLevel(index: 1, name: "Efficiency", logicalCPUCount: 2),
            ]
            system.loadAverage1 = 2.1
            system.loadAverage5 = 1.8
            system.loadAverage15 = 1.6
            system.swapUsedBytes = 512 * 1_048_576
            system.swapTotalBytes = 1_073_741_824
            system.memoryPressure = .normal
            system.networkDownloadBytesPerSecond = 2_000_000 + wave * 500_000
            system.networkUploadBytesPerSecond = 400_000 + wave * 100_000
            system.gpuUsagePercent = 26 + wave * 8
        }
        system.networkSelection = disconnectedNetwork ? .interface("en5") : .automatic
        system.networkPrimaryInterfaceName = "en0"
        system.networkInterfaceName = disconnectedNetwork ? "en5" : "en0"
        system.networkConnected = !disconnectedNetwork
        system.networkInterfaces = [
            NetworkInterfaceInfo(name: "en0", displayName: "Wi-Fi", kind: .wifi, isConnected: true),
            NetworkInterfaceInfo(
                name: "en5", displayName: "USB 10/100/1000 LAN", kind: .ethernet,
                isConnected: false),
            NetworkInterfaceInfo(name: "utun3", displayName: nil, kind: .vpn, isConnected: true),
            NetworkInterfaceInfo(name: "awdl0", displayName: nil, kind: .virtual, isConnected: false),
        ]
        if disconnectedNetwork {
            system.networkDownloadBytesPerSecond = nil
            system.networkUploadBytesPerSecond = nil
        }
        system.memoryTotalBytes = 32 * 1_073_741_824
        system.memoryUsedBytes = 18 * 1_073_741_824
        system.memoryWiredBytes = 4 * 1_073_741_824
        system.memoryCompressedBytes = 2 * 1_073_741_824
        system.memoryCachedBytes = 3 * 1_073_741_824
        system.diskTotalBytes = 1_000_000_000_000
        system.diskAvailableBytes = 420_000_000_000
        system.diskReadBytesPerSecond = 12_000_000 + wave * 2_000_000
        system.diskWriteBytesPerSecond = 4_000_000 + wave * 1_000_000
        return HardwareSnapshot(
            model: "MacBook Pro · Apple M3 Pro", pressure: .nominal,
            temperature: TemperatureReading(label: "PMU tdie", celsius: 54),
            fans: .available([]), sensors: [], power: PowerReadings(systemWatts: 32),
            cpuUsage: system.cpuUsage, system: system, sampledAt: date)
    }
}
