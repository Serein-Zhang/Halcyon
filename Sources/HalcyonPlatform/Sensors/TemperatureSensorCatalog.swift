import Foundation

/// Classification, validation and ordering of temperature sensors.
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

    /// Raw SMC readings in natural key order, as supplied by the cached key inventory.
    /// Rejects implausible values and an exact 0.0, which indicates an absent or idle sensor.
    static func smcSensors(_ readings: [(key: String, value: SMCValue)]) -> [TemperatureSensor] {
        readings.compactMap { key, value in
            guard let celsius = value.temperature, celsius != 0 else { return nil }
            return TemperatureSensor(
                id: "smc:\(key)", name: key, source: key, group: .smcRaw, celsius: celsius)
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

/// Fixed HID metadata and per-service dormancy, with fresh readings on every sample.
struct HIDTemperatureCatalog {
    private struct Product {
        let id: String
        let name: String
        let source: String
        let group: TemperatureSensorGroup
    }

    private struct Service {
        let hidIndex: Int
        let productIndex: Int?
        let isPMUDie: Bool
        var isDormant = false
    }
    private let products: [Product]
    private var hottestTemperatures: [Double?]
    private var services: [Service]
    private var sampleCount = 0
    private static let dormantRecheckInterval = 60

    init(services: [(product: String, isPMUDie: Bool)]) {
        var productsBySource: [String: Product] = [:]
        for service in services where !service.product.isEmpty {
            guard productsBySource[service.product] == nil else { continue }
            let (group, name) = TemperatureSensorCatalog.classify(product: service.product)
            productsBySource[service.product] = Product(
                id: "hid:\(service.product)", name: name, source: service.product, group: group)
        }
        let groupOrder = Dictionary(
            uniqueKeysWithValues: TemperatureSensorGroup.allCases.enumerated().map { ($1, $0) })
        let products = productsBySource.values.sorted { lhs, rhs in
            if lhs.group != rhs.group { return groupOrder[lhs.group]! < groupOrder[rhs.group]! }
            if lhs.name != rhs.name {
                return TemperatureSensorCatalog.naturallyPrecedes(lhs.name, rhs.name)
            }
            return TemperatureSensorCatalog.naturallyPrecedes(lhs.source, rhs.source)
        }
        self.products = products
        self.hottestTemperatures = [Double?](repeating: nil, count: products.count)
        let indicesBySource = Dictionary(
            uniqueKeysWithValues: products.enumerated().map { ($1.source, $0) })
        self.services = services.enumerated().compactMap { index, service in
            guard !service.product.isEmpty || service.isPMUDie else { return nil }
            return Service(
                hidIndex: index, productIndex: indicesBySource[service.product],
                isPMUDie: service.isPMUDie)
        }
    }

    mutating func sample(
        includeAuxiliary: Bool, read: (Int) -> Double
    ) -> (hottestDie: Double?, sensors: [TemperatureSensor]) {
        guard !services.isEmpty else { return (nil, []) }
        let recheck = sampleCount % Self.dormantRecheckInterval == 0
        sampleCount &+= 1
        var hottestDie: Double?
        var activeProductCount = 0
        for index in hottestTemperatures.indices { hottestTemperatures[index] = nil }
        for index in services.indices {
            let service = services[index]
            guard service.isPMUDie || (includeAuxiliary && (recheck || !service.isDormant)) else {
                continue
            }
            let celsius = read(service.hidIndex)
            let valid = TemperatureSensorCatalog.isValidHIDCelsius(celsius)
            services[index].isDormant = !valid
            guard valid else { continue }
            if service.isPMUDie { hottestDie = max(hottestDie ?? celsius, celsius) }
            if let productIndex = service.productIndex {
                if let current = hottestTemperatures[productIndex] {
                    hottestTemperatures[productIndex] = max(current, celsius)
                } else {
                    hottestTemperatures[productIndex] = celsius
                    activeProductCount += 1
                }
            }
        }
        guard activeProductCount > 0 else { return (hottestDie, []) }
        var sensors: [TemperatureSensor] = []
        sensors.reserveCapacity(activeProductCount)
        for (index, product) in products.enumerated() {
            guard let celsius = hottestTemperatures[index] else { continue }
            sensors.append(TemperatureSensor(
                id: product.id, name: product.name, source: product.source, group: product.group,
                celsius: celsius))
        }
        return (hottestDie, sensors)
    }
}

extension Character {
    fileprivate var isASCIIDigit: Bool { isASCII && isNumber }
}
