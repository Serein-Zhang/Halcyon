internal import CSMC
import Darwin
import Foundation
import IOKit

package final class HardwareMonitor {
    let model = HardwareMonitor.modelIdentifier()
    private var connection: SMCConnection?
    /// Cached `T***` key inventory; enumerated once, only when raw SMC sensors are requested.
    private var smcTemperatureKeys: [SMCKeyInfo]?
    private let systemMetrics = SystemMetricsSampler()
    private var systemMetricsSampled = true
    #if arch(arm64)
        private let temperatureReader = HIDTemperatureOpen()
        /// Per-service `Product` and PMU-die flag, in the reader's fixed service order.
        private let hidServices: [(product: String, isPMUDie: Bool)]
        /// Non-die services whose last read was invalid (e.g. `PMU tdev*` ≈ -9200). They are only
        /// re-read every `dormantRecheckInterval` samples because each read is an IOHID round trip.
        private var hidDormant: [Bool]
        private var hidSampleCount = 0
        private static let dormantRecheckInterval = 60

        deinit {
            if let temperatureReader { HIDTemperatureClose(temperatureReader) }
        }
    #endif

    package init() {
        #if arch(arm64)
            if let temperatureReader {
                hidServices = (0..<HIDTemperatureSensorCount(temperatureReader)).map {
                    (
                        String(cString: HIDTemperatureSensorProduct(temperatureReader, $0)),
                        HIDTemperatureSensorIsPMUDie(temperatureReader, $0)
                    )
                }
            } else {
                hidServices = []
            }
            hidDormant = Array(repeating: false, count: hidServices.count)
        #endif
    }

    /// Read all raw SMC temperature keys when requested, or just the selected keys otherwise.
    package func snapshot(
        groups: SamplingGroups = .all, includeSMCSensors: Bool = false, smcSensorKeys: Set<String> = []
    ) -> HardwareSnapshot {
        let pressure = ThermalPressure(ProcessInfo.processInfo.thermalState)
        let fans = groups.contains(.fans) ? fanReadings() : .notSampled
        let (primary, hidSensors) = hidTemperatures(includeAuxiliary: groups.contains(.auxiliarySensors))
        let smcSensors = includeSMCSensors || !smcSensorKeys.isEmpty
            ? smcTemperatureSensors(keys: includeSMCSensors ? nil : smcSensorKeys) : []
        let sampleSystemMetrics = groups.contains(.systemMetrics)
        let system: SystemMetrics?
        if sampleSystemMetrics {
            if !systemMetricsSampled { systemMetrics.resetBaselines() }
            system = systemMetrics.sample()
        } else {
            system = nil
        }
        systemMetricsSampled = sampleSystemMetrics
        return HardwareSnapshot(
            model: model, pressure: pressure, temperature: primary, fans: fans,
            sensors: TemperatureSensorCatalog.sorted(hidSensors + smcSensors),
            power: powerReadings(smc: groups.contains(.smcPower), battery: groups.contains(.battery)),
            cpuUsage: system?.cpuUsage, system: system)
    }

    /// The primary reading plus every validated HID sensor, from one pass over the services.
    /// PMU die services are read every time, so the primary keeps HIDTemperatureRead's semantics.
    private func hidTemperatures(includeAuxiliary: Bool) -> (TemperatureReading?, [TemperatureSensor]) {
        #if arch(arm64)
            guard let temperatureReader, !hidServices.isEmpty else { return (nil, []) }
            let recheck = hidSampleCount % Self.dormantRecheckInterval == 0
            hidSampleCount &+= 1
            var levels = [Double](repeating: .nan, count: hidServices.count)
            for index in hidServices.indices
            where hidServices[index].isPMUDie || (includeAuxiliary && (recheck || !hidDormant[index])) {
                levels[index] = HIDTemperatureReadService(temperatureReader, index)
                hidDormant[index] = !TemperatureSensorCatalog.isValidHIDCelsius(levels[index])
            }
            // Same rule as HIDTemperatureRead: hottest valid PMU die level.
            let hottestDie = zip(hidServices, levels)
                .filter { $0.0.isPMUDie && TemperatureSensorCatalog.isValidHIDCelsius($0.1) }
                .map(\.1).max()
            let primary = hottestDie.map { TemperatureReading(label: Self.dieLabel, celsius: $0) }
            let sensors = TemperatureSensorCatalog.hidSensors(
                zip(hidServices, levels).map { (product: $0.0.product, celsius: $0.1) })
            return (primary, sensors)
        #else
            return (temperature(), [])
        #endif
    }

    private func openConnection() -> SMCConnection? {
        if connection == nil { connection = try? SMCConnection() }
        return connection
    }

    private func smcTemperatureSensors(keys selected: Set<String>?) -> [TemperatureSensor] {
        guard let smc = openConnection() else { return [] }
        if smcTemperatureKeys == nil { smcTemperatureKeys = try? Self.temperatureKeys(smc) }
        guard let keys = smcTemperatureKeys else { return [] }
        return TemperatureSensorCatalog.smcSensors(
            keys.compactMap { info in
                guard selected?.contains(info.key) ?? true else { return nil }
                return (try? smc.read(info)).map { (key: info.key, value: $0) }
            })
    }

    /// Every `T***` key whose declared type is `flt ` (4 bytes) or `sp78` (2 bytes). Read-only.
    private static func temperatureKeys(_ smc: SMCConnection) throws -> [SMCKeyInfo] {
        let count = try smc.keyCount()
        guard (1...65_536).contains(count) else { throw SMCError.invalidValue }
        let prefix = UInt32(UInt8(ascii: "T")) << 24
        var keys: [SMCKeyInfo] = []
        for index in 0..<count {
            let code = try smc.keyCode(at: index)
            guard code & 0xFF00_0000 == prefix, let info = try? smc.keyInfo(code: code) else {
                continue
            }
            if (info.type == "flt " && info.size == 4) || (info.type == "sp78" && info.size == 2) {
                keys.append(info)
            }
        }
        return keys
    }

    /// SMC power keys. Semantics per exelban/stats fc3033afe6ea9e746048c7d903c325db78772136 (MIT),
    /// Modules/Sensors/values.swift: `PSTR` "System Total", `PDTR` "DC In" (both type power).
    /// https://github.com/exelban/stats/blob/fc3033afe6ea9e746048c7d903c325db78772136/Modules/Sensors/values.swift
    private func powerReadings(smc: Bool, battery: Bool) -> PowerReadings {
        var batteryReadings: BatteryReadings?
        var adapter: AdapterReadings?
        if battery {
            let service = IOServiceGetMatchingService(kIOMainPortDefault, IOServiceMatching("AppleSmartBattery"))
            if service != IO_OBJECT_NULL {
                defer { IOObjectRelease(service) }
                var properties: Unmanaged<CFMutableDictionary>?
                if IORegistryEntryCreateCFProperties(service, &properties, kCFAllocatorDefault, 0) == KERN_SUCCESS,
                   let values = properties?.takeRetainedValue() as? [String: Any] {
                    batteryReadings = BatteryReadings.parse(values)
                    adapter = AdapterReadings.parse(values)
                }
            }
        }
        let smcConnection = smc ? openConnection() : nil
        return PowerReadings(
            systemWatts: smcConnection.flatMap { (try? $0.read("PSTR"))?.watts },
            adapterInputWatts: smcConnection.flatMap { (try? $0.read("PDTR"))?.watts },
            battery: batteryReadings, adapter: adapter)
    }

    private func fanReadings() -> FanReadings {
        // Apple identifies these chassis as Apple silicon MacBook Air (M1 through M5).
        // https://support.apple.com/en-us/102869
        switch model {
        case "MacBookAir10,1", "Mac14,2", "Mac14,15", "Mac15,12", "Mac15,13",
            "Mac16,12", "Mac16,13", "Mac17,3", "Mac17,4":
            return .fanless
        default:
            break
        }
        do {
            if connection == nil { connection = try SMCConnection() }
            guard let connection else { return .unavailable }
            return try fans(from: connection)
        } catch SMCError.missingKey {
            return .unavailable
        } catch SMCError.serviceUnavailable {
            return .unsupported
        } catch {
            connection = nil
            return .unavailable
        }
    }

    static func modelIdentifier() -> String {
        var size = 0
        guard sysctlbyname("hw.model", nil, &size, nil, 0) == 0, (2...256).contains(size) else {
            return String(localized: "未知机型")
        }
        var bytes = [UInt8](repeating: 0, count: size)
        guard sysctlbyname("hw.model", &bytes, &size, nil, 0) == 0,
            (2...bytes.count).contains(size), bytes[size - 1] == 0
        else { return String(localized: "未知机型") }
        return String(decoding: bytes.prefix(size - 1), as: UTF8.self)
    }

    private static let dieLabel = String(localized: "PMU tdie 最高读数")

    func temperature() -> TemperatureReading? {
        #if arch(arm64)
            var celsius = 0.0
            guard let temperatureReader, HIDTemperatureRead(temperatureReader, &celsius) else {
                return nil
            }
            return TemperatureReading(label: Self.dieLabel, celsius: celsius)
        #else
            // A proximity sensor is not a CPU junction or whole-system temperature.
            guard let value = try? openConnection()?.read("TC0P"), let celsius = value.temperature else {
                return nil
            }
            return TemperatureReading(label: String(localized: "CPU 邻近温度"), celsius: celsius)
        #endif
    }

    private func fans(from smc: SMCConnection) throws -> FanReadings {
        let value = try smc.read("FNum")
        guard value.type == "ui8 ", value.bytes.count == 1, value.bytes[0] <= 10 else {
            return .unavailable
        }
        let count = Int(value.bytes[0])
        guard count > 0 else { return .fanless }
        return .available(
            (0..<count).map { index in
                FanReading(
                    id: index,
                    rpm: (try? smc.read("F\(index)Ac"))?.rpm,
                    minimumRPM: (try? smc.read("F\(index)Mn"))?.rpm,
                    maximumRPM: (try? smc.read("F\(index)Mx"))?.rpm,
                    targetRPM: (try? smc.read("F\(index)Tg"))?.rpm
                )
            })
    }
}

extension SMCValue {
    private var littleEndianFloat: Double? {
        guard type == "flt ", bytes.count == 4 else { return nil }
        let bits =
            UInt32(bytes[0]) | (UInt32(bytes[1]) << 8) | (UInt32(bytes[2]) << 16)
            | (UInt32(bytes[3]) << 24)
        return Double(Float(bitPattern: bits))
    }

    var rpm: Double? {
        let number: Double?
        if type == "fpe2", bytes.count == 2 {
            number = Double((UInt16(bytes[0]) << 8) | UInt16(bytes[1])) / 4
        } else {
            number = littleEndianFloat
        }
        guard let number, (0...20_000).contains(number) else { return nil }
        return number
    }

    /// A power reading in watts: finite and within 0...1000. A genuine 0 W is kept.
    var watts: Double? {
        guard let number = littleEndianFloat, number.isFinite, (0...1000).contains(number) else {
            return nil
        }
        return number
    }

    var temperature: Double? {
        let number: Double?
        if type == "sp78", bytes.count == 2 {
            number = Double(Int16(bitPattern: (UInt16(bytes[0]) << 8) | UInt16(bytes[1]))) / 256
        } else {
            number = littleEndianFloat
        }
        guard let number, (-20...125).contains(number) else { return nil }
        return number
    }
}
