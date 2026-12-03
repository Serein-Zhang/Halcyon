import Foundation
import HalcyonPlatform
import Testing

@testable import HalcyonCore

@Test func sustainedThermalWarningUsesFixedReadingWhenDisplayUsesCoolerCPU() throws {
    let start = Date(timeIntervalSince1970: 1_800_000_000)
    var history = TelemetryHistory(historyMinutes: 15, intervalSeconds: 1)
    let sensors = [
        TemperatureSensor(id: "smc:Tp00", name: "CPU 1", source: "Tp00", group: .cpu, celsius: 61),
    ]
    var latest: HardwareSnapshot?
    for second in 0...5 {
        let snapshot = HardwareSnapshot(
            model: "Fixture", pressure: .nominal,
            temperature: TemperatureReading(label: "Fixed die", celsius: 96), fans: .fanless,
            sensors: sensors, primaryTemperatureSource: .cpuAverage,
            sampledAt: start.addingTimeInterval(Double(second)))
        history.record(snapshot)
        latest = snapshot
    }
    let latestSnapshot = try #require(latest)

    #expect(history.latest?.temperature == 61)
    #expect(StatusWordCalculator.evaluate(snapshot: latestSnapshot, history: history).level == .elevated)
    #expect(FanCurve.reading(FanCurve.primarySensorID, in: latestSnapshot) == 96)
    #expect(AutomationObservation(snapshot: latestSnapshot, sensorIDs: [FanCurve.primarySensorID])
        .celsius[FanCurve.primarySensorID] == 96)
}

@Test func availableDisplayTemperatureDoesNotFillMissingFixedControlTemperature() {
    let snapshot = HardwareSnapshot(
        model: "Fixture", pressure: .nominal, temperature: nil, fans: .fanless,
        sensors: [TemperatureSensor(id: "smc:Tp00", name: "CPU 1", source: "Tp00", group: .cpu, celsius: 61)],
        primaryTemperatureSource: .cpuAverage)

    #expect(snapshot.primaryTemperature?.celsius == 61)
    #expect(FanCurve.reading(FanCurve.primarySensorID, in: snapshot) == nil)
    #expect(AutomationObservation(snapshot: snapshot, sensorIDs: [FanCurve.primarySensorID])
        .celsius[FanCurve.primarySensorID] == nil)
    #expect(StatusWordCalculator.evaluate(snapshot: snapshot).word
        == .attention(reason: String(localized: "暂无法判断：固定芯片温度暂不可用。")))
}
