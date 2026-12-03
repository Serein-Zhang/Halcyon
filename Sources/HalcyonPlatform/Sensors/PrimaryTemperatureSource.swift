import Foundation

/// Selects which validated temperature reading represents the host's primary temperature.
package enum PrimaryTemperatureSource: String, Codable, CaseIterable, Identifiable, Sendable {
    /// The hottest SoC die when individually observed; otherwise the hardware's fixed reading.
    case chipMaximum
    /// The mean of CPU-associated sensors after removing a strongly isolated high outlier.
    case cpuAverage
    /// The hottest CPU-associated sensor after removing a strongly isolated high outlier.
    case cpuMaximum
    /// The hottest reading from the chip and semantically verified sensor groups.
    case allMaximum

    private static let outlierGapCelsius = 20.0
    private static let outlierNeighborSpreadCelsius = 5.0

    package var id: Self { self }

    package var title: String {
        switch self {
        case .chipMaximum: String(localized: "芯片最高温度")
        case .cpuAverage: String(localized: "CPU 平均温度")
        case .cpuMaximum: String(localized: "CPU 最高温度")
        case .allMaximum: String(localized: "所有部位最高温度")
        }
    }

    /// Computes the selected reading without changing the fixed snapshot reading used by fan control.
    package func reading(
        chip: TemperatureReading?, sensors: [TemperatureSensor]
    ) -> TemperatureReading? {
        switch self {
        case .chipMaximum:
            let summary = Self.summarize(.soc, sensors: sensors)
            return Self.chipReading(chip: chip, summary: summary)
        case .cpuAverage:
            let summary = Self.summarize(.cpu, sensors: sensors)
            guard let average = summary.average else { return nil }
            return TemperatureReading(label: String(localized: "CPU 平均温度"), celsius: average)
        case .cpuMaximum:
            return Self.summarize(.cpu, sensors: sensors).maximum.map(Self.reading)
        case .allMaximum:
            let summaries = Self.summarizeAll(sensors)
            var winner = Self.chipReading(chip: chip, summary: summaries.soc)
            for group in Self.otherComponentGroups {
                guard let sensor = summaries.summary(for: group)?.maximum,
                    sensor.celsius > (winner?.celsius ?? -.infinity)
                else { continue }
                winner = Self.reading(sensor)
            }
            return winner
        }
    }

    private static func chipReading(
        chip: TemperatureReading?, summary: Summary
    ) -> TemperatureReading? {
        // When die sensors are present, use their filtered observations; the fixed chip reading may
        // already aggregate the same outlier. Fixtures without SoC sensors retain the given label,
        // including Intel's CPU-adjacent temperature label rather than inventing a CPU-core label.
        if let peak = summary.maximum { return reading(peak) }
        guard let chip,
            TemperatureSensorCatalog.isValidHIDCelsius(chip.celsius) || (-20..<0).contains(chip.celsius)
        else { return nil }
        return chip
    }

    private static func reading(_ sensor: TemperatureSensor) -> TemperatureReading {
        TemperatureReading(label: sensor.name, celsius: sensor.celsius, sensorSource: sensor.source)
    }

    private static let otherComponentGroups: [TemperatureSensorGroup] = [.cpu, .gpu, .storage, .battery, .other]

    private static func summarize(
        _ group: TemperatureSensorGroup, sensors: [TemperatureSensor]
    ) -> Summary {
        var summary = Summary()
        for sensor in sensors where sensor.group == group {
            // The annotation catalog is the only source of SMC readings assigned to .other.
            // HID entries with no established grouping and raw SMC keys never enter the maximum.
            let isSMC = sensor.id.hasPrefix("smc:")
            guard group != .other || isSMC else { continue }
            guard TemperatureSensorCatalog.isValidHIDCelsius(sensor.celsius)
                || (isSMC && (-20..<0).contains(sensor.celsius))
            else { continue }
            summary.add(sensor)
        }
        return summary
    }

    private static func summarizeAll(_ sensors: [TemperatureSensor]) -> GroupSummaries {
        var summaries = GroupSummaries()
        for sensor in sensors { summaries.add(sensor) }
        return summaries
    }

    private struct GroupSummaries {
        private var cpu = Summary()
        private var gpu = Summary()
        private(set) var soc = Summary()
        private var storage = Summary()
        private var battery = Summary()
        private var other = Summary()

        mutating func add(_ sensor: TemperatureSensor) {
            let isSMC = sensor.id.hasPrefix("smc:")
            guard sensor.group != .smcRaw, sensor.group != .other || isSMC else { return }
            guard TemperatureSensorCatalog.isValidHIDCelsius(sensor.celsius)
                || (isSMC && (-20..<0).contains(sensor.celsius))
            else { return }
            switch sensor.group {
            case .cpu: cpu.add(sensor)
            case .gpu: gpu.add(sensor)
            case .soc: soc.add(sensor)
            case .storage: storage.add(sensor)
            case .battery: battery.add(sensor)
            case .other: other.add(sensor)
            case .smcRaw: break
            }
        }

        func summary(for group: TemperatureSensorGroup) -> Summary? {
            switch group {
            case .cpu: return cpu
            case .gpu: return gpu
            case .soc: return soc
            case .storage: return storage
            case .battery: return battery
            case .other: return other
            case .smcRaw: return nil
            }
        }
    }

    private struct Summary {
        private var count = 0
        private var sum = 0.0
        private var lowest = Double.infinity
        private var highest: TemperatureSensor?
        private var runnerUp: TemperatureSensor?

        mutating func add(_ sensor: TemperatureSensor) {
            let celsius = sensor.celsius
            count += 1
            sum += celsius
            lowest = min(lowest, celsius)
            if celsius > (highest?.celsius ?? -.infinity) {
                runnerUp = highest
                highest = sensor
            } else if celsius > (runnerUp?.celsius ?? -.infinity) {
                runnerUp = sensor
            }
        }

        /// Reject just one strongly separated hot reading from otherwise clustered neighbors.
        /// Shared high peaks and groups with fewer than three usable inputs are left unchanged.
        private var isolatedHigh: TemperatureSensor? {
            guard count >= 3, let highest, let runnerUp,
                highest.celsius - runnerUp.celsius >= outlierGapCelsius,
                runnerUp.celsius - lowest <= outlierNeighborSpreadCelsius
            else { return nil }
            return highest
        }

        var maximum: TemperatureSensor? { isolatedHigh == nil ? highest : runnerUp }

        var average: Double? {
            guard count > 0 else { return nil }
            if let isolatedHigh { return (sum - isolatedHigh.celsius) / Double(count - 1) }
            return sum / Double(count)
        }
    }
}
