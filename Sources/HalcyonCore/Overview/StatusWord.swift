import Foundation
import HalcyonPlatform

/// The user-facing state word and its ranked urgency. Reasons remain explicit so the UI never
/// needs to infer why a state was selected.
package enum StatusWord: Equatable, Sendable {
    case clear(reason: String)
    case attention(reason: String)
    case elevated(reason: String)
    case critical(reason: String)

    package enum Level: Int, Comparable, Sendable {
        case clear
        case attention
        case elevated
        case critical

        package static func < (lhs: Self, rhs: Self) -> Bool {
            lhs.rawValue < rhs.rawValue
        }
    }

    package var title: String {
        switch self {
        case .clear: String(localized: "清晏")
        case .attention: String(localized: "微澜")
        case .elevated, .critical: String(localized: "风起")
        }
    }

    package var reason: String {
        switch self {
        case .clear(let reason), .attention(let reason), .elevated(let reason),
            .critical(let reason):
            reason
        }
    }

    package var level: Level {
        switch self {
        case .clear: .clear
        case .attention: .attention
        case .elevated: .elevated
        case .critical: .critical
        }
    }
}
/// Value state carried between sampling ticks so a wind state cannot clear on one quiet sample.
package struct StatusWordAssessment: Equatable, Sendable {
    package let word: StatusWord
    package let recoveryStartedAt: Date?
    package let holdsClearUntilStable: Bool

    package init(
        word: StatusWord, recoveryStartedAt: Date? = nil,
        holdsClearUntilStable: Bool = false
    ) {
        self.word = word
        self.recoveryStartedAt = recoveryStartedAt
        self.holdsClearUntilStable = holdsClearUntilStable
    }

    package var title: String { word.title }
    package var reason: String { word.reason }
    package var level: StatusWord.Level { word.level }
}

/// Pure status assessment over the current read-only snapshot, optional telemetry history and
/// explicit prior state. No hidden mutable state; missing data never becomes a zero reading.
package enum StatusWordCalculator {
    package static let sustainedCPUThreshold = 0.30
    package static let sustainedCPUInterval: TimeInterval = 5 * 60
    package static let sustainedTemperatureThreshold = 80.0
    /// One minute of high temperature is required rather than treating one hot sample as a status change.
    package static let sustainedTemperatureInterval: TimeInterval = 60
    package static let sustainedCriticalTemperatureThreshold = 95.0
    /// Aligns the critical-temperature signal with the existing five-second hardware safety
    /// window; a single sample is not enough to change the word.
    package static let sustainedCriticalTemperatureInterval: TimeInterval = 5
    /// One stable minute avoids a transient clear.
    package static let recoveryStabilityInterval: TimeInterval = 60

    package static func evaluate(
        snapshot: HardwareSnapshot, history: TelemetryHistory? = nil,
        previous: StatusWordAssessment? = nil, fanControlStatus: ControlStatus = .automatic
    ) -> StatusWordAssessment {
        let candidate = detect(snapshot: snapshot, history: history, fanControlStatus: fanControlStatus)
        if candidate.level >= .elevated {
            return StatusWordAssessment(word: candidate, holdsClearUntilStable: true)
        }
        if candidate.level == .attention {
            return StatusWordAssessment(
                word: candidate, holdsClearUntilStable: previous?.holdsClearUntilStable ?? false)
        }
        guard previous?.holdsClearUntilStable == true else {
            return StatusWordAssessment(word: candidate)
        }

        let startedAt = previous?.recoveryStartedAt ?? snapshot.sampledAt
        guard snapshot.sampledAt.timeIntervalSince(startedAt) >= recoveryStabilityInterval else {
            return StatusWordAssessment(
                word: .attention(reason: String(localized: "异常信号已消退，正在确认状态稳定。")),
                recoveryStartedAt: startedAt, holdsClearUntilStable: true)
        }
        return StatusWordAssessment(word: candidate)
    }

    package static func fanControlWord(_ status: ControlStatus) -> StatusWord? {
        switch status {
        case .failed(let reason):
            .elevated(reason: String(localized: "风扇控制失败：\(reason)"))
        case .fallback(let reason):
            .attention(reason: String(localized: "风扇已交回系统自动控制：\(reason)"))
        case .automatic, .applying, .controlling, .unavailable:
            nil
        }
    }

    private static func detect(
        snapshot: HardwareSnapshot, history: TelemetryHistory?, fanControlStatus: ControlStatus
    ) -> StatusWord {
        // Return the highest-priority known condition, with fan events first at their own level.
        if snapshot.pressure == .critical {
            return .critical(reason: String(localized: "macOS 报告系统热压力危急，请立即降低负载并检查散热。"))
        }
        let fanWord = fanControlWord(fanControlStatus)
        if let fanWord, fanWord.level == .elevated {
            return fanWord
        }
        if snapshot.pressure == .serious {
            return .elevated(reason: String(localized: "macOS 报告系统热压力较高，建议先降低持续负载。"))
        }
        let memoryPressure = snapshot.system?.memoryPressure
        if memoryPressure == .critical {
            return .elevated(reason: String(localized: "系统报告内存压力处于高位，建议检查占用较高的应用。"))
        }

        let remaining: Double?
        if let total = snapshot.system?.diskTotalBytes,
            total > 0,
            let available = snapshot.system?.diskAvailableBytes,
            available <= total
        {
            remaining = Double(available) / Double(total)
        } else {
            remaining = nil
        }
        if let remaining, remaining < 0.05 {
            return .elevated(reason: String(localized: "磁盘剩余空间低于 5%，建议尽快整理或移入废纸篓。"))
        }
        let now = snapshot.sampledAt
        let temperature = snapshot.temperature?.celsius
        if sustained(
            in: history, endingAt: now, duration: sustainedCriticalTemperatureInterval,
            current: temperature, threshold: sustainedCriticalTemperatureThreshold, inclusive: true,
            value: { $0.fixedTemperature })
        {
            return .elevated(reason: String(localized: "固定芯片温度持续达到 95 °C，请立即检查负载与散热。"))
        }

        if let fanWord {
            return fanWord
        }
        if snapshot.pressure == .fair {
            return .attention(reason: String(localized: "macOS 报告系统热压力有所上升，请留意持续负载。"))
        }
        if memoryPressure == .warning {
            return .attention(reason: String(localized: "系统报告内存压力偏高，请留意内存占用。"))
        }
        if let remaining, remaining < 0.15 {
            return .attention(reason: String(localized: "磁盘剩余空间低于 15%，可检查大型文件。"))
        }
        if let cpu = snapshot.cpuUsage, cpu <= 1,
            sustained(
                in: history, endingAt: now, duration: sustainedCPUInterval,
                current: cpu, threshold: sustainedCPUThreshold, value: { $0.cpuUsage })
        {
            return .attention(reason: String(localized: "处理器持续高负载超过 5 分钟，请检查占用较高的进程。"))
        }
        if sustained(
            in: history, endingAt: now, duration: sustainedTemperatureInterval,
            current: temperature, threshold: sustainedTemperatureThreshold, value: { $0.fixedTemperature })
        {
            return .attention(reason: String(localized: "固定芯片温度持续偏高，请检查当前负载与散热。"))
        }

        let pressureUnknown = snapshot.pressure == .unknown
        let temperatureUnavailable = temperature?.isFinite != true
        switch (pressureUnknown, temperatureUnavailable) {
        case (true, true):
            return .attention(reason: String(localized: "暂无法判断：系统热压力未知，固定芯片温度暂不可用。"))
        case (true, false):
            return .attention(reason: String(localized: "暂无法判断：系统热压力未知。"))
        case (false, true):
            return .attention(reason: String(localized: "暂无法判断：固定芯片温度暂不可用。"))
        case (false, false):
            return .clear(reason: String(localized: "当前没有检测到需要处理的异常。"))
        }
    }

    private static func sustained(
        in history: TelemetryHistory?, endingAt end: Date, duration: TimeInterval,
        current: Double?, threshold: Double, inclusive: Bool = false,
        value: (TelemetrySample) -> Double?
    ) -> Bool {
        guard let current, current.isFinite, inclusive ? current >= threshold : current > threshold,
            let history, history.intervalSeconds.isFinite, history.intervalSeconds > 0
        else { return false }

        let interval = history.intervalSeconds
        let start = end.addingTimeInterval(-duration)
        var newest: Date?
        var oldest = end
        for sample in history.samples.reversed() {
            if sample.date > end { continue }
            if sample.date < start { break }

            let maximumGap = interval * (newest == nil ? 1.5 : 2)
            guard oldest.timeIntervalSince(sample.date) <= maximumGap,
                let reading = value(sample), reading.isFinite,
                inclusive ? reading >= threshold : reading > threshold
            else { return false }

            if newest == nil { newest = sample.date }
            oldest = sample.date
        }
        guard let newest, oldest.timeIntervalSince(start) <= interval else { return false }
        return newest.timeIntervalSince(oldest) >= duration - interval
    }
}
