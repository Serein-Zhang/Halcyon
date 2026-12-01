import AppKit
import Foundation
import HalcyonPlatform
import SwiftUI
import Testing

@testable import HalcyonApp
@testable import HalcyonCore
@testable import HalcyonUI

@Suite(.serialized)
struct MenuBarSnapshots {
    private enum PanelVariant: String, CaseIterable {
        case autoIdle = "auto-idle"
        case controllingCurve = "controlling-curve"
        case fallback, failed, unsupported
        case notInstalled = "not-installed"
        case noSample = "no-sample"
        case favorites
        case moduleOff = "module-off"

        @MainActor
        func fixture() async throws -> FanMenuBarFixture {
            let controlState: FanSnapshotState = switch self {
            case .controllingCurve: .controllingCurve
            case .fallback: .fallback
            case .failed: .failed
            case .unsupported: .unsupported
            case .notInstalled: .notInstalled
            default: .readyAuto
            }
            return try await FanMenuBarFixture(
                controlState, fanCount: 4, hasSample: self != .noSample,
                favorites: self == .favorites, fanControlEnabled: self != .moduleOff)
        }
    }

    @Test(.enabled(if: ProcessInfo.processInfo.environment["HALCYON_UI_SNAPSHOT_DIR"] != nil))
    @MainActor
    func renderPanels() async throws {
        let directory = try fanMenuBarSnapshotDirectory()
        for variant in PanelVariant.allCases {
            let fixture = try await variant.fixture()
            defer { fixture.removeDefaults() }
            for appearance in FanMenuBarAppearance.allCases {
                try appearance.render(
                    fixture.hosted(MenuBarPanel()),
                    to: directory.appendingPathComponent(
                        "panel-\(variant.rawValue)-\(appearance.rawValue).png"))
            }
        }
    }

    @Test @MainActor
    func panelHeightStaysConstantAcrossControlStates() async throws {
        _ = NSApplication.shared
        // Each fixture establishes its own support from an inventory first. Skipping fan sampling
        // then retains that support while every panel receives the exact same telemetry.
        let sample = FanMenuBarFixture.sample(index: 89, fanReadings: .notSampled)
        let normal = try await PanelVariant.autoIdle.fixture()
        defer { normal.removeDefaults() }
        let baseline = Self.panelHeight(normal, sample: sample)
        try #require(baseline > 0)
        let variants: [PanelVariant] = [.notInstalled, .controllingCurve, .fallback, .failed, .unsupported]
        for variant in variants {
            let fixture = try await variant.fixture()
            defer { fixture.removeDefaults() }
            let height = Self.panelHeight(fixture, sample: sample)
            #expect(height == baseline, "\(variant.rawValue) must not resize the menu bar panel")
        }
    }

    @Test(.enabled(if: ProcessInfo.processInfo.environment["HALCYON_UI_SNAPSHOT_DIR"] != nil))
    @MainActor
    func renderStatusItems() throws {
        let directory = try fanMenuBarSnapshotDirectory()
        let sample = FanMenuBarFixture.sample()
        let pair = configuration([.temperature, .fastestFan])
        let compact = configuration([.temperature, .fastestFan, .cpu, .memory], layout: .twoLines)
        let stability = configuration([.cpu, .fastestFan])
        let variants: [(name: String, configuration: StatusItemsConfiguration, samples: [HardwareSnapshot?])] = [
            ("temperature-fastest-fan", pair, [sample]),
            ("temperature-fastest-fan-no-icons-units",
             configuration([.temperature, .fastestFan], showIcons: false, showUnits: false), [sample]),
            ("compact-four", compact, [sample]),
            ("unavailable", compact, [nil]),
            ("fanless", pair, [FanMenuBarFixture.sample(fanCount: 0)]),
            ("network-cpu-memory", configuration([.networkDownload, .networkUpload, .cpu, .memory]), [sample]),
            ("icon-only", configuration([]), [sample]),
            ("stability", stability, [
                FanMenuBarFixture.sample(cpu: 0.09),
                FanMenuBarFixture.sample(cpu: 0.10),
                FanMenuBarFixture.sample(cpu: 1),
                FanMenuBarFixture.sample(cpu: 0.09),
                FanMenuBarFixture.sample(fanRPM: 0, cpu: 0.09),
                FanMenuBarFixture.sample(fanRPM: 1995, cpu: 0.09),
            ]),
        ]
        let locale = Locale(identifier: "en_US")
        for variant in variants {
            let images = variant.samples.map { snapshot in
                let presentation = StatusItemsText.make(
                    snapshot, configuration: variant.configuration, unit: .celsius, locale: locale)
                return StatusItemsRenderer.image(presentation, brandImage: AppDelegate.statusImage)
            }
            let width = try #require(images.map(\.size.width).max())
            for appearance in FanMenuBarAppearance.allCases {
                let strip = StatusItemStrips(
                    images: images, width: width, appearance: appearance,
                    showsTrailingGuide: variant.name == "stability")
                try appearance.render(
                    strip, size: NSSize(width: width + 16, height: CGFloat(images.count) * 24),
                    to: directory.appendingPathComponent(
                        "statusitems-\(variant.name)-\(appearance.rawValue).png"))
            }
        }
    }

    private func configuration(
        _ kinds: [StatusItemsConfiguration.Kind], layout: StatusItemsConfiguration.Layout = .singleLine,
        showIcons: Bool = true, showUnits: Bool = true
    ) -> StatusItemsConfiguration {
        StatusItemsConfiguration(
            items: kinds.map { .init(kind: $0) }, layout: layout, showIcons: showIcons,
            showUnits: showUnits)
    }

    @MainActor
    private static func panelHeight(_ fixture: FanMenuBarFixture, sample: HardwareSnapshot) -> CGFloat {
        fixture.state.snapshot = sample
        let hosting = NSHostingView(
            rootView: fixture.hosted(MenuBarPanel()).environment(\.colorScheme, .light))
        return hosting.fittingSize.height
    }
}

private struct StatusItemStrips: View {
    let images: [NSImage]
    let width: CGFloat
    let appearance: FanMenuBarAppearance
    let showsTrailingGuide: Bool

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            ForEach(images.indices, id: \.self) { index in
                Image(nsImage: images[index])
                    .renderingMode(.template)
                    // Match the native menu bar's monochrome template treatment.
                    .foregroundStyle(appearance == .dark ? Color.white : Color.black)
                    .frame(width: images[index].size.width, height: 24)
                    .overlay(alignment: .trailing) {
                        if showsTrailingGuide {
                            Rectangle().fill(DesignTokens.Colors.hairline).frame(width: 1)
                        }
                    }
                    .clipped()
            }
        }
        .frame(width: width, alignment: .leading)
        .padding(.horizontal, 8)
        .background(DesignTokens.Colors.sidebar)
    }
}
