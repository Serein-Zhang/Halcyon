internal import CSMC
import Foundation

package struct SMCValue {
    package let type: String
    package let bytes: [UInt8]
    package let attributes: UInt8

    package init(type: String, bytes: [UInt8], attributes: UInt8) {
        self.type = type
        self.bytes = bytes
        self.attributes = attributes
    }
}

enum SMCError: LocalizedError {
    case serviceUnavailable
    case permissionDenied(operation: String, code: UInt32)
    case missingKey
    case invalidKey
    case invalidValue
    case malformedResponse(operation: String, length: UInt32)
    case ioKit(operation: String, code: UInt32)
    case firmware(operation: String, code: UInt8)

    var errorDescription: String? {
        switch self {
        case .serviceUnavailable:
            "No Apple SMC service is available."
        case .permissionDenied(let operation, let code):
            "Apple SMC \(operation) is not permitted (0x\(String(code, radix: 16)))."
        case .missingKey:
            "The requested key is not present in the Apple SMC."
        case .invalidKey:
            "An Apple SMC key must be exactly four ASCII bytes."
        case .invalidValue:
            "The Apple SMC value has an invalid type or payload size."
        case .malformedResponse(let operation, let length):
            "Apple SMC \(operation) returned a \(length)-byte response; expected 80 bytes."
        case .ioKit(let operation, let code):
            "Apple SMC \(operation) failed in IOKit (0x\(String(code, radix: 16)))."
        case .firmware(let operation, let code):
            "Apple SMC firmware rejected \(operation) (0x\(String(code, radix: 16)))."
        }
    }

    fileprivate static func check(_ status: CSMCStatus, operation: String) throws {
        switch status.code {
        case CSMCStatusOK: return
        case CSMCStatusServiceUnavailable: throw Self.serviceUnavailable
        case CSMCStatusPermissionDenied:
            throw Self.permissionDenied(operation: operation, code: status.detail)
        case CSMCStatusMissingKey: throw Self.missingKey
        case CSMCStatusInvalidValue: throw Self.invalidValue
        case CSMCStatusBadResponseSize:
            throw Self.malformedResponse(operation: operation, length: status.detail)
        case CSMCStatusFirmwareFailure:
            throw Self.firmware(
                operation: operation, code: UInt8(truncatingIfNeeded: status.detail))
        default: throw Self.ioKit(operation: operation, code: status.detail)
        }
    }
}

/// An IOKit connection owned and used serially by one caller.
final class SMCConnection {
    private let connection: UInt32

    init() throws {
        var connection: UInt32 = 0
        try SMCError.check(CSMCOpen(&connection), operation: "open")
        self.connection = connection
    }

    deinit {
        CSMCClose(connection)
    }

    func read(_ key: String) throws -> SMCValue {
        let code = try Self.keyCode(key)
        var value = CSMCValue()
        try SMCError.check(CSMCRead(connection, code, &value), operation: "read")

        guard value.type & 0x8080_8080 == 0 else { throw SMCError.invalidValue }
        var typeCode = value.type.bigEndian
        let type = withUnsafeBytes(of: &typeCode) { String(decoding: $0, as: UTF8.self) }
        let size = Int(value.size)
        let bytes = withUnsafeBytes(of: &value.bytes) { Array($0[..<size]) }
        return SMCValue(type: type, bytes: bytes, attributes: value.attributes)
    }

    func fanTelemetry(cache: inout CSMCTelemetryCache) throws -> FanReadings {
        try withUnsafeTemporaryAllocation(
            of: CSMCFanTelemetry.self, capacity: Int(CSMCTelemetryMaxFans)
        ) { readings in
            var count: Int32 = 0
            try SMCError.check(
                CSMCReadFanTelemetry(connection, &cache, readings.baseAddress!, &count),
                operation: "read")
            guard (0...readings.count).contains(Int(count)) else { return .unavailable }
            guard count > 0 else { return .fanless }
            return .available(
                (0..<Int(count)).map { id in
                    let value = readings[id]
                    return FanReading(
                        id: id, rpm: value.rpm.availableTelemetry,
                        minimumRPM: value.minimumRPM.availableTelemetry,
                        maximumRPM: value.maximumRPM.availableTelemetry,
                        targetRPM: value.targetRPM.availableTelemetry)
                })
        }
    }

    func powerTelemetry(cache: inout CSMCTelemetryCache) -> (
        systemWatts: Double?, adapterInputWatts: Double?
    ) {
        let value = CSMCReadPowerTelemetry(connection, &cache)
        return (value.systemWatts.availableTelemetry, value.adapterInputWatts.availableTelemetry)
    }

    /// The resident helper's only write path.
    func write(_ key: String, bytes: [UInt8]) throws {
        let code = try Self.keyCode(key)
        let status = bytes.withUnsafeBufferPointer {
            CSMCWrite(connection, code, $0.baseAddress, $0.count)
        }
        try SMCError.check(status, operation: "write")
    }

    /// Number of keys the firmware lists in `#KEY` (`ui32`, big-endian). Read-only.
    func keyCount() throws -> Int {
        let value = try read("#KEY")
        guard value.type == "ui32", value.bytes.count == 4 else { throw SMCError.invalidValue }
        return Int(value.bytes.reduce(UInt32(0)) { ($0 << 8) | UInt32($1) })
    }

    /// The FourCC code at a zero-based index below `keyCount()` (read-only get-key-by-index).
    func keyCode(at index: Int) throws -> UInt32 {
        guard let index = UInt32(exactly: index) else { throw SMCError.invalidKey }
        var code: UInt32 = 0
        try SMCError.check(CSMCKeyAtIndex(connection, index, &code), operation: "key enumeration")
        return code
    }

    func keyInfo(code: UInt32) throws -> SMCKeyInfo {
        var info = CSMCValue()
        try SMCError.check(CSMCKeyInfo(connection, code, &info), operation: "key info")
        guard let key = Self.fourCC(code), let type = Self.fourCC(info.type) else {
            throw SMCError.invalidValue
        }
        return SMCKeyInfo(
            code: code, key: key, type: type, size: Int(info.size), attributes: info.attributes)
    }

    func keyInfo(_ key: String) throws -> SMCKeyInfo {
        try keyInfo(code: Self.keyCode(key))
    }

    /// One read call for a key whose type and size were already established.
    func read(_ info: SMCKeyInfo) throws -> SMCValue {
        guard (1...Int(CSMCMaxValueSize)).contains(info.size) else { throw SMCError.invalidValue }
        var bytes = [UInt8](repeating: 0, count: info.size)
        let status = bytes.withUnsafeMutableBufferPointer {
            CSMCReadSized(connection, info.code, UInt32($0.count), $0.baseAddress!)
        }
        try SMCError.check(status, operation: "read")
        return SMCValue(type: info.type, bytes: bytes, attributes: info.attributes)
    }

    /// Reads and decodes a previously described temperature key without allocating a value array.
    func readTemperature(_ info: SMCKeyInfo) -> Double? {
        let size: Int
        switch (info.type, info.size) {
        case ("flt ", 4): size = 4
        case ("sp78", 2): size = 2
        default: return nil
        }

        return withUnsafeTemporaryAllocation(of: UInt8.self, capacity: size) { bytes in
            guard let baseAddress = bytes.baseAddress else { return nil }
            let status = CSMCReadSized(connection, info.code, UInt32(size), baseAddress)
            guard status.code == CSMCStatusOK else { return nil }

            let number: Double
            switch info.type {
            case "flt ":
                let bits = UInt32(bytes[0]) | (UInt32(bytes[1]) << 8)
                    | (UInt32(bytes[2]) << 16) | (UInt32(bytes[3]) << 24)
                number = Double(Float(bitPattern: bits))
            case "sp78":
                let bits = (UInt16(bytes[0]) << 8) | UInt16(bytes[1])
                number = Double(Int16(bitPattern: bits)) / 256
            default:
                return nil
            }

            guard number != 0, (-20...125).contains(number) else { return nil }
            return number
        }
    }

    /// ASCII FourCC text for a code whose first character is in the high byte.
    static func fourCC(_ code: UInt32) -> String? {
        guard code & 0x8080_8080 == 0 else { return nil }
        return withUnsafeBytes(of: code.bigEndian) { String(decoding: $0, as: UTF8.self) }
    }

    private static func keyCode(_ key: String) throws -> UInt32 {
        let bytes = key.utf8
        guard bytes.count == 4 else { throw SMCError.invalidKey }
        var code: UInt32 = 0
        for byte in bytes {
            guard byte < 0x80 else { throw SMCError.invalidKey }
            code = (code << 8) | UInt32(byte)
        }
        return code
    }
}

extension Double {
    /// The native sampler uses NaN for missing or invalid readings, never zero.
    fileprivate var availableTelemetry: Double? { isFinite ? self : nil }
}

/// Key metadata from the read-only key-info command, cached so later reads skip it.
struct SMCKeyInfo: Sendable, Hashable {
    let code: UInt32
    let key: String
    let type: String
    let size: Int
    let attributes: UInt8
}
