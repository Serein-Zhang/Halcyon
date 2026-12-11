import AppKit
import Foundation
import Testing

@testable import HalcyonApp
@testable import HalcyonCore
@testable import HalcyonPlatform

@Suite(.serialized)
struct ThermalAssistSnapshots {
    @Test(.enabled(if: ProcessInfo.processInfo.environment["HALCYON_UI_SNAPSHOT_DIR"] != nil))
    @MainActor
    func renderFanlessThermalAssistPage() async throws {
        let fixture = try await FanMenuBarFixture(.readyAuto)
        defer { withExtendedLifetime(fixture) {} }
        fixture.state.snapshot = HardwareSnapshot(
            model: "Mac15,12", pressure: .fair,
            temperature: TemperatureReading(label: "SoC", celsius: 84.7), fans: .fanless)

        let directory = try fanMenuBarSnapshotDirectory()
        let content = fixture.hosted(FanControlView())
            .environment(\.thermalAssistController, ThermalAssistController.preview())
        for appearance in FanMenuBarAppearance.allCases {
            let stem = "fanless-thermal-\(appearance.rawValue)"
            try appearance.render(
                content, size: NSSize(width: 960, height: 1600),
                to: directory.appendingPathComponent("\(stem).png"))
            try appearance.render(
                content, size: NSSize(width: 680, height: 900),
                to: directory.appendingPathComponent("\(stem)-narrow.png"))
        }
    }
}
