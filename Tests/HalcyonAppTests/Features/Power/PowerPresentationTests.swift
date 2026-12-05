import Foundation
import HalcyonCore
import Testing

@testable import HalcyonApp
@testable import HalcyonPlatform

private func makeBattery(
    externalConnected: Bool? = nil,
    watts: Double? = nil,
    healthPercent: Double? = nil,
    voltage: Double? = nil,
    timeRemainingMinutes: Int? = nil
) throws -> BatteryReadings {
    var battery = try #require(BatteryReadings.parse([:]))
    battery.externalConnected = externalConnected
    battery.watts = watts
    battery.healthPercent = healthPercent
    battery.voltage = voltage
    battery.timeRemainingMinutes = timeRemainingMinutes
    return battery
}

@Test func adapterInputDistinguishesDisconnectedUnknownAndNotApplicable() throws {
    let disconnected = try makeBattery(externalConnected: false)
    #expect(
        PowerFlowPresentation(
            PowerReadings(adapterInputWatts: 0, battery: disconnected)
        ).adapter == .notConnected
    )
    // A positive input reading wins over a stale "not connected" flag.
    #expect(
        PowerFlowPresentation(
            PowerReadings(adapterInputWatts: 30.04, battery: disconnected)
        ).adapter == .watts(30.0)
    )

    for externalConnected in [true, nil] {
        for input in [Double?.none, .some(.nan), .some(-1)] {
            let battery = try makeBattery(externalConnected: externalConnected)
            #expect(
                PowerFlowPresentation(
                    PowerReadings(adapterInputWatts: input, battery: battery)
                ).adapter == .unknown
            )
        }
    }

    #expect(PowerFlowPresentation(PowerReadings()).adapter == .notApplicable)
    #expect(
        PowerFlowPresentation(PowerReadings(adapterInputWatts: 22.44)).adapter
            == .watts(22.4)
    )
}

@Test func batteryFlowUsesDirectionThresholdAndRoundedMagnitude() throws {
    for watts in [0.04, -0.04] {
        let battery = try makeBattery(watts: watts)
        #expect(PowerFlowPresentation(PowerReadings(battery: battery)).battery == .idle)
    }

    let discharging = try makeBattery(watts: -14.03)
    #expect(
        PowerFlowPresentation(PowerReadings(battery: discharging)).battery == .discharging(14.0)
    )

    let charging = try makeBattery(watts: 28.26)
    #expect(PowerFlowPresentation(PowerReadings(battery: charging)).battery == .charging(28.3))

    for watts in [Double?.none, .some(.nan)] {
        let battery = try makeBattery(watts: watts)
        #expect(PowerFlowPresentation(PowerReadings(battery: battery)).battery == .unknown)
    }

    #expect(PowerFlowPresentation(nil).battery == .absent)
}

@Test func systemPowerRejectsInvalidValuesAndRoundsDisplayPrecision() {
    for watts in [Double.nan, -1] {
        #expect(PowerFlowPresentation(PowerReadings(systemWatts: watts)).systemWatts == nil)
    }
    #expect(PowerFlowPresentation(PowerReadings(systemWatts: 36.44)).systemWatts == 36.4)
}

@Test func batteryHealthBandsClampCapacityAndKeepUnknownValuesUnknown() throws {
    let newBattery = try makeBattery(healthPercent: 105)
    let newHealth = BatteryHealthPresentation(battery: newBattery, sensors: [])
    #expect(newHealth.healthPercent == 105)
    #expect(newHealth.capacityFraction == 1)
    #expect(newHealth.level == .good)

    let reducedBattery = try makeBattery(healthPercent: 79.9)
    #expect(BatteryHealthPresentation(battery: reducedBattery, sensors: []).level == .reduced)

    let lowBattery = try makeBattery(healthPercent: 59.9)
    #expect(BatteryHealthPresentation(battery: lowBattery, sensors: []).level == .low)

    for healthPercent in [Double?.none, .some(0)] {
        let battery = try makeBattery(healthPercent: healthPercent)
        let health = BatteryHealthPresentation(battery: battery, sensors: [])
        #expect(health.level == .unknown)
        #expect(health.capacityFraction == nil)
    }
}

@Test func batteryHealthUsesOnlyFuelGaugeTemperatureAndReportsEmptyState() throws {
    let unrelatedSensor = TemperatureSensor(
        id: "sensor:other", name: "Battery", source: "battery temperature",
        group: .battery, celsius: 91
    )
    let withoutFuelGauge = BatteryHealthPresentation(
        battery: try makeBattery(), sensors: [unrelatedSensor]
    )
    #expect(withoutFuelGauge.temperatureCelsius == nil)
    #expect(withoutFuelGauge.hasAnyReading == false)

    let fuelGaugeSensor = TemperatureSensor(
        id: "sensor:gauge", name: "Gauge", source: "gas gauge battery",
        group: .other, celsius: 32.264
    )
    let withFuelGauge = BatteryHealthPresentation(
        battery: try makeBattery(), sensors: [unrelatedSensor, fuelGaugeSensor]
    )
    #expect(withFuelGauge.temperatureCelsius == 32.26)
    #expect(withFuelGauge.hasAnyReading)
}

@Test func heroStatusSentencesReflectEstimateAvailability() throws {
    let chargingTime = try #require(PowerFormat.remainingTime(42))
    let chargingWithTime = PowerHeroPresentation.statusSentence(.charging, remainingMinutes: 42)
    let chargingWithoutTime = PowerHeroPresentation.statusSentence(.charging, remainingMinutes: nil)
    #expect(chargingWithTime.contains(chargingTime))
    #expect(chargingWithTime != chargingWithoutTime)

    let batteryTime = try #require(PowerFormat.remainingTime(75))
    let onBatteryWithTime = PowerHeroPresentation.statusSentence(.onBattery, remainingMinutes: 75)
    let onBatteryWithoutTime = PowerHeroPresentation.statusSentence(.onBattery, remainingMinutes: nil)
    #expect(onBatteryWithTime.contains(batteryTime))
    #expect(onBatteryWithTime != onBatteryWithoutTime)

    #expect(
        PowerHeroPresentation.statusSentence(.unknown, remainingMinutes: nil)
            == String(localized: "充电状态暂不可读")
    )
    // An unreadable direction keeps a readable estimate instead of dropping it.
    let unknownTime = try #require(PowerFormat.remainingTime(42))
    #expect(PowerHeroPresentation.statusSentence(.unknown, remainingMinutes: 42).contains(unknownTime))
    // "Full" only mentions external power when the battery confirms it.
    #expect(
        PowerHeroPresentation.statusSentence(.full, remainingMinutes: nil, externalConnected: nil)
            != PowerHeroPresentation.statusSentence(
                .full, remainingMinutes: nil, externalConnected: true))
}

@Test func pageLayoutRecognizesLoadingAndBatteryElectricalDetails() throws {
    #expect(PowerPageLayoutState(nil).isLoading)

    let battery = try makeBattery(voltage: 11.4)
    let snapshot = HardwareSnapshot(
        model: "Test Mac", pressure: .unknown, temperature: nil, fans: .unavailable,
        power: PowerReadings(battery: battery)
    )
    let layout = PowerPageLayoutState(snapshot)
    #expect(layout.isLoading == false)
    #expect(layout.hasElectricalDetails)
}
