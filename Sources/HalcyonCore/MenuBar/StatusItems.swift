import Foundation
import HalcyonPlatform

/// The ordered, independently configurable readings shown alongside the app's menu-bar mark.
package struct StatusItemsConfiguration: Codable, Equatable {
    package static let defaultsKey = "halcyon.settings.statusItems"

    package enum Layout: String, CaseIterable, Codable, Identifiable {
        case singleLine, twoLines

        package var id: Self { self }

        package var title: String {
            switch self {
            case .singleLine: String(localized: "单行")
            case .twoLines: String(localized: "双行紧凑")
            }
        }
    }

    package enum Kind: String, CaseIterable, Codable, Identifiable {
        case temperature, sensor, fastestFan, fan, systemPower
        case cpu, memory, gpu, battery, networkDownload, networkUpload

        package var id: Self { self }

        package var title: String {
            switch self {
            case .temperature: String(localized: "主温度")
            case .sensor: String(localized: "指定传感器")
            case .fastestFan: String(localized: "最快风扇")
            case .fan: String(localized: "指定风扇")
            case .systemPower: String(localized: "系统功耗")
            case .cpu: String(localized: "CPU 占用")
            case .memory: String(localized: "内存占用")
            case .gpu: String(localized: "GPU 占用")
            case .battery: String(localized: "电池电量")
            case .networkDownload: String(localized: "网络下载")
            case .networkUpload: String(localized: "网络上传")
            }
        }

        package var symbol: String {
            switch self {
            case .temperature, .sensor: "thermometer.medium"
            case .fastestFan, .fan: "fanblades"
            case .systemPower: "bolt"
            case .cpu: "cpu"
            case .memory: "memorychip"
            case .gpu: "display"
            case .battery: "battery.100percent"
            case .networkDownload: "arrow.down"
            case .networkUpload: "arrow.up"
            }
        }
    }

    package struct Item: Codable, Equatable, Identifiable {
        package var id: UUID
        package var kind: Kind
        /// The stable `hid:…` or `smc:…` sensor ID, including the source prefix.
        package var sensorID: String
        /// The actual SMC fan index, not its position in the list of readings.
        package var fanID: Int

        package init(id: UUID = UUID(), kind: Kind, sensorID: String = "", fanID: Int = 0) {
            self.id = id
            self.kind = kind
            self.sensorID = sensorID
            self.fanID = fanID
        }
    }

    package var items: [Item]
    package var layout: Layout = .singleLine
    package var showIcons = false
    package var showUnits = true

    package init(
        items: [Item], layout: Layout = .singleLine, showIcons: Bool = false,
        showUnits: Bool = true
    ) {
        self.items = items
        self.layout = layout
        self.showIcons = showIcons
        self.showUnits = showUnits
    }

    /// A stored configuration wins even if it contains no items (the icon-only setting).
    /// Missing configurations are migrated once; an unreadable stored value is never overwritten
    /// just by loading it, so a later compatible version can still recover it.
    package static func load(defaults: UserDefaults = .standard) -> Self {
        if defaults.object(forKey: defaultsKey) != nil {
            if let stored = defaults.string(forKey: defaultsKey), let decoded = decode(stored) {
                return decoded
            }
            return migrated(from: defaults)
        }
        let result = migrated(from: defaults)
        result.save(defaults: defaults)
        return result
    }

    package func save(defaults: UserDefaults = .standard) {
        guard let data = try? JSONEncoder().encode(self),
            let string = String(data: data, encoding: .utf8)
        else { return }
        defaults.set(string, forKey: Self.defaultsKey)
    }

    /// Only raw sensors actually present in the ordered list require background SMC reads.
    package var referencedSMCKeys: Set<String> {
        Set(items.compactMap { item in
            guard item.kind == .sensor, item.sensorID.hasPrefix("smc:") else { return nil }
            let key = String(item.sensorID.dropFirst(4))
            return key.isEmpty ? nil : key
        })
    }

    /// Keep sampling any readings explicitly selected for the menu bar.
    package var samplingGroups: SamplingGroups {
        var groups: SamplingGroups = []
        for item in items {
            switch item.kind {
            case .temperature:
                break
            case .sensor:
                if item.sensorID.hasPrefix("hid:") { groups.insert(.auxiliarySensors) }
            case .fastestFan, .fan:
                groups.insert(.fans)
            case .systemPower:
                groups.insert(.smcPower)
            case .battery:
                groups.insert(.battery)
            case .cpu, .memory, .gpu, .networkDownload, .networkUpload:
                groups.insert(.systemMetrics)
            }
        }
        return groups
    }

    /// Used by the settings view before its first appearance without modifying defaults in body.
    package static func decode(_ stored: String) -> Self? {
        guard let data = stored.data(using: .utf8) else { return nil }
        return try? JSONDecoder().decode(Self.self, from: data)
    }

    package static func migrated(from defaults: UserDefaults) -> Self {
        let display = defaults.string(forKey: SettingsKey.menuBarDisplay)
            .flatMap(MenuBarDisplay.init(rawValue:)) ?? AppSettings.standard.menuBarDisplay
        let sensorID = defaults.string(forKey: SettingsKey.menuBarSensorID) ?? ""
        let kinds: [Kind]
        switch display {
        case .iconOnly: kinds = []
        case .temperature: kinds = [.temperature]
        case .temperatureAndRPM: kinds = [.temperature, .fastestFan]
        case .temperatureAndPower: kinds = [.temperature, .systemPower]
        case .selectedSensor: kinds = [.sensor]
        case .selectedSensorAndRPM: kinds = [.sensor, .fastestFan]
        }
        // Stable IDs also keep fallback values comparable if an existing blob is unreadable.
        let legacyIDs = [
            UUID(uuidString: "00000000-0000-0000-0000-000000000001")!,
            UUID(uuidString: "00000000-0000-0000-0000-000000000002")!,
        ]
        return Self(items: kinds.enumerated().map { index, kind in
            Item(id: legacyIDs[index], kind: kind, sensorID: kind == .sensor ? sensorID : "")
        })
    }
}

/// Render-independent output: `text` is suitable for copying and `accessibilityText` expands
/// each reading's name and units. The app delegate adds the app's own accessibility prefix.
package struct StatusItemsPresentation {
    package struct Part {
        package let symbol: String
        package let value: String
        package let accessibilityValue: String
    }

    package let lines: [[Part]]
    package let showIcons: Bool

    package var text: String {
        lines.map { $0.map(\.value).joined(separator: "  ") }.joined(separator: "\n")
    }

    package var accessibilityText: String {
        lines.flatMap { $0 }.map(\.accessibilityValue).joined(separator: ", ")
    }
}

package enum StatusItemsText {
    package static func make(
        _ snapshot: HardwareSnapshot?, configuration: StatusItemsConfiguration,
        unit: TemperatureUnit, locale: Locale = .current
    ) -> StatusItemsPresentation {
        let parts = configuration.items.map { item in
            part(item, snapshot: snapshot, unit: unit, showUnits: configuration.showUnits, locale: locale)
        }
        let lines: [[StatusItemsPresentation.Part]]
        if parts.isEmpty {
            lines = []
        } else if configuration.layout == .twoLines && parts.count > 1 {
            let split = (parts.count + 1) / 2
            lines = [Array(parts[..<split]), Array(parts[split...])]
        } else {
            lines = [parts]
        }
        return StatusItemsPresentation(lines: lines, showIcons: configuration.showIcons)
    }

    private static func part(
        _ item: StatusItemsConfiguration.Item, snapshot: HardwareSnapshot?, unit: TemperatureUnit,
        showUnits: Bool, locale: Locale
    ) -> StatusItemsPresentation.Part {
        let value: String
        let accessibleValue: String
        var name = item.kind.title
        switch item.kind {
        case .temperature, .sensor:
            let sensor = snapshot?.sensors.first { $0.id == item.sensorID }
            let celsius = item.kind == .temperature ? snapshot?.temperature?.celsius : sensor?.celsius
            let number: String
            if let celsius, celsius.isFinite, unit.value(fromCelsius: celsius).isFinite {
                number = DisplayFormat.temperatureValue(celsius, unit: unit, fractionDigits: 0, locale: locale)
            } else {
                number = DisplayFormat.unavailable
            }
            value = withUnit(number, unit.symbol, show: showUnits, separator: "")
            accessibleValue = withUnit(number, unit.symbol, show: true, separator: "")
            if item.kind == .sensor {
                if let sensor { name = sensor.name + " · " + sensor.source }
                else if !item.sensorID.isEmpty { name += " " + item.sensorID }
            }
        case .fastestFan, .fan:
            let rpm: Double?
            var fanless = false
            switch snapshot?.fans {
            case .fanless:
                fanless = true
                rpm = nil
            case .available(let fans):
                if item.kind == .fastestFan {
                    let valid = fans.compactMap { validRPM($0.rpm) }
                    rpm = !fans.isEmpty && valid.count == fans.count ? valid.max() : nil
                } else {
                    rpm = validRPM(fans.first { $0.id == item.fanID }?.rpm)
                }
            case .unavailable, .unsupported, .notSampled, .none:
                rpm = nil
            }
            let number = fanless ? String(localized: "无风扇") : DisplayFormat.rpmValue(rpm, locale: locale)
            let suffix = fanless ? "" : "RPM"
            value = withUnit(number, suffix, show: showUnits)
            accessibleValue = withUnit(number, suffix, show: true)
            if item.kind == .fan {
                let number = item.fanID >= 0 && item.fanID < Int.max ? item.fanID + 1 : item.fanID
                name = String(localized: "风扇 \(number)")
            }
        case .systemPower:
            let watts = snapshot?.power.systemWatts
            let number: String
            if let watts, watts.isFinite, watts >= 0 {
                number = DisplayFormat.number(watts, fractionDigits: 0, locale: locale)
            } else {
                number = DisplayFormat.unavailable
            }
            value = withUnit(number, "W", show: showUnits)
            accessibleValue = withUnit(number, "W", show: true)
        case .cpu, .memory, .gpu, .battery:
            let percent: Double?
            switch item.kind {
            case .cpu: percent = (snapshot?.cpuUsage ?? snapshot?.system?.cpuUsage).map { $0 * 100 }
            case .memory:
                if let used = snapshot?.system?.memoryUsedBytes,
                    let total = snapshot?.system?.memoryTotalBytes, total > 0, used <= total
                {
                    percent = Double(used) / Double(total) * 100
                } else {
                    percent = nil
                }
            case .gpu: percent = snapshot?.system?.gpuUsagePercent
            case .battery: percent = snapshot?.power.battery?.chargePercent
            default: percent = nil
            }
            let number: String
            if let percent, percent.isFinite, (0...100).contains(percent) {
                number = DisplayFormat.number(percent, fractionDigits: 0, locale: locale)
            } else {
                number = DisplayFormat.unavailable
            }
            let prefix: String
            switch item.kind {
            case .cpu: prefix = "CPU "
            case .memory: prefix = "MEM "
            case .gpu: prefix = "GPU "
            case .battery: prefix = "BAT "
            default: prefix = ""
            }
            value = prefix + withUnit(number, "%", show: showUnits, separator: "")
            accessibleValue = withUnit(number, "%", show: true, separator: "")
        case .networkDownload, .networkUpload:
            let rate = item.kind == .networkDownload
                ? snapshot?.system?.networkDownloadBytesPerSecond
                : snapshot?.system?.networkUploadBytesPerSecond
            let (number, rateUnit) = rateValue(rate, locale: locale)
            let direction = item.kind == .networkDownload ? "↓" : "↑"
            value = direction + withUnit(number, rateUnit, show: showUnits, separator: " ")
            accessibleValue = withUnit(number, rateUnit, show: true, separator: " ")
        }
        let displayed: String
        if item.kind == .fan {
            let number = item.fanID >= 0 && item.fanID < Int.max ? item.fanID + 1 : item.fanID
            displayed = "F\(number) " + value
        } else {
            displayed = value
        }
        return StatusItemsPresentation.Part(
            symbol: item.kind.symbol, value: displayed, accessibilityValue: name + " " + accessibleValue)
    }

    private static func validRPM(_ value: Double?) -> Double? {
        guard let value, value.isFinite, value >= 0, value.rounded() < Double(Int.max) else { return nil }
        return value
    }

    private static func withUnit(
        _ number: String, _ unit: String, show: Bool, separator: String = " "
    ) -> String {
        guard show, number != DisplayFormat.unavailable, !unit.isEmpty else { return number }
        return number + separator + unit
    }

    private static func rateValue(_ rate: Double?, locale: Locale) -> (String, String) {
        guard let rate, rate.isFinite, rate >= 0 else { return (DisplayFormat.unavailable, "") }
        let units = ["B/s", "KB/s", "MB/s", "GB/s", "TB/s"]
        var scaled = rate
        var index = 0
        while scaled >= 1000 && index < units.count - 1 {
            scaled /= 1000
            index += 1
        }
        let digits = index > 0 && scaled < 10 ? 1 : 0
        return (DisplayFormat.number(scaled, fractionDigits: digits, locale: locale), units[index])
    }
}
