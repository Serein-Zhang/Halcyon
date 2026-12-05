import Foundation

package enum FanAutoTuner {
    package static let minimumSpan: TimeInterval = 20 * 60
    package static let minimumSamples = 20

    package static func propose(
        hardware: FanAutoTuneHardware,
        samples: [FanAutoTuneSample],
        calibration: FanCalibrationResult?,
        preference: FanAutoTunePreference
    ) -> FanAutoTuneOutcome {
        let evidence = FanAutoTuneEvidence.collect(from: samples)
        var insufficiencies: [FanAutoTuneInsufficiency] = []

        if hardware.fans.isEmpty && hardware.fansWithoutRange.isEmpty {
            insufficiencies.append(.noFans)
        }
        if !hardware.fansWithoutRange.isEmpty {
            insufficiencies.append(.fanRangeUnknown(hardware.fansWithoutRange))
        }
        if evidence.sampleCount == 0 {
            insufficiencies.append(.noTemperatureReadings)
        } else {
            if evidence.span < minimumSpan {
                insufficiencies.append(.historyTooShort(have: evidence.span, need: minimumSpan))
            }
            if evidence.sampleCount < minimumSamples {
                insufficiencies.append(
                    .tooFewSamples(have: evidence.sampleCount, need: minimumSamples))
            }
        }

        guard insufficiencies.isEmpty else {
            return .insufficient(insufficiencies, evidence: samples.isEmpty ? nil : evidence)
        }

        guard let design = design(evidence: evidence, calibration: calibration, preference: preference) else {
            // A collected evidence set with enough valid temperature samples has both percentiles.
            // If malformed input nevertheless prevents a safe design, fail closed without a curve.
            return .insufficient([.noTemperatureReadings], evidence: samples.isEmpty ? nil : evidence)
        }

        return .proposal(
            FanAutoTuneProposal(
                preference: preference,
                points: design.points,
                keyPoints: design.keyPoints,
                evidence: evidence,
                calibration: calibration,
                model: hardware.model
            ))
    }

    /// Builds points only from collected evidence; missing temperature statistics cannot produce a curve.
    static func design(
        evidence: FanAutoTuneEvidence,
        calibration: FanCalibrationResult?,
        preference: FanAutoTunePreference
    ) -> (points: [FanCurvePoint], keyPoints: [FanAutoTuneKeyPoint])? {
        guard let idle = evidence.idleCelsius, idle.isFinite,
            let load = evidence.loadCelsius, load.isFinite,
            evidence.fanPercentAtLoad?.isFinite ?? true
        else { return nil }

        let parameters = parameters(for: preference)
        let full = parameters.fullCelsius
        let start = min(max((idle + parameters.startMargin).rounded(), 40), full - 20)
        let loadTemperature = min(max(load.rounded(), start + 4), full - 10)
        let hot = full - 5

        let factor: Double
        if let coolingSpan = calibration?.recommendationCoolingSpan {
            guard coolingSpan.isFinite else { return nil }
            factor = coolingSpan > 0
                ? min(max(0.5 + coolingSpan / 20, 0.6), 1.3)
                : 1
        } else {
            factor = 1
        }

        var loadPercent = parameters.loadBase * factor
        if let observed = evidence.fanPercentAtLoad {
            switch preference {
            case .quiet:
                break
            case .balanced:
                loadPercent = max(loadPercent, 0.8 * observed)
            case .cool:
                loadPercent = max(loadPercent, observed)
            }
        }
        loadPercent = min(max(loadPercent.rounded(), 5), parameters.hotPercent - 5)

        let points = [
            FanCurvePoint(celsius: start, percent: 0),
            FanCurvePoint(celsius: loadTemperature, percent: loadPercent),
            FanCurvePoint(celsius: hot, percent: parameters.hotPercent),
            FanCurvePoint(celsius: full, percent: 100),
        ]
        guard FanCurveEditing.isValid(points), FanAutoTuneSafety.isSafe(points) else { return nil }

        let keyPoints = [
            FanAutoTuneKeyPoint(role: .start, celsius: start, percent: 0),
            FanAutoTuneKeyPoint(role: .load, celsius: loadTemperature, percent: loadPercent),
            FanAutoTuneKeyPoint(role: .hot, celsius: hot, percent: parameters.hotPercent),
            FanAutoTuneKeyPoint(role: .full, celsius: full, percent: 100),
        ]
        return (points, keyPoints)
    }

    private struct PreferenceParameters {
        let startMargin: Double
        let loadBase: Double
        let hotPercent: Double
        let fullCelsius: Double
    }

    private static func parameters(for preference: FanAutoTunePreference) -> PreferenceParameters {
        switch preference {
        case .quiet:
            return PreferenceParameters(startMargin: 8, loadBase: 20, hotPercent: 60, fullCelsius: 92)
        case .balanced:
            return PreferenceParameters(startMargin: 5, loadBase: 35, hotPercent: 75, fullCelsius: 88)
        case .cool:
            return PreferenceParameters(startMargin: 2, loadBase: 55, hotPercent: 90, fullCelsius: 84)
        }
    }
}
