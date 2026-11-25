import AppKit
import Darwin
import MistCore

@main
enum Mistwhisper {
    @MainActor
    static func main() {
        let arguments = Array(CommandLine.arguments.dropFirst())
        switch arguments {
        case ["--fan-worker"]:
            exit(FanControlWorker.run())
        case ["--diagnostics"]:
            printDiagnostics()
        case ["--smc-diagnostics"]:
            print(SMCDiagnostics.report())
        case [], ["--background"]:
            if Bundle.main.bundleIdentifier == "com.serein.mistwhisper",
                let executable = Bundle.main.executableURL
            {
                let app = NSApplication.shared
                app.setActivationPolicy(.regular)
                let delegate = AppDelegate(
                    executable: executable, activateOnLaunch: arguments.isEmpty)
                app.delegate = delegate
                withExtendedLifetime(delegate) { app.run() }
            } else {
                printDiagnostics()
            }
        default:
            FileHandle.standardError.write(Data("Usage: SereinFan [--background | --diagnostics | --smc-diagnostics]\n".utf8))
            exit(EX_USAGE)
        }
    }

    private static func printDiagnostics() {
        let snapshot = HardwareMonitor().snapshot()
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
        case .available(let fans):
            for fan in fans {
                let rpm = fan.rpm.map {
                    if $0 > 0, $0 < 0.1 { return "<0.1 RPM" }
                    return "\($0.formatted(.number.precision(.fractionLength(0...1)))) RPM"
                }
                print("Fan \(fan.id + 1): \(rpm ?? "unavailable")")
            }
        }
    }
}
