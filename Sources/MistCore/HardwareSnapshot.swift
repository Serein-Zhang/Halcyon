import Foundation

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
}

package struct FanReading: Identifiable, Sendable {
    package let id: Int
    package let rpm: Double?
    package let minimumRPM: Double?
    package let maximumRPM: Double?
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
}

package struct HardwareSnapshot: Sendable {
    package let model: String
    package let pressure: ThermalPressure
    package let temperature: TemperatureReading?
    package let fans: FanReadings
}
