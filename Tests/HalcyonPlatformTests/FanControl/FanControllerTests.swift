import Foundation
import Testing

@testable import HalcyonPlatform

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

    /// Idle speeds (`F#Ac`, `F#Tg`) per fan id.
    private static let idle: [(actual: Float, target: Float)] = [
        (2684, 2690), (2900, 2905), (3120, 3125), (3340, 3345),
    ]

    var pressure = ThermalPressure.nominal
    var temperature: Double? = 60
    var time: Duration = .zero
    var values: [String: SMCValue]
    var unreadable: Set<String> = []
    var writes: [FanWrite] = []
    var afterRead: ((FanRig, String) throws -> Void)?
    var afterWrite: ((FanRig, FanWrite) throws -> Void)?
    var waits: [TimeInterval] = []
    var afterWait: ((FanRig, TimeInterval) -> Void)?
    /// `md` as on Mac17,9, or `Md` as on other models.
    let modeSuffix: String

    /// Up to four fans with the Mac17,9 range 2317…7826 RPM, idling in automatic mode.
    init(fans: Int = 2, modeSuffix: String = "md") {
        self.modeSuffix = modeSuffix
        values = ["FNum": SMCValue(type: "ui8 ", bytes: [UInt8(fans)], attributes: 0x80)]
        for id in 0..<fans {
            setMode(id, 0)
            setRPM("F\(id)Mn", 2317)
            setRPM("F\(id)Mx", 7826)
            setRPM("F\(id)Ac", Self.idle[id].actual)
            setRPM("F\(id)Tg", Self.idle[id].target)
        }
    }

    var io: FanController.IO {
        FanController.IO(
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
            conditions: {
                FanController.Conditions(pressure: self.pressure, temperature: self.temperature)
            },
            monotonicTime: { self.time },
            wait: { interval in
                self.waits.append(interval)
                self.afterWait?(self, interval)
            }
        )
    }

    func setMode(_ id: Int, _ mode: UInt8) {
        values["F\(id)\(modeSuffix)"] = SMCValue(type: "ui8 ", bytes: [mode], attributes: 0xd0)
    }

    func setRPM(_ key: String, _ rpm: Float) {
        values[key] = SMCValue(type: "flt ", bytes: Self.bytes(rpm), attributes: key.hasSuffix("Tg") ? 0xd4 : 0x84)
    }

    static func bytes(_ rpm: Float) -> [UInt8] {
        let bits = rpm.bitPattern
        return (0..<4).map { UInt8(truncatingIfNeeded: bits >> ($0 * 8)) }
    }

    /// Applies the targets and settles the fans at them, so the next tick holds.
    func holding(_ controller: FanController, _ targets: [Int: Int]) throws {
        try controller.apply(targets)
        for (id, rpm) in targets { setRPM("F\(id)Ac", Float(rpm)) }
        time += .seconds(1)
        controller.tick()
        writes.removeAll()
    }
}

private let released = [FanWrite("F0md", [0]), FanWrite("F1md", [0])]

@Suite struct FanControllerTests {
    @Test func applyWritesModeThenTargetPerFanInIDOrder() throws {
        let rig = FanRig()
        let controller = FanController(io: rig.io)
        try controller.apply([1: 4701, 0: 4100])

        #expect(rig.writes == [
            FanWrite("F0md", [1]), FanWrite("F0Tg", [0x00, 0x20, 0x80, 0x45]),
            FanWrite("F1md", [1]), FanWrite("F1Tg", [0x00, 0xe8, 0x92, 0x45]),
        ])
        #expect(controller.state == .applying([0: 4100, 1: 4701]))
    }
    @Test func delayedManualModeReadbackIsRetriedBeforeWritingTarget() throws {
        let rig = FanRig()
        let controller = FanController(io: rig.io)
        var modeOneWasReadBack = false
        var targetWasWrittenAfterVerification = false
        rig.afterRead = { rig, key in
            if key == "F0md", rig.values[key]?.bytes == [1] {
                modeOneWasReadBack = true
            }
        }
        rig.afterWrite = { rig, write in
            if write.key == "F0md", write.bytes == [1] {
                rig.setMode(0, 0)
            } else if write.key == "F0Tg" {
                targetWasWrittenAfterVerification = modeOneWasReadBack
            }
        }
        rig.afterWait = { rig, _ in
            if rig.waits.count == 2 { rig.setMode(0, 1) }
        }

        try controller.apply([0: 4100])

        #expect(rig.waits == [0.05, 0.05])
        #expect(rig.writes == [
            FanWrite("F0md", [1]), FanWrite("F0Tg", FanRig.bytes(4100)),
        ])
        #expect(modeOneWasReadBack)
        #expect(targetWasWrittenAfterVerification)
        #expect(controller.state == .applying([0: 4100]))
    }

    @Test func manualModeReadbackThatStaysAutomaticExhaustsRetriesWithoutWritingTarget() {
        let rig = FanRig()
        let controller = FanController(io: rig.io)
        rig.afterWrite = { rig, write in
            if write.key == "F0md", write.bytes == [1] {
                rig.setMode(0, 0)
            }
        }

        let error = #expect(throws: FanControlError.self) { try controller.apply([0: 4100]) }

        #expect(error?.message == "风扇 1 未能进入手动模式")
        #expect(rig.waits == Array(repeating: 0.05, count: 10))
        #expect(rig.writes == [FanWrite("F0md", [1])])
        #expect(controller.state == .fallback("风扇 1 未能进入手动模式"))
        #expect(rig.values["F0md"]?.bytes == [0])
    }


    @Test(arguments: [999, 9000])
    func outOfRangeTargetIsRejectedBeforeAnyWrite(_ rpm: Int) {
        let rig = FanRig()
        let controller = FanController(io: rig.io)
        #expect(throws: FanControlError.self) { try controller.apply([0: 4100, 1: rpm]) }
        #expect(rig.writes.isEmpty)
        #expect(controller.state == .automatic)
    }

    @Test(arguments: [[:], [2: 4100], [0: 4100, -1: 4100]])
    func malformedRequestIsRejectedBeforeAnyWrite(_ targets: [Int: Int]) {
        let rig = FanRig()
        let controller = FanController(io: rig.io)
        #expect(throws: FanControlError.self) { try controller.apply(targets) }
        #expect(rig.writes.isEmpty)
    }

    @Test func targetBelowTheCurrentSpeedIsAllowed() throws {
        let rig = FanRig()
        rig.setRPM("F0Ac", 3800)
        rig.setRPM("F0Tg", 3800)
        let controller = FanController(io: rig.io)
        try controller.apply([0: 2400])

        #expect(rig.writes == [FanWrite("F0md", [1]), FanWrite("F0Tg", FanRig.bytes(2400))])
        #expect(controller.state == .applying([0: 2400]))
    }

    @Test func echoedTargetWithSpeedInToleranceHoldsAfterOneTick() throws {
        let rig = FanRig()
        let controller = FanController(io: rig.io)
        try controller.apply([0: 4100, 1: 4701])
        rig.time = .seconds(1)
        controller.tick()
        #expect(controller.state == .applying([0: 4100, 1: 4701]))

        // Tolerance is max(10 % of the target, 150 RPM).
        rig.setRPM("F0Ac", 3700)
        rig.setRPM("F1Ac", 5160)
        rig.time = .seconds(2)
        controller.tick()
        #expect(controller.state == .holding([0: 4100, 1: 4701]))
        #expect(rig.writes.count == 4)
    }

    @Test func speedThatNeverConvergesIsReleasedAfterTwentySeconds() throws {
        let rig = FanRig()
        let controller = FanController(io: rig.io)
        try controller.apply([0: 4100, 1: 4701])
        rig.writes.removeAll()
        for second in 1...20 {
            rig.time = .seconds(second)
            controller.tick()
        }
        #expect(controller.state == .applying([0: 4100, 1: 4701]))
        #expect(rig.writes.isEmpty)

        rig.time = .seconds(21)
        controller.tick()
        #expect(rig.writes == released)
        #expect(controller.state == .fallback("风扇 1 未能在 20 秒内达到 4100 RPM（实测 2684）"))
        #expect(rig.values["F0md"]?.bytes == [0])
        #expect(rig.values["F1md"]?.bytes == [0])
    }

    @Test func elevatedPressureReleasesUnlessEveryTargetIsNearMaximum() throws {
        let rig = FanRig()
        let controller = FanController(io: rig.io)
        try rig.holding(controller, [0: 4100, 1: 4701])
        rig.pressure = .serious
        rig.time += .seconds(1)
        controller.tick()
        #expect(rig.writes == released)
        #expect(controller.state == .fallback("系统热压力升高（严重），已交回系统自动"))

        let hot = FanRig()
        hot.pressure = .serious
        let full = FanController(io: hot.io)
        #expect(throws: FanControlError.self) { try full.apply([0: 4100, 1: 4701]) }
        #expect(hot.writes.isEmpty)
        // 7500 ≥ 95 % of the 7826 RPM maximum.
        try hot.holding(full, [0: 7826, 1: 7500])
        hot.pressure = .critical
        for _ in 0..<6 {
            hot.time += .seconds(1)
            full.tick()
        }
        #expect(hot.writes.isEmpty)
        #expect(full.state == .holding([0: 7826, 1: 7500]))
    }

    @Test func sustainedGuardTemperatureReleasesOnTheFifthTick() throws {
        let rig = FanRig()
        let controller = FanController(io: rig.io)
        try rig.holding(controller, [0: 4100, 1: 4701])
        func tick(_ temperature: Double?) {
            rig.temperature = temperature
            rig.time += .seconds(1)
            controller.tick()
        }

        for _ in 0..<4 { tick(95) }
        tick(94.9)  // A cooler sample restarts the count.
        for _ in 0..<4 { tick(95) }
        tick(nil)  // An unreadable temperature is not evidence of heat.
        for _ in 0..<4 { tick(97) }
        #expect(rig.writes.isEmpty)
        #expect(controller.state == .holding([0: 4100, 1: 4701]))

        tick(97)
        #expect(rig.writes == released)
        #expect(controller.state == .fallback("芯片温度持续达到 95 °C，已交回系统自动"))
    }

    @Test func reclaimedFanIsReassertedOnceThenReleasedWithinAMinute() throws {
        let rig = FanRig()
        let controller = FanController(io: rig.io)
        try rig.holding(controller, [0: 4100, 1: 4701])

        rig.setMode(0, 0)
        rig.time = .seconds(10)
        controller.tick()
        #expect(rig.writes == [FanWrite("F0md", [1]), FanWrite("F0Tg", FanRig.bytes(4100))])
        #expect(controller.state == .holding([0: 4100, 1: 4701]))
        rig.time = .seconds(11)
        controller.tick()
        #expect(rig.writes.count == 2)

        rig.setMode(0, 0)
        rig.time = .seconds(40)
        controller.tick()
        #expect(rig.writes == [FanWrite("F0md", [1]), FanWrite("F0Tg", FanRig.bytes(4100)), FanWrite("F1md", [0])])
        #expect(controller.state == .fallback("风扇模式被系统或其他风扇软件改动，已交回系统自动"))
    }

    @Test func overwrittenTargetCountsAsReclaimedAfterTheEchoGrace() throws {
        let rig = FanRig()
        let controller = FanController(io: rig.io)
        try rig.holding(controller, [0: 4100, 1: 4701])

        rig.setRPM("F1Tg", 3000)
        rig.time = .seconds(20)
        controller.tick()
        #expect(rig.writes == [FanWrite("F1md", [1]), FanWrite("F1Tg", FanRig.bytes(4701))])

        // A reclaim more than a minute after the last reassertion is reasserted again.
        rig.writes.removeAll()
        rig.setRPM("F1Tg", 3000)
        rig.time = .seconds(81)
        controller.tick()
        #expect(rig.writes == [FanWrite("F1md", [1]), FanWrite("F1Tg", FanRig.bytes(4701))])
        #expect(controller.state == .holding([0: 4100, 1: 4701]))
    }

    @Test func unconfirmedReleaseFailsAndRefusesNewControl() throws {
        let rig = FanRig()
        let controller = FanController(io: rig.io)
        try controller.apply([0: 4100, 1: 4701])
        rig.writes.removeAll()
        rig.afterWrite = { rig, write in
            guard write.key.hasSuffix("md"), write.bytes == [0] else { return }
            rig.values[write.key] = SMCValue(type: "ui8 ", bytes: [1], attributes: 0xd0)
            throw FanRig.Fault.write
        }

        controller.releaseAll(reason: nil)
        #expect(rig.writes == released + released + released)
        guard case .failed(let reason) = controller.state else {
            Issue.record("Expected a failed hand-back, got \(controller.state)")
            return
        }
        #expect(reason.hasPrefix("未能确认风扇已交回系统自动控制："))

        rig.afterWrite = nil
        #expect(throws: FanControlError.self) { try controller.apply([0: 4100, 1: 4701]) }
        #expect(rig.writes.count == 6)
    }

    @Test func launchRecoveryReleasesLeftoverManualMode() {
        let rig = FanRig()
        rig.setMode(1, 1)
        let controller = FanController(io: rig.io)
        controller.recoverAtLaunch()
        #expect(rig.writes == [FanWrite("F1md", [0])])
        #expect(controller.state == .automatic)

        let idle = FanRig()
        let untouched = FanController(io: idle.io)
        untouched.recoverAtLaunch()
        #expect(idle.writes.isEmpty)
        #expect(untouched.state == .automatic)
    }

    @Test(arguments: [0, 5])
    func anUnsupportedFanCountIsNeverWritten(_ count: Int) throws {
        let rig = FanRig()
        rig.values["FNum"] = SMCValue(type: "ui8 ", bytes: [UInt8(count)], attributes: 0x80)
        rig.setMode(0, 1)
        let support = FanController.controlSupport(model: "Mac17,9", fanCount: count, isAppleSilicon: true)
        guard case .unsupported(let reason) = support else {
            Issue.record("Expected \(count) fans to be unsupported, got \(support)")
            return
        }
        let controller = FanController(io: rig.io)
        controller.recoverAtLaunch()
        #expect(controller.state == .unsupported(reason))

        controller.releaseAll(reason: nil)
        #expect(throws: FanControlError.self) { try controller.apply([0: 4100]) }
        controller.tick()
        #expect(controller.state == .unsupported(reason))

        // Found by the first request just the same when the launch did not read FNum.
        let late = FanController(io: rig.io)
        #expect(throws: FanControlError.self) { try late.apply([0: 4100]) }
        #expect(late.state == .unsupported(reason))
        #expect(rig.writes.isEmpty)
    }

    @Test func controlSupportIsVerifiedOnMac17_9AndBetaOnOtherAppleSiliconMacsWithFans() {
        #expect(FanController.controlSupport(model: "Mac17,9", fanCount: 2, isAppleSilicon: true) == .verified)
        for count in 1...4 {
            #expect(FanController.controlSupport(model: "Mac14,6", fanCount: count, isAppleSilicon: true) == .beta)
        }
        #expect(
            FanController.controlSupport(model: "Mac17,3", fanCount: 0, isAppleSilicon: true)
                == .unsupported("此 Mac 没有风扇，监测功能不受影响。"))
        #expect(
            FanController.controlSupport(model: "Mac14,6", fanCount: 5, isAppleSilicon: true)
                == .unsupported("此 Mac 报告了 5 台风扇，超出已知的机型，暂不支持风扇控制。"))
        #expect(
            FanController.controlSupport(model: "MacBookPro16,1", fanCount: 2, isAppleSilicon: false)
                == .unsupported(FanController.appleSiliconOnly))
    }

    @Test func aSingleFanMacIsTakenHeldAndHandedBack() throws {
        let rig = FanRig(fans: 1)
        let controller = FanController(io: rig.io)
        controller.recoverAtLaunch()
        #expect(throws: FanControlError.self) { try controller.apply([0: 4100, 1: 4100]) }
        #expect(rig.writes.isEmpty)

        try controller.apply([0: 4100])
        #expect(rig.writes == [FanWrite("F0md", [1]), FanWrite("F0Tg", FanRig.bytes(4100))])
        rig.setRPM("F0Ac", 4100)
        rig.time = .seconds(1)
        controller.tick()
        #expect(controller.state == .holding([0: 4100]))

        rig.writes.removeAll()
        rig.pressure = .serious
        rig.time = .seconds(2)
        controller.tick()
        #expect(rig.writes == [FanWrite("F0md", [0])])
        #expect(controller.state == .fallback("系统热压力升高（严重），已交回系统自动"))
    }

    @Test func aThreeFanMacTakesEveryFanInOrderAndHandsThemAllBack() throws {
        let leftover = FanRig(fans: 3)
        leftover.setMode(2, 1)
        FanController(io: leftover.io).recoverAtLaunch()
        #expect(leftover.writes == [FanWrite("F2md", [0])])

        let rig = FanRig(fans: 3)
        let controller = FanController(io: rig.io)
        let targets = [0: 4100, 1: 4701, 2: 5000]
        try controller.apply(targets)
        #expect(rig.writes == [
            FanWrite("F0md", [1]), FanWrite("F0Tg", FanRig.bytes(4100)),
            FanWrite("F1md", [1]), FanWrite("F1Tg", FanRig.bytes(4701)),
            FanWrite("F2md", [1]), FanWrite("F2Tg", FanRig.bytes(5000)),
        ])
        for (id, rpm) in targets { rig.setRPM("F\(id)Ac", Float(rpm)) }
        rig.time = .seconds(1)
        controller.tick()
        #expect(controller.state == .holding(targets))

        // Below half of the 2317 RPM minimum on the third fan, for five ticks.
        rig.writes.removeAll()
        rig.setRPM("F2Ac", 1000)
        for second in 2...6 {
            rig.time = .seconds(second)
            controller.tick()
        }
        #expect(rig.writes == [FanWrite("F0md", [0]), FanWrite("F1md", [0]), FanWrite("F2md", [0])])
        #expect(controller.state == .fallback("风扇 3 转速异常（实测 1000 RPM）"))
    }

    @Test func fansAnsweringToUppercaseModeKeysAreDrivenThroughThem() throws {
        let rig = FanRig(modeSuffix: "Md")
        rig.setMode(1, 1)
        let controller = FanController(io: rig.io)
        controller.recoverAtLaunch()
        #expect(rig.writes == [FanWrite("F1Md", [0])])

        rig.writes.removeAll()
        try controller.apply([0: 4100, 1: 4701])
        #expect(rig.writes == [
            FanWrite("F0Md", [1]), FanWrite("F0Tg", FanRig.bytes(4100)),
            FanWrite("F1Md", [1]), FanWrite("F1Tg", FanRig.bytes(4701)),
        ])

        rig.writes.removeAll()
        controller.releaseAll(reason: nil)
        #expect(rig.writes == [FanWrite("F0Md", [0]), FanWrite("F1Md", [0])])
        #expect(controller.state == .automatic)
    }

    @Test(arguments: [false, true])
    func aFanWithoutAUsableModeKeyIsRefusedBeforeAnyWrite(readOnlyKey: Bool) throws {
        let rig = FanRig()
        // Neither spelling reads, or only a read-only one does.
        rig.values["F1md"] = readOnlyKey ? SMCValue(type: "ui8 ", bytes: [0], attributes: 0x80) : nil
        let controller = FanController(io: rig.io)
        controller.recoverAtLaunch()
        #expect(controller.state == .automatic)

        let error = #expect(throws: FanControlError.self) { try controller.apply([0: 4100, 1: 4701]) }
        #expect(error?.message == "风扇 2 读不到模式键（F1md／F1Md），无法控制。")
        #expect(rig.writes.isEmpty)
        #expect(controller.state == .automatic)

        // The fan that answers can still be taken on its own.
        try controller.apply([0: 4100])
        #expect(rig.writes == [FanWrite("F0md", [1]), FanWrite("F0Tg", FanRig.bytes(4100))])
    }

    @Test func stalledFanIsReleasedOnTheFifthTick() throws {
        let rig = FanRig()
        let controller = FanController(io: rig.io)
        try rig.holding(controller, [0: 4100, 1: 4701])
        // Below half of the 2317 RPM minimum.
        rig.setRPM("F1Ac", 1100)
        for _ in 0..<4 {
            rig.time += .seconds(1)
            controller.tick()
        }
        #expect(rig.writes.isEmpty)

        rig.time += .seconds(1)
        controller.tick()
        #expect(rig.writes == released)
        #expect(controller.state == .fallback("风扇 2 转速异常（实测 1100 RPM）"))
    }

    @Test func threeConsecutiveUnreadableTicksRelease() throws {
        let rig = FanRig()
        let controller = FanController(io: rig.io)
        try rig.holding(controller, [0: 4100, 1: 4701])
        func tick() {
            rig.time += .seconds(1)
            controller.tick()
        }

        rig.unreadable.insert("F1Ac")
        tick()
        tick()
        rig.unreadable.removeAll()
        tick()  // A good read restarts the count.
        rig.unreadable.insert("F1Ac")
        tick()
        tick()
        #expect(rig.writes.isEmpty)
        tick()
        #expect(rig.writes == released)
        #expect(controller.state == .fallback("无法读取风扇状态"))
    }

    @Test func retargetingKeepsManualModeAndReleasesDroppedFans() throws {
        let rig = FanRig()
        let controller = FanController(io: rig.io)
        try rig.holding(controller, [0: 7800, 1: 7800])

        try controller.apply([0: 5100, 1: 5100])
        #expect(rig.writes == [FanWrite("F0Tg", FanRig.bytes(5100)), FanWrite("F1Tg", FanRig.bytes(5100))])
        #expect(controller.state == .applying([0: 5100, 1: 5100]))

        rig.writes.removeAll()
        try controller.apply([0: 4100])
        #expect(rig.writes == [FanWrite("F1md", [0]), FanWrite("F0Tg", FanRig.bytes(4100))])
        #expect(controller.state == .applying([0: 4100]))
    }

    @Test func fallbackIsOnlyMarkedFromAutomatic() throws {
        let rig = FanRig()
        let controller = FanController(io: rig.io)
        try controller.apply([0: 4100])
        controller.markFallback("唤醒后未能恢复")
        #expect(controller.state == .applying([0: 4100]))

        controller.releaseAll(reason: nil)
        controller.markFallback("唤醒后未能恢复")
        #expect(controller.state == .fallback("唤醒后未能恢复"))
    }
}

@Suite struct HelperWireTests {
    @Test func requestsAndRepliesRoundTripThroughJSON() throws {
        let requests: [HelperRequest] = [.status, .automatic, .fixed([0: 7800, 1: 5100])]
        for request in requests {
            let data = try JSONEncoder().encode(request)
            #expect(try JSONDecoder().decode(HelperRequest.self, from: data) == request)
        }
        let states: [HelperControlState] = [
            .automatic, .applying([0: 4100]), .holding([0: 4100, 1: 4701]), .fallback("a"), .failed("b"),
            .unsupported("c"),
        ]
        for state in states {
            let reply = HelperReply(state: state, error: "x")
            let data = try JSONEncoder().encode(reply)
            #expect(try JSONDecoder().decode(HelperReply.self, from: data) == reply)
        }
    }

    @Test func xpcInterfaceAcceptsTheHelperProtocol() {
        let interface = NSXPCInterface(with: FanHelperXPC.self)
        #expect(NSStringFromProtocol(interface.protocol) == NSStringFromProtocol(FanHelperXPC.self))
    }
}
