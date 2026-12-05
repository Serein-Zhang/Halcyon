import Foundation

package struct FanControlError: LocalizedError {
    package let message: String
    package var errorDescription: String? { message }

    package init(_ message: String) { self.message = message }
}

/// Whether Halcyon offers fan control on a Mac. Only Mac17,9 was verified on hardware; every other
/// Apple silicon Mac with one to four fans runs under the same helper safety rules as a beta.
package enum ControlSupport: Equatable, Sendable {
    case verified
    case beta
    case unsupported(String)
}

/// Long-lived fixed-RPM control owned by the resident helper. Not thread-safe: the owner
/// calls every method from one serial queue. Every limit below is software policy, not an
/// Apple hardware threshold.
package final class FanController {
    package struct Conditions {
        package let pressure: ThermalPressure
        /// Hottest die temperature in °C; nil when unreadable, never substituted.
        package let temperature: Double?

        package init(pressure: ThermalPressure, temperature: Double?) {
            self.pressure = pressure
            self.temperature = temperature
        }
    }

    package struct IO {
        package let read: (String) throws -> SMCValue
        package let write: (String, [UInt8]) throws -> Void
        package let conditions: () -> Conditions
        package let monotonicTime: () -> Duration
        package let wait: (TimeInterval) -> Void

        package init(
            read: @escaping (String) throws -> SMCValue,
            write: @escaping (String, [UInt8]) throws -> Void,
            conditions: @escaping () -> Conditions,
            monotonicTime: @escaping () -> Duration,
            wait: @escaping (TimeInterval) -> Void = Thread.sleep(forTimeInterval:)
        ) {
            self.read = read
            self.write = write
            self.conditions = conditions
            self.monotonicTime = monotonicTime
            self.wait = wait
        }
    }

    private struct Fan {
        let id: Int
        /// `F#md` or `F#Md`, whichever this Mac answered when the fan was probed.
        let mode: String
        let target: String
        let actual: String
        let minimum: String
        let maximum: String

        init(_ id: Int, mode: String) {
            self.id = id
            self.mode = mode
            target = "F\(id)Tg"
            actual = "F\(id)Ac"
            minimum = "F\(id)Mn"
            maximum = "F\(id)Mx"
        }

        var label: String { "风扇 \(id + 1)" }
    }

    /// FNum, and the fans whose mode key answered; the others cannot be controlled.
    private struct Inventory {
        let count: Int
        let fans: [Fan]
    }

    private struct Speeds {
        let actual: Float
        let target: Float
    }

    /// One fan held by the current control session.
    private struct Control {
        let fan: Fan
        let rpm: Float
        let bytes: [UInt8]
        let limits: ClosedRange<Float>
        var stalls = 0

        var tolerance: Float { max(rpm * FanController.toleranceRatio, FanController.toleranceFloor) }
        var isNearMaximum: Bool { rpm >= limits.upperBound * FanController.nearMaximumRatio }
    }

    /// The owner calls `tick()` at this interval.
    package static let tickInterval: Duration = .seconds(1)
    /// Mode-key spellings, in probing order: Mac17,9 answers to `F#md`, other models to `F#Md`.
    private static let modeKeySuffixes = ["md", "Md"]
    /// SMC key attribute bits every mode and target key must carry: readable and writable.
    private static let readWrite: UInt8 = 0xc0
    private static let automaticMode: [UInt8] = [0]
    private static let manualMode: [UInt8] = [1]
    private static let convergenceWindow: Duration = .seconds(20)
    private static let echoGrace: Duration = .seconds(3)
    private static let toleranceRatio: Float = 0.10
    private static let toleranceFloor: Float = 150
    private static let guardTemperature = 95.0
    private static let guardTicks = 5
    private static let readFailureLimit = 3
    private static let reclaimWindow: Duration = .seconds(60)
    private static let stallRatio: Float = 0.5
    private static let stallTicks = 5
    private static let nearMaximumRatio: Float = 0.95
    private static let releaseAttempts = 3
    private static let releaseInterval: TimeInterval = 0.3

    package private(set) var state: HelperControlState = .automatic
    private let io: IO
    /// FNum, kept once it read as a supported count.
    private var fanCount: Int?
    /// The mode key each fan answered to, kept once found.
    private var modeKeys: [Int: String] = [:]
    private var controls: [Control] = []
    /// Every target is close to its fan's maximum: pressure and temperature guards then keep it.
    private var nearMaximum = false
    private var appliedAt: Duration = .zero
    private var echoDeadline: Duration = .zero
    private var lastReassertAt: Duration?
    private var hotTicks = 0
    private var failedReads = 0

    package var temperatureReadable: Bool { io.conditions().temperature != nil }

    package init(io: IO) {
        self.io = io
    }

    package static func live() throws -> FanController {
        #if arch(arm64)
            return FanController(io: liveIO())
        #else
            throw FanControlError(appleSiliconOnly)
        #endif
    }

    /// Finds the fans and hands back any manual mode left behind by an earlier helper process. An
    /// unsupported FNum makes the controller unsupported; an unreadable one is read again by `apply`.
    package func recoverAtLaunch() {
        guard let fans = try? inventory().fans else { return }
        if fans.contains(where: { (try? Self.mode(Self.read($0.mode, io), key: $0.mode)) == 1 }) {
            releaseAll(reason: nil)
        }
    }

    /// Validates the whole request before any write, then takes or retargets the fans.
    package func apply(_ targets: [Int: Int]) throws {
        switch state {
        case .failed:
            throw FanControlError("此前未能确认风扇已交回系统自动控制，重启 Mac 前不再接管风扇。")
        case .unsupported(let reason):
            throw FanControlError(reason)
        case .automatic, .applying, .holding, .fallback:
            break
        }
        let inventory = try inventory()
        guard !targets.isEmpty else { throw FanControlError("没有指定要控制的风扇。") }
        let ids = targets.keys.sorted()
        if let id = ids.first(where: { !(0..<inventory.count).contains($0) }) {
            throw FanControlError("风扇索引 \(id) 无效，此 Mac 报告了 \(inventory.count) 台风扇。")
        }
        if let id = ids.first(where: { id in !inventory.fans.contains { $0.id == id } }) {
            let keys = Self.modeKeySuffixes.map { "F\(id)\($0)" }.joined(separator: "／")
            throw FanControlError("风扇 \(id + 1) 读不到模式键（\(keys)），无法控制。")
        }

        var controls: [Control] = []
        for fan in inventory.fans {
            guard let target = targets[fan.id] else { continue }
            let limits = try Self.readLimits(fan, io)
            let lowest = Int(limits.lowerBound.rounded(.up))
            let highest = Int(limits.upperBound.rounded(.down))
            guard target >= lowest, target <= highest, let rpm = Float(exactly: target) else {
                throw FanControlError("\(fan.label) 的目标 \(target) RPM 不在 \(lowest)–\(highest) RPM 范围内。")
            }
            let bytes = withUnsafeBytes(of: rpm.bitPattern.littleEndian) { Array($0) }
            controls.append(Control(fan: fan, rpm: rpm, bytes: bytes, limits: limits))
        }
        let nearMaximum = controls.allSatisfy(\.isNearMaximum)
        let pressure = io.conditions().pressure
        if Self.isElevated(pressure), !nearMaximum {
            throw FanControlError("系统热压力偏高（\(Self.title(pressure))），现在只能设定接近最高的转速。")
        }
        var modes: [Int: UInt8] = [:]
        for fan in inventory.fans {
            let mode = try Self.mode(Self.read(fan.mode, io), key: fan.mode)
            guard mode <= 1 else {
                throw FanControlError("\(fan.label) 的模式为未知值（\(fan.mode)=\(mode)），未覆盖该模式。")
            }
            modes[fan.id] = mode
        }

        for fan in inventory.fans where targets[fan.id] == nil && modes[fan.id] == 1 {
            try writeOrAbort(fan.mode, Self.automaticMode)
            do { try Self.requireMode(fan, expected: 0, io) } catch { throw abort("\(fan.label) 未能交回系统自动") }
        }
        for control in controls {
            let fan = control.fan
            if modes[fan.id] == 0 {
                try writeOrAbort(fan.mode, Self.manualMode)
                do { try Self.requireMode(fan, expected: 1, io) } catch { throw abort("\(fan.label) 未能进入手动模式") }
            }
            try writeOrAbort(fan.target, control.bytes)
        }

        let now = io.monotonicTime()
        self.controls = controls
        self.nearMaximum = nearMaximum
        state = .applying(targets)
        appliedAt = now
        echoDeadline = now + Self.echoGrace
        lastReassertAt = nil
        hotTicks = 0
        failedReads = 0
    }

    /// One supervision step; only acts while applying or holding.
    package func tick() {
        let targets: [Int: Int]
        let converging: Bool
        switch state {
        case .applying(let current):
            targets = current
            converging = true
        case .holding(let current):
            targets = current
            converging = false
        case .automatic, .fallback, .failed, .unsupported: return
        }
        let now = io.monotonicTime()
        let conditions = io.conditions()
        if Self.isElevated(conditions.pressure), !nearMaximum {
            releaseAll(reason: "系统热压力升高（\(Self.title(conditions.pressure))），已交回系统自动")
            return
        }
        // An unreadable temperature is not evidence of heat; thermal pressure still guards.
        if let temperature = conditions.temperature, temperature >= Self.guardTemperature {
            hotTicks += 1
        } else {
            hotTicks = 0
        }
        if hotTicks >= Self.guardTicks, !nearMaximum {
            releaseAll(reason: "芯片温度持续达到 \(Int(Self.guardTemperature)) °C，已交回系统自动")
            return
        }

        var readings: [(mode: UInt8, speeds: Speeds)] = []
        do {
            for control in controls {
                let mode = try Self.mode(Self.read(control.fan.mode, io), key: control.fan.mode)
                readings.append((mode, try Self.readSpeeds(control.fan, io)))
            }
        } catch {
            failedReads += 1
            if failedReads >= Self.readFailureLimit { releaseAll(reason: "无法读取风扇状态") }
            return
        }
        failedReads = 0

        let reclaimed = controls.indices.filter {
            readings[$0].mode == 0 || (now > echoDeadline && readings[$0].speeds.target != controls[$0].rpm)
        }
        if !reclaimed.isEmpty {
            if let lastReassertAt, now - lastReassertAt < Self.reclaimWindow {
                releaseAll(reason: "风扇模式被系统或其他风扇软件改动，已交回系统自动")
                return
            }
            do {
                for index in reclaimed {
                    try write(controls[index].fan.mode, Self.manualMode)
                    try write(controls[index].fan.target, controls[index].bytes)
                }
            } catch {
                releaseAll(reason: "未能重新设定风扇转速（\(error.localizedDescription)），已交回系统自动")
                return
            }
            lastReassertAt = now
            echoDeadline = now + Self.echoGrace
            return
        }

        if converging {
            let unsettled = controls.indices.first {
                abs(readings[$0].speeds.actual - controls[$0].rpm) > controls[$0].tolerance
            }
            guard let index = unsettled else {
                state = .holding(targets)
                return
            }
            if now - appliedAt > Self.convergenceWindow {
                let control = controls[index]
                releaseAll(
                    reason: "\(control.fan.label) 未能在 \(Self.convergenceWindow.components.seconds) 秒内达到 \(Int(control.rpm)) RPM（实测 \(Int(readings[index].speeds.actual.rounded()))）"
                )
            }
            return
        }

        for index in controls.indices {
            if readings[index].speeds.actual < controls[index].limits.lowerBound * Self.stallRatio {
                controls[index].stalls += 1
            } else {
                controls[index].stalls = 0
            }
        }
        if let index = controls.indices.first(where: { controls[$0].stalls >= Self.stallTicks }) {
            releaseAll(
                reason: "\(controls[index].fan.label) 转速异常（实测 \(Int(readings[index].speeds.actual.rounded())) RPM）")
        }
    }

    /// Hands every manual fan back to the system and confirms it by reading the mode again.
    package func releaseAll(reason: String?) {
        if case .unsupported = state { return }
        controls = []
        var problems: [String] = []
        for attempt in 1...Self.releaseAttempts {
            if attempt > 1 { Thread.sleep(forTimeInterval: Self.releaseInterval) }
            do {
                problems = try inventory().fans.compactMap { releaseProblem($0) }
            } catch {
                // FNum turned out unsupported: nothing was ever written.
                if case .unsupported = state { return }
                problems = [error.localizedDescription]
            }
            if problems.isEmpty { break }
        }
        if problems.isEmpty {
            state = reason.map { HelperControlState.fallback($0) } ?? .automatic
        } else {
            state = .failed("未能确认风扇已交回系统自动控制：\(problems.joined(separator: "；"))")
        }
    }

    package func markFallback(_ reason: String) {
        if case .automatic = state { state = .fallback(reason) }
    }

    /// FNum and the mode key of each fan. FNum is kept once it reads as a supported count; an
    /// unsupported count makes the controller unsupported for good, so SMC is never written. A
    /// mode key is kept once found; a fan whose key did not read is probed again on the next call.
    private func inventory() throws -> Inventory {
        let count: Int
        if let fanCount {
            count = fanCount
        } else {
            let value = try Self.read("FNum", io)
            try Self.requireFormat(value, key: "FNum", type: "ui8 ", length: 1)
            count = Int(value.bytes[0])
            if let problem = Self.fanCountProblem(count) {
                controls = []
                state = .unsupported(problem)
                throw FanControlError(problem)
            }
            fanCount = count
        }
        for id in 0..<count where modeKeys[id] == nil {
            modeKeys[id] = Self.modeKey(of: id, io)
        }
        return Inventory(
            count: count, fans: (0..<count).compactMap { id in modeKeys[id].map { Fan(id, mode: $0) } })
    }

    /// One hand-back attempt; nil once a fresh read shows automatic mode.
    private func releaseProblem(_ fan: Fan) -> String? {
        do {
            let mode = try Self.mode(Self.read(fan.mode, io), key: fan.mode)
            if mode == 0 { return nil }
            guard mode == 1 else { return "\(fan.label) 的模式为未知值（\(fan.mode)=\(mode)），未覆盖该模式" }
            let written = Result { try write(fan.mode, Self.automaticMode) }
            let readback = try Self.mode(Self.read(fan.mode, io), key: fan.mode)
            if readback == 0 { return nil }
            if case .failure(let error) = written { return error.localizedDescription }
            return "\(fan.label) 仍为手动模式（\(fan.mode)=\(readback)）"
        } catch {
            return error.localizedDescription
        }
    }

    private func writeOrAbort(_ key: String, _ bytes: [UInt8]) throws {
        do { try write(key, bytes) } catch { throw abort(error.localizedDescription) }
    }

    private func abort(_ reason: String) -> FanControlError {
        releaseAll(reason: reason)
        return FanControlError(reason)
    }

    #if arch(arm64)
        private static func liveIO() -> IO {
            let monitor = HardwareMonitor()
            var connection: SMCConnection?
            func withConnection<T>(_ use: (SMCConnection) throws -> T) throws -> T {
                do {
                    let smc = try connection ?? SMCConnection()
                    connection = smc
                    return try use(smc)
                } catch {
                    // Let the next operation reconnect, but never replay a failed write.
                    connection = nil
                    throw error
                }
            }
            let clock = ContinuousClock()
            let start = clock.now
            return IO(
                read: { key in try withConnection { try $0.read(key) } },
                write: { key, bytes in try withConnection { try $0.write(key, bytes: bytes) } },
                conditions: {
                    Conditions(
                        pressure: ThermalPressure(ProcessInfo.processInfo.thermalState),
                        temperature: monitor.temperature()?.celsius)
                },
                monotonicTime: { start.duration(to: clock.now) }
            )
        }
    #endif

    private static func isElevated(_ pressure: ThermalPressure) -> Bool {
        switch pressure {
        case .serious, .critical, .unknown: true
        case .nominal, .fair: false
        }
    }

    private static func title(_ pressure: ThermalPressure) -> String {
        switch pressure {
        case .nominal: "正常"
        case .fair: "轻度"
        case .serious: "严重"
        case .critical: "危急"
        case .unknown: "未知"
        }
    }

    /// The first mode-key spelling that reads as a readable, writable one-byte value.
    private static func modeKey(of id: Int, _ io: IO) -> String? {
        modeKeySuffixes.map { "F\(id)\($0)" }.first { key in
            (try? mode(read(key, io), key: key)) != nil
        }
    }

    private static func readLimits(_ fan: Fan, _ io: IO) throws -> ClosedRange<Float> {
        let minimum = try readRPM(fan.minimum, io)
        let maximum = try readRPM(fan.maximum, io)
        guard minimum > 0, minimum < maximum else {
            throw FanControlError("\(fan.label) 没有可信的硬件转速范围（\(fan.minimum)/\(fan.maximum)）。")
        }
        return minimum...maximum
    }

    private static func readSpeeds(_ fan: Fan, _ io: IO) throws -> Speeds {
        Speeds(
            actual: try readRPM(fan.actual, io),
            target: try readRPM(fan.target, io, flags: readWrite))
    }

    private static func requireMode(_ fan: Fan, expected: UInt8, _ io: IO) throws {
        var reported = try mode(read(fan.mode, io), key: fan.mode)
        if expected == 1 {
            // A successful SMC write can precede its readback. Allow a short window for the
            // automatic value to change without replaying a write or accepting an unknown mode.
            for _ in 0..<10 {
                guard reported == 0 else { break }
                io.wait(0.05)
                reported = try mode(read(fan.mode, io), key: fan.mode)
            }
        }
        guard reported == expected else {
            let label = expected == 0 ? "自动" : "手动"
            throw FanControlError("\(fan.label) 未处于预期的\(label)模式（\(fan.mode)=\(reported)）。")
        }
    }

    private static func mode(_ value: SMCValue, key: String) throws -> UInt8 {
        try requireFormat(value, key: key, type: "ui8 ", length: 1, flags: readWrite)
        return value.bytes[0]
    }

    private static func readRPM(_ key: String, _ io: IO, flags: UInt8 = 0) throws -> Float {
        let value = try read(key, io)
        try requireFormat(value, key: key, type: "flt ", length: 4, flags: flags)
        let bits = value.bytes.withUnsafeBytes {
            UInt32(littleEndian: $0.loadUnaligned(as: UInt32.self))
        }
        let rpm = Float(bitPattern: bits)
        // Plausibility check only; all request bounds still come from the installed fans.
        guard (0...20_000).contains(rpm) else { throw FanControlError("\(key) 未返回可信的转速读数。") }
        return rpm
    }

    /// `flags` are attribute bits the key must carry; the remaining bits differ between models.
    private static func requireFormat(
        _ value: SMCValue, key: String, type: String, length: Int, flags: UInt8 = 0
    ) throws {
        guard value.type == type, value.bytes.count == length, value.attributes & flags == flags else {
            throw FanControlError("\(key) 的类型、长度或属性不符合已知控制协议。")
        }
    }

    private static func read(_ key: String, _ io: IO) throws -> SMCValue {
        do { return try io.read(key) } catch {
            throw FanControlError("无法读取 \(key)：\(error.localizedDescription)")
        }
    }

    private func write(_ key: String, _ bytes: [UInt8]) throws {
        do { try io.write(key, bytes) } catch {
            throw FanControlError("无法写入 \(key)：\(error.localizedDescription)")
        }
    }
}

// MARK: Support

extension FanController {
    /// The one model whose fan control was verified on hardware.
    package static let verifiedModel = "Mac17,9"
    /// Fans are only controlled from the native arm64 build; an Intel build, or one translated by
    /// Rosetta, only monitors.
    #if arch(arm64)
        package static let isNativeAppleSilicon = true
    #else
        package static let isNativeAppleSilicon = false
    #endif
    package static let appleSiliconOnly = "风扇控制只支持 Apple 芯片的 Mac，监测功能不受影响。"
    /// The most fans a supported Mac reports in FNum.
    private static let maximumFans = 4

    /// Mac17,9 is verified; any other Apple silicon Mac reporting one to four fans is a beta.
    package static func controlSupport(model: String, fanCount: Int, isAppleSilicon: Bool) -> ControlSupport {
        guard isAppleSilicon else { return .unsupported(appleSiliconOnly) }
        if let problem = fanCountProblem(fanCount) { return .unsupported(problem) }
        return model == verifiedModel ? .verified : .beta
    }

    private static func fanCountProblem(_ count: Int) -> String? {
        if count <= 0 { return "此 Mac 没有风扇，监测功能不受影响。" }
        if count > maximumFans { return "此 Mac 报告了 \(count) 台风扇，超出已知的机型，暂不支持风扇控制。" }
        return nil
    }
}
