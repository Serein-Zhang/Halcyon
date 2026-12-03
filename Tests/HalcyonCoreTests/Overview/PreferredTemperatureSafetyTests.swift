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
}
