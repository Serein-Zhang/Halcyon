import Foundation
import MistCore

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
            .critical(let reason): reason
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

/// Stateless status assessment over the current read-only hardware snapshot and, when available,
/// the existing telemetry history. Time-based rules require continuous valid samples; missing data
/// never becomes a zero reading or a positive finding.
package enum StatusWordCalculator {
    package static let sustainedCPUThreshold = 0.30
    package static let sustainedCPUInterval: TimeInterval = 5 * 60
    package static let sustainedTemperatureThreshold = 80.0
    /// PRODUCT.md does not specify a duration for high temperature, so one minute is a conservative
    /// minimum rather than treating one hot sample as a status change.
    package static let sustainedTemperatureInterval: TimeInterval = 60
    package static let sustainedCriticalTemperatureThreshold = 95.0
    /// Aligns the critical-temperature signal with the existing five-second hardware safety
    /// window; a single sample is not enough to change the word.
    package static let sustainedCriticalTemperatureInterval: TimeInterval = 5

    package static func evaluate(
        snapshot: HardwareSnapshot, history: TelemetryHistory? = nil
    ) -> StatusWord {
        var candidates: [(StatusWord.Level, Int, String)] = []
        let now = snapshot.sampledAt

        switch snapshot.pressure {
        case .fair:
            candidates.append((.attention, 0, String(localized: "macOS 报告系统热压力有所上升，请留意持续负载。")))
        case .serious:
            candidates.append((.elevated, 0, String(localized: "macOS 报告系统热压力较高，建议先降低持续负载。")))
        case .critical:
            candidates.append((.critical, 0, String(localized: "macOS 报告系统热压力危急，请立即降低负载并检查散热。")))
        case .nominal, .unknown:
            break
        }

        if let memoryPressure = snapshot.system?.memoryPressure {
            switch memoryPressure {
            case .normal:
                break
            case .warning:
                candidates.append((.attention, 1, String(localized: "系统报告内存压力偏高，请留意内存占用。")))
            case .critical:
                candidates.append((.elevated, 1, String(localized: "系统报告内存压力处于高位，建议检查占用较高的应用。")))
            }
        }

        if let total = snapshot.system?.diskTotalBytes,
            total > 0,
            let available = snapshot.system?.diskAvailableBytes,
            available <= total
        {
            let remaining = Double(available) / Double(total)
            if remaining < 0.05 {
                candidates.append((.elevated, 2, String(localized: "磁盘剩余空间低于 5%，建议尽快整理或移入废纸篓。")))
            } else if remaining < 0.15 {
                candidates.append((.attention, 2, String(localized: "磁盘剩余空间低于 15%，可检查大型文件。")))
            }
        }

        if sustained(
            in: history, endingAt: now, duration: sustainedCPUInterval,
            interval: history?.intervalSeconds ?? 0,
            threshold: sustainedCPUThreshold,
            value: { $0.cpuUsage })
        {
            candidates.append((.attention, 3, String(localized: "处理器持续高负载超过 5 分钟，请检查占用较高的进程。")))
        }

        if sustained(
            in: history, endingAt: now, duration: sustainedTemperatureInterval,
            interval: history?.intervalSeconds ?? 0,
            threshold: sustainedTemperatureThreshold,
            value: { $0.temperature })
        {
            candidates.append((.attention, 4, String(localized: "温度持续偏高，请检查当前负载与散热。")))
        }

        if sustained(
            in: history, endingAt: now, duration: sustainedCriticalTemperatureInterval,
            interval: history?.intervalSeconds ?? 0,
            threshold: sustainedCriticalTemperatureThreshold,
            value: { $0.temperature })
        {
            candidates.append((.elevated, 5, String(localized: "温度持续达到 95 °C，请立即检查负载与散热。")))
        }

        guard let highest = candidates.max(by: {
            if $0.0 != $1.0 { return $0.0 < $1.0 }
            return $0.1 > $1.1
        }) else {
            return .clear(reason: String(localized: "当前没有检测到需要处理的异常。"))
        }

        switch highest.0 {
        case .clear:
            return .clear(reason: highest.2)
        case .attention:
            return .attention(reason: highest.2)
        case .elevated:
            return .elevated(reason: highest.2)
        case .critical:
            return .critical(reason: highest.2)
        }
    }

    private static func sustained(
        in history: TelemetryHistory?, endingAt end: Date, duration: TimeInterval,
        interval: TimeInterval, threshold: Double, value: (TelemetrySample) -> Double?
    ) -> Bool {
        guard let history, interval.isFinite, interval > 0 else { return false }
        let start = end.addingTimeInterval(-duration)
        let samples = history.samples(since: start).filter { $0.date <= end }
        guard let first = samples.first, let last = samples.last,
            first.date.timeIntervalSince(start) <= interval,
            end.timeIntervalSince(last.date) <= interval * 1.5
        else { return false }

        var previousDate = first.date
        for (index, sample) in samples.enumerated() {
            guard let reading = value(sample), reading.isFinite, reading > threshold else {
                return false
            }
            if index > 0, sample.date.timeIntervalSince(previousDate) > interval * 2 {
                return false
            }
            previousDate = sample.date
        }
        return last.date.timeIntervalSince(first.date) >= duration - interval
    }
}
