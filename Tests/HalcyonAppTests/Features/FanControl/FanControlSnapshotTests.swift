import AppKit
import Foundation
import Testing

@testable import HalcyonApp
@testable import HalcyonCore

@Suite(.serialized)
struct FanControlSnapshots {
    @Test(.enabled(if: ProcessInfo.processInfo.environment["HALCYON_UI_SNAPSHOT_DIR"] != nil))
    @MainActor
    func renderFanControlPagesAndInstallSheets() async throws {
        let directory = try fanMenuBarSnapshotDirectory()
        let sheetStates: Set<FanSnapshotState> = [.notInstalled, .outdated, .unreachable, .installing]
        for variant in FanSnapshotState.allCases {
            let fixture = try await FanMenuBarFixture(variant)
            defer { withExtendedLifetime(fixture) {} }
            let showsSheet = sheetStates.contains(variant)
            if showsSheet && variant != .installing {
                fixture.state.installRequest = InstallRequest(mode: .boost(.full))
            }
            try await fixture.captureWhileInFlight {
                for appearance in FanMenuBarAppearance.allCases {
                    let stem = "fan-\(variant.rawValue)-\(appearance.rawValue)"
                    try appearance.render(
                        fixture.hosted(FanControlView()), size: NSSize(width: 960, height: 2600),
                        to: directory.appendingPathComponent("\(stem).png"))
                    try appearance.render(
                        fixture.hosted(FanControlView()), size: NSSize(width: 680, height: 2600),
                        to: directory.appendingPathComponent("\(stem)-narrow.png"))
                    if showsSheet {
                        try appearance.render(
                            fixture.hosted(HelperInstallSheet()),
                            to: directory.appendingPathComponent(
                                "sheet-\(variant.rawValue)-\(appearance.rawValue).png"))
                    }
                }
            }
        }
    }

    @Test(.enabled(if: ProcessInfo.processInfo.environment["HALCYON_UI_SNAPSHOT_DIR"] != nil))
    @MainActor
    func renderLongSensorNarrow() async throws {
        let directory = try fanMenuBarSnapshotDirectory()
        let fixture = try await FanMenuBarFixture(
            .controllingCurve, curveSensorName: "CPU performance core temperature sensor 01, package 0")
        defer { withExtendedLifetime(fixture) {} }
        try await fixture.captureWhileInFlight {
            for appearance in FanMenuBarAppearance.allCases {
                try appearance.render(
                    fixture.hosted(FanControlView()), size: NSSize(width: 460, height: 3000),
                    to: directory.appendingPathComponent(
                        "fan-curve-long-sensor-\(appearance.rawValue)-narrow.png"))
            }
        }
    }
}
