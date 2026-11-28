import Foundation
import MistCore
import Testing

@testable import HalcyonCore
@testable import SereinFan

private func overviewPowerSnapshot(_ power: PowerReadings, at time: TimeInterval) -> HardwareSnapshot {
    HardwareSnapshot(
        model: "Mac", pressure: .unknown, temperature: nil, fans: .fanless, power: power,
        sampledAt: Date(timeIntervalSinceReferenceDate: time))
}

@Test func unavailableBatteryChargeShowsSystemPowerAndItsHistory() throws {
    var battery = try #require(BatteryReadings.parse(["CurrentCapacity": 30, "MaxCapacity": 100]))
    var history = TelemetryHistory(historyMinutes: 1, intervalSeconds: 2)
    history.record(overviewPowerSnapshot(PowerReadings(systemWatts: 12, battery: battery), at: 0))
    battery.chargePercent = 50
    history.record(overviewPowerSnapshot(PowerReadings(systemWatts: 22, battery: battery), at: 2))

    let invalidPercentages: [Double?] = [nil, Double.nan, Double.infinity, -Double.infinity, -1, 101]
    for percentage in invalidPercentages {
        battery.chargePercent = percentage
        let power = PowerReadings(systemWatts: 24, adapterInputWatts: 45, battery: battery)
        var currentHistory = history
        currentHistory.record(overviewPowerSnapshot(power, at: 4))
        let metric = OverviewPowerMetric(
            power: power, samples: Array(currentHistory.samples), maximumGap: 6)

        #expect(metric.value == DisplayFormat.wattsValue(24))
        #expect(metric.unit == "W")
        #expect(metric.title == String(localized: "整机功耗"))
        #expect(metric.numericValue == 24)
        #expect(metric.caption == String(localized: "整机功耗") + " · "
            + String(localized: "电池电量") + " " + DisplayFormat.unavailable)
        #expect(metric.points.map(\.value) == [12, 22, 24])
        #expect(metric.chargeFraction == nil)
    }
}

@Test func validBatteryChargeUsesPercentageHistoryAndPreservesRefillingState() throws {
    var battery = try #require(BatteryReadings.parse(["CurrentCapacity": 10, "MaxCapacity": 100]))
    for (percentage, charging, full) in [(0.0, false, false), (10.0, true, false), (100.0, false, true)] {
        battery.chargePercent = percentage
        battery.isCharging = charging
        battery.fullyCharged = full
        let power = PowerReadings(systemWatts: 24, battery: battery)
        var history = TelemetryHistory(historyMinutes: 1, intervalSeconds: 2)
        history.record(overviewPowerSnapshot(power, at: 0))
        let metric = OverviewPowerMetric(power: power, samples: Array(history.samples), maximumGap: 6)

        #expect(metric.value == DisplayFormat.percentValue(percentage / 100))
        #expect(metric.unit == "%")
        #expect(metric.title == String(localized: "电池电量"))
        #expect(metric.numericValue == percentage)
        #expect(metric.caption == String(localized: "整机功耗 \(DisplayFormat.watts(24))"))
        #expect(metric.points.map(\.value) == [percentage])
        #expect(metric.chargeFraction == percentage / 100)
        #expect(metric.refilling == (charging || full))
    }
}

@Test func noBatteryAndUnknownPowerRemainDistinctFromZero() {
    let power = PowerReadings(systemWatts: 24, adapterInputWatts: 45)
    var history = TelemetryHistory(historyMinutes: 1, intervalSeconds: 2)
    history.record(overviewPowerSnapshot(power, at: 0))
    let desktop = OverviewPowerMetric(power: power, samples: Array(history.samples), maximumGap: 6)
    #expect(desktop.value == DisplayFormat.wattsValue(24))
    #expect(desktop.unit == "W")
    #expect(desktop.caption == String(localized: "整机功耗") + " · "
        + String(localized: "适配器输入 \(DisplayFormat.watts(45))"))
    #expect(desktop.points.map(\.value) == [24])

    let unknown = OverviewPowerMetric(power: nil, samples: [], maximumGap: 6)
    #expect(unknown.value == DisplayFormat.unavailable)
    #expect(unknown.unit == "W")
    #expect(unknown.numericValue == nil)
    #expect(unknown.points.isEmpty)
}

@Test func invalidSystemPowerDoesNotBecomeZeroAndValidZeroRemainsReadable() {
    for watts in [Double.nan, Double.infinity, -Double.infinity, -1] {
        let metric = OverviewPowerMetric(
            power: PowerReadings(systemWatts: watts), samples: [], maximumGap: 6)
        #expect(metric.numericValue == nil)
        #expect(metric.value == DisplayFormat.unavailable)
        #expect(metric.points.isEmpty)
    }
    let zero = OverviewPowerMetric(power: PowerReadings(systemWatts: 0), samples: [], maximumGap: 6)
    #expect(zero.numericValue == 0)
    #expect(zero.value == DisplayFormat.wattsValue(0))
    #expect(zero.unit == "W")
}

@Test func overviewPeakTemperatureMatchesItsSensorAndHistory() {
    var history = TelemetryHistory(historyMinutes: 1, intervalSeconds: 2)
    var latest: HardwareSnapshot?
    for (time, primary, peak) in [(0.0, 50.0, 70.0), (2.0, 55.0, 65.0)] {
        let snapshot = HardwareSnapshot(
            model: "Mac", pressure: .nominal,
            temperature: TemperatureReading(label: "PMU tdie", celsius: primary),
            fans: .fanless,
            sensors: [
                TemperatureSensor(id: "soc", name: "SoC die", source: "IOHID", group: .soc, celsius: peak),
                TemperatureSensor(id: "unknown", name: "Unknown", source: "IOHID", group: .soc, celsius: .nan),
            ],
            sampledAt: Date(timeIntervalSinceReferenceDate: time))
        history.record(snapshot)
        latest = snapshot
    }
    let metric = OverviewPeakTemperatureMetric(
        snapshot: latest, history: history, samples: Array(history.samples), maximumGap: 6, unit: .celsius)
    #expect(metric.celsius == 65)
    #expect(metric.source == "SoC die")
    #expect(metric.points.map(\.value) == [70, 65])
    let fahrenheit = OverviewPeakTemperatureMetric(
        snapshot: latest, history: history, samples: Array(history.samples), maximumGap: 6, unit: .fahrenheit)
    #expect(fahrenheit.points.map(\.value) == [158, 149])
}
