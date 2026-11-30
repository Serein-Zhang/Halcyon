import Foundation
import HalcyonPlatform

/// Per-sensor cooldown is independent, and only currently configured alerts are retained.
struct SensorThresholdPolicy {
    private var lastNotified: [String: Date] = [:]

    mutating func triggered(values: [String: Double], thresholds: [String: Double], now: Date) -> [String] {
        lastNotified = lastNotified.filter { thresholds[$0.key] != nil }
        var triggered: [String] = []
        for id in thresholds.keys.sorted() {
            guard let threshold = thresholds[id], threshold.isFinite,
                TemperatureAlertPolicy.shouldNotify(
                    celsius: values[id], threshold: threshold, lastNotified: lastNotified[id], now: now)
            else { continue }
            lastNotified[id] = now
            triggered.append(id)
        }
        return triggered
    }
}

enum FanAnomaly: Hashable {
    case unavailable(Int?)
    case slow(Int)

    var identifier: String {
        switch self {
        case .unavailable(nil): "unavailable"
        case .unavailable(let id?): "unavailable.\(id)"
        case .slow(let id): "slow.\(id)"
        }
    }
}

/// A condition must be observed continuously for 30 seconds; each episode notifies once.
struct FanAnomalyPolicy {
    private var began: [FanAnomaly: Date] = [:]
    private var notified: Set<FanAnomaly> = []
    private var previousSample: Date?

    mutating func evaluate(_ readings: FanReadings, now: Date, interval: TimeInterval) -> [FanAnomaly] {
        if let previousSample {
            let gap = now.timeIntervalSince(previousSample)
            if gap < 0 || gap > max(interval * 3, 6) {
                began.removeAll()
                notified.removeAll()
            }
        }
        previousSample = now

        var active: [FanAnomaly] = []
        switch readings {
        case .fanless, .notSampled:
            break
        case .unavailable, .unsupported:
            active.append(.unavailable(nil))
        case .available(let fans):
            if fans.isEmpty { active.append(.unavailable(nil)) }
            for fan in fans {
                guard let rpm = fan.rpm, rpm.isFinite, rpm >= 0 else {
                    active.append(.unavailable(fan.id))
                    continue
                }
                if let minimum = fan.minimumRPM, minimum.isFinite, minimum > 0,
                    let target = fan.targetRPM, target.isFinite, target >= minimum,
                    rpm < minimum * 0.5
                {
                    active.append(.slow(fan.id))
                }
            }
        }
        let activeSet = Set(active)
        began = began.filter { activeSet.contains($0.key) }
        notified.formIntersection(activeSet)
        var result: [FanAnomaly] = []
        for anomaly in active {
            if began[anomaly] == nil { began[anomaly] = now }
            if let start = began[anomaly], now.timeIntervalSince(start) >= 30,
                notified.insert(anomaly).inserted
            {
                result.append(anomaly)
            }
        }
        return result
    }
}
