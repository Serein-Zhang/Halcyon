import Foundation
import HalcyonPlatform
import Testing

@testable import HalcyonCore
@testable import HalcyonApp

@Suite @MainActor
struct MenuBarPanelHistoryTests {
    private func history(
        lastIndex: Int = 450, missingIndices: Set<Int> = [], pauseAfter: Int? = nil
    ) -> TelemetryHistory {
        var history = TelemetryHistory(historyMinutes: 30, intervalSeconds: 2)
        for index in 0...lastIndex {
            let paused = pauseAfter.map { index > $0 } ?? false
            let date = Date(timeIntervalSinceReferenceDate: Double(index) * 2 + (paused ? 20 : 0))
            history.record(HardwareSnapshot(
                model: "Mac", pressure: .nominal,
                temperature: missingIndices.contains(index) ? nil : TemperatureReading(
                    label: "Primary", celsius: 40 + Double(index) / 20),
                fans: .fanless, sampledAt: date))
        }
        return history
    }

    @Test(arguments: [450, 451])
    func continuousHistoryRemainsOneSegmentAfterDownsamplingAndKeepsCurrentEndpoint(lastIndex: Int) throws {
        let history = history(lastIndex: lastIndex)
        let points = MenuBarPanel.temperaturePoints(in: history, unit: .celsius)
        #expect(points.count > 100)
        #expect(points.count <= 160)
        #expect(Set(points.map(\.segment)).count == 1)
        let latest = try #require(points.last)
        #expect(latest.date == history.latest?.date)
        #expect(latest.value == history.latest?.temperature)
        let fahrenheit = MenuBarPanel.temperaturePoints(in: history, unit: .fahrenheit)
        #expect(fahrenheit.last?.value == TemperatureUnit.fahrenheit.value(fromCelsius: latest.value))
    }

    @Test func realPausesAndMissingReadingsRemainSeparateSegments() {
        for history in [history(missingIndices: [225]), history(pauseAfter: 225)] {
            let points = MenuBarPanel.temperaturePoints(in: history, unit: .celsius)
            #expect(Set(points.map(\.segment)).count == 2)
            #expect(points.count > 100)
            #expect(points.last?.date == history.latest?.date)
        }
    }

    @Test func missingCurrentReadingDoesNotInventAZeroEndpoint() {
        let history = history(missingIndices: [450])
        let points = MenuBarPanel.temperaturePoints(in: history, unit: .celsius)
        #expect(history.latest?.temperature == nil)
        #expect(points.last?.date == Date(timeIntervalSinceReferenceDate: 898))
        #expect(points.last?.value == 62.45)
        #expect(points.allSatisfy { $0.value > 0 })
        #expect(MenuBarPanel.temperaturePoints(
            in: TelemetryHistory(historyMinutes: 30, intervalSeconds: 2), unit: .celsius).isEmpty)
    }

    @Test func samplesFromOtherTemperatureSourcesBreakTheCurrentSeries() {
        var history = TelemetryHistory(historyMinutes: 30, intervalSeconds: 2)
        let sources: [PrimaryTemperatureSource] = [
            .chipMaximum, .chipMaximum, .allMaximum, .allMaximum, .chipMaximum, .chipMaximum,
        ]
        for (index, source) in sources.enumerated() {
            let celsius = 50 + Double(index)
            history.record(HardwareSnapshot(
                model: "Mac", pressure: .nominal,
                temperature: TemperatureReading(label: "Chip", celsius: celsius),
                fans: .fanless,
                sensors: [TemperatureSensor(
                    id: "soc", name: "SoC", source: "PMU tdie", group: .soc, celsius: celsius)],
                primaryTemperatureSource: source,
                sampledAt: Date(timeIntervalSinceReferenceDate: Double(index) * 2)))
        }

        let points = MenuBarPanel.temperaturePoints(in: history, unit: .celsius)
        #expect(points.map(\.value) == [50, 51, 54, 55])
        #expect(points.map(\.segment) == [0, 0, 1, 1])
    }

    @Test func durationLabelUsesLocalizedMinuteAndHourFormatting() {
        #expect(MenuBarPanel.durationLabel(for: 30) == String(localized: "1 分钟"))
        #expect(MenuBarPanel.durationLabel(for: 15 * 60) == String(localized: "15 分钟"))
        #expect(MenuBarPanel.durationLabel(for: 60 * 60) == String(localized: "1 小时"))
    }
}
