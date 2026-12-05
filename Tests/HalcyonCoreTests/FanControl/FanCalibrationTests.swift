import Foundation
import Testing

@testable import HalcyonCore

private let calibrationEpoch = Date(timeIntervalSinceReferenceDate: 10_000)

private func calibrationTime(_ seconds: TimeInterval) -> Date {
    calibrationEpoch.addingTimeInterval(seconds)
}

private func shortCalibrationPlan(
    stepDuration: TimeInterval = 10,
    settleWindow: TimeInterval = 5,
    minimumReadings: Int = 3,
    maxCelsius: Double = 80,
    startCeiling: Double = 75,
    timeLimit: TimeInterval = 200,
    confirmTimeout: TimeInterval = 5,
    sensorTimeout: TimeInterval = 4
) -> FanCalibrationPlan {
    FanCalibrationPlan(
        fractions: [1.0, 0.6, 0.3, 0.0],
        stepDuration: stepDuration,
        settleWindow: settleWindow,
        minimumReadings: minimumReadings,
        maxCelsius: maxCelsius,
        startCeiling: startCeiling,
        timeLimit: timeLimit,
        confirmTimeout: confirmTimeout,
        sensorTimeout: sensorTimeout
    )
}

/// A deterministic first-order thermal model advanced by exactly one second per tick.
private struct FirstOrderHeatModel {
    var celsius: Double
    let timeConstant: Double

    mutating func advance(fraction: Double, load: Double) {
        let equilibrium = Self.equilibriumTemperature(fraction: fraction, load: load)
        celsius += (equilibrium - celsius) * (1 - exp(-1 / timeConstant))
    }

    private static func equilibriumTemperature(fraction: Double, load: Double) -> Double {
        52 + 12 * load + 18 * (1 - fraction)
    }
}

/// Simulates the controller and helper without touching hardware or using a wall clock.
private struct CalibrationDriver {
    var calibration: FanCalibration
    private var heat = FirstOrderHeatModel(celsius: 56, timeConstant: 2)
    private var appliedFraction: Double?
    private var appliedAt: TimeInterval?
    private let confirmationDelay: TimeInterval = 2
    private(set) var commands: [FanCalibrationCommand] = []
    private(set) var progress: [Double] = []

    init(plan: FanCalibrationPlan = shortCalibrationPlan()) {
        calibration = FanCalibration(plan: plan)
    }

    mutating func begin(at seconds: TimeInterval = 0) -> FanCalibrationCommand {
        let command = calibration.begin(celsius: heat.celsius, at: calibrationTime(seconds))
        receive(command, at: seconds)
        return command
    }

    @discardableResult
    mutating func tick(
        at seconds: TimeInterval,
        load: Double = 0.5,
        readable: Bool = true,
        controlInEffect override: Bool? = nil
    ) -> FanCalibrationCommand {
        if let appliedFraction {
            heat.advance(fraction: appliedFraction, load: load)
        }
        let controlInEffect =
            override ?? appliedAt.map { seconds - $0 >= confirmationDelay } ?? false
        let command = calibration.observe(
            celsius: readable ? heat.celsius : nil,
            controlInEffect: controlInEffect,
            at: calibrationTime(seconds)
        )
        receive(command, at: seconds)
        return command
    }

    private mutating func receive(_ command: FanCalibrationCommand, at seconds: TimeInterval) {
        commands.append(command)
        switch command {
        case .hold:
            break
        case .apply(let fraction):
            appliedFraction = fraction
            appliedAt = seconds
        case .restore:
            appliedFraction = nil
            appliedAt = nil
        }
        if case .running(let value) = calibration.status {
            progress.append(value.overall)
        }
    }
}

@Test func calibrationCompletesFourMeasuredStepsAndRestores() {
    var driver = CalibrationDriver()
    #expect(driver.begin() == .apply(fraction: 1.0))

    for second in 1...100 {
        guard driver.calibration.status.isRunning else { break }
        driver.tick(at: TimeInterval(second))
    }

    guard case .finished(let result) = driver.calibration.status else {
        Issue.record("预期校准完成，实际状态：\(driver.calibration.status)")
        return
    }
    #expect(result.measurements.count == 4)
    #expect(result.measurements.map(\.fraction) == [1.0, 0.6, 0.3, 0.0])
    #expect(result.measurements.allSatisfy { $0.readingCount >= 3 })
    #expect((result.coolingSpan ?? 0) > 0)

    let actions = driver.commands.filter { $0 != .hold }
    #expect(
        actions == [
            .apply(fraction: 1.0),
            .apply(fraction: 0.6),
            .apply(fraction: 0.3),
            .apply(fraction: 0.0),
            .restore,
        ])
    #expect(!driver.progress.isEmpty)
    #expect(driver.progress.allSatisfy { (0.0...1.0).contains($0) })
    #expect(
        zip(driver.progress, driver.progress.dropFirst()).allSatisfy { pair in pair.0 <= pair.1 })
    #expect(driver.tick(at: 101) == .hold)
}

@Test func calibrationRejectsAnOverheatedStartAndStaysTerminal() {
    var calibration = FanCalibration(plan: shortCalibrationPlan())
    #expect(calibration.begin(celsius: 75, at: calibrationTime(0)) == .restore)
    #expect(calibration.status == .stopped(.startTooHot(75)))
    #expect(
        calibration.observe(celsius: 50, controlInEffect: true, at: calibrationTime(1)) == .hold)
}

@Test func calibrationStopsAndRestoresWhenTemperatureExceedsLimit() {
    var calibration = FanCalibration(plan: shortCalibrationPlan())
    #expect(calibration.begin(celsius: 60, at: calibrationTime(0)) == .apply(fraction: 1.0))
    #expect(
        calibration.observe(celsius: 80, controlInEffect: false, at: calibrationTime(1)) == .restore
    )
    #expect(calibration.status == .stopped(.overTemperature(80)))
    #expect(
        calibration.observe(celsius: 60, controlInEffect: true, at: calibrationTime(2)) == .hold)
}

@Test func cancellingCalibrationRestoresAndLaterEventsAreHeld() {
    var calibration = FanCalibration(plan: shortCalibrationPlan())
    #expect(calibration.begin(celsius: 60, at: calibrationTime(0)) == .apply(fraction: 1.0))
    #expect(calibration.cancel() == .restore)
    #expect(calibration.status == .stopped(.cancelled))
    #expect(
        calibration.observe(celsius: 60, controlInEffect: true, at: calibrationTime(1)) == .hold)
}

@Test func calibrationStopsWhenItsOverallTimeLimitIsReached() {
    let plan = shortCalibrationPlan(timeLimit: 3)
    var calibration = FanCalibration(plan: plan)
    #expect(calibration.begin(celsius: 60, at: calibrationTime(0)) == .apply(fraction: 1.0))
    #expect(
        calibration.observe(celsius: 60, controlInEffect: false, at: calibrationTime(3)) == .restore
    )
    #expect(calibration.status == .stopped(.timeLimit))
}

@Test func calibrationStopsAfterContinuousUnreadableTemperature() {
    let plan = shortCalibrationPlan(sensorTimeout: 3)
    var calibration = FanCalibration(plan: plan)
    #expect(calibration.begin(celsius: 60, at: calibrationTime(0)) == .apply(fraction: 1.0))
    #expect(
        calibration.observe(celsius: nil, controlInEffect: false, at: calibrationTime(1)) == .hold)
    #expect(
        calibration.observe(celsius: nil, controlInEffect: false, at: calibrationTime(2)) == .hold)
    #expect(
        calibration.observe(celsius: nil, controlInEffect: false, at: calibrationTime(3))
            == .restore)
    #expect(calibration.status == .stopped(.sensorLost))
}

@Test func calibrationStopsAfterTenSecondsOfContinuousTelemetryLoss() {
    let plan = shortCalibrationPlan(timeLimit: 30, sensorTimeout: 10)
    var calibration = FanCalibration(plan: plan)
    #expect(calibration.begin(celsius: 60, at: calibrationTime(0)) == .apply(fraction: 1.0))

    for second in 1..<10 {
        #expect(
            calibration.observe(
                celsius: nil, controlInEffect: true, at: calibrationTime(TimeInterval(second))
            ) == .hold
        )
    }
    #expect(
        calibration.observe(celsius: nil, controlInEffect: true, at: calibrationTime(10))
            == .restore)
    #expect(calibration.status == .stopped(.sensorLost))
}

@Test func calibrationStopsIfRequestedControlIsNeverConfirmed() {
    let plan = shortCalibrationPlan(confirmTimeout: 3)
    var calibration = FanCalibration(plan: plan)
    #expect(calibration.begin(celsius: 60, at: calibrationTime(0)) == .apply(fraction: 1.0))
    #expect(
        calibration.observe(celsius: 60, controlInEffect: false, at: calibrationTime(1)) == .hold)
    #expect(
        calibration.observe(celsius: 60, controlInEffect: false, at: calibrationTime(3)) == .restore
    )
    #expect(calibration.status == .stopped(.controlLost))
}

@Test func calibrationStopsImmediatelyWhenHelperRejectsControl() {
    let plan = shortCalibrationPlan(confirmTimeout: 20)
    var calibration = FanCalibration(plan: plan)
    #expect(calibration.begin(celsius: 60, at: calibrationTime(0)) == .apply(fraction: 1.0))

    #expect(calibration.helperRejectedControl() == .restore)
    #expect(calibration.status == .stopped(.controlLost))
    #expect(
        calibration.observe(celsius: 60, controlInEffect: true, at: calibrationTime(1)) == .hold)
}

@Test func calibrationStopsIfConfirmedControlIsLaterLost() {
    var calibration = FanCalibration(plan: shortCalibrationPlan())
    #expect(calibration.begin(celsius: 60, at: calibrationTime(0)) == .apply(fraction: 1.0))
    #expect(
        calibration.observe(celsius: 60, controlInEffect: true, at: calibrationTime(1)) == .hold)
    #expect(
        calibration.observe(celsius: 60, controlInEffect: false, at: calibrationTime(2)) == .restore
    )
    #expect(calibration.status == .stopped(.controlLost))
    #expect(
        calibration.observe(celsius: 60, controlInEffect: true, at: calibrationTime(3)) == .hold)
}
