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
    #expect(unknown.points.isEmpty)
}
