import Foundation
import HalcyonPlatform
import Testing

@testable import HalcyonCore

private let tunerTestOrigin = Date(timeIntervalSinceReferenceDate: 30_000)

private let tunerTestHardware = FanAutoTuneHardware(
    model: "Mac17,9",
    fans: [
        FanAutoTuneFan(id: 0, range: 1_000...6_500),
        FanAutoTuneFan(id: 1, range: 2_300...4_900),
    ])

private func tunerTestSamples(
    count: Int, duration: TimeInterval, temperature: Double? = 60
) -> [FanAutoTuneSample] {
    (0..<count).map { index in
        FanAutoTuneSample(
            date: tunerTestOrigin.addingTimeInterval(Double(index) * duration), duration: duration,
            celsius: temperature, fanFraction: nil, watts: nil)
    }
}

private func tunerTestHistory(count: Int = 48) -> [FanAutoTuneSample] {
    (0..<count).map { index in
        let phase = 2 * Double.pi * Double(index) / Double(max(count - 1, 1))
        let load = (1 + sin(phase)) / 2
        return FanAutoTuneSample(
            date: tunerTestOrigin.addingTimeInterval(Double(index) * 60), duration: 60,
            celsius: 45 + 35 * load, fanFraction: 0.15 + 0.65 * load,
            watts: 10 + 50 * load)
    }
}

private func tunerTestInsufficiencies(
    _ outcome: FanAutoTuneOutcome
) -> [FanAutoTuneInsufficiency]? {
    guard case let .insufficient(reasons, _) = outcome else { return nil }
    return reasons
}

private func tunerTestEvidenceSampleCount(_ outcome: FanAutoTuneOutcome) -> Int? {
    guard case let .insufficient(_, evidence) = outcome else { return nil }
    return evidence?.sampleCount
}

private func tunerTestCalibration(coolingSpan: Double) -> FanCalibrationResult {
    FanCalibrationResult(
        measurements: [
            FanCalibrationMeasurement(fraction: 0.3, celsius: 50 + coolingSpan, readingCount: 3),
            FanCalibrationMeasurement(fraction: 1, celsius: 50, readingCount: 3),
        ],
        startedAt: tunerTestOrigin, duration: 300)
}

private let tunerTestEvidence = FanAutoTuneEvidence(
    span: 3_600, sampleCount: 60, idleCelsius: 42, typicalCelsius: 58, loadCelsius: 70,
    peakCelsius: 82, loadWatts: nil, fanPercentAtLoad: nil, observedCurve: [])

private func tunerTestLoadPercent(calibration: FanCalibrationResult?) -> Double? {
    FanAutoTuner.design(
        evidence: tunerTestEvidence, calibration: calibration, preference: .balanced
    )?.keyPoints.first { $0.role == .load }?.percent
}

@Test func insufficientHistoryReportsEachIndependentBlockerInOrder() {
    let noFans = FanAutoTuner.propose(
        hardware: FanAutoTuneHardware(model: "Mac17,9", fans: []),
        samples: tunerTestHistory(), calibration: nil, preference: .balanced)
    #expect(tunerTestInsufficiencies(noFans) == [.noFans])

    let unknownRange = FanAutoTuner.propose(
        hardware: FanAutoTuneHardware(
            model: "Mac17,9", fans: tunerTestHardware.fans, fansWithoutRange: [2]),
        samples: tunerTestHistory(), calibration: nil, preference: .balanced)
    #expect(tunerTestInsufficiencies(unknownRange) == [.fanRangeUnknown([2])])

    let noTemperature = FanAutoTuner.propose(
        hardware: tunerTestHardware, samples: tunerTestSamples(count: 25, duration: 60, temperature: nil),
        calibration: nil, preference: .balanced)
    #expect(tunerTestInsufficiencies(noTemperature) == [.noTemperatureReadings])
    #expect(tunerTestEvidenceSampleCount(noTemperature) == 0)

    let shortHistory = FanAutoTuner.propose(
        hardware: tunerTestHardware, samples: tunerTestSamples(count: 30, duration: 20),
        calibration: nil, preference: .balanced)
    #expect(tunerTestInsufficiencies(shortHistory) == [
        .historyTooShort(have: 600, need: FanAutoTuner.minimumSpan),
    ])

    let fewSamples = FanAutoTuner.propose(
        hardware: tunerTestHardware, samples: tunerTestSamples(count: 19, duration: 70),
        calibration: nil, preference: .balanced)
    #expect(tunerTestInsufficiencies(fewSamples) == [
        .tooFewSamples(have: 19, need: FanAutoTuner.minimumSamples),
    ])

    let severalBlockers = FanAutoTuner.propose(
        hardware: tunerTestHardware, samples: tunerTestSamples(count: 2, duration: 3),
        calibration: nil, preference: .balanced)
    #expect(tunerTestInsufficiencies(severalBlockers) == [
        .historyTooShort(have: 6, need: FanAutoTuner.minimumSpan),
        .tooFewSamples(have: 2, need: FanAutoTuner.minimumSamples),
    ])
}

@Test func designedCurvesAreValidSafeAndWithinEveryFanRangeAtEveryDegree() {
    let evidence = FanAutoTuneEvidence.collect(from: tunerTestHistory())
    let preferences: [FanAutoTunePreference] = [.quiet, .balanced, .cool]
    let fanReadings = [
        FanReading(id: 0, rpm: nil, minimumRPM: 1_000, maximumRPM: 6_500),
        FanReading(id: 1, rpm: nil, minimumRPM: 2_300, maximumRPM: 4_900),
    ]
    let ranges: [Int: ClosedRange<Int>] = [0: 1_000...6_500, 1: 2_300...4_900]

    for preference in preferences {
        guard let design = FanAutoTuner.design(
            evidence: evidence, calibration: nil, preference: preference)
        else {
            Issue.record("充足的模拟历史应能为每种偏好生成曲线")
            return
        }

        #expect(FanCurveEditing.isValid(design.points))
        #expect(FanAutoTuneSafety.isSafe(design.points))
        for (previous, next) in zip(design.points, design.points.dropFirst()) {
            #expect(next.celsius > previous.celsius)
            #expect(next.percent >= previous.percent)
        }

        for celsius in 20...110 {
            let fraction = FanCurve.percent(at: Double(celsius), points: design.points) / 100
            guard let targets = FanTargetMath.targets(fraction: fraction, for: fanReadings) else {
                Issue.record("有效风扇范围应能计算目标转速")
                return
            }
            for fan in fanReadings {
                guard let target = targets[fan.id], let range = ranges[fan.id] else {
                    Issue.record("每台风扇都应有对应目标和范围")
                    return
                }
                #expect(range.contains(target))
            }
        }
    }

    let unsafeButMonotone = [
        FanCurvePoint(celsius: 40, percent: 0),
        FanCurvePoint(celsius: 70, percent: 20),
        FanCurvePoint(celsius: 90, percent: 55),
        FanCurvePoint(celsius: 100, percent: 80),
    ]
    #expect(FanCurveEditing.isValid(unsafeButMonotone))
    #expect(!FanAutoTuneSafety.isSafe(unsafeButMonotone))
}

@Test func preferencesRemainOrderedAcrossTemperaturesAndDifferSomewhere() {
    let evidence = FanAutoTuneEvidence.collect(from: tunerTestHistory())
    var outputs: [[FanCurvePoint]] = []
    for preference in [FanAutoTunePreference.quiet, .balanced, .cool] {
        guard let design = FanAutoTuner.design(
            evidence: evidence, calibration: nil, preference: preference)
        else {
            Issue.record("充足的模拟历史应能为每种偏好生成曲线")
            return
        }
        outputs.append(design.points)
    }

    let quiet = outputs[0]
    let balanced = outputs[1]
    let cool = outputs[2]
    var strictDifference = false
    for celsius in 30...100 {
        let quietPercent = FanCurve.percent(at: Double(celsius), points: quiet)
        let balancedPercent = FanCurve.percent(at: Double(celsius), points: balanced)
        let coolPercent = FanCurve.percent(at: Double(celsius), points: cool)
        #expect(quietPercent <= balancedPercent)
        #expect(balancedPercent <= coolPercent)
        if quietPercent < balancedPercent || balancedPercent < coolPercent {
            strictDifference = true
        }
    }
    #expect(strictDifference)
}

@Test func calibrationCoolingSpanAdjustsTheLoadPointInTheExpectedDirection() {
    let baseline = tunerTestLoadPercent(calibration: nil)
    let smallCooling = tunerTestLoadPercent(calibration: tunerTestCalibration(coolingSpan: 1))
    let largeCooling = tunerTestLoadPercent(calibration: tunerTestCalibration(coolingSpan: 30))
    let negativeCooling = tunerTestLoadPercent(calibration: tunerTestCalibration(coolingSpan: -2))
    let zeroCooling = tunerTestLoadPercent(calibration: tunerTestCalibration(coolingSpan: 0))

    guard let baseline, let smallCooling, let largeCooling, let negativeCooling, let zeroCooling else {
        Issue.record("有效证据应能计算负载点")
        return
    }

    #expect(largeCooling > baseline)
    #expect(smallCooling < baseline)
    #expect(negativeCooling == baseline)
    #expect(zeroCooling == baseline)
}
