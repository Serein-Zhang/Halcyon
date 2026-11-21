import Testing

@testable import MistCore

private struct FanWrite: Equatable {
    let key: String
    let bytes: [UInt8]

    init(_ key: String, _ bytes: [UInt8]) {
        self.key = key
        self.bytes = bytes
    }
}

private final class FanRig {
    enum Fault: Error { case read, write }

    var model = "Mac17,9"
    var pressure = ThermalPressure.nominal
    var temperature: Double? = 60
    var time: Duration = .zero
    var values: [String: SMCValue] = ["FNum": SMCValue(type: "ui8 ", bytes: [2], attributes: 0x80)]
    var unreadable: Set<String> = []
    var writes: [FanWrite] = []
    var afterWrite: ((FanRig, FanWrite) throws -> Void)?

    init() {
        for id in 0...1 {
            setMode(id, 0)
            setRPM("F\(id)Mn", 2317)
            setRPM("F\(id)Mx", 7826)
        }
        setRPM("F0Ac", 2684)
        setRPM("F0Tg", 2690)
        setRPM("F1Ac", 2900)
        setRPM("F1Tg", 2905)
    }

    var io: FanOverride.IO {
        FanOverride.IO(
            read: { key in
                guard !self.unreadable.contains(key), let value = self.values[key] else { throw Fault.read }
                return value
            },
            write: { key, bytes in
                let write = FanWrite(key, bytes)
                self.writes.append(write)
                guard let value = self.values[key] else { throw Fault.write }
                self.values[key] = SMCValue(type: value.type, bytes: bytes, attributes: value.attributes)
                try self.afterWrite?(self, write)
            },
            conditions: { FanOverride.Conditions(model: self.model, pressure: self.pressure, temperature: self.temperature) },
            monotonicTime: { self.time }
        )
    }

    func setMode(_ id: Int, _ mode: UInt8) {
        values["F\(id)md"] = SMCValue(type: "ui8 ", bytes: [mode], attributes: 0xd0)
    }

    func setRPM(_ key: String, _ rpm: Float) {
        let bits = rpm.bitPattern
        let bytes = (0..<4).map { UInt8(truncatingIfNeeded: bits >> ($0 * 8)) }
        values[key] = SMCValue(type: "flt ", bytes: bytes, attributes: key.hasSuffix("Tg") ? 0xd4 : 0x84)
    }
}

@Suite struct FanOverrideTests {
    @Test func probeAndInitializationAreReadOnlyAndWireWritesAreExact() throws {
        let rig = FanRig()
        try FanOverride.probe(using: rig.io)
        let override = try FanOverride(targets: [1: 4701, 0: 4100], using: rig.io)
        #expect(rig.writes.isEmpty)

        try override.engage()
        let engagement = [
            FanWrite("F0md", [1]), FanWrite("F0Tg", [0x00, 0x20, 0x80, 0x45]),
            FanWrite("F1md", [1]), FanWrite("F1Tg", [0x00, 0xe8, 0x92, 0x45]),
        ]
        #expect(rig.writes == engagement)

        rig.setRPM("F0Ac", 4030)
        rig.setRPM("F1Ac", 4650)
        rig.time = .seconds(5)
        try override.check()
        #expect(rig.writes == engagement)

        try override.restore()
        try override.restore()
        #expect(rig.writes == engagement + [FanWrite("F0md", [0]), FanWrite("F1md", [0])])
        #expect(rig.values["F0md"]?.bytes == [0])
        #expect(rig.values["F1md"]?.bytes == [0])
    }

    @Test(arguments: ["mode write", "target write", "target readback"])
    func ambiguousIOFailureUnwindsEveryPotentiallyChangedMode(_ fault: String) throws {
        let rig = FanRig()
        rig.afterWrite = { rig, write in
            if fault == "mode write", write == FanWrite("F1md", [1]) { throw FanRig.Fault.write }
            if write.key == "F1Tg" {
                if fault == "target write" { throw FanRig.Fault.write }
                if fault == "target readback" { rig.unreadable.insert("F1Tg") }
            }
        }
        let override = try FanOverride(targets: [0: 4100, 1: 4701], using: rig.io)

        #expect(throws: (any Error).self) { try override.engage() }
        let expected = [
            FanWrite("F0md", [1]), FanWrite("F0Tg", [0x00, 0x20, 0x80, 0x45]), FanWrite("F1md", [1]),
        ] + (fault == "mode write" ? [] : [FanWrite("F1Tg", [0x00, 0xe8, 0x92, 0x45])]) + [
            FanWrite("F0md", [0]), FanWrite("F1md", [0]),
        ]
        #expect(rig.writes == expected)
        try override.restore()
        #expect(rig.writes == expected)
    }

    @Test func unavailableReleaseReadbackRetainsOnlyTheUnconfirmedMode() throws {
        let rig = FanRig()
        let override = try FanOverride(targets: [0: 4100, 1: 4701], using: rig.io)
        try override.engage()
        rig.writes.removeAll()
        rig.afterWrite = { rig, write in
            if write == FanWrite("F0md", [0]) {
                rig.setMode(0, 1) // A success status does not guarantee that the firmware applied it.
                rig.unreadable.insert("F0md")
            }
        }

        #expect(throws: (any Error).self) { try override.restore() }
        #expect(rig.writes == [FanWrite("F0md", [0]), FanWrite("F1md", [0])])
        #expect(rig.values["F1md"]?.bytes == [0])

        // A retry may not write a second time without first learning the current mode.
        #expect(throws: (any Error).self) { try override.restore() }
        #expect(rig.writes == [FanWrite("F0md", [0]), FanWrite("F1md", [0])])

        rig.afterWrite = nil
        rig.unreadable.remove("F0md")
        try override.restore()
        try override.restore()
        #expect(rig.writes == [FanWrite("F0md", [0]), FanWrite("F1md", [0]), FanWrite("F0md", [0])])
        #expect(rig.values["F0md"]?.bytes == [0])
    }

    @Test func releaseCanBeConfirmedAfterWriteReportedFailure() throws {
        let rig = FanRig()
        let override = try FanOverride(targets: [1: 4701], using: rig.io)
        try override.engage()
        rig.afterWrite = { _, write in
            if write == FanWrite("F1md", [0]) { throw FanRig.Fault.write }
        }

        try override.restore()
        try override.restore()
        #expect(rig.writes == [FanWrite("F1md", [1]), FanWrite("F1Tg", [0x00, 0xe8, 0x92, 0x45]), FanWrite("F1md", [0])])
    }

    @Test(arguments: [[:], [0: 4100, -1: 4701], [0: 4100, 2: 4701], [0: 4100, 1: 0],
                      [0: 4100, 1: 8000], [0: 4100, 1: 2850], [0: 4100, 1: 2902], [0: 4100, 1: Int.max]])
    func rejectsWholeInvalidRequestBeforeAnyWrite(_ targets: [Int: Int]) {
        let rig = FanRig()
        #expect(throws: (any Error).self) { try FanOverride(targets: targets, using: rig.io) }
        #expect(rig.writes.isEmpty)
    }

    @Test(arguments: ["F1Ac", "F1Tg", "F1Mx"])
    func revalidatesAllFansBeforeAnInitialWrite(_ key: String) throws {
        let rig = FanRig()
        let override = try FanOverride(targets: [0: 4100, 1: 4701], using: rig.io)
        rig.setRPM(key, 5100)

        #expect(throws: (any Error).self) { try override.engage() }
        #expect(rig.writes.isEmpty)
    }

    @Test func validatesUnselectedModesWhenProbingTheModel() {
        let rig = FanRig()
        rig.setMode(1, 3)
        #expect(throws: (any Error).self) { try FanOverride.probe(using: rig.io) }
        #expect(rig.writes.isEmpty)
    }

    @Test(arguments: ["model", "count", "mode spelling", "mode attributes", "target type", "target attributes", "nonfinite RPM", "inverted limits"])
    func doesNotGuessAroundAnUnknownProtocol(_ condition: String) {
        let rig = FanRig()
        switch condition {
        case "model": rig.model = "Mac17,7"
        case "count": rig.values["FNum"] = SMCValue(type: "ui8 ", bytes: [1], attributes: 0x80)
        case "mode spelling":
            let mode = rig.values.removeValue(forKey: "F1md")
            rig.values["F1Md"] = mode
        case "mode attributes": rig.values["F1md"] = SMCValue(type: "ui8 ", bytes: [0], attributes: 0x80)
        case "target type": rig.values["F1Tg"] = SMCValue(type: "fpe2", bytes: [0x2d, 0x64], attributes: 0xd4)
        case "target attributes": rig.values["F1Tg"] = SMCValue(type: "flt ", bytes: [0, 0, 0, 0], attributes: 0x80)
        case "nonfinite RPM": rig.setRPM("F1Ac", .nan)
        case "inverted limits": rig.setRPM("F1Mn", 8000)
        default: Issue.record("Unknown test case: \(condition)")
        }
        #expect(throws: (any Error).self) { try FanOverride.probe(using: rig.io) }
        #expect(throws: (any Error).self) { try FanOverride(targets: [1: 4701], using: rig.io) }
        #expect(rig.writes.isEmpty)
    }

    @Test(arguments: ["pressure", "measured heat", "missing temperature"])
    func unsafeThermalsStopControlAndBlockReadOnlyPreflight(_ condition: String) throws {
        let rig = FanRig()
        let override = try FanOverride(targets: [0: 4100], using: rig.io)
        try override.engage()
        switch condition {
        case "pressure": rig.pressure = .fair
        case "measured heat": rig.temperature = 75
        case "missing temperature": rig.temperature = nil
        default: Issue.record("Unknown test case: \(condition)")
        }

        #expect(throws: (any Error).self) { try override.check() }
        #expect(throws: (any Error).self) { try FanOverride.probe(using: rig.io) }
        #expect(rig.writes == [FanWrite("F0md", [1]), FanWrite("F0Tg", [0x00, 0x20, 0x80, 0x45]), FanWrite("F0md", [0])])
    }

    @Test func onlyWaitsTheSpinUpGraceBeforeReleasingAStalledFan() throws {
        let rig = FanRig()
        let override = try FanOverride(targets: [0: 4100], using: rig.io)
        try override.engage()
        rig.setRPM("F0Ac", 0)

        rig.time = .milliseconds(4999)
        try override.check()
        #expect(rig.writes.count == 2)
        rig.time = .seconds(5)
        #expect(throws: (any Error).self) { try override.check() }
        #expect(rig.writes.last == FanWrite("F0md", [0]))
    }

    @Test func targetDriftDuringSpinUpReleasesWithoutReapplication() throws {
        let rig = FanRig()
        let override = try FanOverride(targets: [0: 4100], using: rig.io)
        try override.engage()
        rig.setRPM("F0Tg", 4200)

        #expect(throws: (any Error).self) { try override.check() }
        #expect(throws: (any Error).self) { try override.engage() }
        try override.restore()
        #expect(rig.writes == [FanWrite("F0md", [1]), FanWrite("F0Tg", [0x00, 0x20, 0x80, 0x45]), FanWrite("F0md", [0])])
    }

    @Test func systemAlreadyBackInAutomaticModeIsNeverReapplied() throws {
        let rig = FanRig()
        let override = try FanOverride(targets: [0: 4100], using: rig.io)
        try override.engage()
        rig.setMode(0, 0)

        #expect(throws: (any Error).self) { try override.check() }
        #expect(throws: (any Error).self) { try override.engage() }
        try override.restore()
        #expect(rig.writes == [FanWrite("F0md", [1]), FanWrite("F0Tg", [0x00, 0x20, 0x80, 0x45])])
    }
}
