import Foundation

/// Cubic Hermite geometry in sample coordinates (seconds and the original, unscaled value).
/// Only a segment's right tangent is provisional. Its left tangent never changes again.
struct MonotoneHermite: Equatable, Sendable {
    let start: Double
    let end: Double
    let y0: Double
    let y1: Double
    let left: Double
    let right: Double

    var duration: Double { end - start }
    var secant: Double { (y1 - y0) / duration }

    static func tangent(incoming: Double, outgoing: Double, before: Double, after: Double) -> Double {
        guard incoming != 0, outgoing != 0, incoming.sign == outgoing.sign else { return 0 }
        let w1 = 2 * after + before
        let w2 = after + 2 * before
        return (w1 + w2) / (w1 / incoming + w2 / outgoing)
    }

    /// Fritsch–Carlson circle, preserving the already committed left tangent.
    static func boundedRight(_ proposed: Double, left: Double, secant: Double) -> Double {
        guard secant != 0, proposed.sign == secant.sign else { return 0 }
        let alpha = left / secant
        let maximum = sqrt(max(0, 9 - alpha * alpha)) * abs(secant)
        return secant.sign == .minus ? -min(abs(proposed), maximum) : min(abs(proposed), maximum)
    }

    func finalized(outgoing: Double, nextDuration: Double) -> Self {
        let proposed = Self.tangent(incoming: secant, outgoing: outgoing,
                                    before: duration, after: nextDuration)
        return Self(start: start, end: end, y0: y0, y1: y1, left: left,
                    right: Self.boundedRight(proposed, left: left, secant: secant))
    }

    func value(at time: Double) -> Double {
        let u = min(1, max(0, (time - start) / duration))
        let u2 = u * u
        let u3 = u2 * u
        return (2 * u3 - 3 * u2 + 1) * y0 + (u3 - 2 * u2 + u) * duration * left
            + (-2 * u3 + 3 * u2) * y1 + (u3 - u2) * duration * right
    }

    func displacementBound(to final: Self) -> Double {
        (4.0 / 27.0) * abs(final.right - right) * duration
    }
}

struct ChartPlaybackSample: Equatable, Sendable {
    let time: Double
    let value: Double
    let segment: String
}

struct ChartPlaybackSegment: Equatable, Sendable {
    let segment: String
    var curve: MonotoneHermite
}

/// Incremental geometry. Appending a sample can finalize only the last segment; earlier cubics
/// retain bit-identical coefficients. Pruning a time window does not recompute its first tangent.
struct ChartPlaybackGeometry {
    private(set) var samples: [ChartPlaybackSample] = []
    private(set) var segments: [ChartPlaybackSegment] = []
    private(set) var reshaped: (before: MonotoneHermite, after: MonotoneHermite)?

    mutating func update(_ input: [ChartPlaybackSample]) {
        reshaped = nil
        guard !input.isEmpty else { samples = []; segments = []; return }
        // A changed historical sample means a new data projection (unit/bucket/series switch),
        // not another opportunity to reshape previously committed telemetry.
        let overlap = samples.drop(while: { $0.time < input[0].time })
        let incomingOverlap = input.prefix(while: { $0.time <= (samples.last?.time ?? -.infinity) })
        if !overlap.elementsEqual(incomingOverlap) {
            samples = []
            segments = []
        }
        for sample in input where sample.time > (samples.last?.time ?? -.infinity) {
            append(sample)
        }
        let first = input[0].time
        let firstPrior = samples.lastIndex(where: { $0.time < first })
        let prerollStart = firstPrior.map { samples[max(0, $0 - 7)].time } ?? first
        samples.removeAll { $0.time < prerollStart }
        segments.removeAll { $0.curve.end < prerollStart }
    }

    private mutating func append(_ sample: ChartPlaybackSample) {
        defer { samples.append(sample) }
        guard let previous = samples.last, sample.time > previous.time,
              sample.segment == previous.segment else { return }
        let duration = sample.time - previous.time
        let delta = (sample.value - previous.value) / duration
        var left = delta
        if let last = segments.last, last.curve.end == previous.time,
           last.segment == sample.segment {
            let final = last.curve.finalized(outgoing: delta, nextDuration: duration)
            reshaped = (last.curve, final)
            segments[segments.count - 1].curve = final
            left = final.right
        }
        let right = MonotoneHermite.boundedRight(delta, left: left, secant: delta)
        segments.append(.init(segment: sample.segment,
                              curve: .init(start: previous.time, end: sample.time,
                                           y0: previous.value, y1: sample.value, left: left, right: right)))
    }

    func value(at time: Double) -> Double? {
        if let curve = segments.first(where: { $0.curve.start <= time && time <= $0.curve.end })?.curve {
            return curve.value(at: time)
        }
        return samples.first(where: { $0.time == time })?.value
    }
}

struct ChartPlaybackPlan: Equatable, Sendable {
    let submittedAt: Double
    let start: Double
    let speed: Double
    let convergedAt: Double
    let stop: Double
    let lag: Double
    let lastSample: Double
    let reanchors: Bool

    var animates: Bool { stop > start }

    func time(at wall: Double) -> Double {
        guard wall >= submittedAt else { return start }
        let atConvergence = start + speed * (convergedAt - submittedAt)
        let value = wall <= convergedAt
            ? start + speed * (wall - submittedAt)
            : atConvergence + (wall - convergedAt)
        return min(stop, value)
    }

    func revealedTime(at wall: Double) -> Double { min(lastSample, time(at: wall)) }

    var endsAt: Double {
        guard stop > start, speed > 0 else { return submittedAt }
        let atConvergence = start + speed * (convergedAt - submittedAt)
        if stop <= atConvergence {
            return submittedAt + (stop - start) / speed
        }
        return convergedAt + (stop - atConvergence)
    }

    /// Off-key-window playback is capped at the existing minimum frame rate.
    static func frameRate(pixelsPerSecond: Double, isKeyWindow: Bool = true) -> Float {
        let maximum = isKeyWindow ? 30.0 : 12.0
        return Float(min(maximum, max(12, ceil(pixelsPerSecond * 4))))
    }
}

/// The right edge is a wall-clock function; sample arrival only updates its target lag.
struct ChartPlaybackScheduler {
    private(set) var estimatedInterval = 2.0
    private(set) var lag = 2.2
    private var configuredInterval: Double?
    private var intervals: [Double] = []
    private var latencies: [Double] = []
    private var previousSample: Double?
    private(set) var plan: ChartPlaybackPlan?

    mutating func suspend() { plan = nil }

    func displayedTime(at now: Double) -> Double? { plan?.time(at: now) }

    mutating func submit(now: Double, lastSample: Double, interval: Double,
                         active: Bool = true, reduceMotion: Bool = false,
                         finalSample: Bool = false, currentTime: Double? = nil) -> ChartPlaybackPlan? {
        guard active else { suspend(); return nil }

        let configured = interval.isFinite && interval > 0 ? interval : 2
        let changedInterval = configuredInterval != configured
        if changedInterval {
            configuredInterval = configured
            intervals.removeAll(keepingCapacity: true)
            latencies.removeAll(keepingCapacity: true)
            estimatedInterval = configured
            lag = configured + min(0.6, max(0.15, configured * 0.1))
        }

        if !changedInterval, let previousSample, lastSample > previousSample {
            // A missed sample is a gap, not the cadence; it must not stretch the interval.
            let spacing = lastSample - previousSample
            if spacing <= configured * 1.5 {
                intervals.append(spacing)
                if intervals.count > 12 { intervals.removeFirst() }
                estimatedInterval = intervals.reduce(0, +) / Double(intervals.count)
            }

            // Delivery delay of the sample that just arrived. The edge must trail the newest
            // timestamp by one cadence plus this delay to keep revealing until the next arrival.
            let latency = now - lastSample
            if latency >= 0, latency <= configured * 2 {
                latencies.append(latency)
                if latencies.count > 12 { latencies.removeFirst() }
                let sorted = latencies.sorted()
                let index = min(sorted.count - 1, Int(ceil(Double(sorted.count) * 0.9)) - 1)
                lag = min(configured * 3, estimatedInterval + sorted[index] + 0.1)
            }
        }

        let atomic = reduceMotion || finalSample
        let result: ChartPlaybackPlan
        if atomic {
            result = ChartPlaybackPlan(submittedAt: now, start: lastSample, speed: 0,
                                       convergedAt: now, stop: lastSample, lag: lag,
                                       lastSample: lastSample, reanchors: true)
        } else {
            let current = currentTime ?? displayedTime(at: now)
            let desired = now - lag
            let reanchor = current == nil || changedInterval
                || abs(desired - (current ?? desired)) > estimatedInterval
            let start = reanchor ? desired : current ?? desired
            // Close a lag error within half an interval (speed capped), so it is gone before the
            // next sample instead of being re-planned asymptotically. Sub-millisecond error is
            // far below a pixel and settles at exactly real time.
            let settled = abs(desired - start) < 0.001
            let speed = reanchor || settled
                ? 1
                : min(1.25, max(0.8, 1 + (desired - start) / (0.5 * estimatedInterval)))
            let convergedAt = speed == 1
                ? now
                : now + (desired - start) / (speed - 1)
            let stop = max(start, lastSample + 2 * estimatedInterval)
            result = ChartPlaybackPlan(submittedAt: now, start: start, speed: speed,
                                       convergedAt: convergedAt, stop: stop, lag: lag,
                                       lastSample: lastSample, reanchors: reanchor)
        }

        if previousSample == nil || lastSample > previousSample! { previousSample = lastSample }
        plan = result
        return result
    }
}
