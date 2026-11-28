import Foundation
import Testing

@testable import HalcyonCore
@testable import SereinFan

@Suite
struct AppModelTests {
    @Test @MainActor
    func hidingTheSelectedModuleReturnsToOverview() {
        let model = AppModel(settings: AppSettings())
        model.selection = .performance
        model.applyModules(Set(AppModule.allCases).subtracting([.performance]))
        #expect(model.selection == .overview)
    }

    @Test @MainActor
    func changingAModuleUpdatesTheModelAndPersistsIt() throws {
        let suite = "halcyon.tests.modules.\(UUID().uuidString)"
        let defaults = try #require(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let model = AppModel(settings: AppSettings(defaults: defaults))
        model.selection = .performance

        model.setModuleEnabled(.performance, false, defaults: defaults)
        #expect(!model.isEnabled(.performance))
        #expect(model.selection == .overview)
        #expect(!AppSettings(defaults: defaults).enabledModules.contains(.performance))

        model.setModuleEnabled(.performance, true, defaults: defaults)
        #expect(model.isEnabled(.performance))
        #expect(AppSettings(defaults: defaults).enabledModules.contains(.performance))
    }

    @Test
    func sidebarContainsOnlyImplementedPrimaryDestinations() {
        #expect(SidebarSection.allCases.flatMap(\.pages) == [
            .overview, .performance, .sensors, .batteryPower, .fanControl,
        ])
        #expect(SidebarPage.allCases == [
            .overview, .performance, .sensors, .batteryPower, .fanControl, .settings, .help,
        ])
        #expect(SidebarSection.monitoring.title == String(localized: "监测"))
        #expect(SidebarSection.control.title == String(localized: "控制"))
    }

    @Test
    func plannedModulesKeepMetadataWithoutNavigablePages() {
        #expect(AppModule.spaceLens.page == nil)
        #expect(AppModule.dailyTools.page == nil)
        #expect(AppModule.spaceLens.title == String(localized: "空间透镜"))
        #expect(AppModule.dailyTools.symbol == "wrench.and.screwdriver")
        #expect(AppModule.fanControl.page == .fanControl)
    }

    @Test @MainActor
    func hidingAllModulesKeepsOverviewAndFooterDestinations() {
        let model = AppModel(settings: AppSettings())
        model.applyModules([])
        #expect(SidebarPage.allCases.filter { model.isVisible($0) } == [
            .overview, .settings, .help,
        ])
    }

    @Test @MainActor
    func rawSensorsAreRequestedOnlyForAVisibleThermalPage() {
        let model = AppModel(settings: AppSettings())
        model.selection = .sensors
        #expect(!model.wantsRawSensors)
        model.mainWindowVisible = true
        #expect(model.wantsRawSensors)
        model.selection = .settings
        #expect(!model.wantsRawSensors)
    }
}
