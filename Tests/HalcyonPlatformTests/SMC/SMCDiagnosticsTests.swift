import Testing

@testable import HalcyonPlatform

private final class DiagnosticSMCSpy {
    enum Access: Equatable {
        case read(String)
        case write(String, [UInt8])
    }

    var values: [String: SMCValue] = [:]
    var errors: [String: SMCError] = [:]
    private(set) var accesses: [Access] = []

    func read(_ key: String) throws -> SMCValue {
        accesses.append(.read(key))
        if let error = errors[key] { throw error }
        guard let value = values[key] else { throw SMCError.missingKey }
        return value
    }

    func write(_ key: String, bytes: [UInt8]) {
        accesses.append(.write(key, bytes))
    }
}

@Suite struct SMCDiagnosticsTests {
    private let keys = [
        "FNum", "F0md", "F0Tg", "F0Ac", "F0Mn", "F0Mx", "F1md", "F1Tg", "F1Ac", "F1Mn", "F1Mx",
    ]

    @Test func reportsRawMetadataAndReadableFanValues() {
        let smc = DiagnosticSMCSpy()
        smc.values = [
            "FNum": SMCValue(type: "ui8 ", bytes: [2], attributes: 0x80),
            "F0md": SMCValue(type: "ui8 ", bytes: [0], attributes: 0xd0),
            "F0Tg": SMCValue(type: "flt ", bytes: [0, 0, 0, 0], attributes: 0xd4),
            "F0Ac": SMCValue(type: "flt ", bytes: [0, 0xc0, 0x27, 0x45], attributes: 0x84),
            "F0Mn": SMCValue(type: "flt ", bytes: [0, 0, 0x16, 0x45], attributes: 0x84),
            "F0Mx": SMCValue(type: "flt ", bytes: [0, 0, 0, 0x46], attributes: 0x84),
            "F1md": SMCValue(type: "ui8 ", bytes: [1], attributes: 0xd0),
            "F1Tg": SMCValue(type: "flt ", bytes: [0, 0, 0x80, 0x45], attributes: 0xd4),
            "F1Ac": SMCValue(type: "flt ", bytes: [0, 0, 0x7a, 0x45], attributes: 0x84),
            "F1Mn": SMCValue(type: "flt ", bytes: [0, 0, 0, 0x45], attributes: 0x84),
            "F1Mx": SMCValue(type: "flt ", bytes: [0, 0, 0xe0, 0x45], attributes: 0x84),
        ]

        let report = SMCDiagnostics.report(model: "Mac17,9", isNativeARM64: true, read: smc.read)

        #expect(report == """
            Model: Mac17,9
            FNum: type="ui8 " size=1 attributes=0x80 bytes=[02] value=2
            F0md: type="ui8 " size=1 attributes=0xd0 bytes=[00] value=0 (auto)
            F0Tg: type="flt " size=4 attributes=0xd4 bytes=[00 00 00 00] value=0.0 RPM
            F0Ac: type="flt " size=4 attributes=0x84 bytes=[00 c0 27 45] value=2684.0 RPM
            F0Mn: type="flt " size=4 attributes=0x84 bytes=[00 00 16 45] value=2400.0 RPM
            F0Mx: type="flt " size=4 attributes=0x84 bytes=[00 00 00 46] value=8192.0 RPM
            F1md: type="ui8 " size=1 attributes=0xd0 bytes=[01] value=1 (manual)
            F1Tg: type="flt " size=4 attributes=0xd4 bytes=[00 00 80 45] value=4096.0 RPM
            F1Ac: type="flt " size=4 attributes=0x84 bytes=[00 00 7a 45] value=4000.0 RPM
            F1Mn: type="flt " size=4 attributes=0x84 bytes=[00 00 00 45] value=2048.0 RPM
            F1Mx: type="flt " size=4 attributes=0x84 bytes=[00 00 e0 45] value=7168.0 RPM
            """)
        #expect(smc.accesses == keys.map(DiagnosticSMCSpy.Access.read))
    }

    @Test func preservesUnknownModesAndInvalidValuesWithoutSuppressingReadErrors() {
        let smc = DiagnosticSMCSpy()
        smc.errors["F0Ac"] = .permissionDenied(operation: "read", code: 0xe00002e2)
        smc.values = [
            "F0md": SMCValue(type: "ui8 ", bytes: [3], attributes: 0xd0),
            "F0Tg": SMCValue(type: "flt ", bytes: [0, 0, 0xc0, 0x7f], attributes: 0xd4),
            "F1md": SMCValue(type: "ui8 ", bytes: [1, 0], attributes: 0xd0),
            "F1Tg": SMCValue(type: "flt ", bytes: [0, 0, 0x80, 0x7f], attributes: 0xd4),
            "F1Ac": SMCValue(type: "flt ", bytes: [0, 0, 0, 0], attributes: 0x84),
            "F1Mn": SMCValue(type: "fpe2", bytes: [0x23, 0x91], attributes: 0xa4),
            "F1Mx": SMCValue(type: "ui32", bytes: [0, 0, 1, 0], attributes: 0x0e),
        ]

        let report = SMCDiagnostics.report(model: "Mac17,9", isNativeARM64: true, read: smc.read)

        #expect(report == """
            Model: Mac17,9
            FNum: unreadable: The requested key is not present in the Apple SMC.
            F0md: type="ui8 " size=1 attributes=0xd0 bytes=[03] value=3 (unknown mode)
            F0Tg: type="flt " size=4 attributes=0xd4 bytes=[00 00 c0 7f] value=unavailable
            F0Ac: unreadable: Apple SMC read is not permitted (0xe00002e2).
            F0Mn: unreadable: The requested key is not present in the Apple SMC.
            F0Mx: unreadable: The requested key is not present in the Apple SMC.
            F1md: type="ui8 " size=2 attributes=0xd0 bytes=[01 00] value=unavailable
            F1Tg: type="flt " size=4 attributes=0xd4 bytes=[00 00 80 7f] value=unavailable
            F1Ac: type="flt " size=4 attributes=0x84 bytes=[00 00 00 00] value=0.0 RPM
            F1Mn: type="fpe2" size=2 attributes=0xa4 bytes=[23 91] value=2276.25 RPM
            F1Mx: type="ui32" size=4 attributes=0x0e bytes=[00 00 01 00] value=unavailable
            """)
        #expect(smc.accesses == keys.map(DiagnosticSMCSpy.Access.read))
    }

    @Test func unsupportedModelOrArchitectureDoesNotAccessSMC() {
        let smc = DiagnosticSMCSpy()
        for (model, isNativeARM64) in [("Mac17,8", true), ("未知机型", true), ("Mac17,9", false)] { // localization-ignore: unknown hardware identifier test input
            let report = SMCDiagnostics.report(model: model, isNativeARM64: isNativeARM64, read: smc.read)
            #expect(report == "Model: \(model)\nSMC diagnostics: not supported (requires native arm64 Mac17,9)")
        }
        #expect(smc.accesses.isEmpty)
    }
}
