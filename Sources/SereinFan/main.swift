import Foundation

// System-wide thermal pressure, not a temperature or a fan-speed reading.
let pressure = ProcessInfo.processInfo.thermalState
let label: String
switch pressure {
case .nominal: label = "nominal"
case .fair: label = "fair"
case .serious: label = "serious"
case .critical: label = "critical"
@unknown default: label = "unknown"
}
print("System thermal pressure: \(label)")
