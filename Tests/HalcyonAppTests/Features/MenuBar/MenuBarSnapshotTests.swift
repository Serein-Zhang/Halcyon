import AppKit
import Foundation
import HalcyonPlatform
import HalcyonTestSupport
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

    private enum DailyToolsPanelVariant: String, CaseIterable {
        case reading, inactive, unavailable, active, failed, recovery
        case moduleOff = "module-off"

        @MainActor
        func service(deadline: Date) -> DailyToolsServiceStub {
            let active = DailyToolState.active(effect: .keepAwake(.system), until: deadline)
            switch self {
            case .reading, .inactive:
                return DailyToolsServiceStub()
            case .unavailable:
                let reason = String(localized: "后端尚未接入")
                return DailyToolsServiceStub(
                    states: [.keepAwake: .unavailable(reason: reason)], availability: .unavailable(reason: reason))
            case .active, .moduleOff:
                return DailyToolsServiceStub(states: [.keepAwake: active])
            case .failed:
                return DailyToolsServiceStub(states: [
                    .keepAwake: .failed(String(localized: "系统未确认工具已生效。")),
                ])
            case .recovery:
                return DailyToolsServiceStub(states: [
                    .keepAwake: active,
                    .cleanKeyboard: .failed(String(localized: "回读已中断，当前状态未知。"), canRestore: true),
                ])
            }
        }
    }

    @Test(.enabled(if: ProcessInfo.processInfo.environment["HALCYON_UI_SNAPSHOT_DIR"] != nil))
    @MainActor
    func renderPanels() async throws {
        let directory = try fanMenuBarSnapshotDirectory()
        for variant in PanelVariant.allCases {
            let fixture = try await variant.fixture()
            defer { withExtendedLifetime(fixture) {} }
            if variant == .controllingCurve {
                let language = try SnapshotLanguage.requested()
                var curve = try #require(fixture.state.curves.first)
                curve.name = language == .english
                    ? "Quiet airflow under sustained CPU load"
                    : "持续 CPU 负载下保持安静"
                try #require(fixture.state.saveCurve(curve))
            }
            for appearance in FanMenuBarAppearance.allCases {
                try appearance.render(
                    hostedPanel(fixture, variant: variant),
                    to: directory.appendingPathComponent(
                        "panel-\(variant.rawValue)-\(appearance.rawValue).png"))
            }
        }
        let maximumRPMFixture = try await PanelVariant.autoIdle.fixture()
        defer { withExtendedLifetime(maximumRPMFixture) {} }
        maximumRPMFixture.state.snapshot = FanMenuBarFixture.sample(
            fanCount: 4, fanRPM: 6_000, index: 0)
        for appearance in FanMenuBarAppearance.allCases {
            try appearance.render(
                maximumRPMFixture.hosted(
                    MenuBarPanel().environmentObject(MenuBarSnapshotExtensions.model)),
                to: directory.appendingPathComponent(
                    "panel-maximum-rpm-\(appearance.rawValue).png"))
        }
    }

    @MainActor
    private func hostedPanel(_ fixture: FanMenuBarFixture, variant: PanelVariant) -> some View {
        let model = AppModel(settings: .standard)
        var enabledModules = Set(AppModule.allCases)
        if variant == .moduleOff { enabledModules.remove(.fanControl) }
        model.applyModules(enabledModules)
        model.mainWindowVisible = true
        model.mainWindowIsOpen = true
        model.popoverVisible = true
        if variant != .noSample {
            let end = fixture.state.snapshot?.sampledAt ?? Date()
            for index in 0..<90 {
                model.record(FanMenuBarFixture.sample(
                    fanCount: 4, at: end.addingTimeInterval(Double(index - 89) * 2), index: index))
            }
        }
        model.observeFanControl(fixture.state)
        return fixture.hosted(
            MenuBarPanel()
                .environmentObject(model)
                .environmentObject(MenuBarSnapshotExtensions.model))
    }


    @Test @MainActor
    func panelHeightAllowsFailureDetailsToWrap() async throws {
        _ = NSApplication.shared
        // Each fixture establishes its own support from an inventory first. Skipping fan sampling
        // then retains that support while every panel receives the exact same telemetry.
        let sample = FanMenuBarFixture.sample(index: 89, fanReadings: .notSampled)
        let normal = try await PanelVariant.autoIdle.fixture()
        defer { withExtendedLifetime(normal) {} }
        let baseline = Self.panelHeight(normal, sample: sample)
        try #require(baseline > 0)
        let variants: [PanelVariant] = [.notInstalled, .controllingCurve, .fallback, .failed, .unsupported]
        for variant in variants {
            let fixture = try await variant.fixture()
            defer { withExtendedLifetime(fixture) {} }
            let height = Self.panelHeight(fixture, sample: sample)
            if variant == .failed || variant == .unsupported {
                #expect(height >= baseline, "\(variant.rawValue) details must not be clipped by a fixed row height")
            } else {
                #expect(height == baseline, "\(variant.rawValue) must not resize the panel")
            }
        }
    }

    @Test @MainActor
    func panelHeightStaysConstantAcrossDailyToolStates() async throws {
        _ = NSApplication.shared
        let fixture = try await PanelVariant.autoIdle.fixture()
        defer { withExtendedLifetime(fixture) {} }
        let deadline = Date.now.addingTimeInterval(14 * 60)
        let baseline = NSHostingView(rootView: hostedDailyToolsPanel(fixture, .reading, deadline: deadline))
            .fittingSize.height
        try #require(baseline > 0)
        for variant in DailyToolsPanelVariant.allCases where variant != .reading {
            let panel = hostedDailyToolsPanel(fixture, variant, deadline: deadline)
            #expect(NSHostingView(rootView: panel).fittingSize.height == baseline,
                    "\(variant.rawValue) must not resize the menu bar panel")
        }
    }

    @Test @MainActor
    func overviewNoticeAddsNoSpaceWithoutConfirmedActivity() {
        _ = NSApplication.shared
        let deadline = Date.now.addingTimeInterval(14 * 60)
        let baseline = NSHostingView(rootView: hostedOverviewNotice(.reading, deadline: deadline))
            .fittingSize.height
        for variant in [DailyToolsPanelVariant.inactive, .failed, .unavailable, .moduleOff] {
            let notice = hostedOverviewNotice(variant, deadline: deadline)
            #expect(NSHostingView(rootView: notice).fittingSize.height == baseline, "\(variant.rawValue)")
        }
        let active = hostedOverviewNotice(.active, deadline: deadline)
        #expect(NSHostingView(rootView: active).fittingSize.height > baseline)
    }

    @Test(.enabled(if: ProcessInfo.processInfo.environment["HALCYON_UI_SNAPSHOT_DIR"] != nil))
    @MainActor
    func renderDailyToolsPanels() async throws {
        let directory = try fanMenuBarSnapshotDirectory()
        let fixture = try await PanelVariant.autoIdle.fixture()
        defer { withExtendedLifetime(fixture) {} }
        let deadline = Date.now.addingTimeInterval(14 * 60)
        for variant in DailyToolsPanelVariant.allCases {
            for appearance in FanMenuBarAppearance.allCases {
                try appearance.render(
                    hostedDailyToolsPanel(fixture, variant, deadline: deadline),
                    to: directory.appendingPathComponent(
                        "panel-daily-tools-\(variant.rawValue)-\(appearance.rawValue).png"))
            }
        }
    }

    @Test(.enabled(if: ProcessInfo.processInfo.environment["HALCYON_UI_SNAPSHOT_DIR"] != nil))
    @MainActor
    func renderOverviewNotice() throws {
        let directory = try fanMenuBarSnapshotDirectory()
        let deadline = Date.now.addingTimeInterval(14 * 60)
        let service = DailyToolsPanelVariant.active.service(deadline: deadline)
        let notice = OverviewDailyToolsNotice(isModuleEnabled: true, initialStates: service.currentStates) {
            EmptyView()
        }
        .environment(\.dailyToolsService, service)
        .environment(\.surfaceIsActive, false)
        .frame(width: 560)
        .padding(DesignTokens.Spacing.x4)
        for appearance in FanMenuBarAppearance.allCases {
            try appearance.render(
                notice,
                to: directory.appendingPathComponent("overview-daily-tools-active-\(appearance.rawValue).png"))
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
    private func hostedDailyToolsPanel(
        _ fixture: FanMenuBarFixture, _ variant: DailyToolsPanelVariant, deadline: Date
    ) -> some View {
        let service = variant.service(deadline: deadline)
        let model = AppModel(settings: .standard)
        var enabledModules = Set(AppModule.allCases)
        if variant == .moduleOff { enabledModules.remove(.dailyTools) }
        model.applyModules(enabledModules)
        let end = fixture.state.snapshot?.sampledAt ?? deadline
        for index in 0..<90 {
            model.record(FanMenuBarFixture.sample(
                fanCount: 4, at: end.addingTimeInterval(Double(index - 89) * 2), index: index))
        }
        // Synchronous, real fixture readback: the renderer need not start tasks or await updates.
        // An active surface would start observation and reset the tools to "reading" before the
        // stub answers, so these images capture the tools section with the trend paused.
        return fixture.hosted(
            MenuBarPanel(dailyToolsInitialStates: variant == .reading ? nil : service.currentStates)
                .environmentObject(model)
                .environmentObject(MenuBarSnapshotExtensions.model)
                .environment(\.dailyToolsService, service)
                .environment(\.surfaceIsActive, false))
    }

    @MainActor
    private func hostedOverviewNotice(_ variant: DailyToolsPanelVariant, deadline: Date) -> some View {
        let service = variant.service(deadline: deadline)
        return OverviewDailyToolsNotice(
            isModuleEnabled: variant != .moduleOff,
            initialStates: variant == .reading ? nil : service.currentStates
        ) {
            Color.clear.frame(height: 32)
        }
        .frame(width: 560)
        .environment(\.dailyToolsService, service)
        .environment(\.surfaceIsActive, false)
    }

    @MainActor
    private static func panelHeight(_ fixture: FanMenuBarFixture, sample: HardwareSnapshot) -> CGFloat {
        fixture.state.snapshot = sample
        let hosting = NSHostingView(
            rootView: fixture.hosted(
                MenuBarPanel()
                    .environmentObject(MenuBarSnapshotExtensions.model)
                    .environment(\.colorScheme, .light)))
        return hosting.fittingSize.height
    }
}

@MainActor
private enum MenuBarSnapshotExtensions {
    private static let isolatedDefaults = IsolatedDefaults(
        prefix: "halcyon.tests.menu-bar-snapshot-extensions")
    static let model = ExtensionsModel(
        defaults: isolatedDefaults.defaults,
        paths: ExtensionPaths(
            supportDirectory: FileManager.default.temporaryDirectory
                .appendingPathComponent(
                    "HalcyonMenuBarSnapshotExtensions-\(UUID().uuidString)",
                    isDirectory: true)))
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
