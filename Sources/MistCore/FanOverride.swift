import Foundation

/// Serial, one-shot transaction. Only the authorized worker may engage it and own its lease.
internal final class FanOverride {
    struct Conditions {
        let model: String
        let pressure: ThermalPressure
        let temperature: Double?
    }

    struct IO {
        let read: (String) throws -> SMCValue
        let write: (String, [UInt8]) throws -> Void
        let conditions: () -> Conditions
        let monotonicTime: () -> Duration
    }

    enum Progress: Equatable {
        case pending(remaining: Duration)
        case active
    }

    private struct Fan: Sendable {
        let id: Int
        let mode: String
        let target: String
        let actual: String
        let minimum: String
        let maximum: String
        let bit: UInt8

        init(_ id: Int) {
            self.id = id
            mode = "F\(id)md"
            target = "F\(id)Tg"
            actual = "F\(id)Ac"
            minimum = "F\(id)Mn"
            maximum = "F\(id)Mx"
            bit = 1 << id
        }
    }

    private struct Request {
        let fan: Fan
        let rpm: Float
        let bytes: [UInt8]
        let limits: ClosedRange<Float>
        var priorTarget: Float? = nil
    }

    private struct Speeds {
        let actual: Float
        let target: Float
    }

    private enum State {
        case ready
        case pending(until: Duration)
        case active
        case closed
    }

    private struct Failure: LocalizedError {
        let message: String
        var errorDescription: String? { message }

        init(_ message: String) { self.message = message }
    }

    private static let supportedModel = "Mac17,9"
    // Exact write-key metadata and fan inventory from the Mac17,9 read-only evidence.
    private static let fans = [Fan(0), Fan(1)]
    private static let modeAttributes: UInt8 = 0xd0
    private static let targetAttributes: UInt8 = 0xd4
    private static let automatic: [UInt8] = [0]
    private static let manual: [UInt8] = [1]
    private static let verificationWindow: Duration = .seconds(5)
    private static let sampleSeparation: Duration = .milliseconds(250)
    // Software eligibility and measurement tolerances, not Apple hardware thresholds.
    private static let temperatureFloor = 30
    private static let headroomRatio: Float = 0.85
    private static let lowerRPMRatio: Float = 0.90
    private static let upperRPMRatio: Float = 1.10
    private static let temperatureCeiling = 75

    private var requests: [Request]
    private let io: IO
    private var state = State.ready
    private var dirty: UInt8 = 0
    private var echoed: UInt8 = 0
    private var releaseAttempted: UInt8 = 0
    private var settledSince: Duration?
    private var lastUnsettled: (index: Int, speeds: Speeds)?

    static func probe() throws {
        try probe(using: liveIO())
    }

    static func probe(using io: IO) throws {
        try requireConditions(io)
        try requireInventory(io)
        try requireModes(manual: 0, io)
        for fan in fans {
            let limits = try readLimits(fan, io)
            _ = try readSpeeds(fan, limits: limits, io)
        }
    }

    convenience init(targets: [Int: Int]) throws {
        try self.init(targets: targets, using: Self.liveIO())
    }

    init(targets: [Int: Int], using io: IO) throws {
        guard !targets.isEmpty else { throw Failure("没有指定要控制的风扇。") }
        for id in targets.keys where !Self.fans.indices.contains(id) {
            throw Failure("请求的风扇索引 \(id) 无效，不在此机型的已知清单中。")
        }

        try Self.requireConditions(io)
        try Self.requireInventory(io)
        try Self.requireModes(manual: 0, io)
        var requests: [Request] = []
        requests.reserveCapacity(targets.count)
        for fan in Self.fans {
            guard let target = targets[fan.id] else { continue }
            guard let rpm = Float(exactly: target), rpm > 0 else {
                throw Failure("风扇 \(fan.id + 1) 的请求转速无法准确表示为正转速。")
            }
            let limits = try Self.readLimits(fan, io)
            let speeds = try Self.readSpeeds(fan, limits: limits, io)
            try Self.requireHeadroom(fan, requested: rpm, limits: limits, speeds: speeds)
            let bytes = withUnsafeBytes(of: rpm.bitPattern.littleEndian) { Array($0) }
            requests.append(Request(fan: fan, rpm: rpm, bytes: bytes, limits: limits))
        }
        self.requests = requests
        self.io = io
    }

    func engage(checkpoint: () throws -> Void = {}) throws {
        guard case .ready = state else { throw Failure("本次手动风扇控制不能重复开启。") }
        state = .closed
        let deadline = io.monotonicTime() + Self.verificationWindow
        do {
            try checkpoint()
            try preflight()
            for index in requests.indices {
                let request = requests[index]
                let fan = request.fan
                // Snapshot both before the mode toggle and again in manual mode;
                // neither a preexisting setpoint nor a tachometer already in band is evidence.
                _ = try verifyBaseline(request)
                try Self.requireConditions(io)
                try Self.requireModes(manual: dirty, io)
                try requireTakeoverWindow(until: deadline, checkpoint)
                dirty |= fan.bit
                try write(fan.mode, Self.manual)

                try requireTakeoverWindow(until: deadline, checkpoint)
                try Self.requireMode(fan, expected: 1, io)
                let before = try verifyBaseline(request)
                requests[index].priorTarget = before.target
                try Self.requireConditions(io)
                try Self.requireModes(manual: dirty, io)
                try requireTakeoverWindow(until: deadline, checkpoint)
                try write(fan.target, request.bytes)
                try requireTakeoverWindow(until: deadline, checkpoint)
                _ = try observe(requests[index], allowPriorTarget: true)
            }
            state = .pending(until: deadline)
        } catch {
            try abort(because: error)
        }
    }

    @discardableResult
    func check(checkpoint: () throws -> Void = {}) throws -> Progress {
        let deadline: Duration?
        switch state {
        case .pending(let until): deadline = until
        case .active: deadline = nil
        case .ready, .closed: throw Failure("当前没有正在进行的手动风扇控制。")
        }
        do {
            try checkpoint()
            if let deadline, io.monotonicTime() >= deadline { throw confirmationTimeout() }
            try Self.requireConditions(io)
            try Self.requireInventory(io)
            var unsettled: (index: Int, speeds: Speeds)?
            for index in requests.indices {
                let request = requests[index]
                let speeds = try observe(request, allowPriorTarget: deadline != nil)
                if unsettled == nil,
                    speeds.target != request.rpm || speeds.actual < request.rpm * Self.lowerRPMRatio
                {
                    unsettled = (index, speeds)
                }
            }
            try Self.requireModes(manual: dirty, io)
            try checkpoint()

            if let deadline {
                lastUnsettled = unsettled
                let now = io.monotonicTime()
                guard now < deadline else { throw confirmationTimeout() }
                // Every qualifying sample must contain both the new echo and physical
                // RPM in band for every request. Do not count repeated reads at the same time.
                if unsettled != nil {
                    settledSince = nil
                } else if let since = settledSince {
                    if now - since >= Self.sampleSeparation {
                        try Self.requireConditions(io)
                        try Self.requireModes(manual: dirty, io)
                        try checkpoint()
                        guard io.monotonicTime() < deadline else { throw confirmationTimeout() }
                        state = .active
                        return .active
                    }
                } else {
                    settledSince = now
                }
                return .pending(remaining: deadline - now)
            }
            if let unsettled { throw unconfirmed(requests[unsettled.index], speeds: unsettled.speeds) }
            return .active
        } catch {
            try abort(because: error)
        }
    }

    func restore() throws {
        state = .closed
        var failures: [String] = []
        for request in requests where dirty & request.fan.bit != 0 {
            let fan = request.fan
            do {
                try release(fan)
                dirty &= ~fan.bit
            } catch {
                failures.append(error.localizedDescription)
            }
        }
        if !failures.isEmpty {
            throw Failure("未能确认风扇已交回系统自动控制：\(failures.joined(separator: "；"))")
        }
    }

    private func preflight() throws {
        try Self.requireConditions(io)
        try Self.requireInventory(io)
        try Self.requireModes(manual: 0, io)
        for request in requests { _ = try verifyBaseline(request) }
    }

    private func verifyBaseline(_ request: Request) throws -> Speeds {
        try verifyLimits(request)
        let speeds = try Self.readSpeeds(request.fan, limits: request.limits, io)
        try Self.requireHeadroom(request.fan, requested: request.rpm, limits: request.limits, speeds: speeds)
        return speeds
    }

    private func verifyLimits(_ request: Request) throws {
        let fan = request.fan
        guard try Self.readLimits(fan, io) == request.limits else {
            throw Failure("风扇 \(fan.id + 1) 的硬件转速范围发生变化（\(fan.minimum)/\(fan.maximum)）。")
        }
    }

    private func requireTakeoverWindow(until deadline: Duration, _ checkpoint: () throws -> Void) throws {
        try checkpoint()
        guard io.monotonicTime() < deadline else { throw Failure("风扇目标验证已超时，未继续写入。") }
    }

    private func observe(_ request: Request, allowPriorTarget: Bool) throws -> Speeds {
        let fan = request.fan
        try verifyLimits(request)
        let speeds = try Self.readSpeeds(fan, limits: request.limits, io)
        if speeds.target == request.rpm {
            echoed |= fan.bit
        } else {
            // Only the exact value seen before this write can be stale. Once the new
            // target has echoed, a reversion is a contradiction, not another delay.
            guard allowPriorTarget, echoed & fan.bit == 0, speeds.target == request.priorTarget else {
                throw unconfirmed(request, speeds: speeds)
            }
        }
        guard speeds.actual >= request.limits.lowerBound * Self.lowerRPMRatio,
            speeds.actual <= request.rpm * Self.upperRPMRatio
        else { throw unconfirmed(request, speeds: speeds) }
        return speeds
    }

    private func unconfirmed(_ request: Request, speeds: Speeds) -> Failure {
        Failure(
            "风扇 \(request.fan.id + 1) 未能确认固定转速（请求 \(request.rpm) RPM，\(request.fan.target) 回读 \(speeds.target) RPM，\(request.fan.actual) 实测 \(speeds.actual) RPM，硬件范围 \(request.limits.lowerBound)–\(request.limits.upperBound) RPM，允许实测上界 \(request.rpm * Self.upperRPMRatio) RPM）。"
        )
    }

    private func confirmationTimeout() -> Failure {
        if let lastUnsettled {
            return unconfirmed(requests[lastUnsettled.index], speeds: lastUnsettled.speeds)
        }
        return Failure("未能在验证期限内持续确认目标回读和实际转速。")
    }

    private func abort(because cause: any Error) throws -> Never {
        do { try restore() } catch {
            throw Failure("\(cause.localizedDescription)；\(error.localizedDescription)")
        }
        throw cause
    }

    private func release(_ fan: Fan) throws {
        let mode = try Self.mode(Self.read(fan.mode, io), for: fan)
        if mode == 0 { return }  // A fresh read already confirms that the system reclaimed it.
        guard mode == 1 else {
            throw Failure("风扇 \(fan.id + 1) 的模式已变为未知值或由系统接管（\(fan.mode)=\(mode)），未覆盖该模式。")
        }
        guard releaseAttempted & fan.bit == 0 else {
            throw Failure("风扇 \(fan.id + 1) 仍为手动模式（\(fan.mode)=1），不重复写入恢复命令。")
        }
        releaseAttempted |= fan.bit
        // Read back after this one attempt, even if the write reports an error.
        let writeResult = Result { try write(fan.mode, Self.automatic) }
        do { try Self.requireMode(fan, expected: 0, io) } catch {
            if case .failure(let writeError) = writeResult {
                throw Failure("\(writeError.localizedDescription)；\(error.localizedDescription)")
            }
            throw error
        }
    }

    private static func liveIO() throws -> IO {
        #if arch(arm64)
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
                    let pressure = ThermalPressure(ProcessInfo.processInfo.thermalState)
                    let temperature =
                        monitor.model == supportedModel && pressure == .nominal
                        ? monitor.temperature()?.celsius : nil
                    return Conditions(
                        model: monitor.model, pressure: pressure, temperature: temperature)
                },
                monotonicTime: { start.duration(to: clock.now) }
            )
        #else
            throw Failure("此风扇控制协议仅支持原生 arm64 的 Mac17,9。")
        #endif
    }

    private static func requireConditions(_ io: IO) throws {
        let sample = io.conditions()
        guard sample.model == supportedModel else {
            throw Failure("机型 \(sample.model) 不支持此风扇控制协议。")
        }
        guard sample.pressure == .nominal else {
            throw Failure("系统热压力不是正常状态（\(sample.pressure.rawValue)），不能维持手动风扇控制。")
        }
        guard let temperature = sample.temperature, temperature.isFinite, temperature > 0,
            temperature <= 125
        else {
            throw Failure("无法读取可信的芯片温度，不能维持手动风扇控制。")
        }
        guard temperature >= Double(temperatureFloor) else {
            throw Failure("监测温度低于本次控制的 \(temperatureFloor)°C 软件下限（非 Apple 硬件阈值）。")
        }
        guard temperature < Double(temperatureCeiling) else {
            throw Failure("监测温度已达到软件自限的 \(temperatureCeiling)°C（非 Apple 硬件阈值），不能维持手动风扇控制。")
        }
    }

    private static func requireInventory(_ io: IO) throws {
        let value = try read("FNum", io)
        try requireFormat(value, key: "FNum", type: "ui8 ", length: 1)
        guard Int(value.bytes[0]) == fans.count else { throw Failure("FNum 与此机型的已知风扇清单不符。") }
    }

    private static func readLimits(_ fan: Fan, _ io: IO) throws -> ClosedRange<Float> {
        let minimum = try readRPM(fan.minimum, io)
        let maximum = try readRPM(fan.maximum, io)
        guard minimum > 0, minimum < maximum else {
            throw Failure("风扇 \(fan.id + 1) 没有可信的硬件转速范围（\(fan.minimum)/\(fan.maximum)）。")
        }
        return minimum...maximum
    }

    private static func readSpeeds(_ fan: Fan, limits: ClosedRange<Float>, _ io: IO) throws -> Speeds {
        let actual = try readRPM(fan.actual, io)
        let target = try readRPM(fan.target, io, attributes: targetAttributes)
        // An automatic fan may be stopped or coasting below the manual minimum.
        let actualUpperBound = limits.upperBound * upperRPMRatio
        guard actual <= actualUpperBound, target == 0 || limits.contains(target) else {
            throw Failure(
                "风扇 \(fan.id + 1) 的转速读数与硬件范围不一致（\(fan.actual) 实测 \(actual) RPM，\(fan.target) 回读 \(target) RPM，硬件范围 \(limits.lowerBound)–\(limits.upperBound) RPM，允许实测上界 \(actualUpperBound) RPM）。")
        }
        return Speeds(actual: actual, target: target)
    }

    private static func requireHeadroom(
        _ fan: Fan, requested: Float, limits: ClosedRange<Float>, speeds: Speeds
    ) throws {
        guard limits.contains(requested) else {
            throw Failure(
                "风扇 \(fan.id + 1) 的请求转速不在硬件范围 \(limits.lowerBound)–\(limits.upperBound) RPM 内。")
        }
        guard speeds.actual >= limits.lowerBound * lowerRPMRatio, speeds.target > 0 else {
            throw Failure("风扇 \(fan.id + 1) 已停转、处于滑行或尚未稳定转动；不从该状态试验固定转速。")
        }
        // The pre-write target must differ and there must be a measurable step into
        // the acceptable physical RPM band, not an already-matching reading.
        guard max(speeds.actual, speeds.target) <= requested * headroomRatio else {
            throw Failure(
                "风扇 \(fan.id + 1) 的请求转速与当前实测/目标（\(speeds.actual)/\(speeds.target) RPM）没有足够的向上验证余量。")
        }
    }

    private static func requireModes(manual: UInt8, _ io: IO) throws {
        for fan in fans {
            let expected: UInt8 = manual & fan.bit != 0 ? 1 : 0
            try requireMode(fan, expected: expected, io)
        }
    }

    private static func requireMode(_ fan: Fan, expected: UInt8, _ io: IO) throws {
        let reported = try mode(read(fan.mode, io), for: fan)
        guard reported == expected else {
            let label = expected == 0 ? "自动" : "手动"
            throw Failure("风扇 \(fan.id + 1) 未处于预期的\(label)模式（\(fan.mode)=\(reported)）。")
        }
    }

    private static func mode(_ value: SMCValue, for fan: Fan) throws -> UInt8 {
        try requireFormat(value, key: fan.mode, type: "ui8 ", length: 1, attributes: modeAttributes)
        return value.bytes[0]
    }

    private static func readRPM(_ key: String, _ io: IO, attributes: UInt8? = nil) throws -> Float {
        let value = try read(key, io)
        try requireFormat(value, key: key, type: "flt ", length: 4, attributes: attributes)
        let bits = value.bytes.withUnsafeBytes {
            UInt32(littleEndian: $0.loadUnaligned(as: UInt32.self))
        }
        let rpm = Float(bitPattern: bits)
        // Plausibility check only; all request bounds still come from the installed fans.
        guard (0...20_000).contains(rpm) else { throw Failure("\(key) 未返回可信的转速读数。") }
        return rpm
    }

    private static func requireFormat(
        _ value: SMCValue, key: String, type: String, length: Int, attributes: UInt8? = nil
    ) throws {
        guard value.type == type, value.bytes.count == length,
            attributes == nil || attributes == value.attributes
        else {
            throw Failure("\(key) 的类型、长度或属性不符合已知控制协议。")
        }
    }

    private static func read(_ key: String, _ io: IO) throws -> SMCValue {
        do { return try io.read(key) } catch {
            throw Failure("无法读取 \(key)：\(error.localizedDescription)")
        }
    }

    private func write(_ key: String, _ bytes: [UInt8]) throws {
        do { try io.write(key, bytes) } catch {
            throw Failure("无法写入 \(key)：\(error.localizedDescription)")
        }
    }
}
