import HalcyonTestSupport
import Combine
import Foundation
import HalcyonPlatform
import Testing

@testable import HalcyonCore
@testable import HalcyonApp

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
        let isolatedDefaults = IsolatedDefaults(prefix: "halcyon.tests.modules")
        defer { isolatedDefaults.remove() }
        let defaults = isolatedDefaults.defaults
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
    func sidebarContainsAllModuleDestinationsInStableGroups() {
        #expect(SidebarSection.allCases.flatMap(\.pages) == [
            .overview, .performance, .sensors, .batteryPower, .fanControl, .sweep, .dailyTools,
            .extensions,
        ])
        #expect(SidebarPage.allCases == [
            .overview, .performance, .sensors, .batteryPower, .fanControl, .sweep, .dailyTools,
            .extensions, .settings, .help,
        ])
        #expect(SidebarSection.monitoring.title == String(localized: "监测"))
        #expect(SidebarSection.control.title == String(localized: "控制"))
        #expect(SidebarSection.tools.title == String(localized: "工具"))
        #expect(SidebarSection.tools.pages == [.sweep, .dailyTools, .extensions])
    }

    @Test
    func everyModuleHasAMatchingNavigablePage() {
        for module in AppModule.allCases {
            #expect(module.page.module == module)
            if module == .sweep {
                #expect(module.rawValue == "spaceLens")
                #expect(module.page.rawValue == "sweep")
            } else {
                #expect(module.page.rawValue == module.rawValue)
            }
        }
        #expect(AppModule.sweep.title == String(localized: "拂尘"))
        #expect(AppModule.dailyTools.symbol == "wrench.and.screwdriver")
        #expect(AppModule.extensions.title == String(localized: "扩展"))
        #expect(AppModule.extensions.symbol == "puzzlepiece.extension")
        #expect(
            AppModule.extensions.settingsDetail
                == String(localized: "运行你编写的扩展程序，在「扩展」页与菜单栏面板显示结果"))
    }

    @Test(arguments: [AppModule.sweep, .dailyTools, .extensions]) @MainActor
    func restoredModulesRespectVisibilityAndSelectionFallback(_ module: AppModule) throws {
        let isolatedDefaults = IsolatedDefaults(prefix: "halcyon.tests.restored-modules")
        defer { isolatedDefaults.remove() }
        let defaults = isolatedDefaults.defaults
        let model = AppModel(settings: AppSettings(defaults: defaults))
        model.setModuleEnabled(module, true, defaults: defaults)
        #expect(model.isVisible(module.page))
        model.selection = module.page
        model.setModuleEnabled(module, false, defaults: defaults)
        #expect(!model.isVisible(module.page))
        #expect(model.selection == .overview)
        #expect(!AppSettings(defaults: defaults).enabledModules.contains(module))
        model.setModuleEnabled(module, true, defaults: defaults)
        #expect(model.isVisible(module.page))
        #expect(AppSettings(defaults: defaults).enabledModules.contains(module))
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

    @Test @MainActor
    func changingOnlyTheTelemetryArchivePreferenceUpdatesHistory() throws {
        let isolatedDefaults = IsolatedDefaults(prefix: "halcyon.tests.archive")
        defer { isolatedDefaults.remove() }
        let defaults = isolatedDefaults.defaults
        let model = AppModel(settings: AppSettings(defaults: defaults))
        #expect(!model.longHistoryEnabled)
        for enabled in [true, false] {
            let previousRevision = model.historyArchiveRevision
            defaults.set(enabled, forKey: SettingsKey.longHistoryEnabled)
            model.configureHistory(AppSettings(defaults: defaults))
            #expect(model.longHistoryEnabled == enabled)
            #expect(model.historyArchiveRevision != previousRevision)
        }
    }

    @Test @MainActor
    func settingsRemembersCategoryAcrossPagesButNotAcrossSessions() {
        let settings = AppSettings()
        let model = AppModel(settings: settings)
        #expect(model.settingsCategory == .general)

        model.openSettings(.menuBar)
        #expect(model.selection == .settings)
        #expect(model.settingsCategory == .menuBar)
        model.selectSettingsCategory(.notifications)
        model.selection = .overview
        model.selection = .settings
        #expect(model.settingsCategory == .notifications)
        #expect(AppModel(settings: settings).settingsCategory == .general)
    }

    @Test @MainActor
    func rawCoverageFollowsAcceptedSamplesRatherThanThePresenceOfIndividualKeys() {
        let model = AppModel(settings: AppSettings())
        var previous: [RawSMCReadState] = []
        let subscription = model.rawSMCReadUpdates.objectWillChange.sink {
            previous.append(model.rawSMCReadState)
        }
        defer { subscription.cancel() }

        #expect(model.rawSMCReadState == .notRequested)
        let partial = HardwareSnapshot(
            model: "Mac", pressure: .nominal, temperature: nil, fans: .notSampled,
            sensors: [.init(id: "smc:TB0T", name: "TB0T", source: "TB0T", group: .smcRaw, celsius: 31)])
        model.record(partial, includedRawSMC: false)
        #expect(model.rawSMCReadState == .notRequested)

        model.beginSample(includingRawSMC: true)
        model.beginSample(includingRawSMC: true)
        #expect(model.rawSMCReadState == .reading)
        model.beginSample(includingRawSMC: false)
        #expect(model.rawSMCReadState == .notRequested)

        model.beginSample(includingRawSMC: true)
        model.record(
            HardwareSnapshot(model: "Mac", pressure: .unknown, temperature: nil, fans: .notSampled),
            includedRawSMC: true)
        #expect(model.rawSMCReadState == .completed)
        model.beginSample(includingRawSMC: true)
        #expect(model.rawSMCReadState == .completed)
        model.beginSample(includingRawSMC: false)
        #expect(model.rawSMCReadState == .completed)
        model.record(partial, includedRawSMC: false)
        #expect(model.rawSMCReadState == .notRequested)
        #expect(previous == [.notRequested, .reading, .notRequested, .reading, .completed])
    }

    @Test @MainActor
    func helperFailureAndHandBackUpdateTheBadgeWithoutWaitingForAnotherSample() async throws {
        let isolatedDefaults = IsolatedDefaults(prefix: "halcyon.tests.fan-assessment")
        defer { isolatedDefaults.remove() }
        let defaults = isolatedDefaults.defaults
        let fixture = AssessmentHelper()
        let state = PanelState(client: fixture, installer: fixture, defaults: defaults)
        let model = AppModel(settings: AppSettings(defaults: defaults))
        model.observeFanControl(state)

        await fixture.set(.fallback("fallback reason"))
        await state.checkHelper()
        #expect(model.history.latest == nil)
        #expect(model.statusAssessment?.level == .attention)
        #expect(model.statusAssessment?.reason.contains("fallback reason") == true)

        await fixture.set(.automatic)
        await state.checkHelper()
        model.record(historySnapshot(0))
        #expect(model.statusAssessment?.level == .clear)

        await fixture.set(.failed("failure reason"))
        await state.checkHelper()
        #expect(model.statusAssessment?.level == .elevated)
        #expect(model.statusAssessment?.reason.contains("failure reason") == true)

        await fixture.set(.fallback("hand-back reason"))
        await state.checkHelper()
        #expect(model.statusAssessment?.level == .attention)
        #expect(model.statusAssessment?.reason.contains("hand-back reason") == true)
        #expect(model.history.samples.count == 1)

        await fixture.set(.automatic)
        await state.checkHelper()
        #expect(model.statusAssessment?.recoveryStartedAt == nil)
        let fresh = historySnapshot(24)
        model.record(fresh)
        #expect(model.statusAssessment?.level == .attention)
        #expect(model.statusAssessment?.recoveryStartedAt == fresh.sampledAt)
        model.record(historySnapshot(36))
        #expect(model.statusAssessment?.level == .clear)
    }
}

private actor AssessmentHelper: HelperControlling, HelperInstalling {
    private var state: HelperControlState = .automatic

    func set(_ state: HelperControlState) { self.state = state }

    func send(_ request: HelperRequest) async throws -> HelperReply {
        guard case .status = request else { throw CocoaError(.featureUnsupported) }
        return HelperReply(state: state)
    }

    func connectionGeneration() async -> Int { 0 }
    func status() async -> HelperInstallStatus { .installed }
    func install() async throws { throw CocoaError(.featureUnsupported) }
    func uninstall() async throws { throw CocoaError(.featureUnsupported) }
}

private func historySnapshot(_ tick: Int) -> HardwareSnapshot {
    let celsius = Double(30 + tick % 30)
    return HardwareSnapshot(
        model: "Mac", pressure: .nominal,
        temperature: TemperatureReading(label: "sensor", celsius: celsius),
        fans: .unavailable,
        sensors: [TemperatureSensor(
            id: "sensor", name: "sensor", source: "sensor", group: .soc, celsius: celsius)],
        sampledAt: Date(timeIntervalSinceReferenceDate: Double(tick * 5)))
}

@Test @MainActor
func recordingHistoryNotifiesBeforeMutation() throws {
    let model = AppModel(settings: AppSettings())
    model.record(historySnapshot(0))

    var observed: [TelemetryHistory] = []
    let subscription = model.historyUpdates.objectWillChange.sink { _ in
        observed.append(model.history)
    }
    defer { subscription.cancel() }

    model.record(HardwareSnapshot(
        model: "Mac", pressure: .unknown, temperature: nil, fans: .unavailable,
        sampledAt: Date(timeIntervalSinceReferenceDate: 5)))

    #expect(observed.count == 1)
    let previous = try #require(observed.first)
    #expect(previous.samples.map(\.temperature) == [30])
    #expect(previous.latest?.date == Date(timeIntervalSinceReferenceDate: 0))
    #expect(model.history.samples.map(\.temperature) == [30, nil])
    #expect(model.history.latest?.date == Date(timeIntervalSinceReferenceDate: 5))
}

@Test @MainActor
func configuringHistoryNotifiesBeforeShrinkAndPreservesSnapshots() throws {
    var settings = AppSettings()
    settings.samplingInterval = .fiveSeconds
    let model = AppModel(settings: settings)
    for tick in 0..<182 {
        model.record(historySnapshot(tick))
    }

    let retained = model.history
    let retainedSamples = Array(retained.samples)
    let retainedSeries = retained.sensorSeries(for: "sensor", minutes: 30)
    let retainedStatistics = retained.sensorStatistics
    let retainedCatalog = retained.sensorCatalog
    model.record(historySnapshot(182))
    #expect(Array(retained.samples) == retainedSamples)
    #expect(retained.sensorSeries(for: "sensor", minutes: 30) == retainedSeries)
    #expect(retained.sensorStatistics == retainedStatistics)
    #expect(retained.sensorCatalog == retainedCatalog)

    var observed: [TelemetryHistory] = []
    let subscription = model.historyUpdates.objectWillChange.sink { _ in
        observed.append(model.history)
    }
    defer { subscription.cancel() }
    model.configureHistory(settings)
    #expect(observed.isEmpty)
    settings.historyLength = .fifteenMinutes
    model.configureHistory(settings)

    let dates = (0...182).map { Date(timeIntervalSinceReferenceDate: Double($0 * 5)) }
    #expect(observed.count == 1)
    let previous = try #require(observed.first)
    #expect(previous.historyMinutes == 30)
    #expect(previous.samples.map(\.date) == dates)
    #expect(previous.sensorSeries(for: "sensor", minutes: 30).map(\.date) == dates)
    #expect(model.history.historyMinutes == 15)
    #expect(model.history.samples.map(\.date) == Array(dates.dropFirst(2)))
    #expect(model.history.sensorSeries(for: "sensor", minutes: 15).map(\.date) == Array(dates.dropFirst(2)))
    #expect(Array(retained.samples) == retainedSamples)
    #expect(retained.sensorSeries(for: "sensor", minutes: 30) == retainedSeries)
    #expect(retained.sensorStatistics == retainedStatistics)
    #expect(retained.sensorCatalog == retainedCatalog)
}
@Test @MainActor
func disabledArchivePreferenceSkipsDiskAccessDuringSampling() async throws {
    let archivePath = FileManager.default.temporaryDirectory.appendingPathComponent(
        "HalcyonArchiveOptOut-\(UUID().uuidString)")
    try Data([0x01]).write(to: archivePath)
    defer { try? FileManager.default.removeItem(at: archivePath) }
    let model = AppModel(settings: AppSettings(), telemetryArchiveDirectory: archivePath)
    let minuteStart = floor((Date().timeIntervalSince1970 - 3_600) / 60) * 60

    model.record(archiveHistorySnapshot(at: Date(timeIntervalSince1970: minuteStart + 10), celsius: 40))
    await model.archiveLatestTelemetry()
    model.record(archiveHistorySnapshot(at: Date(timeIntervalSince1970: minuteStart + 60), celsius: 41))
    await model.archiveLatestTelemetry()

    #expect(!model.longHistorySaveFailed)
    #expect(try Data(contentsOf: archivePath) == Data([0x01]))
}

@Test @MainActor
func archiveWriteFailureIsVisibleAndStopsWritesUntilReenabled() async throws {
    let archivePath = FileManager.default.temporaryDirectory.appendingPathComponent(
        "HalcyonArchiveWriteFailure-\(UUID().uuidString)")
    try Data([0x01]).write(to: archivePath)
    defer { try? FileManager.default.removeItem(at: archivePath) }
    var settings = AppSettings()
    settings.longHistoryEnabled = true
    let model = AppModel(settings: settings, telemetryArchiveDirectory: archivePath)
    let minuteStart = floor((Date().timeIntervalSince1970 - 3_600) / 60) * 60

    model.record(archiveHistorySnapshot(at: Date(timeIntervalSince1970: minuteStart + 10), celsius: 40))
    await model.archiveLatestTelemetry()
    #expect(!model.longHistorySaveFailed)
    model.record(archiveHistorySnapshot(at: Date(timeIntervalSince1970: minuteStart + 60), celsius: 41))
    await model.archiveLatestTelemetry()
    #expect(model.longHistorySaveFailed)

    try FileManager.default.removeItem(at: archivePath)
    try FileManager.default.createDirectory(at: archivePath, withIntermediateDirectories: true)
    model.record(archiveHistorySnapshot(at: Date(timeIntervalSince1970: minuteStart + 120), celsius: 42))
    await model.archiveLatestTelemetry()
    let files = try FileManager.default.contentsOfDirectory(at: archivePath, includingPropertiesForKeys: nil)
    #expect(files.isEmpty)
    #expect(model.longHistorySaveFailed)

    settings.longHistoryEnabled = false
    model.configureHistory(settings)
    settings.longHistoryEnabled = true
    model.configureHistory(settings)
    #expect(!model.longHistorySaveFailed)
}

@Test @MainActor
func disabledSavingStillAllowsReadingPreviouslyArchivedTelemetry() async throws {
    let archivePath = FileManager.default.temporaryDirectory.appendingPathComponent(
        "HalcyonArchiveReadAfterDisable-\(UUID().uuidString)", isDirectory: true)
    defer { try? FileManager.default.removeItem(at: archivePath) }
    var settings = AppSettings()
    settings.longHistoryEnabled = true
    let model = AppModel(settings: settings, telemetryArchiveDirectory: archivePath)
    let minuteStart = floor((Date().timeIntervalSince1970 - 3_600) / 60) * 60

    model.record(archiveHistorySnapshot(at: Date(timeIntervalSince1970: minuteStart + 10), celsius: 50))
    await model.archiveLatestTelemetry()
    model.record(archiveHistorySnapshot(at: Date(timeIntervalSince1970: minuteStart + 60), celsius: 70))
    await model.archiveLatestTelemetry()

    settings.longHistoryEnabled = false
    model.configureHistory(settings)
    let points = try await model.archivedTelemetry(
        since: Date(timeIntervalSince1970: minuteStart),
        before: Date(timeIntervalSince1970: minuteStart + 60))
    #expect(points.count == 1)
    #expect(points[0].sample.temperature == 50)
}

private func archiveHistorySnapshot(at date: Date, celsius: Double) -> HardwareSnapshot {
    HardwareSnapshot(
        model: "Mac", pressure: .nominal,
        temperature: TemperatureReading(label: "sensor", celsius: celsius),
        fans: .unavailable, sampledAt: date)
}
