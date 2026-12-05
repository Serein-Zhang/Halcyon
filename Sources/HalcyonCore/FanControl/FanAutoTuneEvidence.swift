import Foundation

private struct FanAutoTuneTimelineEntry {
    let sample: TelemetrySample
    let archivedDuration: TimeInterval?
    let isRecent: Bool
    let order: Int
}

private struct FanAutoTuneEvidenceObservation {
    let celsius: Double
    let duration: TimeInterval
    let fanFraction: Double?
    let watts: Double?
}

private struct FanAutoTuneWeightedValue {
    let value: Double
    let weight: TimeInterval
}

private struct FanAutoTuneBandValue {
    let band: Double
    let fraction: Double
    let weight: TimeInterval
}

private func weightedQuantile<Values: BidirectionalCollection>(
    _ sortedValues: Values,
    targetWeight: TimeInterval,
    value: (Values.Element) -> Double,
    weight: (Values.Element) -> TimeInterval
) -> Double? {
    guard !sortedValues.isEmpty else { return nil }

    var cumulativeWeight: TimeInterval = 0
    for observation in sortedValues {
        cumulativeWeight += weight(observation)
        if cumulativeWeight >= targetWeight {
            return value(observation)
        }
    }
    return sortedValues.last.map(value)
}

extension FanAutoTuneSample {
    /// Combines non-overlapping memory and archive history in chronological order.
    package static func series(
        recent: [TelemetrySample], archived: [TelemetryArchivePoint], hardware: FanAutoTuneHardware
    ) -> [FanAutoTuneSample] {
        var firstRecentDate: Date?
        for sample in recent {
            if let currentFirstRecentDate = firstRecentDate {
                if sample.date < currentFirstRecentDate {
                    firstRecentDate = sample.date
                }
            } else {
                firstRecentDate = sample.date
            }
        }

        var entries: [FanAutoTuneTimelineEntry] = []
        entries.reserveCapacity(recent.count + archived.count)
        for (index, point) in archived.enumerated() {
            if let firstRecentDate, point.sample.date >= firstRecentDate { continue }
            entries.append(FanAutoTuneTimelineEntry(
                sample: point.sample, archivedDuration: point.interval, isRecent: false, order: index
            ))
        }
        for (index, sample) in recent.enumerated() {
            entries.append(FanAutoTuneTimelineEntry(
                sample: sample, archivedDuration: nil, isRecent: true, order: archived.count + index
            ))
        }

        entries.sort {
            if $0.sample.date == $1.sample.date { return $0.order < $1.order }
            return $0.sample.date < $1.sample.date
        }

        var result: [FanAutoTuneSample] = []
        result.reserveCapacity(entries.count)
        var previousRecentDuration: TimeInterval?

        for index in entries.indices {
            let entry = entries[index]
            let duration: TimeInterval
            if let archivedDuration = entry.archivedDuration {
                duration = archivedDuration
            } else if index + 1 < entries.count, entries[index + 1].isRecent {
                let difference = entries[index + 1].sample.date.timeIntervalSince(entry.sample.date)
                guard difference > 0 else { continue }
                duration = min(difference, 10)
                previousRecentDuration = duration
            } else {
                duration = previousRecentDuration ?? 1
            }

            result.append(FanAutoTuneSample(entry.sample, duration: duration, hardware: hardware))
        }
        return result
    }

    /// Converts a telemetry tick without turning unavailable readings into zeroes.
    package init(_ sample: TelemetrySample, duration: TimeInterval, hardware: FanAutoTuneHardware) {
        let celsius = sample.temperature.flatMap { value in
            value.isFinite && value > 0 && value < 130 ? value : nil
        }

        var fanFractionTotal = 0.0
        var fansWithReadings = 0
        for fan in hardware.fans {
            guard let rpm = sample.fanRPM[fan.id], rpm.isFinite else { continue }
            let minimumRPM = Double(fan.range.lowerBound)
            let maximumRPM = Double(fan.range.upperBound)
            let rangeWidth = maximumRPM - minimumRPM
            guard rangeWidth > 0 else { continue }

            let fraction = (rpm - minimumRPM) / rangeWidth
            fanFractionTotal += min(max(fraction, 0), 1)
            fansWithReadings += 1
        }
        let fanFraction = fansWithReadings > 0 ? fanFractionTotal / Double(fansWithReadings) : nil

        self.init(
            date: sample.date, duration: duration, celsius: celsius,
            fanFraction: fanFraction, watts: sample.systemWatts
        )
    }
}

extension FanAutoTuneEvidence {
    package static func collect(from samples: [FanAutoTuneSample]) -> FanAutoTuneEvidence {
        var validSamples: [FanAutoTuneEvidenceObservation] = []
        validSamples.reserveCapacity(samples.count)
        var span: TimeInterval = 0

        for sample in samples {
            guard let celsius = sample.celsius, celsius.isFinite, sample.duration > 0 else { continue }
            validSamples.append(FanAutoTuneEvidenceObservation(
                celsius: celsius, duration: sample.duration,
                fanFraction: sample.fanFraction, watts: sample.watts
            ))
            span += sample.duration
        }

        guard !validSamples.isEmpty else {
            return FanAutoTuneEvidence(
                span: 0, sampleCount: 0, idleCelsius: nil, typicalCelsius: nil,
                loadCelsius: nil, peakCelsius: nil, loadWatts: nil,
                fanPercentAtLoad: nil, observedCurve: []
            )
        }

        validSamples.sort { $0.celsius < $1.celsius }

        let idleTarget = span * 0.2
        let typicalTarget = span * 0.5
        let loadTarget = span * 0.9
        var idleCelsius: Double?
        var typicalCelsius: Double?
        var loadCelsius: Double?
        var cumulativeTemperatureWeight: TimeInterval = 0
        for sample in validSamples {
            cumulativeTemperatureWeight += sample.duration
            if idleCelsius == nil, cumulativeTemperatureWeight >= idleTarget {
                idleCelsius = sample.celsius
            }
            if typicalCelsius == nil, cumulativeTemperatureWeight >= typicalTarget {
                typicalCelsius = sample.celsius
            }
            if loadCelsius == nil, cumulativeTemperatureWeight >= loadTarget {
                loadCelsius = sample.celsius
            }
        }
        let peakCelsius = validSamples[validSamples.count - 1].celsius

        var wattValues: [FanAutoTuneWeightedValue] = []
        var wattWeight: TimeInterval = 0
        for sample in validSamples {
            guard let watts = sample.watts, watts.isFinite else { continue }
            wattValues.append(FanAutoTuneWeightedValue(value: watts, weight: sample.duration))
            wattWeight += sample.duration
        }
        let loadWatts: Double?
        if wattWeight >= span * 0.1 {
            wattValues.sort { $0.value < $1.value }
            loadWatts = weightedQuantile(
                wattValues, targetWeight: wattWeight * 0.9,
                value: { $0.value }, weight: { $0.weight }
            )
        } else {
            loadWatts = nil
        }

        var atLoadFanValues: [FanAutoTuneWeightedValue] = []
        var atLoadFanWeight: TimeInterval = 0
        if let loadCelsius {
            for sample in validSamples {
                guard sample.celsius >= loadCelsius - 2,
                      let fraction = sample.fanFraction, fraction.isFinite else { continue }
                atLoadFanValues.append(FanAutoTuneWeightedValue(value: fraction, weight: sample.duration))
                atLoadFanWeight += sample.duration
            }
        }
        let fanPercentAtLoad: Double?
        if atLoadFanValues.count >= 3 {
            atLoadFanValues.sort { $0.value < $1.value }
            fanPercentAtLoad = weightedQuantile(
                atLoadFanValues, targetWeight: atLoadFanWeight * 0.5,
                value: { $0.value }, weight: { $0.weight }
            ).map { $0 * 100 }
        } else {
            fanPercentAtLoad = nil
        }

        var bandValues: [FanAutoTuneBandValue] = []
        for sample in validSamples {
            guard let fraction = sample.fanFraction, fraction.isFinite else { continue }
            bandValues.append(FanAutoTuneBandValue(
                band: floor(sample.celsius / 5) * 5,
                fraction: fraction,
                weight: sample.duration
            ))
        }
        bandValues.sort {
            if $0.band == $1.band { return $0.fraction < $1.fraction }
            return $0.band < $1.band
        }

        var observedCurve: [FanCurvePoint] = []
        var bandStart = 0
        while bandStart < bandValues.count {
            let band = bandValues[bandStart].band
            var bandEnd = bandStart
            var bandWeight: TimeInterval = 0
            while bandEnd < bandValues.count, bandValues[bandEnd].band == band {
                bandWeight += bandValues[bandEnd].weight
                bandEnd += 1
            }

            if bandEnd - bandStart >= 3 {
                let median = weightedQuantile(
                    bandValues[bandStart..<bandEnd], targetWeight: bandWeight * 0.5,
                    value: { $0.fraction }, weight: { $0.weight }
                )
                if let median {
                    observedCurve.append(FanCurvePoint(celsius: band + 2.5, percent: median * 100))
                }
            }
            bandStart = bandEnd
        }

        return FanAutoTuneEvidence(
            span: span, sampleCount: validSamples.count,
            idleCelsius: idleCelsius, typicalCelsius: typicalCelsius,
            loadCelsius: loadCelsius, peakCelsius: peakCelsius, loadWatts: loadWatts,
            fanPercentAtLoad: fanPercentAtLoad, observedCurve: observedCurve
        )
    }
}

