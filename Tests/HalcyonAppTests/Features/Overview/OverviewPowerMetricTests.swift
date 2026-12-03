import Foundation
import HalcyonUI
import HalcyonPlatform
import Testing

@testable import HalcyonCore
@testable import HalcyonApp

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
        #expect(metric.chartScale == .automatic(minimumSpan: 2, floor: 0))
        #expect(metric.levelSeverity == .unknown)
        #expect(metric.readoutColor == DesignTokens.Colors.textPrimary)
    }
}

@Test func validBatteryChargeUsesPercentageHistoryAndIndependentChargeStatus() throws {
    var battery = try #require(BatteryReadings.parse(["CurrentCapacity": 10, "MaxCapacity": 100]))
    let cases: [(Double, Bool, Bool, ChargeStatus)] = [
        (0, false, false, .unknown), (8, true, false, .charging),
        (10, false, false, .unknown), (100, false, true, .full),
    ]
    for (percentage, charging, full, status) in cases {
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
        #expect(metric.chargeStatus == status)
        #expect(metric.chartScale == .percentage)
        #expect(metric.levelSeverity == (percentage <= 10 ? .critical : .normal))
        #expect(metric.readoutColor == metric.levelSeverity.readoutColor)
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
    #expect(unknown.readoutColor == DesignTokens.Colors.textTertiary)
    #expect(unknown.chargeStatus == .unknown)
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

@Test func overviewPrimaryTemperatureMatchesItsSelectedSourceAndHistory() {
    var history = TelemetryHistory(historyMinutes: 1, intervalSeconds: 2)
    let readings: [(TimeInterval, PrimaryTemperatureSource, Double, Double?)] = [
        (0, .cpuMaximum, 50, 70), (2, .cpuMaximum, 55, 72),
        (4, .chipMaximum, 64, nil), (6, .cpuMaximum, 60, 76),
    ]
    var latest: HardwareSnapshot?
    for (time, source, fixed, cpu) in readings {
        let snapshot = HardwareSnapshot(
            model: "Mac", pressure: .nominal,
            temperature: TemperatureReading(label: "PMU tdie", celsius: fixed),
            fans: .fanless,
            sensors: cpu.map {
                [TemperatureSensor(
                    id: "cpu", name: "CPU core", source: "IOHID", group: .cpu, celsius: $0)]
            } ?? [],
            primaryTemperatureSource: source,
            sampledAt: Date(timeIntervalSinceReferenceDate: time))
        history.record(snapshot)
        latest = snapshot
    }

    #expect(PrimaryTemperatureDisplay.celsius(latest) == 76)
    #expect(latest?.temperature?.celsius == 60)
    #expect(PrimaryTemperatureDisplay.sourceDetail(latest)
        == PrimaryTemperatureSource.cpuMaximum.title + " · CPU core")
    let window = history.chartWindow(range: TelemetryRange(seconds: 60))
    let points = history.primaryTemperatureSeries(
        in: window, source: latest?.primaryTemperatureSource ?? .chipMaximum)
    #expect(points.map(\.value) == [70, 72, 76])
    #expect(points.map(\.segment) == [0, 0, 1])
    #expect(points.map { TemperatureUnit.fahrenheit.value(fromCelsius: $0.value) }
        == [158, 161.6, 168.8])
}

@Test func missingAndInvalidBatterySamplesBreakThePercentageTrend() throws {
    var battery = try #require(BatteryReadings.parse(["CurrentCapacity": 80, "MaxCapacity": 100]))
    var history = TelemetryHistory(historyMinutes: 1, intervalSeconds: 2)
    let percentages: [Double?] = [100, nil, 8, 101, 10, .nan, 20]
    for (index, percentage) in percentages.enumerated() {
        battery.chargePercent = percentage
        history.record(overviewPowerSnapshot(
            PowerReadings(systemWatts: 24, battery: battery), at: Double(index * 2)))
    }
    let metric = OverviewPowerMetric(
        power: PowerReadings(systemWatts: 24, battery: battery),
        samples: Array(history.samples), maximumGap: 6)
    #expect(metric.points.map(\.value) == [100, 8, 10, 20])
    #expect(metric.points.map(\.segment) == [0, 1, 2, 3])
    #expect(metric.chartScale == .percentage)
}
