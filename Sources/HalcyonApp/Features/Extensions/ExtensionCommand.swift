import Darwin
import Foundation
import HalcyonCore
import HalcyonPlatform

enum ExtensionCommand {
    static let usage = """
        Usage: Halcyon [--background | --diagnostics | --smc-diagnostics]
               Halcyon --check-extension <folder> [--run [--action <id>]]
        """

    @MainActor
    static func run(arguments: [String]) async -> Int32 {
        guard let command = parse(arguments) else {
            write(usage, to: .standardError)
            return EX_USAGE
        }

        let directory: URL
        let shouldRun: Bool
        let action: String?
        switch command {
        case .check(let url):
            directory = url
            shouldRun = false
            action = nil
        case .run(let url, let actionID):
            directory = url
            shouldRun = true
            action = actionID
        }

        let candidate = ExtensionCatalog.inspect(directory: directory, locale: .current)
        guard candidate.issues.isEmpty, let definition = candidate.definition else {
            let destination: FileHandle = .standardError
            if candidate.issues.isEmpty {
                writeLine("Extension manifest did not produce a valid definition.", to: destination)
            } else {
                writeLine("Invalid extension:", to: destination)
                for issue in candidate.issues {
                    writeLine("- \(issue.localizedDescription)", to: destination)
                }
            }
            return 1
        }

        let validationMessage = "Valid extension: \(definition.manifest.name) (\(definition.manifest.id))"
        guard shouldRun else {
            writeLine(validationMessage, to: .standardOutput)
            return 0
        }
        // Keep stdout machine-readable for --run; validation status goes to stderr.
        writeLine(validationMessage, to: .standardError)

        let readings: ExtensionReadings?
        if definition.manifest.readings {
            readings = sampleReadings()
        } else {
            readings = nil
        }
        let request = ExtensionRequest(
            trigger: action == nil ? .manual : .action,
            action: action,
            locale: .current,
            halcyonVersion: Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String
                ?? "unknown",
            readings: readings)

        do {
            let output = try await ExtensionExecution.run(
                definition, paths: .standard, request: request)
            let encoder = JSONEncoder()
            encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
            let data = try encoder.encode(output)
            FileHandle.standardOutput.write(data)
            FileHandle.standardOutput.write(Data([0x0A]))
            return 0
        } catch {
            writeLine(error.localizedDescription, to: .standardError)
            return 1
        }
    }

    private enum Command {
        case check(URL)
        case run(URL, action: String?)
    }

    private static func parse(_ arguments: [String]) -> Command? {
        guard arguments.count >= 2, arguments[0] == "--check-extension",
              !arguments[1].isEmpty, !arguments[1].hasPrefix("--") else { return nil }
        let directory = URL(fileURLWithPath: arguments[1], isDirectory: true)
        switch arguments.count {
        case 2:
            return .check(directory)
        case 3 where arguments[2] == "--run":
            return .run(directory, action: nil)
        case 5 where arguments[2] == "--run" && arguments[3] == "--action":
            guard ExtensionActionID.isValid(arguments[4]) else { return nil }
            return .run(directory, action: arguments[4])
        default:
            return nil
        }
    }

    @MainActor
    private static func sampleReadings() -> ExtensionReadings {
        let monitor = HardwareMonitor()
        let groups: SamplingGroups = [.fans, .smcPower, .battery, .systemMetrics]
        // CPU and throughput use counter deltas, so establish a one-second baseline.
        _ = monitor.snapshot(groups: groups, includeSystemDetails: false)
        Thread.sleep(forTimeInterval: 1)
        return ExtensionReadings(
            snapshot: monitor.snapshot(groups: groups, includeSystemDetails: false))
    }

    private static func writeLine(_ text: String, to handle: FileHandle) {
        write(text + "\n", to: handle)
    }

    private static func write(_ text: String, to handle: FileHandle) {
        handle.write(Data(text.utf8))
    }
}
