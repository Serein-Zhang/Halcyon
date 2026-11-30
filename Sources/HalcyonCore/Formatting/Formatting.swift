import Foundation
import HalcyonPlatform

/// User-selected display unit. Readings are stored, compared and alerted on in °C.
package enum TemperatureUnit: String, CaseIterable, Identifiable, Sendable {
    case celsius
    case fahrenheit

    package var id: Self { self }

    package var symbol: String {
        switch self {
        case .celsius: "°C"
        case .fahrenheit: "°F"
        }
    }

    package var title: String {
        switch self {
        case .celsius: String(localized: "摄氏 °C")
        case .fahrenheit: String(localized: "华氏 °F")
        }
    }

    package func value(fromCelsius celsius: Double) -> Double {
        switch self {
        case .celsius: celsius
        case .fahrenheit: celsius * 9 / 5 + 32
        }
    }

    package func celsius(fromValue value: Double) -> Double {
        switch self {
        case .celsius: value
        case .fahrenheit: (value - 32) * 5 / 9
        }
    }
}

/// Display strings. Unknown or unreadable values render as “—”, never as zero.
package enum DisplayFormat {
    package static let unavailable = "—"

    package static func number(_ value: Double, fractionDigits: Int, locale: Locale = .current) -> String {
        value.formatted(.number.precision(.fractionLength(fractionDigits)).locale(locale))
    }

    package static func temperatureValue(
        _ celsius: Double?, unit: TemperatureUnit, fractionDigits: Int = 1, locale: Locale = .current
    ) -> String {
        guard let celsius, celsius.isFinite else { return unavailable }
        return number(unit.value(fromCelsius: celsius), fractionDigits: fractionDigits, locale: locale)
    }

    package static func temperature(
        _ celsius: Double?, unit: TemperatureUnit, fractionDigits: Int = 1, locale: Locale = .current
    ) -> String {
        guard let celsius, celsius.isFinite else { return unavailable }
        return "\(temperatureValue(celsius, unit: unit, fractionDigits: fractionDigits, locale: locale)) \(unit.symbol)"
    }

    /// Whole RPM with grouping. A real zero stays “0”; a non-zero reading below 1 shows “<1”.
    package static func rpmValue(_ rpm: Double?, locale: Locale = .current) -> String {
        guard let rpm, rpm.isFinite, rpm >= 0 else { return unavailable }
        if rpm == 0 { return "0" }
        if rpm < 1 { return "<1" }
        return Self.rpm(Int(rpm.rounded()), locale: locale)
    }

    package static func rpm(_ value: Int, locale: Locale = .current) -> String {
        value.formatted(.number.grouping(.automatic).locale(locale))
    }

    package static func rpm(_ rpm: Double?, locale: Locale = .current) -> String {
        let value = rpmValue(rpm, locale: locale)
        return value == unavailable ? unavailable : "\(value) RPM"
    }

    package static func wattsValue(_ watts: Double?, locale: Locale = .current) -> String {
        guard let watts, watts.isFinite, watts >= 0 else { return unavailable }
        return number(watts, fractionDigits: 1, locale: locale)
    }

    package static func watts(_ watts: Double?, locale: Locale = .current) -> String {
        let value = wattsValue(watts, locale: locale)
        return value == unavailable ? unavailable : "\(value) W"
    }

    package static func percentValue(_ fraction: Double?, locale: Locale = .current) -> String {
        guard let fraction, fraction.isFinite, fraction >= 0 else { return unavailable }
        return number(fraction * 100, fractionDigits: 0, locale: locale)
    }

    package static func percent(_ fraction: Double?, locale: Locale = .current) -> String {
        let value = percentValue(fraction, locale: locale)
        return value == unavailable ? unavailable : "\(value)%"
    }

    /// Each fan's target in fan order, e.g. “5,100 / 4,800 RPM”.
    package static func targets(_ targets: [Int: Int], locale: Locale = .current) -> String {
        guard !targets.isEmpty else { return unavailable }
        return targets.sorted { $0.key < $1.key }
            .map { rpm($0.value, locale: locale) }
            .joined(separator: " / ") + " RPM"
    }
}

extension ThermalPressure {
    package var title: String {
        switch self {
        case .nominal: String(localized: "正常")
        case .fair: String(localized: "轻度")
        case .serious: String(localized: "严重")
        case .critical: String(localized: "危急")
        case .unknown: String(localized: "未知")
        }
    }
}

extension TemperatureSensorGroup {
    package var title: String {
        switch self {
        case .soc: String(localized: "芯片")
        case .storage: String(localized: "存储")
        case .battery: String(localized: "电池")
        case .other: String(localized: "其他")
        case .smcRaw: String(localized: "SMC 原始传感器（未标注）")
        }
    }
}

extension HardwareSnapshot {
    /// Physical fans when the inventory is known; empty for every other fan state.
    package var fanList: [FanReading] {
        guard case .available(let fans) = fans else { return [] }
        return fans
    }
}

enum MenuBarDisplay: String, CaseIterable, Identifiable, Sendable {
    case iconOnly
    case temperature
    case temperatureAndRPM
    case temperatureAndPower
    case selectedSensor
    case selectedSensorAndRPM

    var id: Self { self }

    var title: String {
        switch self {
        case .iconOnly: String(localized: "仅图标")
        case .temperature: String(localized: "温度")
        case .temperatureAndRPM: String(localized: "温度 + 转速")
        case .temperatureAndPower: String(localized: "温度 + 功耗")
        case .selectedSensor: String(localized: "所选传感器")
        case .selectedSensorAndRPM: String(localized: "所选传感器 + 转速")
        }
    }
}

