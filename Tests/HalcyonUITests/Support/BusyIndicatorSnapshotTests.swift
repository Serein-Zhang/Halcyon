import AppKit
import SwiftUI
import Testing

@testable import HalcyonUI

/// Opt-in offscreen captures and a CPU measurement. No app launch, hardware access or
/// persistent preferences.
@Suite(.serialized)
struct BusyIndicatorSnapshots {
    @Test(.enabled(if: ProcessInfo.processInfo.environment["HALCYON_UI_SNAPSHOT_DIR"] != nil))
    @MainActor
    func gallery() throws {
        let directory = URL(fileURLWithPath: try #require(
            ProcessInfo.processInfo.environment["HALCYON_UI_SNAPSHOT_DIR"]), isDirectory: true)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        _ = NSApplication.shared
        for (name, scheme, appearance) in [
            ("light", ColorScheme.light, NSAppearance.Name.aqua),
            ("dark", ColorScheme.dark, NSAppearance.Name.darkAqua),
        ] {
            let size = NSSize(width: 420, height: 300)
            let content = Gallery()
                .frame(width: size.width, height: size.height, alignment: .topLeading)
                .background(DesignTokens.Colors.canvas)
                .environment(\.colorScheme, scheme)
                .environment(\.surfaceIsActive, false)
            let hosting = NSHostingView(rootView: content)
            let window = NSWindow(
                contentRect: NSRect(origin: .zero, size: size), styleMask: [.borderless],
                backing: .buffered, defer: false)
            window.appearance = NSAppearance(named: appearance)
            window.contentView = hosting
            hosting.frame = NSRect(origin: .zero, size: size)
            hosting.layoutSubtreeIfNeeded()
            let bitmap = try #require(hosting.bitmapImageRepForCachingDisplay(in: hosting.bounds))
            hosting.cacheDisplay(in: hosting.bounds, to: bitmap)
            let data = try #require(bitmap.representation(using: .png, properties: [:]))
            try data.write(to: directory.appendingPathComponent("busy-indicator-readout-\(name).png"))
            window.contentView = nil
        }
    }

    /// Process CPU while three indicators turn in an offscreen window, against an idle window
    /// and three native spinners. Writes a short text report next to the snapshots.
    @Test(.enabled(if: ProcessInfo.processInfo.environment["HALCYON_BUSY_INDICATOR_MEASURE"] != nil))
    @MainActor
    func measureProcessCPU() throws {
        let report = URL(fileURLWithPath: try #require(
            ProcessInfo.processInfo.environment["HALCYON_BUSY_INDICATOR_MEASURE"]))
        _ = NSApplication.shared
        func cpuSeconds() -> Double {
            var usage = rusage()
            getrusage(RUSAGE_SELF, &usage)
            return Double(usage.ru_utime.tv_sec + usage.ru_stime.tv_sec)
                + Double(usage.ru_utime.tv_usec + usage.ru_stime.tv_usec) / 1_000_000
        }
        func measure<Content: View>(_ content: Content, seconds: Double = 5) -> Double {
            let size = NSSize(width: 120, height: 40)
            let window = NSWindow(
                contentRect: NSRect(x: -30_000, y: -30_000, width: size.width, height: size.height),
                styleMask: [.borderless], backing: .buffered, defer: false)
            window.contentView = NSHostingView(rootView: content.environment(\.surfaceIsActive, true))
            window.orderFrontRegardless()
            RunLoop.current.run(until: Date().addingTimeInterval(0.5))
            let start = cpuSeconds()
            RunLoop.current.run(until: Date().addingTimeInterval(seconds))
            let used = cpuSeconds() - start
            window.orderOut(nil)
            window.contentView = nil
            return used / seconds * 100
        }
        let idle = measure(Color.clear.frame(width: 120, height: 40))
        let custom = measure(HStack { BusyIndicator(); BusyIndicator(); BusyIndicator(size: 14) })
        let native = measure(
            HStack {
                ProgressView().controlSize(.mini)
                ProgressView().controlSize(.mini)
                ProgressView().controlSize(.small)
            })
        let text = String(
            format: """
                BusyIndicator offscreen CPU (process, %% of one core, 5 s each, window at -30000)
                idle window:            %.2f%%
                3 × BusyIndicator:      %.2f%%  (CA rotation, ≤%.0f fps, main thread idle)
                3 × native ProgressView: %.2f%%  (reference only: AppKit may pause spinners off-screen)
                Render-server (WindowServer) compositing is not part of these figures.

                """, idle, custom, Double(BusyIndicator.framesPerSecond), native)
        try text.write(to: report, atomically: true, encoding: .utf8)
        #expect(custom - idle < 0.5)
    }
}

private struct Gallery: View {
    var body: some View {
        VStack(alignment: .leading, spacing: 18) {
            HStack(spacing: 18) {
                HStack(spacing: 4) {
                    BusyIndicator()
                    Text(verbatim: "正在切换…")
                }
                HStack(spacing: 10) {
                    BusyIndicator(size: 14)
                    Text(verbatim: "正在安装…")
                }
            }
            .font(DesignTokens.TypeSize.metadataFont)
            .foregroundStyle(DesignTokens.Colors.textSecondary)
            .padding(12)
            .background(DesignTokens.Colors.surface, in: RoundedRectangle(cornerRadius: 8))
            HStack(alignment: .top, spacing: 24) {
                DesignReadout(label: "温度", value: "77", unit: "°C")
                DesignReadout(label: "风扇", value: nil, unit: "RPM")
            }
            HStack(spacing: 0) {
                DesignReadout(
                    label: "最高温度", value: "77", unit: "°C", size: 22, fit: .compact)
                    .frame(width: 96)
                DesignReadout(label: "CPU", value: nil, unit: "%", size: 22, fit: .compact)
                    .frame(width: 96)
                DesignReadout(
                    label: "实际转速", value: "5,757", unit: "RPM", size: 22, fit: .compact)
                    .frame(width: 84)
            }
            .padding(.vertical, 8)
            .background(DesignTokens.Colors.surface, in: RoundedRectangle(cornerRadius: 8))
        }
        .padding(18)
    }
}
