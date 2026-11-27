import Foundation
import Testing

@testable import HalcyonCore
@testable import SereinFan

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
