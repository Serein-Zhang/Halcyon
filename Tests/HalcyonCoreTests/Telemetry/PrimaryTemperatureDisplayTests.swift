import Foundation
import HalcyonPlatform
import Testing

@testable import HalcyonCore

private func makeSnapshot(
    temperature: TemperatureReading? = nil,
    sensors: [TemperatureSensor] = [],
    source: PrimaryTemperatureSource = .chipMaximum
) -> HardwareSnapshot {
    HardwareSnapshot(
        model: "Mac", pressure: .nominal, temperature: temperature,
        fans: .fanless, sensors: sensors, primaryTemperatureSource: source)
}

@Test func primaryTemperatureDisplayWithoutSnapshotUsesUnavailableTitle() {
    #expect(PrimaryTemperatureDisplay.title(nil) == "主温度 · —")
    #expect(PrimaryTemperatureDisplay.celsius(nil) == nil)
}

@Test func primaryTemperatureDisplayIncludesDistinctSensorLabel() {
    let snapshot = makeSnapshot(
        temperature: TemperatureReading(label: "PMU2 tdie2", celsius: 73.5))

    #expect(PrimaryTemperatureDisplay.celsius(snapshot) == 73.5)
    #expect(PrimaryTemperatureDisplay.sourceDetail(snapshot) == "芯片最高温度 · PMU2 tdie2")
    #expect(PrimaryTemperatureDisplay.title(snapshot) == "主温度 · 芯片最高温度 · PMU2 tdie2")
}

@Test func primaryTemperatureDisplayOmitsLabelMatchingSourceName() {
    let snapshot = makeSnapshot(
        sensors: [
            TemperatureSensor(
                id: "cpu-0", name: "CPU Core 0", source: "cpu-0", group: .cpu, celsius: 62)
        ],
        source: .cpuAverage)

    #expect(PrimaryTemperatureDisplay.sourceDetail(snapshot) == "CPU 平均温度")
}

@Test func primaryTemperatureDisplayShowsSourceForUnknownReading() {
    let snapshot = makeSnapshot()

    #expect(PrimaryTemperatureDisplay.celsius(snapshot) == nil)
    #expect(PrimaryTemperatureDisplay.sourceDetail(snapshot) == "芯片最高温度")
    #expect(PrimaryTemperatureDisplay.title(snapshot) == "主温度 · 芯片最高温度")
}

@Test func primaryTemperatureDisplayRejectsNonFiniteReadings() {
    for value in [Double.nan, Double.infinity, -Double.infinity] {
        let snapshot = makeSnapshot(temperature: TemperatureReading(label: "invalid", celsius: value))
        #expect(PrimaryTemperatureDisplay.celsius(snapshot) == nil)
    }
}
