import AppKit
import Foundation
import SwiftUI
import Testing

@testable import HalcyonApp
@testable import HalcyonCore
@testable import HalcyonUI

/// Static coverage of overview states the shared renderer does not reach: startup with few
/// samples, unknown readings, every status word, Fahrenheit and a full set of summary cards.
/// Increase Contrast cannot be rendered here: `NSAppearance(named:)` turns the high-contrast
/// names into the plain appearances, so its palette is covered by the token tests instead.
/// Run with `HALCYON_UI_SNAPSHOT_DIR=<dir> swift test --filter OverviewStateSnapshots`.
@Suite(.serialized)
struct OverviewStateSnapshots {
    private static let wide = NSSize(width: 1180, height: 760)
    private static let narrow = NSSize(width: 900, height: 600)
    private static let pairs: [(String, NSAppearance.Name)] = [
        ("light", .aqua), ("dark", .darkAqua),
    ]

    @Test(.enabled(if: ProcessInfo.processInfo.environment["HALCYON_UI_SNAPSHOT_DIR"] != nil))
    @MainActor
    func renderOverviewStates() throws {
        let directory = URL(
            fileURLWithPath: try #require(
                ProcessInfo.processInfo.environment["HALCYON_UI_SNAPSHOT_DIR"]),
            isDirectory: true)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        _ = NSApplication.shared

        func capture(
            _ name: String, samples: Int, scenario: OverviewScenario = .normal,
            unit: TemperatureUnit = .celsius, size: NSSize = Self.wide,
            appearances: [(String, NSAppearance.Name)] = Self.pairs,
            layout: OverviewLayoutConfiguration? = nil
        ) throws {
            for (suffix, appearance) in appearances {
                let harness = try OverviewHarness(unit: unit)
                defer { withExtendedLifetime(harness) {} }
                if let layout {
                    harness.defaults.set(
                        layout.encode(), forKey: OverviewLayoutConfiguration.defaultsKey)
                }
                harness.feed(samples, scenario: scenario)
                try OverviewHarness.render(
                    harness.hosted(MainWindowView()), size: size, appearance: appearance,
                    to: directory.appendingPathComponent("overview-\(name)-\(suffix).png"))
            }
        }

        try capture("waiting", samples: 0)
        try capture("first-sample", samples: 1)
        try capture("few-samples", samples: 3)
        try capture("warming", samples: 10)
        try capture("steady", samples: 40)
        try capture("steady-narrow", samples: 40, size: Self.narrow)
        try capture("unknown", samples: 30, scenario: .unknown)
        try capture("attention", samples: 30, scenario: .attention)
        try capture("elevated", samples: 30, scenario: .elevated, appearances: [("dark", .darkAqua)])
        try capture("critical", samples: 30, scenario: .critical)
        try capture(
            "fahrenheit-narrow", samples: 30, unit: .fahrenheit, size: Self.narrow,
            appearances: [("light", .aqua)])
        let everything = OverviewLayoutConfiguration(
            metrics: OverviewMetricKind.allCases, summaries: OverviewSummaryKind.allCases)
        try capture(
            "all-cards", samples: 40, size: NSSize(width: 1180, height: 1500), layout: everything)
        try capture(
            "all-cards-narrow", samples: 40, size: NSSize(width: 900, height: 1700),
            layout: everything)
        try capture(
            "single-summary", samples: 40, size: NSSize(width: 1180, height: 1100),
            layout: OverviewLayoutConfiguration(
                metrics: OverviewMetricKind.defaults, summaries: [.performance]))
    }
}
