import CoreFoundation
import Foundation

package enum BatteryPresence: Sendable, Equatable {
    case present
    case absent
    case unreadable
    case unsampled
}

package struct BatteryServiceReading: Equatable, Sendable {
    package let presence: BatteryPresence
    package let battery: BatteryReadings?
    package let adapter: AdapterReadings?

    package static func read(serviceFound: Bool, properties: [String: Any]?) -> BatteryServiceReading {
        guard serviceFound else {
            return BatteryServiceReading(presence: .absent, battery: nil, adapter: nil)
        }
        guard let properties else {
            return BatteryServiceReading(presence: .unreadable, battery: nil, adapter: nil)
        }
        guard powerBool(properties["BatteryInstalled"]) != false else {
            return BatteryServiceReading(presence: .absent, battery: nil, adapter: nil)
        }
        return BatteryServiceReading(
            presence: .present, battery: BatteryReadings.parse(properties),
            adapter: AdapterReadings.parse(properties))
    }
}

package struct BatteryReadings: Equatable, Sendable {
    package var chargePercent: Double?
    package var isCharging: Bool?
    package var externalConnected: Bool?
    package var fullyCharged: Bool?
    package var cycleCount: Int?
    package var designCapacitymAh: Double?
    package var fullChargeCapacitymAh: Double?
    package var healthPercent: Double?
    package var voltage: Double?
    package var amperage: Double?
    package var watts: Double?
    package var timeRemainingMinutes: Int?
    package var notChargingReason: Int?
    package var atCriticalLevel: Bool? = nil

    package static func parse(_ properties: [String: Any]) -> BatteryReadings? {
        guard powerBool(properties["BatteryInstalled"]) != false else { return nil }
        let current = powerNumber(properties["CurrentCapacity"])
        let maximum = powerNumber(properties["MaxCapacity"])
        let charge: Double?
        if let current, let maximum, maximum > 0, current >= 0, current <= maximum {
            charge = current / maximum * 100
        } else {
            charge = nil
        }
        let batteryData = properties["BatteryData"] as? [String: Any]
        let design = powerNumber(properties["DesignCapacity"] ?? batteryData?["DesignCapacity"])
            .flatMap { $0 > 0 ? $0 : nil }
        let full = powerNumber(
            properties["AppleRawMaxCapacity"] ?? batteryData?["AppleRawMaxCapacity"]
        )
        .flatMap { $0 > 0 ? $0 : nil }
        let voltage = powerNumber(properties["Voltage"]).flatMap { $0 > 0 ? $0 / 1000 : nil }
        let amperage: Double?
        if let number = properties["Amperage"] as? NSNumber,
            CFGetTypeID(number) != CFBooleanGetTypeID()
        {
            // IORegistry may expose a signed quantity as an unsigned 32- or 64-bit number. A
            // battery current in mA never exceeds Int32.max, so a value between Int32.max and
            // UInt32.max is a wrapped 32-bit negative; 64-bit wraps read back correctly as Int64.
            var signed = number.int64Value
            if signed > Int64(Int32.max), signed <= Int64(UInt32.max) {
                signed = Int64(Int32(truncatingIfNeeded: signed))
            }
            amperage = signed == 65535 ? nil : Double(signed) / 1000
        } else {
            amperage = nil
        }
        let time = powerInteger(properties["TimeRemaining"]).flatMap { value in
            value >= 0 && (value != 0 || (amperage.map { $0 < 0 } ?? false)) ? value : nil
        }
        let charger = properties["ChargerData"] as? [String: Any]
        return BatteryReadings(
            chargePercent: charge, isCharging: powerBool(properties["IsCharging"]),
            externalConnected: powerBool(properties["ExternalConnected"]),
            fullyCharged: powerBool(properties["FullyCharged"]),
            cycleCount: powerInteger(properties["CycleCount"]).flatMap { $0 >= 0 ? $0 : nil },
            designCapacitymAh: design, fullChargeCapacitymAh: full,
            healthPercent: design.flatMap { d in full.map { $0 / d * 100 } },
            voltage: voltage, amperage: amperage,
            watts: voltage.flatMap { v in amperage.map { v * $0 } }, timeRemainingMinutes: time,
            notChargingReason: powerInteger(charger?["NotChargingReason"]),
            atCriticalLevel: powerBool(properties["AtCriticalLevel"]))
    }
}

package struct AdapterReadings: Equatable, Sendable {
    package var ratedWatts: Double?
    package var voltage: Double?
    package var current: Double?

    package static func parse(_ properties: [String: Any]) -> AdapterReadings? {
        guard powerBool(properties["BatteryInstalled"]) != false,
            powerBool(properties["ExternalConnected"]) == true,
            let details = properties["AdapterDetails"] as? [String: Any]
        else { return nil }
        return AdapterReadings(
            ratedWatts: powerNumber(details["Watts"]).flatMap { $0 > 0 ? $0 : nil },
            voltage: powerNumber(details["AdapterVoltage"]).flatMap { $0 > 0 ? $0 / 1000 : nil },
            current: powerNumber(details["Current"]).flatMap { $0 > 0 ? $0 / 1000 : nil })
    }
}

private func powerBool(_ value: Any?) -> Bool? {
    guard let number = value as? NSNumber, CFGetTypeID(number) == CFBooleanGetTypeID() else {
        return nil
    }
    return number.boolValue
}

private func powerNumber(_ value: Any?) -> Double? {
    guard let number = value as? NSNumber, CFGetTypeID(number) != CFBooleanGetTypeID() else {
        return nil
    }
    let result = number.doubleValue
    return result.isFinite && result != 65535 ? result : nil
}

private func powerInteger(_ value: Any?) -> Int? {
    guard let number = powerNumber(value), number.rounded() == number,
        number >= Double(Int.min), number < Double(Int.max)
    else { return nil }
    return Int(number)
}
