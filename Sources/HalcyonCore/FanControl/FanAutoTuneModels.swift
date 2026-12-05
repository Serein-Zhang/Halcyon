import Foundation
import HalcyonPlatform

// Shared value types of fan-curve auto-tuning. The tuner (`FanAutoTuner`), the evidence collector
// (`FanAutoTuneEvidence.collect`) and the calibration state machine (`FanCalibration`) live in
// their own files; none of them touches the fans. Only `PanelState`'s calibration methods do, and
// only through the existing fixed-target path.

/// What the user wants the tuned curve to favor.
package enum FanAutoTunePreference: String, CaseIterable, Codable, Identifiable, Sendable {
    case quiet
    case balanced
    case cool

    package var id: String { rawValue }

    package var title: String {
        switch self {
        case .quiet: String(localized: "更安静")
        case .balanced: String(localized: "均衡")
        case .cool: String(localized: "更凉快")
        }
    }

    package var detail: String {
        switch self {
        case .quiet: String(localized: "风扇晚一点转起来，负载时也压低转速；满速点保持在安全范围内。")
        case .balanced: String(localized: "参考本机平时的温度和实测转速，兼顾安静和温度。")
        case .cool: String(localized: "风扇早一点转起来，负载时转得更快，换取更低的温度。")
        }
    }
}

/// One fan's controllable range, in RPM.
package struct FanAutoTuneFan: Equatable, Sendable {
    package let id: Int
    package let range: ClosedRange<Int>

    package init(id: Int, range: ClosedRange<Int>) {
        self.id = id
        self.range = range
    }
}

/// What the tuner knows about this Mac.
package struct FanAutoTuneHardware: Equatable, Sendable {
    /// The hardware identifier, e.g. `Mac17,9`.
    package let model: String
    /// Every fan with a known range, in the snapshot's order.
    package let fans: [FanAutoTuneFan]
    /// Fans whose minimum or maximum speed is unreadable. Their presence blocks tuning.
    package let fansWithoutRange: [Int]

    package init(model: String, fans: [FanAutoTuneFan], fansWithoutRange: [Int] = []) {
        self.model = model
        self.fans = fans
        self.fansWithoutRange = fansWithoutRange
    }

    /// Ranges come from `FixedRPMPresetEditing.range(for:)`, the same check the fixed modes use.
    package init(model: String, readings: [FanReading]) {
        var fans: [FanAutoTuneFan] = []
        var missing: [Int] = []
        for reading in readings {
            if let range = FixedRPMPresetEditing.range(for: reading) {
                fans.append(FanAutoTuneFan(id: reading.id, range: range))
            } else {
                missing.append(reading.id)
            }
        }
        self.init(model: model, fans: fans, fansWithoutRange: missing)
    }
}

/// One stretch of history: a sampler tick or an archived minute or hour aggregate.
package struct FanAutoTuneSample: Equatable, Sendable {
    package let date: Date
    /// How long this sample stands for, in seconds; its weight in every statistic.
    package let duration: TimeInterval
    /// Primary temperature in °C; nil when unreadable, never zero.
    package let celsius: Double?
    /// Mean position of the fans between their minimum (0) and maximum (1); nil when unknown.
    package let fanFraction: Double?
    /// Whole-system power in watts; nil when unreadable.
    package let watts: Double?

    package init(date: Date, duration: TimeInterval, celsius: Double?, fanFraction: Double?, watts: Double?) {
        self.date = date
        self.duration = duration
        self.celsius = celsius
        self.fanFraction = fanFraction
        self.watts = watts
    }
}

/// One settled calibration step.
package struct FanCalibrationMeasurement: Equatable, Sendable {
    /// Fan position held during the step, 0…1 of each fan's range.
    package let fraction: Double
    /// Mean primary temperature over the step's settling window, in °C.
    package let celsius: Double
    /// Readings that went into `celsius`.
    package let readingCount: Int

    package init(fraction: Double, celsius: Double, readingCount: Int) {
        self.fraction = fraction
        self.celsius = celsius
        self.readingCount = readingCount
    }
}

/// A completed calibration. Only a calibration that ran every step produces one.
package struct FanCalibrationResult: Equatable, Sendable {
    package let measurements: [FanCalibrationMeasurement]
    package let startedAt: Date
    package let duration: TimeInterval

    package init(measurements: [FanCalibrationMeasurement], startedAt: Date, duration: TimeInterval) {
        self.measurements = measurements
        self.startedAt = startedAt
        self.duration = duration
    }

    /// Low-speed mean temperature minus high-speed mean temperature, in °C. Negative
    /// values indicate that the high-speed step averaged warmer, not why it did so.
    package var coolingSpan: Double? {
        guard let low = measurements.min(by: { $0.fraction < $1.fraction }),
            let high = measurements.max(by: { $0.fraction < $1.fraction }),
            high.fraction > low.fraction
        else { return nil }
        return low.celsius - high.celsius
    }

    /// Only a finite, positive cooling effect can justify adjusting the historical recommendation.
    package var recommendationCoolingSpan: Double? {
        guard let coolingSpan, coolingSpan.isFinite, coolingSpan > 0 else { return nil }
        return coolingSpan
    }
}

/// Why a calibration ended early. Every case hands the fans back.
package enum FanCalibrationStop: Equatable, Sendable {
    /// The user stopped it, or selected another mode.
    case cancelled
    /// The temperature reached the plan's limit.
    case overTemperature(Double)
    /// The whole calibration ran past the plan's time limit.
    case timeLimit
    /// The temperature stayed unreadable, or a step got too few readings.
    case sensorLost
    /// The requested speed was not confirmed in time, or control was lost.
    case controlLost
    /// The Mac was already at or above the plan's start ceiling.
    case startTooHot(Double)
}

package struct FanCalibrationProgress: Equatable, Sendable {
    /// Zero-based index of the running step.
    package let stepIndex: Int
    package let stepCount: Int
    /// The step's fan position, 0…1.
    package let fraction: Double
    /// Time since the calibration started.
    package let elapsed: TimeInterval
    package let timeLimit: TimeInterval
    /// Latest readable temperature; nil while unreadable.
    package let celsius: Double?
    package let maxCelsius: Double
    /// Whole-run progress, 0…1.
    package let overall: Double
    /// False while the step waits for the helper to confirm the speed.
    package let isSettling: Bool

    package init(
        stepIndex: Int, stepCount: Int, fraction: Double, elapsed: TimeInterval,
        timeLimit: TimeInterval, celsius: Double?, maxCelsius: Double, overall: Double,
        isSettling: Bool
    ) {
        self.stepIndex = stepIndex
        self.stepCount = stepCount
        self.fraction = fraction
        self.elapsed = elapsed
        self.timeLimit = timeLimit
        self.celsius = celsius
        self.maxCelsius = maxCelsius
        self.overall = overall
        self.isSettling = isSettling
    }
}

package enum FanCalibrationStatus: Equatable, Sendable {
    case idle
    case running(FanCalibrationProgress)
    case finished(FanCalibrationResult)
    case stopped(FanCalibrationStop)

    package var isRunning: Bool {
        if case .running = self { return true }
        return false
    }
}

/// What the calibration asks its driver to do after each event.
package enum FanCalibrationCommand: Equatable, Sendable {
    case hold
    /// Hold every fan at `fraction` of its range via the fixed-target path.
    case apply(fraction: Double)
    /// Hand the fans back to the mode in use before calibration.
    case restore
}

/// Statistics of the history a proposal used. Temperatures are nil without a readable sample.
package struct FanAutoTuneEvidence: Equatable, Sendable {
    /// Time covered by samples with a readable temperature: the sum of their durations, so gaps
    /// such as sleep do not count.
    package let span: TimeInterval
    /// Samples with a readable temperature.
    package let sampleCount: Int
    /// Time-weighted 20th percentile: how warm this Mac sits when it is idle.
    package let idleCelsius: Double?
    /// Time-weighted median.
    package let typicalCelsius: Double?
    /// Time-weighted 90th percentile: its usual load.
    package let loadCelsius: Double?
    package let peakCelsius: Double?
    /// Time-weighted 90th percentile of system power; nil when too few samples carry it.
    package let loadWatts: Double?
    /// Median fan position, in percent, while within 2 °C of `loadCelsius` or above; nil when the
    /// history carries no fan speeds there.
    package let fanPercentAtLoad: Double?
    /// The fan positions the history actually ran at, in percent per 5 °C band, coolest first.
    /// Measured rather than designed, so it may fall as well as rise.
    package let observedCurve: [FanCurvePoint]

    package init(
        span: TimeInterval, sampleCount: Int, idleCelsius: Double?, typicalCelsius: Double?,
        loadCelsius: Double?, peakCelsius: Double?, loadWatts: Double?, fanPercentAtLoad: Double?,
        observedCurve: [FanCurvePoint]
    ) {
        self.span = span
        self.sampleCount = sampleCount
        self.idleCelsius = idleCelsius
        self.typicalCelsius = typicalCelsius
        self.loadCelsius = loadCelsius
        self.peakCelsius = peakCelsius
        self.loadWatts = loadWatts
        self.fanPercentAtLoad = fanPercentAtLoad
        self.observedCurve = observedCurve
    }
}

/// Why no proposal could be made. Each names exactly what is missing.
package enum FanAutoTuneInsufficiency: Equatable, Sendable {
    case noFans
    /// These fans' minimum or maximum speed is unreadable.
    case fanRangeUnknown([Int])
    case noTemperatureReadings
    case historyTooShort(have: TimeInterval, need: TimeInterval)
    case tooFewSamples(have: Int, need: Int)
}

package enum FanAutoTuneKeyPointRole: String, Equatable, Sendable {
    /// Below this the fans stay at their minimum.
    case start
    /// This Mac's usual load temperature.
    case load
    case hot
    /// Full speed from here on.
    case full
}

package struct FanAutoTuneKeyPoint: Equatable, Sendable {
    package let role: FanAutoTuneKeyPointRole
    package let celsius: Double
    package let percent: Double

    package init(role: FanAutoTuneKeyPointRole, celsius: Double, percent: Double) {
        self.role = role
        self.celsius = celsius
        self.percent = percent
    }
}

package struct FanAutoTuneProposal: Equatable, Sendable {
    package let preference: FanAutoTunePreference
    /// A valid, safe curve on the primary temperature.
    package let points: [FanCurvePoint]
    package let keyPoints: [FanAutoTuneKeyPoint]
    package let evidence: FanAutoTuneEvidence
    /// The calibration the proposal used, if any.
    package let calibration: FanCalibrationResult?
    package let model: String

    package init(
        preference: FanAutoTunePreference, points: [FanCurvePoint], keyPoints: [FanAutoTuneKeyPoint],
        evidence: FanAutoTuneEvidence, calibration: FanCalibrationResult?, model: String
    ) {
        self.preference = preference
        self.points = points
        self.keyPoints = keyPoints
        self.evidence = evidence
        self.calibration = calibration
        self.model = model
    }

    /// The proposal as a new curve on the primary temperature, ready for `PanelState.saveCurve`.
    package func curve(named name: String, id: UUID = UUID()) -> FanCurve {
        FanCurve(id: id, name: name, sensorID: FanCurve.primarySensorID, points: points)
    }
}

package enum FanAutoTuneOutcome: Equatable, Sendable {
    case proposal(FanAutoTuneProposal)
    /// The evidence is attached when some history was read, so the UI can say how much there was.
    case insufficient([FanAutoTuneInsufficiency], evidence: FanAutoTuneEvidence?)
}

/// The curve shown beside a proposal.
package struct FanAutoTuneComparison: Equatable, Sendable {
    package let title: String
    package let points: [FanCurvePoint]
    /// True for `FanAutoTuneEvidence.observedCurve`, the measured system behavior.
    package let isMeasured: Bool

    package init(title: String, points: [FanCurvePoint], isMeasured: Bool) {
        self.title = title
        self.points = points
        self.isMeasured = isMeasured
    }
}

/// Limits every tuned curve meets on top of `FanCurveEditing`'s rules. The helper's own guard
/// hands the fans back at 95 °C; a tuned curve reaches full speed before that.
package enum FanAutoTuneSafety {
    /// Full speed at or below this temperature.
    package static let fullSpeedCeiling = 92.0
    /// At this temperature the curve asks for at least `hotMinimumPercent`.
    package static let hotCheckCelsius = 88.0
    package static let hotMinimumPercent = 60.0

    package static func isSafe(_ points: [FanCurvePoint]) -> Bool {
        FanCurveEditing.isValid(points)
            && FanCurve.percent(at: fullSpeedCeiling, points: points) >= 100
            && FanCurve.percent(at: hotCheckCelsius, points: points) >= hotMinimumPercent
    }
}
