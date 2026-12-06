import Foundation

/// 可选采样组。机型、热压力、固定芯片参考读数以及被选中或引用的键不受组开关限制。
package struct SamplingGroups: OptionSet, Sendable, Hashable {
    package let rawValue: Int
    package init(rawValue: Int) { self.rawValue = rawValue }
    package static let fans = SamplingGroups(rawValue: 1 << 0)             // SMC F*
    package static let auxiliarySensors = SamplingGroups(rawValue: 1 << 1) // 非 die 的 IOHID 温度
    package static let smcPower = SamplingGroups(rawValue: 1 << 2)         // PSTR、PDTR
    package static let battery = SamplingGroups(rawValue: 1 << 3)          // AppleSmartBattery：电池与适配器
    package static let systemMetrics = SamplingGroups(rawValue: 1 << 4)    // CPU、内存、磁盘、网络、GPU
    package static let all: SamplingGroups = [.fans, .auxiliarySensors, .smcPower, .battery, .systemMetrics]
}

package enum ThermalPressure: String, Sendable {
    case nominal, fair, serious, critical, unknown

    init(_ state: ProcessInfo.ThermalState) {
        switch state {
        case .nominal: self = .nominal
        case .fair: self = .fair
        case .serious: self = .serious
        case .critical: self = .critical
        @unknown default: self = .unknown
        }
    }
}

package struct TemperatureReading: Sendable {
    package let label: String
    package let celsius: Double
    /// Underlying sensor name/FourCC when a single physical observation won the selection.
    package let sensorSource: String?

    package init(label: String, celsius: Double, sensorSource: String? = nil) {
        self.label = label
        self.celsius = celsius
        self.sensorSource = sensorSource
    }
}

/// Grouping only reflects what the sensor's own name or a pinned public source states.
package enum TemperatureSensorGroup: String, Sendable, CaseIterable {
    /// CPU-associated temperatures. CPU-adjacent readings are not necessarily CPU-core readings.
    case cpu
    /// GPU-associated temperatures.
    case gpu
    /// IOHID `PMU tdie*` die sensors. Not CPU core temperatures.
    case soc
    /// IOHID `NAND*` storage sensors.
    case storage
    /// IOHID `gas gauge battery` sensors.
    case battery
    /// Other self-named IOHID temperature sensors.
    case other
    /// SMC `T***` keys with no verified semantic mapping for this model; shown by raw key.
    case smcRaw
}

package struct TemperatureSensor: Identifiable, Sendable, Hashable {
    /// Stable across samples, e.g. `hid:PMU tdie1` or `smc:TB0T`.
    package let id: String
    /// Display name. Raw source is kept separately and must stay visible somewhere in the UI.
    package let name: String
    /// Raw HID product name or SMC FourCC.
    package let source: String
    package let group: TemperatureSensorGroup
    package let celsius: Double

    package init(
        id: String, name: String, source: String, group: TemperatureSensorGroup, celsius: Double
    ) {
        self.id = id
        self.name = name
        self.source = source
        self.group = group
        self.celsius = celsius
    }
}

/// Each value is nil when unreadable or implausible; never substituted with zero.
package struct PowerReadings: Sendable, Equatable {
    /// SMC `PSTR`, whole-system power in watts.
    package let systemWatts: Double?
    /// SMC `PDTR`, power drawn from the external adapter in watts.
    package let adapterInputWatts: Double?
    package var battery: BatteryReadings?
    package var adapter: AdapterReadings?
    package let batteryPresence: BatteryPresence

    package init(
        systemWatts: Double? = nil, adapterInputWatts: Double? = nil,
        battery: BatteryReadings? = nil, adapter: AdapterReadings? = nil,
        batteryPresence: BatteryPresence? = nil
    ) {
        self.systemWatts = systemWatts
        self.adapterInputWatts = adapterInputWatts
        self.battery = battery
        self.adapter = adapter
        self.batteryPresence = batteryPresence ?? (battery != nil ? .present : .unsampled)
    }
}

package struct FanReading: Identifiable, Sendable {
    package let id: Int
    package let rpm: Double?
    package let minimumRPM: Double?
    package let maximumRPM: Double?
    /// SMC `F#Tg`: the target the fan controller is currently pursuing (system or override).
    package let targetRPM: Double?

    package init(
        id: Int, rpm: Double?, minimumRPM: Double?, maximumRPM: Double?, targetRPM: Double? = nil
    ) {
        self.id = id
        self.rpm = rpm
        self.minimumRPM = minimumRPM
        self.maximumRPM = maximumRPM
        self.targetRPM = targetRPM
    }
}

package enum FanReadings: Sendable {
    /// No supported telemetry interface was found for this host.
    case unsupported
    /// The interface exists but did not establish a fan count.
    case unavailable
    /// The chassis is known to be fanless or the hardware reports exactly zero fans.
    case fanless
    /// Physical fan inventory; individual keys can still be unreadable.
    case available([FanReading])
    /// Fan sampling was skipped by configuration; this is not a hardware failure.
    case notSampled
}

package struct HardwareSnapshot: Sendable {
    package let model: String
    package let pressure: ThermalPressure
    /// Fixed hardware reading used by fan-control policy; independent of the optional display policy.
    package let temperature: TemperatureReading?
    /// User-selected reading derived from the fixed reading and the validated sensor snapshot.
    package let primaryTemperatureSource: PrimaryTemperatureSource
    package let primaryTemperature: TemperatureReading?
    package let fans: FanReadings
    /// Validated temperature sensors, in stable order within each hardware source.
    package let sensors: [TemperatureSensor]
    package let power: PowerReadings
    /// Whole-machine CPU busy fraction 0...1 since the previous sample; nil on the first sample or failure.
    package let cpuUsage: Double?
    /// Optional because historical/test snapshots may not contain system-wide metrics.
    package let system: SystemMetrics?
    package let sampledAt: Date
    /// Monotonic start of this acquisition, before any hardware read. Used for control freshness.
    package let samplingStartedAt: ContinuousClock.Instant

    package init(
        model: String, pressure: ThermalPressure, temperature: TemperatureReading?,
        fans: FanReadings, sensors: [TemperatureSensor] = [],
        primaryTemperatureSource: PrimaryTemperatureSource = .chipMaximum,
        power: PowerReadings = PowerReadings(),
        cpuUsage: Double? = nil, system: SystemMetrics? = nil, sampledAt: Date = Date(),
        samplingStartedAt: ContinuousClock.Instant = .now
    ) {
        self.model = model
        self.pressure = pressure
        self.temperature = temperature
        self.fans = fans
        self.primaryTemperatureSource = primaryTemperatureSource
        self.primaryTemperature = primaryTemperatureSource.reading(chip: temperature, sensors: sensors)
        self.sensors = sensors
        self.power = power
        self.cpuUsage = cpuUsage
        self.system = system
        self.sampledAt = sampledAt
        self.samplingStartedAt = samplingStartedAt
    }
}
