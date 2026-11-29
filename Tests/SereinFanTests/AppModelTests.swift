import Combine
import Foundation
import MistCore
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
    let subscription = model.objectWillChange.sink { _ in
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
    let subscription = model.objectWillChange.sink { _ in
        observed.append(model.history)
    }
    defer { subscription.cancel() }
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
