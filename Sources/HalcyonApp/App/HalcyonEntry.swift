import AppKit
import Darwin
import HalcyonCore
import HalcyonPlatform

@main
enum HalcyonEntry {
    @MainActor
    static func main() async {
        let arguments = Array(CommandLine.arguments.dropFirst())
        if arguments.first == "--check-extension" {
            exit(await ExtensionCommand.run(arguments: arguments))
        }
        switch arguments {
        case ["--install-helper"]:
            exit(HelperInstallation.runPrivileged(.install))
        case ["--uninstall-helper"]:
            exit(HelperInstallation.runPrivileged(.uninstall))
        case ["--diagnostics"]:
            printDiagnostics()
        case ["--smc-diagnostics"]:
            print(SMCDiagnostics.report())
        case [ThermalRecoverySession.watchdogArgument]:
            guard Bundle.main.bundleIdentifier == FanHelper.appBundleIdentifier else { exit(EX_USAGE) }
            ThermalRecoverySession.watchdogMain()
        case [], ["--background"]:
            if Bundle.main.bundleIdentifier == FanHelper.appBundleIdentifier {
                let app = NSApplication.shared
                let delegate = AppDelegate(activateOnLaunch: arguments.isEmpty)
                app.delegate = delegate
                withExtendedLifetime(delegate) { app.run() }
            } else {
                printDiagnostics()
            }
        default:
            FileHandle.standardError.write(
                Data(ExtensionCommand.usage.utf8))
            exit(EX_USAGE)
        }
    }

    private static func printDiagnostics() {
        let monitor = HardwareMonitor()
        let selection = NetworkInterfaceSelection.stored()
        // CPU and throughput use counter deltas, so establish a one-second baseline.
        _ = monitor.snapshot(networkSelection: selection)
        Thread.sleep(forTimeInterval: 1)
        let snapshot = monitor.snapshot(networkSelection: selection)
        let oneDecimal = FloatingPointFormatStyle<Double>.number.precision(.fractionLength(1))
        print("Model: \(snapshot.model)")
        print("System thermal pressure: \(snapshot.pressure.rawValue)")
        if let temperature = snapshot.temperature {
            print(
                "\(temperature.label): \(temperature.celsius.formatted(.number.precision(.fractionLength(1)))) °C"
            )
        } else {
            print("Temperature: unavailable")
        }
        switch snapshot.fans {
        case .unsupported: print("Fans: unsupported")
        case .unavailable: print("Fans: count unavailable")
        case .fanless: print("Fans: none")
        case .notSampled: print("Fans: not sampled")
        case .available(let fans):
            for fan in fans {
                let rpm = fan.rpm.map {
                    if $0 > 0, $0 < 0.1 { return "<0.1 RPM" }
                    return "\($0.formatted(.number.precision(.fractionLength(0...1)))) RPM"
                }
                print("Fan \(fan.id + 1): \(rpm ?? "unavailable")")
                let target = fan.targetRPM.map {
                    "\($0.formatted(.number.precision(.fractionLength(0...1)))) RPM"
                }
                print("Fan \(fan.id + 1) target: \(target ?? "unavailable")")
            }
        }
        func watts(_ value: Double?) -> String {
            value.map { "\($0.formatted(oneDecimal)) W" } ?? "unavailable"
        }
        print("System power (PSTR): \(watts(snapshot.power.systemWatts))")
        print("Adapter input power (PDTR): \(watts(snapshot.power.adapterInputWatts))")
        func value(_ number: Double?, unit: String) -> String {
            number.map { "\($0.formatted(oneDecimal)) \(unit)" } ?? "unavailable"
        }
        if let battery = snapshot.power.battery {
            print("Battery charge: \(value(battery.chargePercent, unit: "%"))")
            print("Battery health: \(value(battery.healthPercent, unit: "%"))")
            print("Battery cycles: \(battery.cycleCount.map(String.init) ?? "unavailable")")
            print(
                "Battery capacity: \(value(battery.fullChargeCapacitymAh, unit: "mAh")) / \(value(battery.designCapacitymAh, unit: "mAh"))"
            )
            print("Battery voltage: \(value(battery.voltage, unit: "V"))")
            print("Battery current: \(value(battery.amperage, unit: "A"))")
            print("Battery power: \(watts(battery.watts))")
            print("Battery charging: \(battery.isCharging.map(String.init) ?? "unavailable")")
            print(
                "Battery fully charged: \(battery.fullyCharged.map(String.init) ?? "unavailable")")
            print(
                "External connected: \(battery.externalConnected.map(String.init) ?? "unavailable")"
            )
            print(
                "Battery time remaining: \(battery.timeRemainingMinutes.map { "\($0) min" } ?? "unavailable")"
            )
            print(
                "Not charging reason: \(battery.notChargingReason.map(String.init) ?? "unavailable")"
            )
        } else {
            print("Battery: unavailable")
        }
        if let adapter = snapshot.power.adapter {
            print("Adapter rated power: \(watts(adapter.ratedWatts))")
            print("Adapter voltage: \(value(adapter.voltage, unit: "V"))")
            print("Adapter current: \(value(adapter.current, unit: "A"))")
        } else {
            print("Adapter: unavailable")
        }
        let cpu = snapshot.cpuUsage.map { "\(($0 * 100).formatted(oneDecimal)) %" }
        print("CPU usage: \(cpu ?? "unavailable")")
        if let system = snapshot.system {
            func bytes(_ number: UInt64?) -> String {
                number.map { "\($0) bytes" } ?? "unavailable"
            }
            print(
                "CPU per-core usage: \(system.cpuCoreUsage.map { $0.map { "\(($0 * 100).formatted(oneDecimal)) %" }.joined(separator: ", ") } ?? "unavailable")"
            )
            print(
                "CPU performance tiers: \(system.cpuPerformanceLevels.map { $0.map { "\($0.name ?? "level \($0.index)"): \($0.logicalCPUCount.map(String.init) ?? "unavailable")" }.joined(separator: ", ") } ?? "unavailable")"
            )
            print(
                "Performance cores: \(system.performanceCoreCount.map(String.init) ?? "unavailable")"
            )
            print(
                "Efficiency cores: \(system.efficiencyCoreCount.map(String.init) ?? "unavailable")")
            print(
                "Load average (1/5/15 min): \(value(system.loadAverage1, unit: "")) / \(value(system.loadAverage5, unit: "")) / \(value(system.loadAverage15, unit: ""))"
            )
            print(
                "Memory used / total: \(bytes(system.memoryUsedBytes)) / \(bytes(system.memoryTotalBytes))"
            )
            print("Memory wired: \(bytes(system.memoryWiredBytes))")
            print("Memory compressed: \(bytes(system.memoryCompressedBytes))")
            print("Memory cached files: \(bytes(system.memoryCachedBytes))")
            print("Memory pressure: \(system.memoryPressure?.rawValue ?? "unavailable")")
            print(
                "Swap used / total: \(bytes(system.swapUsedBytes)) / \(bytes(system.swapTotalBytes))"
            )
            print(
                "Startup volume available / total: \(bytes(system.diskAvailableBytes)) / \(bytes(system.diskTotalBytes))"
            )
            print(
                "Disk read / write: \(value(system.diskReadBytesPerSecond, unit: "bytes/s")) / \(value(system.diskWriteBytesPerSecond, unit: "bytes/s"))"
            )
            print(
                "Network selection: \(selection.storageValue); measured interface: \(system.networkInterfaceName ?? "unavailable"); primary interface: \(system.networkPrimaryInterfaceName ?? "unavailable"); connected: \(system.networkConnected.map(String.init) ?? "unavailable")"
            )
            print(
                "Network download / upload: \(value(system.networkDownloadBytesPerSecond, unit: "bytes/s")) / \(value(system.networkUploadBytesPerSecond, unit: "bytes/s"))"
            )
            print("GPU utilization: \(value(system.gpuUsagePercent, unit: "%"))")
        } else {
            print("System metrics: unavailable")
        }
        if snapshot.sensors.isEmpty {
            print("Temperature sensors: unavailable")
        } else {
            print("Temperature sensors:")
            for sensor in snapshot.sensors {
                print(
                    "  \(sensor.name) [\(sensor.source)]: \(sensor.celsius.formatted(oneDecimal)) °C"
                )
            }
        }
    }
}
