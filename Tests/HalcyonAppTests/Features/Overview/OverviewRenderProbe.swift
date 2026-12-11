import AppKit
import Darwin
import Foundation
import SwiftUI
import Testing

@testable import HalcyonApp
@testable import HalcyonCore
@testable import HalcyonUI

/// Main-thread CPU spent delivering one sample to the main window, measured offscreen.
/// It counts SwiftUI graph updates, layout and the Core Animation commit. Render-server work,
/// display-link driven SwiftUI animation frames and window compositing are outside it, so it
/// compares revisions on one machine; it does not replace the live `top` budget check.
/// Run with `HALCYON_UI_PROBE=1 swift test --filter OverviewRenderProbe`; set
/// `HALCYON_UI_PROBE_OUT=<file.json>` to keep the numbers.
@Suite(.serialized)
struct OverviewRenderProbe {
    private static let warmup = 10
    private static let measured = 90

    @Test(.enabled(if: ProcessInfo.processInfo.environment["HALCYON_UI_PROBE"] != nil))
    @MainActor
    func sampleDeliveryCost() throws {
        _ = NSApplication.shared
        var report: [String: [String: Double]] = [:]
        for scenario in ["overview", "overviewWithoutAnimation", "windowClosed"] {
            let result = try measure(
                closed: scenario == "windowClosed", animated: scenario != "overviewWithoutAnimation")
            report[scenario] = result
            let line = result.keys.sorted()
                .map { "\($0)=\(String(format: "%.3f", result[$0] ?? 0))" }
                .joined(separator: " ")
            print("PROBE \(scenario) \(line)")
        }
        if let path = ProcessInfo.processInfo.environment["HALCYON_UI_PROBE_OUT"] {
            let data = try JSONSerialization.data(
                withJSONObject: report, options: [.prettyPrinted, .sortedKeys])
            try data.write(to: URL(fileURLWithPath: path))
        }
    }

    @MainActor
    private func measure(closed: Bool, animated: Bool) throws -> [String: Double] {
        let harness = try OverviewHarness()
        defer { withExtendedLifetime(harness) {} }
        harness.feed(60)
        if closed {
            harness.model.mainWindowIsOpen = false
            harness.model.mainWindowVisible = false
        }
        let size = NSSize(width: 1180, height: 760)
        let hosting = NSHostingView(
            rootView: harness.hosted(MainWindowView())
                .frame(width: size.width, height: size.height, alignment: .topLeading)
                .background(DesignTokens.Colors.canvas))
        hosting.sizingOptions = []
        let window = NSWindow(
            contentRect: NSRect(origin: .zero, size: size), styleMask: [.borderless],
            backing: .buffered, defer: false)
        window.appearance = NSAppearance(named: .darkAqua)
        window.contentView = hosting
        hosting.frame = NSRect(origin: .zero, size: size)
        hosting.wantsLayer = true
        hosting.layoutSubtreeIfNeeded()
        RunLoop.main.run(until: Date().addingTimeInterval(0.5))

        func settle() {
            RunLoop.main.run(until: Date().addingTimeInterval(0.03))
            hosting.layoutSubtreeIfNeeded()
            hosting.displayIfNeeded()
            CATransaction.flush()
        }
        func cpuMilliseconds(_ work: () -> Void) -> Double {
            let start = clock_gettime_nsec_np(CLOCK_THREAD_CPUTIME_ID)
            work()
            return Double(clock_gettime_nsec_np(CLOCK_THREAD_CPUTIME_ID) - start) / 1e6
        }

        var costs: [Double] = []
        for index in 0..<(Self.warmup + Self.measured) {
            let sample = OverviewHarness.snapshot(
                at: OverviewHarness.end.addingTimeInterval(Double(index + 1) * 2),
                index: 60 + index, scenario: .normal)
            let cost = cpuMilliseconds {
                var transaction = Transaction()
                transaction.disablesAnimations = !animated
                withTransaction(transaction) {
                    harness.model.record(sample)
                    harness.state.snapshot = sample
                }
                settle()
            }
            if index >= Self.warmup { costs.append(cost) }
        }
        let idle = (0..<30).map { _ in cpuMilliseconds(settle) }
        // Animation tails from the last sample have ended; anything left here never stops.
        let rest = cpuMilliseconds { RunLoop.main.run(until: Date().addingTimeInterval(3)) }
        let rested = (0..<30).map { _ in cpuMilliseconds(settle) }

        func percentile(_ values: [Double], _ fraction: Double) -> Double {
            let sorted = values.sorted()
            return sorted[min(sorted.count - 1, Int(Double(sorted.count - 1) * fraction))]
        }
        return [
            "median_ms": percentile(costs, 0.5),
            "p90_ms": percentile(costs, 0.9),
            "mean_ms": costs.reduce(0, +) / Double(costs.count),
            "idle_median_ms": percentile(idle, 0.5),
            "rested_idle_median_ms": percentile(rested, 0.5),
            "rest_cpu_ms_per_s": rest / 3,
        ]
    }
}
