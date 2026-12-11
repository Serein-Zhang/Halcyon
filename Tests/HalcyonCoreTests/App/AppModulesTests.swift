import HalcyonTestSupport
import Foundation
import HalcyonPlatform
import Testing

@testable import HalcyonCore

@Test func modulesDefaultToEnabledAndPersistIndividually() throws {
    let isolatedDefaults = IsolatedDefaults(prefix: "halcyon.tests.modules")
    defer { isolatedDefaults.remove() }
    let defaults = isolatedDefaults.defaults

    let all = Set(AppModule.allCases)
    #expect(AppSettings(defaults: defaults).enabledModules == all)
    defaults.set(false, forKey: SettingsKey.moduleEnabled(.performance))
    #expect(AppSettings(defaults: defaults).enabledModules == all.subtracting([.performance]))
    defaults.set(true, forKey: SettingsKey.moduleEnabled(.performance))
    #expect(AppSettings(defaults: defaults).enabledModules == all)
}

@Test func sweepModuleKeepsItsLegacySettingsKey() throws {
    let isolatedDefaults = IsolatedDefaults(prefix: "halcyon.tests.sweep-module")
    defer { isolatedDefaults.remove() }
    let defaults = isolatedDefaults.defaults

    let legacyKey = "halcyon.settings.module.spaceLens.enabled"
    #expect(AppModule.sweep.rawValue == "spaceLens")
    #expect(SettingsKey.moduleEnabled(.sweep) == legacyKey)
    defaults.set(false, forKey: legacyKey)
    #expect(!AppSettings(defaults: defaults).enabledModules.contains(.sweep))
    defaults.set(true, forKey: SettingsKey.moduleEnabled(.sweep))
    #expect(AppSettings(defaults: defaults).enabledModules.contains(.sweep))
}
@Test func extensionsModuleUsesItsStableIdentityAndRequestsNoSampling() {
    #expect(AppModule.extensions.rawValue == "extensions")
    #expect(AppModule.extensions.samplingGroups == [])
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
