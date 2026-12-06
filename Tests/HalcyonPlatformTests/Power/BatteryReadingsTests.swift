import Foundation
import Testing
@testable import HalcyonPlatform

@Test func batteryParsesObservedValuesAndSignedCurrent() throws {
    let properties: [String: Any] = [
        "BatteryInstalled": true, "CurrentCapacity": 100, "MaxCapacity": 100,
        "BatteryData": ["DesignCapacity": 6249, "AppleRawMaxCapacity": 6026], "CycleCount": 81,
        "Voltage": 13040, "Amperage": NSNumber(value: UInt64(bitPattern: -1200)),
        "IsCharging": false, "ExternalConnected": true, "FullyCharged": false,
        "TimeRemaining": 65535, "ChargerData": ["NotChargingReason": 4],
        "AdapterDetails": ["Watts": 98, "AdapterVoltage": 20000, "Current": 4900],
    ]
    let battery = try #require(BatteryReadings.parse(properties))
    #expect(battery.chargePercent == 100)
    #expect(battery.healthPercent == 6026.0 / 6249.0 * 100)
    #expect(battery.cycleCount == 81)
    #expect(battery.voltage == 13.04)
    #expect(battery.amperage == -1.2)
    #expect(battery.watts == 13.04 * -1.2)
    #expect(battery.timeRemainingMinutes == nil)
    #expect(battery.notChargingReason == 4)
    let adapter = try #require(AdapterReadings.parse(properties))
    #expect(adapter.ratedWatts == 98)
    #expect(adapter.voltage == 20)
    #expect(adapter.current == 4.9)
}

@Test func batteryMissingValuesAndSentinelsRemainUnknown() throws {
    let battery = try #require(BatteryReadings.parse([:]))
    #expect(battery.chargePercent == nil)
    #expect(battery.healthPercent == nil)
    #expect(battery.isCharging == nil)
    #expect(battery.voltage == nil)
    #expect(battery.amperage == nil)
    #expect(battery.watts == nil)
    #expect(battery.timeRemainingMinutes == nil)
    #expect(BatteryReadings.parse(["BatteryInstalled": false]) == nil)
    #expect(AdapterReadings.parse(["ExternalConnected": false, "AdapterDetails": [:]]) == nil)
    #expect(AdapterReadings.parse(["ExternalConnected": true]) == nil)
    let missing = try #require(AdapterReadings.parse(["ExternalConnected": true, "AdapterDetails": [:]]))
    #expect(missing.ratedWatts == nil && missing.voltage == nil && missing.current == nil)
    #expect(BatteryReadings.parse(["CurrentCapacity": 25, "MaxCapacity": 50])?.chargePercent == 50)
    #expect(BatteryReadings.parse(["TimeRemaining": 0, "Amperage": 10])?.timeRemainingMinutes == nil)
    #expect(BatteryReadings.parse(["TimeRemaining": 0, "Amperage": -10])?.timeRemainingMinutes == 0)
    #expect(BatteryReadings.parse(["Amperage": NSNumber(value: UInt32(bitPattern: -1200))])?.amperage == -1.2)
}

@Test func batteryParsesDischargeTimeRemaining() throws {
    let battery = try #require(BatteryReadings.parse([
        "TimeRemaining": 252, "Amperage": -1200,
        "ExternalConnected": false, "IsCharging": false,
    ]))
    #expect(battery.timeRemainingMinutes == 252)
}

private func realMacBookBatteryProperties() -> [String: Any] {
    [
        "BatteryInstalled": true, "CurrentCapacity": 100, "MaxCapacity": 100,
        "BatteryData": [
            "AppleRawMaxCapacity": 5906, "DesignCapacity": 6249,
            "NominalChargeCapacity": 6058, "FullyCharged": 1,
        ],
        "CycleCount": 84, "Voltage": 13191, "Amperage": 0,
        "TimeRemaining": 65535, "ExternalConnected": true, "AtCriticalLevel": false,
        "ChargerData": ["IsCharging": 0, "NotChargingReason": 4194305],
        "AdapterDetails": ["Watts": 100, "AdapterVoltage": 20000, "Current": 4990],
    ]
}

@Test func batteryParsesRealMacBookTelemetry() throws {
    let battery = try #require(BatteryReadings.parse(realMacBookBatteryProperties()))
    #expect(battery.healthPercent.map { abs($0 - 94.5) < 0.05 } == true)
    #expect(battery.cycleCount == 84)
    #expect(battery.voltage == 13.191)
    #expect(battery.timeRemainingMinutes == nil)
    #expect(battery.atCriticalLevel == false)
    let adapter = try #require(AdapterReadings.parse(realMacBookBatteryProperties()))
    #expect(adapter.ratedWatts == 100)
    #expect(adapter.voltage == 20)
    #expect(adapter.current == 4.99)
}

@Test func batteryServiceReadDistinguishesPresenceAndReadability() throws {
    let missingService = BatteryServiceReading.read(serviceFound: false, properties: nil)
    #expect(missingService.presence == .absent)
    #expect(missingService.battery == nil)

    let unreadableService = BatteryServiceReading.read(serviceFound: true, properties: nil)
    #expect(unreadableService.presence == .unreadable)
    #expect(unreadableService.battery == nil)

    let missingBattery = BatteryServiceReading.read(
        serviceFound: true, properties: ["BatteryInstalled": false])
    #expect(missingBattery.presence == .absent)
    #expect(missingBattery.battery == nil)

    let available = BatteryServiceReading.read(
        serviceFound: true, properties: realMacBookBatteryProperties())
    #expect(available.presence == .present)
    #expect(available.battery?.cycleCount == 84)
    #expect(available.adapter?.ratedWatts == 100)
}

@Test func adapterZeroAndNegativeValuesRemainUnknown() throws {
    for value in [0.0, -1.0] {
        let adapter = try #require(AdapterReadings.parse([
            "ExternalConnected": true,
            "AdapterDetails": ["Watts": value, "AdapterVoltage": value, "Current": value],
        ]))
        #expect(adapter.ratedWatts == nil)
        #expect(adapter.voltage == nil)
        #expect(adapter.current == nil)
    }
}

/// Readings built without a presence (older call sites, samples taken before the battery was
/// probed) must stay "not sampled" rather than claim a desktop Mac without a battery.
@Test func powerReadingsWithoutPresenceStayUnsampled() throws {
    #expect(PowerReadings().batteryPresence == .unsampled)
    #expect(PowerReadings(systemWatts: 12, adapterInputWatts: 0).batteryPresence == .unsampled)
    let battery = try #require(BatteryReadings.parse(realMacBookBatteryProperties()))
    #expect(PowerReadings(battery: battery).batteryPresence == .present)
    #expect(PowerReadings(batteryPresence: .absent).batteryPresence == .absent)
}
