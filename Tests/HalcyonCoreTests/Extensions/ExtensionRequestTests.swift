import Foundation
import HalcyonPlatform
import Testing

@testable import HalcyonCore

@Test func requestUsesSchemaOneAndEncodesAbsentOptionalsAsNull() throws {
    let request = ExtensionRequest(
        trigger: .manual, action: nil, locale: .simplifiedChinese,
        halcyonVersion: "1.2.0", readings: nil)
    let object = try jsonObject(for: request)

    #expect(object["schema"] as? Int == 1)
    #expect(object["trigger"] as? String == "manual")
    #expect(object["action"] is NSNull)
    #expect(object["locale"] as? String == "zh-Hans")
    #expect(object["halcyonVersion"] as? String == "1.2.0")
    #expect(object["readings"] is NSNull)
}

@Test func readingsEncodeSnapshotFieldsAndKeepZeroAndEachFanSeparate() throws {
    var system = SystemMetrics()
    system.memoryUsedBytes = 0
    system.memoryTotalBytes = 16_384

    let battery = try #require(
        BatteryReadings.parse([
            "BatteryInstalled": true,
            "CurrentCapacity": 0,
            "MaxCapacity": 100,
            "IsCharging": true,
            "ExternalConnected": false,
        ]))
    let selectedTemperature = TemperatureSensor(
        id: "hid:CPU", name: "CPU", source: "CPU", group: .cpu, celsius: 80)
    let snapshot = HardwareSnapshot(
        model: "Mac14,8", pressure: .fair,
        temperature: TemperatureReading(label: "fixed", celsius: 62.5, sensorSource: "PMU tdie1"),
        fans: .available([
            FanReading(id: 0, rpm: 0, minimumRPM: 1_000, maximumRPM: 5_000),
            FanReading(id: 1, rpm: nil, minimumRPM: 1_000, maximumRPM: 5_000),
        ]),
        sensors: [selectedTemperature], primaryTemperatureSource: .cpuMaximum,
        power: PowerReadings(systemWatts: 0, battery: battery, batteryPresence: .present),
        cpuUsage: 0, system: system, sampledAt: Date(timeIntervalSince1970: 0))
    let request = ExtensionRequest(
        trigger: .schedule, action: nil, locale: .english,
        halcyonVersion: "1.2.0", readings: ExtensionReadings(snapshot: snapshot))
    let object = try jsonObject(for: request)
    let readings = try #require(object["readings"] as? [String: Any])

    #expect(snapshot.primaryTemperature?.celsius == 80)
    #expect(readings["sampledAt"] as? String == "1970-01-01T00:00:00Z")

    let cpu = try #require(readings["cpu"] as? [String: Any])
    #expect((cpu["usage"] as? NSNumber)?.doubleValue == 0)
    let memory = try #require(readings["memory"] as? [String: Any])
    #expect((memory["usedBytes"] as? NSNumber)?.uint64Value == 0)
    #expect((memory["totalBytes"] as? NSNumber)?.uint64Value == 16_384)
    let temperature = try #require(readings["temperature"] as? [String: Any])
    #expect((temperature["celsius"] as? NSNumber)?.doubleValue == 62.5)
    #expect(temperature["source"] as? String == "PMU tdie1")
    #expect(readings["thermalPressure"] as? String == "fair")

    let fans = try #require(readings["fans"] as? [String: Any])
    #expect(fans["state"] as? String == "available")
    let fanItems = try #require(fans["items"] as? [[String: Any]])
    #expect(fanItems.count == 2)
    #expect(fanItems[0]["index"] as? Int == 0)
    #expect((fanItems[0]["rpm"] as? NSNumber)?.doubleValue == 0)
    #expect(fanItems[1]["index"] as? Int == 1)
    #expect(fanItems[1]["rpm"] is NSNull)

    let power = try #require(readings["power"] as? [String: Any])
    #expect((power["systemWatts"] as? NSNumber)?.doubleValue == 0)
    let batteryReadings = try #require(readings["battery"] as? [String: Any])
    #expect(batteryReadings["state"] as? String == "present")
    #expect((batteryReadings["level"] as? NSNumber)?.doubleValue == 0)
    #expect(batteryReadings["charging"] as? Bool == true)
    #expect(batteryReadings["pluggedIn"] as? Bool == false)
}

@Test func unavailableSnapshotMeasurementsEncodeAsNull() throws {
    let snapshot = HardwareSnapshot(
        model: "Mac14,8", pressure: .unknown, temperature: nil, fans: .notSampled,
        sampledAt: Date(timeIntervalSince1970: 0))
    let readings = try encodedReadings(from: snapshot)

    let cpu = try #require(readings["cpu"] as? [String: Any])
    #expect(cpu["usage"] is NSNull)
    let memory = try #require(readings["memory"] as? [String: Any])
    #expect(memory["usedBytes"] is NSNull)
    #expect(memory["totalBytes"] is NSNull)
    let temperature = try #require(readings["temperature"] as? [String: Any])
    #expect(temperature["celsius"] is NSNull)
    #expect(temperature["source"] is NSNull)
    #expect(readings["thermalPressure"] is NSNull)
    let fans = try #require(readings["fans"] as? [String: Any])
    #expect(fans["state"] as? String == "notSampled")
    #expect(fans["items"] is NSNull)
    let power = try #require(readings["power"] as? [String: Any])
    #expect(power["systemWatts"] is NSNull)
    let battery = try #require(readings["battery"] as? [String: Any])
    #expect(battery["state"] as? String == "notSampled")
    #expect(battery["level"] is NSNull)
    #expect(battery["charging"] is NSNull)
    #expect(battery["pluggedIn"] is NSNull)
}

@Test func fanStateDistinguishesFanlessUnsupportedAndUnsampled() throws {
    let cases: [(FanReadings, String, Bool)] = [
        (.fanless, "fanless", false),
        (.unavailable, "unavailable", true),
        (.unsupported, "unsupported", true),
        (.notSampled, "notSampled", true),
    ]

    for (hardwareFans, expectedState, itemsAreNull) in cases {
        let snapshot = HardwareSnapshot(
            model: "Mac14,8", pressure: .nominal, temperature: nil, fans: hardwareFans)
        let readings = try encodedReadings(from: snapshot)
        let fans = try #require(readings["fans"] as? [String: Any])

        #expect(fans["state"] as? String == expectedState)
        if itemsAreNull {
            #expect(fans["items"] is NSNull)
        } else {
            let items = try #require(fans["items"] as? [Any])
            #expect(items.isEmpty)
        }
    }
}

@Test func batteryStateDistinguishesPresenceFromReadability() throws {
    let batteryReadings = try #require(
        BatteryReadings.parse([
            "BatteryInstalled": true,
            "CurrentCapacity": 25,
            "MaxCapacity": 100,
            "IsCharging": true,
            "ExternalConnected": true,
        ]))
    let cases: [(BatteryPresence, String)] = [
        (.present, "present"),
        (.absent, "absent"),
        (.unreadable, "unreadable"),
        (.unsampled, "notSampled"),
    ]

    for (presence, expectedState) in cases {
        let snapshot = HardwareSnapshot(
            model: "Mac14,8", pressure: .nominal, temperature: nil, fans: .notSampled,
            power: PowerReadings(battery: batteryReadings, batteryPresence: presence))
        let readings = try encodedReadings(from: snapshot)
        let battery = try #require(readings["battery"] as? [String: Any])

        #expect(battery["state"] as? String == expectedState)
        if expectedState == "present" {
            #expect((battery["level"] as? NSNumber)?.doubleValue == 0.25)
            #expect(battery["charging"] as? Bool == true)
            #expect(battery["pluggedIn"] as? Bool == true)
        } else {
            #expect(battery["level"] is NSNull)
            #expect(battery["charging"] is NSNull)
            #expect(battery["pluggedIn"] is NSNull)
        }
    }
}

private func encodedReadings(from snapshot: HardwareSnapshot) throws -> [String: Any] {
    let request = ExtensionRequest(
        trigger: .schedule, action: nil, locale: .english,
        halcyonVersion: "1.2.0", readings: ExtensionReadings(snapshot: snapshot))
    let object = try jsonObject(for: request)
    return try #require(object["readings"] as? [String: Any])
}

private func jsonObject(for request: ExtensionRequest) throws -> [String: Any] {
    let value = try JSONSerialization.jsonObject(with: request.encoded())
    return try #require(value as? [String: Any])
}
