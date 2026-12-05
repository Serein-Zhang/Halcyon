import Foundation

package struct FanCalibrationPlan: Equatable, Sendable {
    package var fractions: [Double]
    package var stepDuration: TimeInterval
    package var settleWindow: TimeInterval
    package var minimumReadings: Int
    package var maxCelsius: Double
    package var startCeiling: Double
    package var timeLimit: TimeInterval
    package var confirmTimeout: TimeInterval
    package var sensorTimeout: TimeInterval

    package static let standard = FanCalibrationPlan()

    package init(
        fractions: [Double] = [1.0, 0.6, 0.3, 0.0],
        stepDuration: TimeInterval = 75,
        settleWindow: TimeInterval = 25,
        minimumReadings: Int = 3,
        maxCelsius: Double = 90,
        startCeiling: Double = 85,
        timeLimit: TimeInterval = 480,
        confirmTimeout: TimeInterval = 20,
        sensorTimeout: TimeInterval = 10
    ) {
        self.fractions = fractions
        self.stepDuration = stepDuration
        self.settleWindow = settleWindow
        self.minimumReadings = minimumReadings
        self.maxCelsius = maxCelsius
        self.startCeiling = startCeiling
        self.timeLimit = timeLimit
        self.confirmTimeout = confirmTimeout
        self.sensorTimeout = sensorTimeout
    }
}

package struct FanCalibration: Sendable {
    package private(set) var status: FanCalibrationStatus = .idle
    package let plan: FanCalibrationPlan

    private var startedAt: Date?
    private var stepIndex = 0
    private var appliedAt: Date?
    private var stepStart: Date?
    private var lastReadableAt: Date?
    private var latestReadableCelsius: Double?
    private var measurements: [FanCalibrationMeasurement] = []
    private var readingTotal = 0.0
    private var readingCount = 0

    package init(plan: FanCalibrationPlan = .standard) {
        self.plan = plan
    }

    package mutating func begin(celsius: Double?, at time: Date) -> FanCalibrationCommand {
        guard case .idle = status else { return .hold }

        guard let celsius else {
            status = .stopped(.sensorLost)
            return .restore
        }
        guard celsius < plan.startCeiling else {
            status = .stopped(.startTooHot(celsius))
            return .restore
        }
        guard let fraction = plan.fractions.first else {
            status = .stopped(.sensorLost)
            return .restore
        }

        startedAt = time
        appliedAt = time
        lastReadableAt = time
        latestReadableCelsius = celsius
        status = .running(
            FanCalibrationProgress(
                stepIndex: 0,
                stepCount: plan.fractions.count,
                fraction: fraction,
                elapsed: 0,
                timeLimit: plan.timeLimit,
                celsius: celsius,
                maxCelsius: plan.maxCelsius,
                overall: 0,
                isSettling: false
            ))
        return .apply(fraction: fraction)
    }

    package mutating func observe(
        celsius: Double?, controlInEffect: Bool, at time: Date
    ) -> FanCalibrationCommand {
        guard status.isRunning, let startedAt else { return .hold }

        if time.timeIntervalSince(startedAt) >= plan.timeLimit {
            return stop(.timeLimit)
        }
        if let celsius, celsius >= plan.maxCelsius {
            return stop(.overTemperature(celsius))
        }
        if !controlInEffect {
            if stepStart != nil { return stop(.controlLost) }
            if let appliedAt, time.timeIntervalSince(appliedAt) >= plan.confirmTimeout {
                return stop(.controlLost)
            }
        }
        guard let celsius else {
            if let lastReadableAt,
                time.timeIntervalSince(lastReadableAt) >= plan.sensorTimeout
            {
                return stop(.sensorLost)
            }
            updateProgress(at: time)
            return .hold
        }

        latestReadableCelsius = celsius
        lastReadableAt = time

        if stepStart == nil, controlInEffect { stepStart = time }

        guard let stepStart else {
            updateProgress(at: time)
            return .hold
        }
        let stepElapsed = time.timeIntervalSince(stepStart)
        if stepElapsed >= plan.stepDuration - plan.settleWindow {
            readingTotal += celsius
            readingCount += 1
        }

        if stepElapsed >= plan.stepDuration {
            guard readingCount >= plan.minimumReadings, readingCount > 0 else {
                return stop(.sensorLost)
            }
            measurements.append(
                FanCalibrationMeasurement(
                    fraction: plan.fractions[stepIndex],
                    celsius: readingTotal / Double(readingCount),
                    readingCount: readingCount
                ))

            let nextIndex = stepIndex + 1
            if nextIndex < plan.fractions.count {
                stepIndex = nextIndex
                appliedAt = time
                self.stepStart = nil
                readingTotal = 0
                readingCount = 0
                updateProgress(at: time)
                return .apply(fraction: plan.fractions[stepIndex])
            }

            status = .finished(
                FanCalibrationResult(
                    measurements: measurements,
                    startedAt: startedAt,
                    duration: time.timeIntervalSince(startedAt)
                ))
            return .restore
        }

        updateProgress(at: time)
        return .hold
    }

    /// Stops immediately when the helper explicitly rejects an applied calibration target.
    package mutating func helperRejectedControl() -> FanCalibrationCommand {
        guard status.isRunning else { return .hold }
        return stop(.controlLost)
    }

    package mutating func cancel() -> FanCalibrationCommand {
        guard status.isRunning else { return .hold }
        return stop(.cancelled)
    }

    private mutating func stop(_ reason: FanCalibrationStop) -> FanCalibrationCommand {
        status = .stopped(reason)
        return .restore
    }

    private mutating func updateProgress(at time: Date) {
        guard let startedAt, case .running = status else { return }

        let overall: Double
        if let stepStart {
            let elapsed = time.timeIntervalSince(stepStart)
            let stepProgress =
                plan.stepDuration == 0
                ? (elapsed >= 0 ? 1.0 : 0.0)
                : min(elapsed / plan.stepDuration, 1)
            overall = (Double(stepIndex) + stepProgress) / Double(plan.fractions.count)
        } else {
            overall = Double(stepIndex) / Double(plan.fractions.count)
        }

        status = .running(
            FanCalibrationProgress(
                stepIndex: stepIndex,
                stepCount: plan.fractions.count,
                fraction: plan.fractions[stepIndex],
                elapsed: time.timeIntervalSince(startedAt),
                timeLimit: plan.timeLimit,
                celsius: latestReadableCelsius,
                maxCelsius: plan.maxCelsius,
                overall: overall,
                isSettling: stepStart != nil
            ))
    }
}
