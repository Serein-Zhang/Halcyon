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
    }

    private enum State {
        case ready
        case active(since: Duration)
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
    private static let spinUpGrace: Duration = .seconds(5)
    private static let temperatureCeiling = 75

    private let requests: [Request]
    private let io: IO
    private var state = State.ready
    private var dirty: UInt8 = 0

    static func probe() throws {
        try probe(using: liveIO())
    }

    static func probe(using io: IO) throws {
        try requireConditions(io)
        try requireInventory(io)
        for fan in fans {
            let limits = try readLimits(fan, io)
            try requireAutomatic(fan, limits: limits, requested: nil, io)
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
        var requests: [Request] = []
        requests.reserveCapacity(targets.count)
        for fan in Self.fans {
            guard let target = targets[fan.id] else { continue }
            guard let rpm = Float(exactly: target), rpm > 0 else {
                throw Failure("风扇 \(fan.id + 1) 的请求转速无法准确表示为正转速。")
            }
            let limits = try Self.readLimits(fan, io)
            try Self.requireAutomatic(fan, limits: limits, requested: rpm, io)
            let bytes = withUnsafeBytes(of: rpm.bitPattern.littleEndian) { Array($0) }
            requests.append(Request(fan: fan, rpm: rpm, bytes: bytes, limits: limits))
        }
        self.requests = requests
        self.io = io
    }

    func engage() throws {
        guard case .ready = state else { throw Failure("本次手动风扇控制不能重复开启。") }
        state = .closed
        try preflight()
        do {
            for request in requests {
                let fan = request.fan
                // Recheck the automatic readings at the point of takeover; SMC has no atomic batch.
                try verifyAutomatic(request)
                dirty |= fan.bit
                try write(fan.mode, Self.manual)
                try Self.requireMode(fan, expected: 1, io)
                try write(fan.target, request.bytes)
                try requireTarget(request)
            }
            let since = io.monotonicTime()
            try verifyActive(settled: false)
            state = .active(since: since)
        } catch {
            try abort(because: error)
        }
    }

    func check() throws {
        guard case .active(let since) = state else {
            throw Failure("当前没有正在进行的手动风扇控制。")
        }
        do {
            try verifyActive(settled: io.monotonicTime() - since >= Self.spinUpGrace)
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
        for request in requests { try verifyAutomatic(request) }
    }

    private func verifyAutomatic(_ request: Request) throws {
        try verifyLimits(request)
        try Self.requireAutomatic(request.fan, limits: request.limits, requested: request.rpm, io)
    }

    private func verifyLimits(_ request: Request) throws {
        let fan = request.fan
        guard try Self.readLimits(fan, io) == request.limits else {
            throw Failure("风扇 \(fan.id + 1) 的硬件转速范围发生变化（\(fan.minimum)/\(fan.maximum)）。")
        }
    }

    private func verifyActive(settled: Bool) throws {
        try Self.requireConditions(io)
        try Self.requireInventory(io)
        for request in requests {
            let fan = request.fan
            try Self.requireMode(fan, expected: 1, io)
            try requireTarget(request)
            try verifyLimits(request)
            let actual = try Self.readRPM(fan.actual, io)
            // Allow spin-up time and normal variation from the requested RPM.
            if settled, actual < request.rpm * 0.85 {
                throw Failure(
                    "风扇 \(fan.id + 1) 加速后仍未达到安全转速（实测 \(actual) RPM，目标 \(request.rpm) RPM）。")
            }
        }
    }

    private func requireTarget(_ request: Request) throws {
        let target = try Self.readRPM(request.fan.target, io, attributes: Self.targetAttributes)
        guard target == request.rpm else {
            throw Failure(
                "风扇 \(request.fan.id + 1) 的目标转速未保持在请求值（\(request.fan.target)：请求 \(request.rpm) RPM，回读 \(target) RPM）。"
            )
        }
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
        // A successful write status (or failure) alone does not establish the resulting mode.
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

    private static func requireAutomatic(
        _ fan: Fan, limits: ClosedRange<Float>, requested: Float?, _ io: IO
    ) throws {
        let actual = try readRPM(fan.actual, io)
        let target = try readRPM(fan.target, io, attributes: targetAttributes)
        try requireMode(fan, expected: 0, io)
        // The automatic fan may be stopped or coasting below the manual minimum.
        guard actual <= limits.upperBound, target == 0 || limits.contains(target) else {
            throw Failure("风扇 \(fan.id + 1) 的自动模式转速读数与硬件范围不一致。")
        }
        if let requested {
            guard limits.contains(requested) else {
                throw Failure(
                    "风扇 \(fan.id + 1) 的请求转速不在硬件范围 \(limits.lowerBound)–\(limits.upperBound) RPM 内。")
            }
            guard requested >= max(actual, target) else {
                throw Failure("风扇 \(fan.id + 1) 的请求转速低于当前自动转速或目标（\(actual)/\(target) RPM）。")
            }
        }
    }

    private static func requireMode(_ fan: Fan, expected: UInt8, _ io: IO) throws {
        let actual = try mode(read(fan.mode, io), for: fan)
        guard actual == expected else {
            let label = expected == 0 ? "自动" : "手动"
            throw Failure("风扇 \(fan.id + 1) 未处于预期的\(label)模式（\(fan.mode)=\(actual)）。")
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
