import Foundation
import HalcyonPlatform

package enum ExtensionTrigger: String, Sendable {
    case schedule
    case manual
    case action
}

package enum ExtensionLocale: String, Sendable {
    case simplifiedChinese = "zh-Hans"
    case english = "en"

    package static var current: Self {
        for localization in Bundle.main.preferredLocalizations {
            if localization == "zh-Hans" || localization.hasPrefix("zh-Hans-") {
                return .simplifiedChinese
            }
            if localization == "en" || localization.hasPrefix("en-") {
                return .english
            }
        }

        let language = Locale.preferredLanguages.first ?? Locale.current.identifier
        return language.hasPrefix("zh") ? .simplifiedChinese : .english
    }
}

package struct ExtensionRequest: Encodable, Sendable {
    package let trigger: ExtensionTrigger
    package let action: String?
    package let locale: ExtensionLocale
    package let halcyonVersion: String
    package let readings: ExtensionReadings?

    package init(
        trigger: ExtensionTrigger, action: String?, locale: ExtensionLocale,
        halcyonVersion: String, readings: ExtensionReadings?
    ) {
        self.trigger = trigger
        self.action = action
        self.locale = locale
        self.halcyonVersion = halcyonVersion
        self.readings = readings
    }

    package func encoded() throws -> Data {
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .iso8601
        return try encoder.encode(self)
    }

    package func encode(to encoder: Encoder) throws {
        var container = encoder.container(keyedBy: CodingKeys.self)
        try container.encode(1, forKey: .schema)
        try container.encode(trigger.rawValue, forKey: .trigger)
        if let action {
            try container.encode(action, forKey: .action)
        } else {
            try container.encodeNil(forKey: .action)
        }
        try container.encode(locale.rawValue, forKey: .locale)
        try container.encode(halcyonVersion, forKey: .halcyonVersion)
        if let readings {
            try container.encode(readings, forKey: .readings)
        } else {
            try container.encodeNil(forKey: .readings)
        }
    }

    private enum CodingKeys: String, CodingKey {
        case schema
        case trigger
        case action
        case locale
        case halcyonVersion
        case readings
    }
}

package struct ExtensionReadings: Encodable, Sendable {
    private let sampledAt: Date
    private let cpu: CPU
    private let memory: Memory
    private let temperature: Temperature
    private let thermalPressure: String?
    private let fans: Fans
    private let power: Power
    private let battery: Battery

    package init(snapshot: HardwareSnapshot) {
        sampledAt = snapshot.sampledAt
        cpu = CPU(usage: snapshot.cpuUsage)
        memory = Memory(
            usedBytes: snapshot.system?.memoryUsedBytes,
            totalBytes: snapshot.system?.memoryTotalBytes)
        temperature = Temperature(
            celsius: snapshot.temperature?.celsius,
            source: snapshot.temperature?.sensorSource)

        switch snapshot.pressure {
        case .nominal, .fair, .serious, .critical:
            thermalPressure = snapshot.pressure.rawValue
        case .unknown:
            thermalPressure = nil
        }

        switch snapshot.fans {
        case .available(let readings):
            fans = Fans(
                state: .available,
                items: readings.map { Fan(index: $0.id, rpm: $0.rpm) })
        case .fanless:
            fans = Fans(state: .fanless, items: [])
        case .unavailable:
            fans = Fans(state: .unavailable, items: nil)
        case .unsupported:
            fans = Fans(state: .unsupported, items: nil)
        case .notSampled:
            fans = Fans(state: .notSampled, items: nil)
        }

        let batteryState: ExtensionBatteryState
        let batteryReadings: HalcyonPlatform.BatteryReadings?
        switch snapshot.power.batteryPresence {
        case .present:
            batteryState = .present
            batteryReadings = snapshot.power.battery
        case .absent:
            batteryState = .absent
            batteryReadings = nil
        case .unreadable:
            batteryState = .unreadable
            batteryReadings = nil
        case .unsampled:
            batteryState = .notSampled
            batteryReadings = nil
        }
        battery = Battery(
            state: batteryState,
            level: batteryReadings?.chargePercent.map { $0 / 100 },
            charging: batteryReadings?.isCharging,
            pluggedIn: batteryReadings?.externalConnected)
        power = Power(systemWatts: snapshot.power.systemWatts)
    }

    package func encode(to encoder: Encoder) throws {
        var container = encoder.container(keyedBy: CodingKeys.self)
        try container.encode(sampledAt, forKey: .sampledAt)
        try container.encode(cpu, forKey: .cpu)
        try container.encode(memory, forKey: .memory)
        try container.encode(temperature, forKey: .temperature)
        if let thermalPressure {
            try container.encode(thermalPressure, forKey: .thermalPressure)
        } else {
            try container.encodeNil(forKey: .thermalPressure)
        }
        try container.encode(fans, forKey: .fans)
        try container.encode(power, forKey: .power)
        try container.encode(battery, forKey: .battery)
    }

    private enum CodingKeys: String, CodingKey {
        case sampledAt
        case cpu
        case memory
        case temperature
        case thermalPressure
        case fans
        case power
        case battery
    }

    private struct CPU: Encodable, Sendable {
        let usage: Double?

        func encode(to encoder: Encoder) throws {
            var container = encoder.container(keyedBy: CodingKeys.self)
            if let usage {
                try container.encode(usage, forKey: .usage)
            } else {
                try container.encodeNil(forKey: .usage)
            }
        }

        private enum CodingKeys: String, CodingKey {
            case usage
        }
    }

    private struct Memory: Encodable, Sendable {
        let usedBytes: UInt64?
        let totalBytes: UInt64?

        func encode(to encoder: Encoder) throws {
            var container = encoder.container(keyedBy: CodingKeys.self)
            if let usedBytes {
                try container.encode(usedBytes, forKey: .usedBytes)
            } else {
                try container.encodeNil(forKey: .usedBytes)
            }
            if let totalBytes {
                try container.encode(totalBytes, forKey: .totalBytes)
            } else {
                try container.encodeNil(forKey: .totalBytes)
            }
        }

        private enum CodingKeys: String, CodingKey {
            case usedBytes
            case totalBytes
        }
    }

    private struct Temperature: Encodable, Sendable {
        let celsius: Double?
        let source: String?

        func encode(to encoder: Encoder) throws {
            var container = encoder.container(keyedBy: CodingKeys.self)
            if let celsius {
                try container.encode(celsius, forKey: .celsius)
            } else {
                try container.encodeNil(forKey: .celsius)
            }
            if let source {
                try container.encode(source, forKey: .source)
            } else {
                try container.encodeNil(forKey: .source)
            }
        }

        private enum CodingKeys: String, CodingKey {
            case celsius
            case source
        }
    }

    private enum ExtensionFanState: String, Sendable {
        case available
        case fanless
        case unavailable
        case unsupported
        case notSampled
    }

    private struct Fans: Encodable, Sendable {
        let state: ExtensionFanState
        let items: [Fan]?

        func encode(to encoder: Encoder) throws {
            var container = encoder.container(keyedBy: CodingKeys.self)
            try container.encode(state.rawValue, forKey: .state)
            if let items {
                try container.encode(items, forKey: .items)
            } else {
                try container.encodeNil(forKey: .items)
            }
        }

        private enum CodingKeys: String, CodingKey {
            case state
            case items
        }
    }

    private struct Fan: Encodable, Sendable {
        let index: Int
        let rpm: Double?

        func encode(to encoder: Encoder) throws {
            var container = encoder.container(keyedBy: CodingKeys.self)
            try container.encode(index, forKey: .index)
            if let rpm {
                try container.encode(rpm, forKey: .rpm)
            } else {
                try container.encodeNil(forKey: .rpm)
            }
        }

        private enum CodingKeys: String, CodingKey {
            case index
            case rpm
        }
    }

    private struct Power: Encodable, Sendable {
        let systemWatts: Double?

        func encode(to encoder: Encoder) throws {
            var container = encoder.container(keyedBy: CodingKeys.self)
            if let systemWatts {
                try container.encode(systemWatts, forKey: .systemWatts)
            } else {
                try container.encodeNil(forKey: .systemWatts)
            }
        }

        private enum CodingKeys: String, CodingKey {
            case systemWatts
        }
    }

    private enum ExtensionBatteryState: String, Sendable {
        case present
        case absent
        case unreadable
        case notSampled
    }

    private struct Battery: Encodable, Sendable {
        let state: ExtensionBatteryState
        let level: Double?
        let charging: Bool?
        let pluggedIn: Bool?

        func encode(to encoder: Encoder) throws {
            var container = encoder.container(keyedBy: CodingKeys.self)
            try container.encode(state.rawValue, forKey: .state)
            if let level {
                try container.encode(level, forKey: .level)
            } else {
                try container.encodeNil(forKey: .level)
            }
            if let charging {
                try container.encode(charging, forKey: .charging)
            } else {
                try container.encodeNil(forKey: .charging)
            }
            if let pluggedIn {
                try container.encode(pluggedIn, forKey: .pluggedIn)
            } else {
                try container.encodeNil(forKey: .pluggedIn)
            }
        }

        private enum CodingKeys: String, CodingKey {
            case state
            case level
            case charging
            case pluggedIn
        }
    }
}
