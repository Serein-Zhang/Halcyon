internal import CSMC
import Darwin
import Foundation
import IOKit

struct SMCTemperatureKeyReader {
    let keyCount: () throws -> Int
    let keyCode: (Int) throws -> UInt32
    let keyInfo: (UInt32) throws -> SMCKeyInfo
    let keyInfoForKey: (String) throws -> SMCKeyInfo
    let readTemperature: (SMCKeyInfo) -> Double?
}


package final class HardwareMonitor {
    let model = HardwareMonitor.modelIdentifier()
    private var connection: SMCConnection?
    /// Fan and power key metadata belongs to this connection, not the monitor's lifetime.
    private var telemetryCache = CSMCTelemetryCache()
    private let injectedTemperatureKeyReader: SMCTemperatureKeyReader?
    private let injectedChipBrand: String?
    private struct CachedTemperatureKey {
        let info: SMCKeyInfo
        let sensorID: String
        let name: String
        let group: TemperatureSensorGroup

        init(info: SMCKeyInfo, label: SMCTemperatureAnnotations.Label?) {
            self.info = info
            sensorID = "smc:\(info.key)"
            name = label?.name ?? info.key
            group = label?.group ?? .smcRaw
        }
    }

    struct SMCTemperatureSample {
        let celsius: Double?
    }

    /// The raw inventory is enumerated only when the thermals page requests all keys.
    private var smcTemperatureKeys: [CachedTemperatureKey]?
    private var selectedTemperatureKeys: (requested: Set<String>, keys: [CachedTemperatureKey])?
    private var temperatureKeysByName: [String: CachedTemperatureKey] = [:]
    private var incompleteSMCTemperatureKeys: [CachedTemperatureKey]?
    private var nextSMCTemperatureInventoryRetry: ContinuousClock.Instant?
    private let clockNow: () -> ContinuousClock.Instant
    private static let temperatureInventoryRetryDelay: Duration = .seconds(5)
    private lazy var annotations = SMCTemperatureAnnotations(
        chipBrand: injectedChipBrand ?? Self.systemString("machdep.cpu.brand_string") ?? "")
    private lazy var labeledTemperatureKeys = Set(annotations.keys)
    private lazy var cpuTemperatureKeys = Set(annotations.keys.filter { annotations[$0]?.group == .cpu })
    private let systemMetrics = SystemMetricsSampler()
    private var systemMetricsSampled = true
    #if arch(arm64)
        private let temperatureReader = HIDTemperatureOpen()
        /// The helper's primary-temperature path does not need the HID sensor catalog.
        private lazy var hidCatalog: HIDTemperatureCatalog = {
            guard let temperatureReader = self.temperatureReader else {
                return HIDTemperatureCatalog(services: [])
            }
            let services = (0..<HIDTemperatureSensorCount(temperatureReader)).map {
                (
                    product: String(cString: HIDTemperatureSensorProduct(temperatureReader, $0)),
                    isPMUDie: HIDTemperatureSensorIsPMUDie(temperatureReader, $0)
                )
            }
            return HIDTemperatureCatalog(services: services)
        }()

        deinit {
            if let temperatureReader { HIDTemperatureClose(temperatureReader) }
        }
    #endif

    package init() {
        injectedTemperatureKeyReader = nil
        injectedChipBrand = nil
        clockNow = { ContinuousClock.now }
    }

    init(
        temperatureKeyReader: SMCTemperatureKeyReader, chipBrand: String,
        now: @escaping () -> ContinuousClock.Instant = { ContinuousClock.now }
    ) {
        injectedTemperatureKeyReader = temperatureKeyReader
        injectedChipBrand = chipBrand
        clockNow = now
    }

    /// Read all raw SMC temperature keys when requested, or just the selected keys otherwise.
    package func snapshot(
        groups: SamplingGroups = .all, includeSMCSensors: Bool = false,
        smcSensorKeys: Set<String> = [],
        primaryTemperatureSource: PrimaryTemperatureSource = .chipMaximum,
        includeSystemDetails: Bool = true,
        networkSelection: NetworkInterfaceSelection = .automatic
    ) -> HardwareSnapshot {
        let samplingStartedAt = ContinuousClock.now
        let pressure = ThermalPressure(ProcessInfo.processInfo.thermalState)
        let fans = groups.contains(.fans) ? fanReadings() : .notSampled
        let (chipReading, hidSensors, primarySMCTemperature) = hidTemperatures(
            includeAuxiliary: groups.contains(.auxiliarySensors)
                || primaryTemperatureSource == .allMaximum)
        let smcSensors = smcTemperatureSensors(
            includeAll: includeSMCSensors, selected: smcSensorKeys, source: primaryTemperatureSource,
            primarySMCTemperature: primarySMCTemperature)
        let sampleSystemMetrics = groups.contains(.systemMetrics)
        let system: SystemMetrics?
        if sampleSystemMetrics {
            if !systemMetricsSampled { systemMetrics.resetBaselines() }
            system = systemMetrics.sample(
                includeDetails: includeSystemDetails, network: networkSelection)
        } else {
            system = nil
        }
        systemMetricsSampled = sampleSystemMetrics
        return HardwareSnapshot(
            model: model, pressure: pressure, temperature: chipReading, fans: fans,
            sensors: smcSensors.isEmpty ? hidSensors : hidSensors + smcSensors,
            primaryTemperatureSource: primaryTemperatureSource,
            power: powerReadings(
                smc: groups.contains(.smcPower), battery: groups.contains(.battery)),
            cpuUsage: system?.cpuUsage, system: system, samplingStartedAt: samplingStartedAt)
    }

    /// The primary reading plus every validated HID sensor, from one pass over the services.
    /// PMU die services are read every time, so the primary keeps HIDTemperatureRead's semantics.
    private func hidTemperatures(includeAuxiliary: Bool) -> (
        primary: TemperatureReading?, sensors: [TemperatureSensor],
        primarySMCTemperature: SMCTemperatureSample?
    ) {
        #if arch(arm64)
            guard let temperatureReader else { return (nil, [], nil) }
            let sample = hidCatalog.sample(includeAuxiliary: includeAuxiliary) {
                HIDTemperatureReadService(temperatureReader, $0)
            }
            let primary = sample.hottestDie.map {
                TemperatureReading(label: Self.dieLabel, celsius: $0)
            }
            return (primary, sample.sensors, nil)
        #else
            let sample = smcProximityTemperature()
            let primary = sample?.celsius.map {
                TemperatureReading(label: String(localized: "CPU 邻近温度"), celsius: $0)
            }
            return (primary, [], sample)
        #endif
    }

    private func openConnection() -> SMCConnection? {
        if connection == nil { connection = try? SMCConnection() }
        return connection
    }

    func smcTemperatureSensors(
        includeAll: Bool, selected: Set<String>, source: PrimaryTemperatureSource,
        primarySMCTemperature: SMCTemperatureSample? = nil
    ) -> [TemperatureSensor] {
        let requested: Set<String>
        switch source {
        case .chipMaximum: requested = selected
        case .cpuAverage, .cpuMaximum:
            requested = selected.isSubset(of: cpuTemperatureKeys)
                ? cpuTemperatureKeys : selected.union(cpuTemperatureKeys)
        case .allMaximum:
            requested = selected.isSubset(of: labeledTemperatureKeys)
                ? labeledTemperatureKeys : selected.union(labeledTemperatureKeys)
        }
        guard includeAll || !requested.isEmpty else { return [] }

        let reader: SMCTemperatureKeyReader
        if let injectedTemperatureKeyReader {
            reader = injectedTemperatureKeyReader
        } else {
            guard let smc = openConnection() else { return [] }
            reader = SMCTemperatureKeyReader(
                keyCount: { try smc.keyCount() },
                keyCode: { try smc.keyCode(at: $0) },
                keyInfo: { try smc.keyInfo(code: $0) },
                keyInfoForKey: { try smc.keyInfo($0) },
                readTemperature: { smc.readTemperature($0) })
        }

        let keys: [CachedTemperatureKey]
        if includeAll {
            if let smcTemperatureKeys {
                keys = smcTemperatureKeys
            } else {
                let now = clockNow()
                let discovered: [CachedTemperatureKey]
                let isComplete: Bool
                let didEnumerate: Bool
                if let incompleteSMCTemperatureKeys,
                   let retryAt = nextSMCTemperatureInventoryRetry, now < retryAt {
                    discovered = incompleteSMCTemperatureKeys
                    isComplete = false
                    didEnumerate = false
                } else {
                    let inventory = Self.temperatureKeys(reader)
                    discovered = inventory.keys.map {
                        CachedTemperatureKey(info: $0, label: annotations[$0.key])
                    }
                    isComplete = inventory.isComplete
                    didEnumerate = true
                }

                if isComplete {
                    smcTemperatureKeys = discovered
                    incompleteSMCTemperatureKeys = nil
                    nextSMCTemperatureInventoryRetry = nil
                    selectedTemperatureKeys = nil
                    keys = discovered
                } else {
                    if didEnumerate {
                        incompleteSMCTemperatureKeys = discovered
                        nextSMCTemperatureInventoryRetry = now.advanced(
                            by: Self.temperatureInventoryRetryDelay)
                        selectedTemperatureKeys = nil
                    }
                    let discoveredKeys = Set(discovered.map(\.info.key))
                    var retryLookup = false
                    let fallback: [CachedTemperatureKey]
                    if let cached = selectedTemperatureKeys, cached.requested == requested {
                        fallback = cached.keys.filter { !discoveredKeys.contains($0.info.key) }
                    } else {
                        fallback = requested
                            .subtracting(discoveredKeys)
                            .sorted(by: TemperatureSensorCatalog.naturallyPrecedes)
                            .compactMap {
                                temperatureKey($0, reader: reader, retryLookup: &retryLookup)
                            }
                    }
                    let resolved = (discovered.filter { requested.contains($0.info.key) } + fallback)
                        .sorted {
                            TemperatureSensorCatalog.naturallyPrecedes($0.info.key, $1.info.key)
                        }
                    if !retryLookup && !requested.isEmpty {
                        selectedTemperatureKeys = (requested, resolved)
                    }
                    keys = (discovered + fallback).sorted {
                        TemperatureSensorCatalog.naturallyPrecedes($0.info.key, $1.info.key)
                    }
                }
            }
        } else if let cached = selectedTemperatureKeys, cached.requested == requested {
            keys = cached.keys
        } else if let inventory = smcTemperatureKeys {
            keys = inventory.filter { requested.contains($0.info.key) }
            selectedTemperatureKeys = (requested, keys)
        } else {
            // A saved favorite or aggregate requests exact keys; no full inventory scan is needed.
            var retryLookup = false
            let resolved = requested
                .sorted(by: TemperatureSensorCatalog.naturallyPrecedes)
                .compactMap {
                    temperatureKey($0, reader: reader, retryLookup: &retryLookup)
                }
            if !retryLookup { selectedTemperatureKeys = (requested, resolved) }
            keys = resolved
        }

        return keys.compactMap { key in
            let celsius: Double?
            if key.info.key == "TC0P", let primarySMCTemperature {
                // A failed primary read is still a sample; don't read the key again.
                celsius = primarySMCTemperature.celsius
            } else {
                celsius = reader.readTemperature(key.info)
            }
            guard let celsius else { return nil }
            return TemperatureSensor(
                id: key.sensorID, name: key.name, source: key.info.key, group: key.group,
                celsius: celsius)
        }
    }
    private func smcProximityTemperature() -> SMCTemperatureSample? {
        guard let smc = openConnection() else { return nil }
        let celsius = (try? smc.read("TC0P"))?.temperature
        return SMCTemperatureSample(celsius: celsius)
    }

    private func temperatureKey(
        _ key: String, reader: SMCTemperatureKeyReader, retryLookup: inout Bool
    ) -> CachedTemperatureKey? {
        guard key.hasPrefix("T") else { return nil }
        if let cached = temperatureKeysByName[key] { return cached }
        do {
            let info = try reader.keyInfoForKey(key)
            guard Self.isTemperatureKey(info) else { return nil }
            let temperatureKey = CachedTemperatureKey(info: info, label: annotations[key])
            temperatureKeysByName[key] = temperatureKey
            return temperatureKey
        } catch SMCError.missingKey, SMCError.invalidKey {
            return nil
        } catch {
            retryLookup = true
            return nil
        }
    }

    private struct TemperatureInventory {
        let keys: [SMCKeyInfo]
        let isComplete: Bool
    }

    /// Every `T***` key whose declared type is `flt ` (4 bytes) or `sp78` (2 bytes). Read-only.
    private static func temperatureKeys(_ reader: SMCTemperatureKeyReader) -> TemperatureInventory {
        let count: Int
        do {
            count = try reader.keyCount()
        } catch {
            return TemperatureInventory(keys: [], isComplete: false)
        }
        guard (1...65_536).contains(count) else {
            return TemperatureInventory(keys: [], isComplete: false)
        }

        let prefix = UInt32(UInt8(ascii: "T")) << 24
        var keys: [SMCKeyInfo] = []
        var isComplete = true
        for index in 0..<count {
            let code: UInt32
            do {
                code = try reader.keyCode(index)
            } catch {
                isComplete = false
                continue
            }
            guard code & 0xFF00_0000 == prefix else { continue }
            let info: SMCKeyInfo
            do {
                info = try reader.keyInfo(code)
            } catch {
                isComplete = false
                continue
            }
            if isTemperatureKey(info) { keys.append(info) }
        }
        keys.sort { TemperatureSensorCatalog.naturallyPrecedes($0.key, $1.key) }
        return TemperatureInventory(keys: keys, isComplete: isComplete)
    }


    private static func isTemperatureKey(_ info: SMCKeyInfo) -> Bool {
        (info.type == "flt " && info.size == 4) || (info.type == "sp78" && info.size == 2)
    }

    /// SMC power keys. Semantics per exelban/stats fc3033afe6ea9e746048c7d903c325db78772136 (MIT),
    /// Modules/Sensors/values.swift: `PSTR` "System Total", `PDTR` "DC In" (both type power).
    /// https://github.com/exelban/stats/blob/fc3033afe6ea9e746048c7d903c325db78772136/Modules/Sensors/values.swift
    private func powerReadings(smc: Bool, battery: Bool) -> PowerReadings {
        var batteryReadings: BatteryReadings?
        var adapter: AdapterReadings?
        var batteryPresence: BatteryPresence = .unsampled
        if battery {
            let service = IOServiceGetMatchingService(
                kIOMainPortDefault, IOServiceMatching("AppleSmartBattery"))
            let serviceReading: BatteryServiceReading
            if service == IO_OBJECT_NULL {
                serviceReading = BatteryServiceReading.read(serviceFound: false, properties: nil)
            } else {
                defer { IOObjectRelease(service) }
                var properties: Unmanaged<CFMutableDictionary>?
                let values: [String: Any]?
                if IORegistryEntryCreateCFProperties(service, &properties, kCFAllocatorDefault, 0)
                    == KERN_SUCCESS
                {
                    values = properties?.takeRetainedValue() as? [String: Any]
                } else {
                    values = nil
                }
                serviceReading = BatteryServiceReading.read(serviceFound: true, properties: values)
            }
            batteryPresence = serviceReading.presence
            batteryReadings = serviceReading.battery
            adapter = serviceReading.adapter
        }
        let measured = smc ? openConnection()?.powerTelemetry(cache: &telemetryCache) : nil
        return PowerReadings(
            systemWatts: measured?.systemWatts, adapterInputWatts: measured?.adapterInputWatts,
            battery: batteryReadings, adapter: adapter, batteryPresence: batteryPresence)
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
            return try connection.fanTelemetry(cache: &telemetryCache)
        } catch SMCError.missingKey {
            return .unavailable
        } catch SMCError.serviceUnavailable {
            return .unsupported
        } catch {
            connection = nil
            telemetryCache = CSMCTelemetryCache()
            return .unavailable
        }
    }

    static func modelIdentifier() -> String {
        systemString("hw.model") ?? String(localized: "未知机型")
    }

    private static func systemString(_ name: String) -> String? {
        var size = 0
        guard sysctlbyname(name, nil, &size, nil, 0) == 0, (2...256).contains(size) else {
            return nil
        }
        var bytes = [UInt8](repeating: 0, count: size)
        guard sysctlbyname(name, &bytes, &size, nil, 0) == 0,
            (2...bytes.count).contains(size), bytes[size - 1] == 0
        else { return nil }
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
            guard let celsius = smcProximityTemperature()?.celsius else { return nil }
            return TemperatureReading(label: String(localized: "CPU 邻近温度"), celsius: celsius)
        #endif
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
