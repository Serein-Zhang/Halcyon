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

        package var title: String { title(language: nil) }

        fileprivate func title(language: Locale?) -> String {
            var title: LocalizedStringResource
            switch self {
            case .temperature: title = LocalizedStringResource("主温度")
            case .sensor: title = LocalizedStringResource("指定传感器")
            case .fastestFan: title = LocalizedStringResource("最快风扇")
            case .fan: title = LocalizedStringResource("指定风扇")
            case .systemPower: title = LocalizedStringResource("系统功耗")
            case .cpu: title = LocalizedStringResource("CPU 占用")
            case .memory: title = LocalizedStringResource("内存占用")
            case .gpu: title = LocalizedStringResource("GPU 占用")
            case .battery: title = LocalizedStringResource("电池电量")
            case .networkDownload: title = LocalizedStringResource("网络下载")
            case .networkUpload: title = LocalizedStringResource("网络上传")
            }
            if let language { title.locale = language }
            return String(localized: title)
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
package struct StatusItemsPresentation: Equatable {
    package struct Part: Equatable {
        package enum Reservation: Equatable {
            case sample(String)
            /// Different units and rounding rules can produce equally long but optically different strings.
            case alternatives([String])
        }

        package let symbol: String
        package let label: String
        package let reading: String
        package let reservation: Reservation
        package let accessibilityValue: String
        package var value: String { label + reading }
    }

    /// A cache boundary for measured status-item widths. Readings may change inside this context;
    /// changing the selected items or their formatting starts a fresh reservation.
    package struct ReservationContext: Equatable {
        package let items: [StatusItemsConfiguration.Item]
        package let layout: StatusItemsConfiguration.Layout
        package let showIcons: Bool
        package let showUnits: Bool
        package let unit: TemperatureUnit
        package let localeIdentifier: String
        package let languageIdentifier: String?
    }

    package let lines: [[Part]]
    package let showIcons: Bool
    package fileprivate(set) var fanRatings: FanRatings?
    package let reservationContext: ReservationContext?
    package var text: String {
        lines.map { $0.map(\.value).joined(separator: "  ") }.joined(separator: "\n")
    }
    package var accessibilityText: String {
        lines.joined().lazy.map(\.accessibilityValue).joined(separator: ", ")
    }

    package init(
        lines: [[Part]], showIcons: Bool, reservationContext: ReservationContext? = nil
    ) {
        self.lines = lines
        self.showIcons = showIcons
        self.reservationContext = reservationContext
    }

    /// Fan inventory changes can update cached width reservations without changing the image.
    package func hasSameImageContent(as other: Self) -> Bool {
        guard showIcons == other.showIcons, reservationContext == other.reservationContext,
            lines.count == other.lines.count
        else { return false }
        for (line, otherLine) in zip(lines, other.lines) {
            guard line.count == otherLine.count else { return false }
            for (part, otherPart) in zip(line, otherLine) {
                guard part.symbol == otherPart.symbol, part.label == otherPart.label,
                    part.reading == otherPart.reading, part.reservation == otherPart.reservation
                else { return false }
            }
        }
        return true
    }
}

/// Ratings describe the inventory, never the last observed RPM. A later partial sample can omit
/// a rating, but it must not transfer one between models or between physical fan IDs.
package struct FanRatings: Equatable {
    fileprivate let model: String
    fileprivate let maximumRPMByID: [Int: Double]
    fileprivate let fanless: Bool
}

package enum StatusItemsText {
    /// Number formatting follows the user's region; a nil language follows the app bundle's language.
    /// Pass the previous presentation on this machine to keep rated widths over transient missing samples.
    package static func make(
        _ snapshot: HardwareSnapshot?, configuration: StatusItemsConfiguration,
        unit: TemperatureUnit, locale: Locale = .current, language: Locale? = nil,
        previous: StatusItemsPresentation? = nil
    ) -> StatusItemsPresentation {
        let showsFastest = configuration.items.contains { $0.kind == .fastestFan }
        let hasFan = showsFastest || configuration.items.contains { $0.kind == .fan }
        let ratings = hasFan ? fanRatings(snapshot, previous: previous?.fanRatings) : nil
        let fastestRating = showsFastest ? ratings?.maximumRPMByID.values.max() : nil
        let parts = configuration.items.map { item in
            part(
                item, snapshot: snapshot, ratedRPM: item.kind == .fastestFan
                    ? fastestRating : ratings?.maximumRPMByID[item.fanID],
                knownFanless: ratings?.fanless == true, unit: unit, showUnits: configuration.showUnits,
                locale: locale, language: language)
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
        var presentation = StatusItemsPresentation(
            lines: lines, showIcons: configuration.showIcons,
            reservationContext: .init(
                items: configuration.items, layout: configuration.layout,
                showIcons: configuration.showIcons, showUnits: configuration.showUnits,
                unit: unit, localeIdentifier: locale.identifier,
                languageIdentifier: language?.identifier))
        presentation.fanRatings = ratings
        return presentation
    }



    private static func fanRatings(_ snapshot: HardwareSnapshot?, previous: FanRatings?) -> FanRatings? {
        guard let snapshot else { return previous }
        let previous = previous?.model == snapshot.model ? previous : nil
        switch snapshot.fans {
        case .fanless:
            return FanRatings(model: snapshot.model, maximumRPMByID: [:], fanless: true)
        case .available(let fans) where !fans.isEmpty:
            var ratings = previous?.maximumRPMByID ?? [:]
            var matchingCount = 0
            for fan in fans {
                if let current = validRPM(fan.maximumRPM), current > 0, current != ratings[fan.id] {
                    ratings[fan.id] = current
                }
                if ratings[fan.id] != nil { matchingCount += 1 }
            }
            if matchingCount < ratings.count {
                ratings = ratings.filter { id, _ in fans.contains { $0.id == id } }
            }
            return ratings.isEmpty ? nil : FanRatings(model: snapshot.model, maximumRPMByID: ratings, fanless: false)
        case .available, .unavailable, .unsupported, .notSampled:
            return previous
        }
    }

    private static func part(
        _ item: StatusItemsConfiguration.Item, snapshot: HardwareSnapshot?, ratedRPM: Double?,
        knownFanless: Bool, unit: TemperatureUnit, showUnits: Bool, locale: Locale, language: Locale?
    ) -> StatusItemsPresentation.Part {
        var label = ""
        let reading: String
        let reservation: StatusItemsPresentation.Part.Reservation
        let accessibleValue: String
        var name = item.kind == .fan ? "" : item.kind.title(language: language)
        switch item.kind {
        case .temperature, .sensor:
            let sensor = snapshot?.sensors.first { $0.id == item.sensorID }
            let celsius = item.kind == .temperature ? snapshot?.primaryTemperature?.celsius : sensor?.celsius
            let number: String
            if let celsius, celsius.isFinite, unit.value(fromCelsius: celsius).isFinite {
                number = DisplayFormat.temperatureValue(celsius, unit: unit, fractionDigits: 0, locale: locale)
            } else {
                number = DisplayFormat.unavailable
            }
            reading = withUnit(number, unit.symbol, show: showUnits, separator: "")
            accessibleValue = withUnit(number, unit.symbol, show: true, separator: "")
            // The platform accepts −20…125 °C. Reserve a decimal place without changing the displayed precision.
            let sample = DisplayFormat.temperatureValue(125, unit: unit, fractionDigits: 1, locale: locale)
            reservation = .sample(withUnit(sample, unit.symbol, show: showUnits, separator: ""))
            if item.kind == .sensor {
                if let sensor { name = sensor.name + " · " + sensor.source }
                else if !item.sensorID.isEmpty { name += " " + item.sensorID }
            } else if let snapshot {
                name += " · " + snapshot.primaryTemperatureSource.title
            }
        case .fastestFan, .fan:
            let rpm: Double?
            let fanless: Bool
            switch snapshot?.fans {
            case .fanless:
                fanless = true
                rpm = nil
            case .available(let fans):
                fanless = false
                if item.kind == .fastestFan {
                    var fastest: Double?
                    for fan in fans {
                        guard let current = validRPM(fan.rpm) else {
                            fastest = nil
                            break
                        }
                        fastest = max(fastest ?? current, current)
                    }
                    rpm = fastest
                } else {
                    rpm = validRPM(fans.first { $0.id == item.fanID }?.rpm)
                }
            case .unavailable, .unsupported, .notSampled, .none:
                fanless = false
                rpm = nil
            }
            if fanless || knownFanless {
                var resource = LocalizedStringResource("无风扇")
                if let language { resource.locale = language }
                let noFan = String(localized: resource)
                reading = fanless ? noFan : DisplayFormat.unavailable
                accessibleValue = reading
                reservation = .sample(noFan)
            } else {
                let number = DisplayFormat.rpmValue(rpm, locale: locale)
                reading = withUnit(number, "RPM", show: showUnits)
                accessibleValue = withUnit(number, "RPM", show: true)
                // An unknown Mac fan rating still needs a bounded reserve; 20k is above ordinary
                // chassis fan speeds. Do not let that fallback override a known rating.
                let maximum = ratedRPM ?? 20_000
                let sample = maximum.rounded() < 10 ? "<1" : DisplayFormat.rpmValue(maximum, locale: locale)
                reservation = .sample(withUnit(sample, "RPM", show: showUnits))
            }
            if item.kind == .fan {
                let number = item.fanID >= 0 && item.fanID < Int.max ? item.fanID + 1 : item.fanID
                label = "F\(number) "
                var resource = LocalizedStringResource("风扇 \(number)")
                if let language { resource.locale = language }
                name = String(localized: resource)
            }
        case .systemPower:
            let watts = snapshot?.power.systemWatts
            let number: String
            if let watts, watts.isFinite, watts >= 0 {
                number = DisplayFormat.number(watts, fractionDigits: 0, locale: locale)
            } else {
                number = DisplayFormat.unavailable
            }
            reading = withUnit(number, "W", show: showUnits)
            accessibleValue = withUnit(number, "W", show: true)
            // Three digits cover Mac system power with headroom; larger readings are still shown in full.
            let sample = DisplayFormat.number(999, fractionDigits: 0, locale: locale)
            reservation = .sample(withUnit(sample, "W", show: showUnits))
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
            switch item.kind {
            case .cpu: label = "CPU "
            case .memory: label = "MEM "
            case .gpu: label = "GPU "
            case .battery: label = "BAT "
            default: break
            }
            reading = withUnit(number, "%", show: showUnits, separator: "")
            accessibleValue = withUnit(number, "%", show: true, separator: "")
            let sample = DisplayFormat.number(100, fractionDigits: 0, locale: locale)
            reservation = .sample(withUnit(sample, "%", show: showUnits, separator: ""))
        case .networkDownload, .networkUpload:
            let rate = item.kind == .networkDownload
                ? snapshot?.system?.networkDownloadBytesPerSecond
                : snapshot?.system?.networkUploadBytesPerSecond
            let (number, rateUnit) = rateValue(rate, locale: locale)
            label = item.kind == .networkDownload ? "↓" : "↑"
            reading = withUnit(number, rateUnit, show: showUnits)
            accessibleValue = withUnit(number, rateUnit, show: true)
            reservation = networkReservation(showUnits: showUnits, locale: locale)
        }
        let spokenValue: String
        if accessibleValue == DisplayFormat.unavailable {
            var resource = LocalizedStringResource("暂无读数")
            if let language { resource.locale = language }
            spokenValue = String(localized: resource)
        } else {
            spokenValue = accessibleValue
        }
        return StatusItemsPresentation.Part(
            symbol: item.kind.symbol, label: label, reading: reading, reservation: reservation,
            accessibilityValue: name + " " + spokenValue)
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

    private static let rateUnits = ["B/s", "KB/s", "MB/s", "GB/s", "TB/s"]

    private static func networkReservation(
        showUnits: Bool, locale: Locale
    ) -> StatusItemsPresentation.Part.Reservation {
        // The existing format can round just below a boundary to 1,000 or 10.0 without changing units.
        let whole = DisplayFormat.number(1000, fractionDigits: 0, locale: locale)
        let fractional = DisplayFormat.number(10, fractionDigits: 1, locale: locale)
        guard showUnits else { return .alternatives([whole, fractional]) }
        var samples = [withUnit(whole, rateUnits[0], show: true)]
        for unit in rateUnits.dropFirst() {
            samples.append(withUnit(whole, unit, show: true))
            samples.append(withUnit(fractional, unit, show: true))
        }
        return .alternatives(samples)
    }

    private static func rateValue(_ rate: Double?, locale: Locale) -> (String, String) {
        guard let rate, rate.isFinite, rate >= 0 else { return (DisplayFormat.unavailable, "") }
        var scaled = rate
        var index = 0
        while scaled >= 1000 && index < rateUnits.count - 1 {
            scaled /= 1000
            index += 1
        }
        let digits = index > 0 && scaled < 10 ? 1 : 0
        return (DisplayFormat.number(scaled, fractionDigits: digits, locale: locale), rateUnits[index])
    }
}
