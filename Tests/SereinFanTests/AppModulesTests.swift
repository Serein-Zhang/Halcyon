import Foundation
import MistCore
import Testing

@testable import SereinFan

@Test func modulesDefaultToEnabledAndPersistIndividually() throws {
    let suite = "halcyon.tests.modules.\(UUID().uuidString)"
    let defaults = try #require(UserDefaults(suiteName: suite))
    defer { defaults.removePersistentDomain(forName: suite) }

    let all = Set(AppModule.allCases)
    #expect(AppSettings(defaults: defaults).enabledModules == all)
    defaults.set(false, forKey: SettingsKey.moduleEnabled(.performance))
    #expect(AppSettings(defaults: defaults).enabledModules == all.subtracting([.performance]))
    defaults.set(true, forKey: SettingsKey.moduleEnabled(.performance))
    #expect(AppSettings(defaults: defaults).enabledModules == all)
}

@Test func samplingPlanIncludesOnlyEnabledModulesAndActiveConsumers() {
    let none = StatusItemsConfiguration(items: [])
    let plain = AppSettings()
    #expect(SamplingPlan.groups(modules: [], settings: plain, statusItems: none, fanControl: []) == [])
    #expect(
        SamplingPlan.groups(modules: Set(AppModule.allCases), settings: plain, statusItems: none, fanControl: [])
            == [.systemMetrics, .auxiliarySensors, .smcPower, .battery, .fans]
    )

    let cpu = StatusItemsConfiguration(items: [.init(kind: .cpu)])
    #expect(SamplingPlan.groups(modules: [], settings: plain, statusItems: cpu, fanControl: []) == [.systemMetrics])
    #expect(SamplingPlan.groups(modules: [], settings: plain, statusItems: none, fanControl: [.battery]) == [])
    #expect(
        SamplingPlan.groups(modules: [.fanControl], settings: plain, statusItems: none, fanControl: [.battery])
            == [.fans, .battery]
    )

    var alerts = plain
    alerts.fanAnomalyEnabled = true
    alerts.sensorThresholds = ["hid:NAND CH0": 70]
    #expect(
        SamplingPlan.groups(modules: [], settings: alerts, statusItems: none, fanControl: [])
            == [.fans, .auxiliarySensors]
    )

    alerts.fanAnomalyEnabled = false
    alerts.highTemperatureAlertEnabled = true
    alerts.sensorThresholds = ["smc:TB0T": 70]
    #expect(SamplingPlan.groups(modules: [], settings: alerts, statusItems: none, fanControl: []) == [])
}

@Test func everyStatusItemRequestsItsRequiredSamplingGroups() {
    let cases: [(StatusItemsConfiguration.Item, SamplingGroups)] = [
        (.init(kind: .temperature), []),
        (.init(kind: .sensor, sensorID: "hid:NAND CH0"), [.auxiliarySensors]),
        (.init(kind: .sensor, sensorID: "smc:TB0T"), []),
        (.init(kind: .fastestFan), [.fans]),
        (.init(kind: .fan), [.fans]),
        (.init(kind: .systemPower), [.smcPower]),
        (.init(kind: .battery), [.battery]),
        (.init(kind: .cpu), [.systemMetrics]),
        (.init(kind: .memory), [.systemMetrics]),
        (.init(kind: .gpu), [.systemMetrics]),
        (.init(kind: .networkDownload), [.systemMetrics]),
        (.init(kind: .networkUpload), [.systemMetrics]),
    ]
    for (item, expected) in cases {
        let statusItems = StatusItemsConfiguration(items: [item])
        #expect(statusItems.samplingGroups == expected)
    }
}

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
