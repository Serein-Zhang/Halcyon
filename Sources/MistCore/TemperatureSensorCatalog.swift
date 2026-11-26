import Foundation

/// Pure classification, validation, aggregation and ordering of temperature sensors.
///
/// Names and groups follow only what a sensor's own name states; anything else keeps its raw name.
enum TemperatureSensorCatalog {
    /// A live HID temperature level: finite and strictly between 0 and 150 °C. This rejects the
    /// missing-field zero, `PMU tdev*` ≈ -9200 and `als-temp` -1 observed on Mac17,9.
    static func isValidHIDCelsius(_ value: Double) -> Bool {
        value.isFinite && value > 0 && value < 150
    }

    /// Group and display name for an IOHID `Product`.
    static func classify(product: String) -> (group: TemperatureSensorGroup, name: String) {
        let diePrefix = "PMU tdie"
        if product.hasPrefix(diePrefix) {
            let suffix = product.dropFirst(diePrefix.count)
            if !suffix.isEmpty, suffix.allSatisfy(\.isASCIIDigit) {
                return (.soc, String(localized: "芯片 die \(String(suffix))"))
            }
        }
        if product.hasPrefix("NAND") {
            var label = Substring(product)
            if label.hasSuffix(" temp") { label = label.dropLast(" temp".count) }
            return (.storage, String(localized: "固态硬盘 \(String(label))"))
        }
        if product == "gas gauge battery" { return (.battery, String(localized: "电池")) }
        return (.other, product)
    }

    /// One sensor per product name, holding the hottest valid level among its services.
    static func hidSensors(_ readings: [(product: String, celsius: Double)]) -> [TemperatureSensor] {
        var hottest: [String: Double] = [:]
        for (product, celsius) in readings where !product.isEmpty && isValidHIDCelsius(celsius) {
            hottest[product] = max(hottest[product] ?? celsius, celsius)
        }
        return sorted(
            hottest.map { product, celsius in
                let (group, name) = classify(product: product)
                return TemperatureSensor(
                    id: "hid:\(product)", name: name, source: product, group: group,
                    celsius: celsius)
            })
    }

    /// Raw SMC `T***` readings, shown by key. Rejects implausible values and an exact 0.0, which
    /// these keys report when the sensor is absent or idle rather than measuring 0 °C.
    static func smcSensors(_ readings: [(key: String, value: SMCValue)]) -> [TemperatureSensor] {
        sorted(
            readings.compactMap { key, value in
                guard let celsius = value.temperature, celsius != 0 else { return nil }
                return TemperatureSensor(
                    id: "smc:\(key)", name: key, source: key, group: .smcRaw, celsius: celsius)
            })
    }

    /// Group order, then natural name order, then natural source order.
    static func sorted(_ sensors: [TemperatureSensor]) -> [TemperatureSensor] {
        let rank = Dictionary(
            uniqueKeysWithValues: TemperatureSensorGroup.allCases.enumerated().map { ($1, $0) })
        return sensors.sorted { lhs, rhs in
            if lhs.group != rhs.group { return rank[lhs.group]! < rank[rhs.group]! }
            if lhs.name != rhs.name { return naturallyPrecedes(lhs.name, rhs.name) }
            return naturallyPrecedes(lhs.source, rhs.source)
        }
    }

    /// Locale-independent natural order: digit runs compare numerically, so `tdie2` < `tdie10`.
    static func naturallyPrecedes(_ lhs: String, _ rhs: String) -> Bool {
        var left = runs(lhs).makeIterator()
        var right = runs(rhs).makeIterator()
        while true {
            switch (left.next(), right.next()) {
            case (nil, nil): return false
            case (nil, _): return true
            case (_, nil): return false
            case let (l?, r?):
                if l == r { continue }
                let lDigits = l.first!.isASCIIDigit
                let rDigits = r.first!.isASCIIDigit
                if lDigits, rDigits {
                    let lValue = l.drop { $0 == "0" }
                    let rValue = r.drop { $0 == "0" }
                    if lValue.count != rValue.count { return lValue.count < rValue.count }
                    if lValue != rValue { return lValue < rValue }
                    return l.count < r.count
                }
                return l < r
            }
        }
    }

    private static func runs(_ text: String) -> [Substring] {
        var result: [Substring] = []
        var start = text.startIndex
        while start < text.endIndex {
            let digits = text[start].isASCIIDigit
            let end = text[start...].firstIndex { $0.isASCIIDigit != digits } ?? text.endIndex
            result.append(text[start..<end])
            start = end
        }
        return result
    }
}

extension Character {
    fileprivate var isASCIIDigit: Bool { isASCII && isNumber }
}
