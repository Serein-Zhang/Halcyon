import Foundation

package enum SMCDiagnostics {
    private enum Reading: Sendable {
        case count, mode, rpm
    }

    // The known Mac17,9 inventory is fixed; an unexpected or unreadable FNum cannot expand it.
    private static let keys: [(String, Reading)] = [
        ("FNum", .count),
        ("F0md", .mode), ("F0Tg", .rpm), ("F0Ac", .rpm), ("F0Mn", .rpm), ("F0Mx", .rpm),
        ("F1md", .mode), ("F1Tg", .rpm), ("F1Ac", .rpm), ("F1Mn", .rpm), ("F1Mx", .rpm),
    ]

    package static func report() -> String {
        #if arch(arm64)
            let isNativeARM64 = true
        #else
            let isNativeARM64 = false
        #endif

        var connection: Result<SMCConnection, any Error>?
        return report(model: HardwareMonitor.modelIdentifier(), isNativeARM64: isNativeARM64) { key in
            // Open only after the model and architecture check; reuse even a failed open.
            let opened = connection ?? Result { try SMCConnection() }
            connection = opened
            return try opened.get().read(key)
        }
    }

    static func report(
        model: String, isNativeARM64: Bool, read: (String) throws -> SMCValue
    ) -> String {
        var report = "Model: \(model)"
        guard isNativeARM64, model == "Mac17,9" else {
            return report + "\nSMC diagnostics: not supported (requires native arm64 Mac17,9)"
        }

        for (key, reading) in keys {
            report += "\n\(key): "
            do {
                let value = try read(key)
                let type = String(reflecting: value.type)
                let attributes = hex(value.attributes)
                report += "type=\(type) size=\(value.bytes.count) attributes=0x\(attributes) bytes=["
                for (index, byte) in value.bytes.enumerated() {
                    if index != 0 { report += " " }
                    report += hex(byte)
                }
                report += "] value=\(describe(value, as: reading))"
            } catch {
                report += "unreadable: \(error.localizedDescription)"
            }
        }
        return report
    }

    private static func describe(_ value: SMCValue, as reading: Reading) -> String {
        switch reading {
        case .count, .mode:
            guard value.type == "ui8 ", value.bytes.count == 1 else { return "unavailable" }
            let byte = value.bytes[0]
            if case .count = reading { return String(byte) }
            switch byte {
            case 0: return "0 (auto)"
            case 1: return "1 (manual)"
            default: return "\(byte) (unknown mode)"
            }
        case .rpm:
            guard let rpm = value.rpm else { return "unavailable" }
            return "\(rpm) RPM"
        }
    }

    private static func hex(_ byte: UInt8) -> String {
        let digits = String(byte, radix: 16)
        return byte < 0x10 ? "0" + digits : digits
    }
}
