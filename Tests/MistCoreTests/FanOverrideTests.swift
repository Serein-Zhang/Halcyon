import Darwin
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
    enum Fault: Error { case read, write, stop }

    var model = "Mac17,9"
    var pressure = ThermalPressure.nominal
    var temperature: Double? = 60
    var time: Duration = .zero
    var values: [String: SMCValue] = ["FNum": SMCValue(type: "ui8 ", bytes: [2], attributes: 0x80)]
    var unreadable: Set<String> = []
    var writes: [FanWrite] = []
    var afterRead: ((FanRig, String) throws -> Void)?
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
                try self.afterRead?(self, key)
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
        #expect(try override.check() == .pending(remaining: .seconds(5)))

        rig.setRPM("F0Ac", 4030)
        rig.setRPM("F1Ac", 4650)
        rig.time = .seconds(1)
        #expect(try override.check() == .pending(remaining: .seconds(4)))
        #expect(try override.check() == .pending(remaining: .seconds(4)))
        rig.time = .milliseconds(1250)
        #expect(try override.check() == .active)
        #expect(rig.writes == engagement)

        try override.restore()
        try override.restore()
        #expect(rig.writes == engagement + [FanWrite("F0md", [0]), FanWrite("F1md", [0])])
        #expect(rig.values["F0md"]?.bytes == [0])
        #expect(rig.values["F1md"]?.bytes == [0])
    }

    @Test func maximumTargetAcceptsMeasuredOvershootWithinTolerance() throws {
        let rig = FanRig()
        let override = try FanOverride(targets: [0: 7826], using: rig.io)
        try override.engage()
        rig.setRPM("F0Ac", 8000)
        rig.time = .seconds(1)
        #expect(try override.check() == .pending(remaining: .seconds(4)))
        rig.time = .milliseconds(1249)
        #expect(try override.check() == .pending(remaining: .milliseconds(3751)))
        rig.time = .milliseconds(1250)
        #expect(try override.check() == .active)
        #expect(rig.values["F0md"]?.bytes == [1])
        #expect(rig.writes.map(\.key) == ["F0md", "F0Tg"])

        try override.restore()
        #expect(rig.values["F0md"]?.bytes == [0])
        #expect(rig.writes.map(\.key) == ["F0md", "F0Tg", "F0md"])
    }

    @Test(arguments: ["hardware maximum", "requested target"])
    func excessiveMeasuredSpeedRestoresAutomaticMode(_ condition: String) throws {
        let rig = FanRig()
        let maximumTarget = condition == "hardware maximum"
        let override = try FanOverride(targets: [0: maximumTarget ? 7826 : 4100], using: rig.io)
        try override.engage()
        rig.setRPM("F0Ac", maximumTarget ? 8000 : 4100)
        rig.time = .seconds(1)
        #expect(try override.check() == .pending(remaining: .seconds(4)))
        rig.time = .milliseconds(1250)
        #expect(try override.check() == .active)

        rig.setRPM("F0Ac", maximumTarget ? 8610 : 5000)
        #expect(throws: (any Error).self) { try override.check() }
        #expect(rig.values["F0md"]?.bytes == [0])
        try override.restore()
        #expect(rig.writes.map(\.key) == ["F0md", "F0Tg", "F0md"])
    }

    @Test(arguments: [Float(1000), 8000])
    func outOfRangeReportedTargetIsRejectedAndRestores(_ target: Float) throws {
        let rig = FanRig()
        rig.setRPM("F0Tg", target)
        #expect(throws: (any Error).self) { try FanOverride.probe(using: rig.io) }
        #expect(rig.writes.isEmpty)

        rig.setRPM("F0Tg", 2690)
        let override = try FanOverride(targets: [0: 7826], using: rig.io)
        try override.engage()
        rig.setRPM("F0Ac", 8000)
        rig.time = .seconds(1)
        #expect(try override.check() == .pending(remaining: .seconds(4)))
        rig.time = .milliseconds(1250)
        #expect(try override.check() == .active)
        rig.setRPM("F0Tg", target)

        #expect(throws: (any Error).self) { try override.check() }
        #expect(rig.values["F0md"]?.bytes == [0])
        try override.restore()
        #expect(rig.writes.map(\.key) == ["F0md", "F0Tg", "F0md"])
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

    @Test func unconfirmedRestoreContinuesReadingButNeverReplaysTheHandoff() throws {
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

        // Even if later reads show that the first write did not take effect, no replay.
        #expect(throws: (any Error).self) { try override.restore() }
        #expect(rig.writes == [FanWrite("F0md", [0]), FanWrite("F1md", [0])])

        rig.afterWrite = nil
        rig.unreadable.remove("F0md")
        #expect(throws: (any Error).self) { try override.restore() }
        rig.setMode(0, 0) // The firmware/system can finish handing back independently.
        try override.restore()
        try override.restore()
        #expect(rig.writes == [FanWrite("F0md", [0]), FanWrite("F1md", [0])])
        #expect(rig.values["F0md"]?.bytes == [0])
    }

    @Test func unreadableModeDefersOnlyThatFansFirstHandoffAttempt() throws {
        let rig = FanRig()
        let override = try FanOverride(targets: [0: 4100, 1: 4701], using: rig.io)
        try override.engage()
        rig.writes.removeAll()
        rig.unreadable.insert("F0md")

        #expect(throws: (any Error).self) { try override.restore() }
        #expect(rig.writes == [FanWrite("F1md", [0])])
        rig.unreadable.remove("F0md")
        try override.restore()
        try override.restore()
        #expect(rig.writes == [FanWrite("F1md", [0]), FanWrite("F0md", [0])])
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

    @Test(arguments: ["already near target", "old target equal", "stopped", "too cold"])
    func rejectsAnAmbiguousOrColdBaselineWithoutWriting(_ condition: String) {
        let rig = FanRig()
        switch condition {
        case "already near target": rig.setRPM("F0Ac", 3960)
        case "old target equal": rig.setRPM("F0Tg", 4100)
        case "stopped": rig.setRPM("F0Ac", 0)
        case "too cold": rig.temperature = 29
        default: Issue.record("Unknown test case: \(condition)")
        }

        #expect(throws: (any Error).self) { try FanOverride(targets: [0: 4100], using: rig.io) }
        #expect(rig.writes.isEmpty)
    }

    @Test func rechecksTheOldTargetAfterModeToggleBeforeSettingIt() throws {
        let rig = FanRig()
        let override = try FanOverride(targets: [0: 4100], using: rig.io)
        rig.afterWrite = { rig, write in
            if write == FanWrite("F0md", [1]) { rig.setRPM("F0Tg", 4100) }
        }

        #expect(throws: (any Error).self) { try override.engage() }
        #expect(rig.writes == [FanWrite("F0md", [1]), FanWrite("F0md", [0])])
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

    @Test(arguments: ["pressure", "unknown pressure", "measured heat", "cold", "missing temperature", "invalid RPM"])
    func pendingControlRestoresOnUnsafeOrUnknownReadings(_ condition: String) throws {
        let rig = FanRig()
        let override = try FanOverride(targets: [0: 4100], using: rig.io)
        try override.engage()
        switch condition {
        case "pressure": rig.pressure = .fair
        case "unknown pressure": rig.pressure = .unknown
        case "measured heat": rig.temperature = 75
        case "cold": rig.temperature = 29
        case "missing temperature": rig.temperature = nil
        case "invalid RPM": rig.setRPM("F0Ac", .nan)
        default: Issue.record("Unknown test case: \(condition)")
        }

        #expect(throws: (any Error).self) { try override.check() }
        #expect(throws: (any Error).self) { try FanOverride.probe(using: rig.io) }
        #expect(rig.writes == [FanWrite("F0md", [1]), FanWrite("F0Tg", [0x00, 0x20, 0x80, 0x45]), FanWrite("F0md", [0])])
    }

    @Test func staleEchoThenConvergenceQualifiesOnlyAfterBothFansAreConfirmedTwice() throws {
        let rig = FanRig()
        rig.afterWrite = { rig, write in
            if write.key == "F0Tg" { rig.setRPM("F0Tg", 2690) }
        }
        let override = try FanOverride(targets: [0: 4100, 1: 4701], using: rig.io)
        try override.engage()
        let engagement = [
            FanWrite("F0md", [1]), FanWrite("F0Tg", [0x00, 0x20, 0x80, 0x45]),
            FanWrite("F1md", [1]), FanWrite("F1Tg", [0x00, 0xe8, 0x92, 0x45]),
        ]
        #expect(try override.check() == .pending(remaining: .seconds(5)))

        rig.setRPM("F0Ac", 4050)
        rig.setRPM("F1Ac", 4650)
        rig.time = .milliseconds(500)
        // Physical convergence alone does not prove the setpoint.
        #expect(try override.check() == .pending(remaining: .milliseconds(4500)))
        rig.setRPM("F0Tg", 4100)
        rig.time = .seconds(1)
        #expect(try override.check() == .pending(remaining: .seconds(4)))
        rig.time = .milliseconds(1249)
        #expect(try override.check() == .pending(remaining: .milliseconds(3751)))
        rig.time = .milliseconds(1250)
        #expect(try override.check() == .active)
        #expect(rig.writes == engagement)

        // Once published as active, losing either observation aborts even with a matching echo.
        rig.setRPM("F1Ac", 3950)
        #expect(throws: (any Error).self) { try override.check() }
        #expect(rig.writes == engagement + [FanWrite("F0md", [0]), FanWrite("F1md", [0])])
    }

    @Test(arguments: ["stale and stalled", "response without echo", "echo without response"])
    func missingEitherSourceOfEvidenceTimesOutAndRestores(_ condition: String) throws {
        let rig = FanRig()
        rig.afterWrite = { rig, write in
            if write.key == "F0Tg", condition != "echo without response" { rig.setRPM("F0Tg", 2690) }
        }
        let override = try FanOverride(targets: [0: 4100], using: rig.io)
        try override.engage()
        if condition == "response without echo" { rig.setRPM("F0Ac", 4100) }
        rig.time = .seconds(1)
        #expect(try override.check() == .pending(remaining: .seconds(4)))
        rig.time = .milliseconds(4999)
        #expect(try override.check() == .pending(remaining: .milliseconds(1)))
        #expect(rig.writes.count == 2)
        rig.time = .seconds(5)
        #expect(throws: (any Error).self) { try override.check() }
        #expect(rig.writes == [FanWrite("F0md", [1]), FanWrite("F0Tg", [0x00, 0x20, 0x80, 0x45]), FanWrite("F0md", [0])])
    }

    @Test func confirmationArrivingAtTheDeadlineIsNotAccepted() throws {
        let rig = FanRig()
        let override = try FanOverride(targets: [0: 4100], using: rig.io)
        try override.engage()
        rig.setRPM("F0Ac", 4090)
        rig.time = .milliseconds(4750)
        #expect(try override.check() == .pending(remaining: .milliseconds(250)))
        rig.time = .seconds(5)
        #expect(throws: (any Error).self) { try override.check() }
        #expect(rig.writes.count == 3)
        #expect(rig.writes.last == FanWrite("F0md", [0]))
    }

    @Test func heatPressureChangingDuringFinalSamplePreventsActivation() throws {
        let rig = FanRig()
        let override = try FanOverride(targets: [0: 4100], using: rig.io)
        try override.engage()
        rig.setRPM("F0Ac", 4090)
        rig.time = .seconds(1)
        #expect(try override.check() == .pending(remaining: .seconds(4)))
        rig.afterRead = { rig, key in
            if key == "F0Ac" { rig.pressure = .serious }
        }
        rig.time = .milliseconds(1250)

        #expect(throws: (any Error).self) { try override.check() }
        #expect(rig.writes == [FanWrite("F0md", [1]), FanWrite("F0Tg", [0x00, 0x20, 0x80, 0x45]), FanWrite("F0md", [0])])
    }

    @Test func anUnexpectedInitialEchoStopsBeforeWritingTheNextFan() throws {
        let rig = FanRig()
        rig.afterWrite = { rig, write in
            if write.key == "F0Tg" { rig.setRPM("F0Tg", 4200) }
        }
        let override = try FanOverride(targets: [0: 4100, 1: 4701], using: rig.io)

        #expect(throws: (any Error).self) { try override.engage() }
        #expect(rig.writes == [FanWrite("F0md", [1]), FanWrite("F0Tg", [0x00, 0x20, 0x80, 0x45]), FanWrite("F0md", [0])])
    }

    @Test(arguments: [Float(2690), 4200])
    func targetDriftDuringVerificationReleasesWithoutReapplication(_ echo: Float) throws {
        let rig = FanRig()
        let override = try FanOverride(targets: [0: 4100], using: rig.io)
        try override.engage()
        rig.setRPM("F0Tg", echo)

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

    @Test func unselectedModeDriftAlsoCancelsButDoesNotOverwriteThatMode() throws {
        let rig = FanRig()
        let override = try FanOverride(targets: [0: 4100], using: rig.io)
        try override.engage()
        rig.setMode(1, 3)

        #expect(throws: (any Error).self) { try override.check() }
        #expect(rig.values["F1md"]?.bytes == [3])
        #expect(rig.writes == [FanWrite("F0md", [1]), FanWrite("F0Tg", [0x00, 0x20, 0x80, 0x45]), FanWrite("F0md", [0])])
    }

    @Test func cancellationBetweenModeAndTargetNeverWritesTheTarget() throws {
        let rig = FanRig()
        let override = try FanOverride(targets: [0: 4100], using: rig.io)

        #expect(throws: FanRig.Fault.self) {
            try override.engage {
                if !rig.writes.isEmpty { throw FanRig.Fault.stop }
            }
        }
        #expect(rig.writes == [FanWrite("F0md", [1]), FanWrite("F0md", [0])])
    }

    @Test(arguments: ["STOP", "EOF"])
    func workerRestoresBothPendingFansWithoutSendingEngaged(_ stop: String) throws {
        var descriptors = [Int32](repeating: -1, count: 2)
        let opened = descriptors.withUnsafeMutableBufferPointer {
            socketpair(AF_UNIX, SOCK_STREAM, 0, $0.baseAddress)
        }
        try #require(opened == 0)
        let worker = descriptors[0], client = descriptors[1]
        defer {
            _ = close(worker)
            _ = close(client)
        }
        let flags = fcntl(worker, F_GETFL)
        try #require(flags >= 0)
        try #require(fcntl(worker, F_SETFL, flags | O_NONBLOCK) == 0)
        // Version 1 START with targets 4100 and 4701 RPM. The worker runs the real wire loop
        // on this socket, with mock SMC and with each cancellation queued by the read hook.
        let start: [UInt8] = [1, 2, 0, 6, 0, 0x10, 0x04, 1, 0x12, 0x5d]
        let sent = start.withUnsafeBytes { Darwin.write(client, $0.baseAddress, $0.count) }
        try #require(sent == start.count)

        let rig = FanRig()
        rig.afterWrite = { rig, write in
            if write.key == "F0Tg" { rig.setRPM("F0Tg", 2690) }
            if write.key == "F1Tg" { rig.setRPM("F1Tg", 2905) }
        }
        var observations = 0
        rig.afterRead = { rig, key in
            guard key == "F1Tg", rig.writes.count == 4 else { return }
            observations += 1
            // The first sample is immediately after the write; this one is from pending.
            guard observations == 2 else { return }
            if stop == "EOF" {
                try #require(shutdown(client, SHUT_WR) == 0)
            } else {
                let frame: [UInt8] = [1, 3, 0, 0]
                let sent = frame.withUnsafeBytes { Darwin.write(client, $0.baseAddress, $0.count) }
                try #require(sent == frame.count)
            }
        }
        let status = FanControlWorker.runSession(descriptor: worker) {
            try FanOverride(targets: $0, using: rig.io)
        }
        #expect(status == EXIT_SUCCESS)
        #expect(observations == 2)
        #expect(rig.writes == [
            FanWrite("F0md", [1]), FanWrite("F0Tg", [0x00, 0x20, 0x80, 0x45]),
            FanWrite("F1md", [1]), FanWrite("F1Tg", [0x00, 0xe8, 0x92, 0x45]),
            FanWrite("F0md", [0]), FanWrite("F1md", [0]),
        ])

        try #require(shutdown(worker, SHUT_WR) == 0)
        var response: [UInt8] = []
        var buffer = [UInt8](repeating: 0, count: 1028)
        while true {
            let count = buffer.withUnsafeMutableBytes { Darwin.read(client, $0.baseAddress, $0.count) }
            if count == 0 { break }
            try #require(count > 0)
            response.append(contentsOf: buffer.prefix(count))
        }
        try #require(response.count >= 4)
        #expect(Array(response.prefix(2)) == [1, 7]) // RESTORED, not ENGAGED.
        #expect(response.count == 4 + (Int(response[2]) << 8) + Int(response[3]))
        #expect((response.count == 4) == (stop == "STOP"))
    }
}
