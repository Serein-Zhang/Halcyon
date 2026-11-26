import Foundation

/// Decides when a curve's targets are worth a request. The hottest-die reading a curve usually
/// follows jumps a couple of degrees between samples, and every request restarts the helper's
/// convergence and over-temperature counts, so the curve follows a smoothed reading and targets go
/// out only for lasting changes: at once for a large rise, after a while for a small one, and for
/// a fall only once the temperature has clearly come down.
struct FanCurveGovernor {
    /// Time constant of the exponential smoothing applied to the sensor.
    static let smoothingTime: TimeInterval = 10
    /// Least time between any two requests.
    static let minimumInterval: TimeInterval = 5
    /// A rise of this many RPM on any fan is sent at once.
    static let riseThreshold = 300
    /// A smaller rise is sent once it has lasted this long.
    static let smallRiseDelay: TimeInterval = 20
    /// A fall waits until the smoothed reading is this much below the one last sent…
    static let fallCelsius = 3.0
    /// …and this long after that request.
    static let fallInterval: TimeInterval = 20
    /// An unreadable sensor hands the fans back after this long without a reading.
    static let sensorTimeout: TimeInterval = 10

    enum Decision: Equatable {
        case hold
        case send([Int: Int])
        /// The sensor has been unreadable for `sensorTimeout`.
        case release
    }

    struct Applied: Equatable {
        let targets: [Int: Int]
        /// The smoothed reading the targets were computed from.
        let celsius: Double
        let at: Date
    }

    /// The targets the helper last accepted.
    private(set) var applied: Applied?
    /// The reading the curve follows; nil before the first reading and after an unreadable one,
    /// so smoothing starts afresh from the next reading.
    private(set) var smoothed: Double?
    private var lastReading: Date?
    private var lastRequest: Date?
    /// When the output last rose above the applied targets by less than `riseThreshold`.
    private var smallRiseSince: Date?

    init() {}

    /// Starts following from targets the helper just accepted for `celsius`, which also seeds the
    /// smoothing.
    init(applied targets: [Int: Int], celsius: Double, at time: Date) {
        applied = Applied(targets: targets, celsius: celsius, at: time)
        smoothed = celsius
        lastReading = time
        lastRequest = time
    }

    /// Records targets the helper accepted after a `.send`, computed from the smoothed `celsius`.
    mutating func didApply(_ targets: [Int: Int], celsius: Double, at time: Date) {
        applied = Applied(targets: targets, celsius: celsius, at: time)
        lastRequest = time
        smallRiseSince = nil
    }

    /// One sample: `reading` is the sensor (nil when unreadable) and `targets` the curve's output
    /// for a temperature (nil while a fan range is unknown); it is given the smoothed reading. A
    /// `.send` counts as a request even if the helper then refuses it, so a refusal is not retried
    /// on every sample.
    mutating func decide(
        celsius reading: Double?, at time: Date, targets: (Double) -> [Int: Int]?
    ) -> Decision {
        guard let reading else {
            smoothed = nil
            smallRiseSince = nil
            let since = lastReading ?? time
            lastReading = since
            return time.timeIntervalSince(since) >= Self.sensorTimeout ? .release : .hold
        }
        let celsius = smooth(reading, at: time)
        guard let desired = targets(celsius) else { return .hold }
        let change = Change(from: applied?.targets, to: desired)
        if case .smallRise = change {
            if smallRiseSince == nil { smallRiseSince = time }
        } else {
            smallRiseSince = nil
        }
        if let lastRequest, time.timeIntervalSince(lastRequest) < Self.minimumInterval {
            return .hold
        }
        let warranted =
            switch change {
            case .none: false
            case .other, .largeRise: true
            case .smallRise:
                time.timeIntervalSince(smallRiseSince ?? time) >= Self.smallRiseDelay
            case .fall:
                applied.map {
                    celsius <= $0.celsius - Self.fallCelsius
                        && time.timeIntervalSince($0.at) >= Self.fallInterval
                } ?? true
            }
        guard warranted else { return .hold }
        lastRequest = time
        smallRiseSince = nil
        return .send(desired)
    }

    /// Exponential smoothing with weight `1 − exp(−Δt / smoothingTime)` for the time since the
    /// previous reading; the first reading is taken as is.
    private mutating func smooth(_ reading: Double, at time: Date) -> Double {
        defer { lastReading = time }
        guard let previous = smoothed, let last = lastReading else {
            smoothed = reading
            return reading
        }
        let elapsed = max(time.timeIntervalSince(last), 0)
        let value = previous + (1 - exp(-elapsed / Self.smoothingTime)) * (reading - previous)
        smoothed = value
        return value
    }

    private enum Change {
        case none
        /// No targets applied yet, or a different set of fans.
        case other
        case largeRise
        case smallRise
        case fall

        init(from applied: [Int: Int]?, to desired: [Int: Int]) {
            guard let applied, Set(applied.keys) == Set(desired.keys) else {
                self = .other
                return
            }
            let rise = desired.map { id, rpm in rpm - (applied[id] ?? rpm) }.max() ?? 0
            if rise >= FanCurveGovernor.riseThreshold {
                self = .largeRise
            } else if rise > 0 {
                self = .smallRise
            } else if desired != applied {
                self = .fall
            } else {
                self = .none
            }
        }
    }
}
