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
