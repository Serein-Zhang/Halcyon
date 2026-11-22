internal import CSMC
import Foundation

struct SMCValue {
    let type: String
    let bytes: [UInt8]
    let attributes: UInt8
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
        case let .permissionDenied(operation, code):
            "Apple SMC \(operation) is not permitted (0x\(String(code, radix: 16)))."
        case .missingKey:
            "The requested key is not present in the Apple SMC."
        case .invalidKey:
            "An Apple SMC key must be exactly four ASCII bytes."
        case .invalidValue:
            "The Apple SMC value has an invalid type or payload size."
        case let .malformedResponse(operation, length):
            "Apple SMC \(operation) returned a \(length)-byte response; expected 80 bytes."
        case let .ioKit(operation, code):
            "Apple SMC \(operation) failed in IOKit (0x\(String(code, radix: 16)))."
        case let .firmware(operation, code):
            "Apple SMC firmware rejected \(operation) (0x\(String(code, radix: 16)))."
        }
    }

    fileprivate static func check(_ status: CSMCStatus, operation: String) throws {
        switch status.code {
        case CSMCStatusOK: return
        case CSMCStatusServiceUnavailable: throw Self.serviceUnavailable
        case CSMCStatusPermissionDenied: throw Self.permissionDenied(operation: operation, code: status.detail)
        case CSMCStatusMissingKey: throw Self.missingKey
        case CSMCStatusInvalidValue: throw Self.invalidValue
        case CSMCStatusBadResponseSize: throw Self.malformedResponse(operation: operation, length: status.detail)
        case CSMCStatusFirmwareFailure: throw Self.firmware(operation: operation, code: UInt8(truncatingIfNeeded: status.detail))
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

        guard value.type & 0x80808080 == 0 else { throw SMCError.invalidValue }
        var typeCode = value.type.bigEndian
        let type = withUnsafeBytes(of: &typeCode) { String(decoding: $0, as: UTF8.self) }
        let size = Int(value.size)
        let bytes = withUnsafeBytes(of: &value.bytes) { Array($0[..<size]) }
        return SMCValue(type: type, bytes: bytes, attributes: value.attributes)
    }

    func write(_ key: String, bytes: [UInt8]) throws {
        let code = try Self.keyCode(key)
        let status = bytes.withUnsafeBufferPointer {
            CSMCWrite(connection, code, $0.baseAddress, $0.count)
        }
        try SMCError.check(status, operation: "write")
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
