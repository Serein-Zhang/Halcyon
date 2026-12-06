import Foundation
import HalcyonCore
import HalcyonPlatform

// Presentation contract for the power page. Every type here is pure, `Equatable` and built from
// one `HardwareSnapshot?`, so each card can sit behind a `SampledProjection` and redraw only when
// something it shows changes. Watts are rounded to the 0.1 W the page displays for that reason.
// An unreadable value stays nil (shown as "—"); nothing here substitutes zero for unknown.

/// Number and duration formatting shared by the power cards.
enum PowerFormat {
    /// `value` with `digits` fraction digits; a leading "+" for positive values when `signed`.
    /// Nil for a missing or non-finite value.
    static func number(_ value: Double?, digits: Int = 1, signed: Bool = false) -> String? {
        guard let value, value.isFinite else { return nil }
        let sign = signed && value > 0 ? "+" : ""
        return sign + DisplayFormat.number(value, fractionDigits: digits)
    }

    /// Formats an estimate without break opportunities between each value and its unit.
    static func remainingTime(_ minutes: Int?) -> String? {
        guard let minutes, minutes >= 0 else { return nil }
        let formatted: String
        if minutes < 60 {
            formatted = String(localized: "\(minutes) 分钟")
        } else {
            let hours = minutes / 60
            let remainder = minutes % 60
            formatted = remainder == 0
                ? String(localized: "\(hours) 小时")
                : String(localized: "\(hours) 小时 \(remainder) 分钟")
        }
        guard formatted.contains(" ") else { return formatted }
        return formatted.replacingOccurrences(of: " ", with: "\u{00A0}")
    }

    /// A finite, non-negative wattage rounded to 0.1 W; nil otherwise.
    static func watts(_ value: Double?) -> Double? {
        guard let value, value.isFinite, value >= 0 else { return nil }
        return (value * 10).rounded() / 10
    }
}

/// What the external power input reads, as far as the page can tell.
enum PowerAdapterInput: Equatable {
    /// SMC `PDTR`, rounded to 0.1 W.
    case watts(Double)
    /// The battery reports no external power connected.
    case notConnected
    /// External power is (or may be) connected but the input power is unreadable.
    case unknown
    /// No battery and no input reading: a desktop Mac, where an adapter input does not apply.
    case notApplicable
}

/// Which way energy moves through the battery, from `BatteryReadings.watts` (V × A, positive
/// while charging). Magnitudes are absolute and rounded to 0.1 W.
enum BatteryPowerFlow: Equatable {
    case charging(Double)
    case discharging(Double)
    /// Less than `idleThreshold` either way: the battery is neither charging nor discharging.
    case idle
    /// Battery presence or power is unreadable.
    case unknown
    /// No battery is installed.
    case absent

    static let idleThreshold = 0.1
}

/// The energy flow shown in the hero: adapter → system, and battery ↔ system.
struct PowerFlowPresentation: Equatable {
    /// SMC `PSTR`, rounded to 0.1 W; nil when unreadable.
    let systemWatts: Double?
    let adapter: PowerAdapterInput
    let battery: BatteryPowerFlow

    init(_ power: PowerReadings?) {
        systemWatts = PowerFormat.watts(power?.systemWatts)
        let input = PowerFormat.watts(power?.adapterInputWatts)
        if let reading = power?.battery {
            // PDTR and the IORegistry connection flag are sampled separately; a positive input
            // reading wins over a stale "not connected" while the adapter is being plugged in.
            if let input, input >= BatteryPowerFlow.idleThreshold {
                adapter = .watts(input)
            } else if reading.externalConnected == false {
                adapter = .notConnected
            } else if let input {
                adapter = .watts(input)
            } else {
                adapter = .unknown
            }
            if let watts = reading.watts, watts.isFinite {
                if abs(watts) < BatteryPowerFlow.idleThreshold {
                    battery = .idle
                } else {
                    let magnitude = (abs(watts) * 10).rounded() / 10
                    battery = watts > 0 ? .charging(magnitude) : .discharging(magnitude)
                }
            } else {
                battery = .unknown
            }
        } else {
            if let input {
                adapter = .watts(input)
            } else if power?.batteryPresence == .absent {
                adapter = .notApplicable
            } else {
                adapter = .unknown
            }
            battery = power?.batteryPresence == .absent ? .absent : .unknown
        }
    }
}
/// Summary of valid power samples over a time window. Gaps beyond `maxGap` do not contribute.
struct PowerWindowStats: Equatable {
    let averageWatts: Double?
    let peakWatts: Double?
    let energyWattHours: Double?

    init(points: [(date: Date, watts: Double?)], maxGap: TimeInterval = 10) {
        self.init(points: points[...], maxGap: maxGap)
    }

    init<Points: Collection>(points: Points, maxGap: TimeInterval = 10)
    where Points.Element == (date: Date, watts: Double?) {
        var previousDate: Date?
        var isOrdered = true
        for point in points {
            guard point.date.timeIntervalSinceReferenceDate.isFinite else { continue }
            if let previousDate, point.date < previousDate {
                isOrdered = false
                break
            }
            previousDate = point.date
        }
        if isOrdered {
            self.init(orderedPoints: points, maxGap: maxGap)
        } else {
            let sorted = points.sorted {
                let left = $0.date.timeIntervalSinceReferenceDate
                let right = $1.date.timeIntervalSinceReferenceDate
                guard left.isFinite else { return false }
                guard right.isFinite else { return true }
                return left < right
            }
            self.init(orderedPoints: sorted, maxGap: maxGap)
        }
    }

    private init<Points: Sequence>(orderedPoints: Points, maxGap: TimeInterval)
    where Points.Element == (date: Date, watts: Double?) {
        var previous: (date: Date, watts: Double)?
        var peak: Double?
        var sampleCount = 0
        var sampleMean = 0.0
        var energyWattSeconds = 0.0
        var sampledSeconds = 0.0
        for point in orderedPoints {
            guard
                point.date.timeIntervalSinceReferenceDate.isFinite,
                let watts = point.watts, watts.isFinite, watts >= 0
            else {
                previous = nil
                continue
            }
            sampleCount += 1
            sampleMean += (watts - sampleMean) / Double(sampleCount)
            peak = max(peak ?? watts, watts)
            if let previous {
                let interval = point.date.timeIntervalSince(previous.date)
                if interval.isFinite, interval > 0, interval <= maxGap {
                    energyWattSeconds += (previous.watts / 2 + watts / 2) * interval
                    sampledSeconds += interval
                }
            }
            previous = (date: point.date, watts: watts)
        }

        guard let peak else {
            averageWatts = nil
            peakWatts = nil
            energyWattHours = nil
            return
        }
        let roundedPeak = (peak * 10).rounded() / 10
        peakWatts = roundedPeak.isFinite ? roundedPeak : nil

        if sampledSeconds == 0 {
            let roundedAverage = (sampleMean * 10).rounded() / 10
            averageWatts = roundedAverage.isFinite ? roundedAverage : nil
            energyWattHours = nil
            return
        }
        guard sampledSeconds.isFinite, energyWattSeconds.isFinite else {
            averageWatts = nil
            energyWattHours = nil
            return
        }
        let roundedAverage = (energyWattSeconds / sampledSeconds * 10).rounded() / 10
        averageWatts = roundedAverage.isFinite ? roundedAverage : nil
        let roundedEnergy = (energyWattSeconds / 3600 * 100).rounded() / 100
        energyWattHours = roundedEnergy.isFinite ? roundedEnergy : nil
    }
}

enum PowerSourceNote: Equatable {
    case noBattery, batteryUnreadable, batteryNotSampled

    var text: String {
        switch self {
        case .noBattery:
            String(localized: "此 Mac 没有内置电池，由电源直接供电。")
        case .batteryUnreadable:
            String(localized: "暂时读不到电池信息，先只显示整机功耗。")
        case .batteryNotSampled:
            String(localized: "正在读取电池信息…")
        }
    }
}

/// The hero card: battery level and state (nil without a battery) plus the energy flow.
struct PowerHeroPresentation: Equatable {
    /// Nil when no battery is reported; the hero then leads with system power instead.
    let battery: BatteryPresentation?
    /// One sentence about charging and time left; nil without a battery.
    let statusSentence: String?
    let flow: PowerFlowPresentation
    let sourceNote: PowerSourceNote?
    let pauseHint: String?

    init(_ snapshot: HardwareSnapshot?) {
        let reading = snapshot?.power.battery
        battery = reading.map { BatteryPresentation($0) }
        statusSentence = battery.map {
            Self.statusSentence(
                $0.chargeStatus, remainingMinutes: reading?.timeRemainingMinutes,
                externalConnected: reading?.externalConnected)
        }
        flow = PowerFlowPresentation(snapshot?.power)
        if battery == nil, let snapshot {
            switch snapshot.power.batteryPresence {
            case .absent:
                sourceNote = .noBattery
            case .unreadable, .present:
                sourceNote = .batteryUnreadable
            case .unsampled:
                sourceNote = .batteryNotSampled
            }
        } else {
            sourceNote = nil
        }
        pauseHint = battery?.chargeStatus == .pluggedInNotCharging
            ? String(localized: "macOS 会因「优化电池充电」或电池温度暂缓，稍后自动恢复。")
            : nil
    }

    /// `externalConnected` only qualifies the "full" sentence; it never decides the status.
    static func statusSentence(
        _ status: ChargeStatus, remainingMinutes: Int?, externalConnected: Bool? = nil
    ) -> String {
        let time = PowerFormat.remainingTime(remainingMinutes)
        switch status {
        case .charging:
            if let time { return String(localized: "约 \(time) 后充满") }
            return String(localized: "正在充电，系统暂未估算充满时间")
        case .onBattery:
            if let time { return String(localized: "预计还可使用 \(time)") }
            return String(localized: "正在使用电池，系统暂未估算剩余时间")
        case .full:
            return externalConnected == true
                ? String(localized: "已充满，由外接电源供电")
                : String(localized: "已充满")
        case .pluggedInNotCharging:
            return String(localized: "已接通电源，充电已暂停")
        case .pluggedInDischarging:
            if let time {
                return String(localized: "电源功率不足，电池正在补充供电，预计还可使用 \(time)")
            }
            return String(localized: "电源功率不足，电池正在补充供电")
        case .unknown:
            // The direction is unreadable, so the estimate is shown without saying what it means.
            if let time { return String(localized: "充电状态暂不可读，系统估算剩余时间 \(time)") }
            return String(localized: "充电状态暂不可读")
        }
    }
}

/// Capacity retention bands; they drive colour and the header capsule only.
enum BatteryHealthLevel: Equatable {
    case good
    /// Below 80 %.
    case reduced
    /// Below 60 %.
    case low
    case unknown

    init(healthPercent: Double?) {
        guard let healthPercent, healthPercent.isFinite else {
            self = .unknown
            return
        }
        if healthPercent < 60 {
            self = .low
        } else if healthPercent < 80 {
            self = .reduced
        } else {
            self = .good
        }
    }
}

/// The battery health card. Shown only when a battery is reported.
struct BatteryHealthPresentation: Equatable {
    /// Full-charge ÷ design capacity × 100; may exceed 100 on a new battery.
    let healthPercent: Double?
    /// The whole percent the card shows, rounded once from the raw ratio (94.51 → 95) rather than
    /// from the 0.1-rounded band value, which would round 94.5 down to 94.
    let displayedHealthPercent: Double?
    let level: BatteryHealthLevel
    /// Full-charge ÷ design capacity clamped to 0…1 for the capacity bar; nil when unknown.
    let capacityFraction: Double?
    let fullChargeCapacitymAh: Double?
    let designCapacitymAh: Double?
    let cycleCount: Int?
    /// The fuel-gauge sensor ("gas gauge battery") in °C, rounded to 0.01 so that a later
    /// Fahrenheit conversion still rounds correctly to 0.1; nil when unreadable.
    let temperatureCelsius: Double?

    // Values are rounded near display precision so the card redraws only on visible change.
    init(battery: BatteryReadings?, sensors: [TemperatureSensor]) {
        let rawHealth = battery?.healthPercent.flatMap { $0.isFinite && $0 > 0 ? $0 : nil }
        let health = rawHealth.map { ($0 * 10).rounded() / 10 }
        displayedHealthPercent = rawHealth.map { $0.rounded() }
        healthPercent = health
        level = BatteryHealthLevel(healthPercent: health)
        capacityFraction = health.map { min(1, $0 / 100) }
        fullChargeCapacitymAh = battery?.fullChargeCapacitymAh.flatMap {
            $0.isFinite ? $0.rounded() : nil
        }
        designCapacitymAh = battery?.designCapacitymAh.flatMap { $0.isFinite ? $0.rounded() : nil }
        cycleCount = battery?.cycleCount
        temperatureCelsius = sensors.first { $0.source == "gas gauge battery" }
            .flatMap { $0.celsius.isFinite ? ($0.celsius * 100).rounded() / 100 : nil }
    }

    /// False when every value would show "—".
    var hasAnyReading: Bool {
        healthPercent != nil || fullChargeCapacitymAh != nil || designCapacitymAh != nil
            || cycleCount != nil || temperatureCelsius != nil
    }
}

/// Adapter rating and live battery voltage/current for the electrical card.
struct PowerElectricalPresentation: Equatable {
    /// The adapter's rated specification (IORegistry `AdapterDetails`), not a live reading.
    let adapterRatedWatts: Double?
    let adapterVoltage: Double?
    let adapterCurrent: Double?
    /// Live battery voltage (V) and current (A, positive while charging).
    let batteryVoltage: Double?
    let batteryAmperage: Double?

    /// Each value is rounded to the digits the card shows (W 0, adapter V 1, A and battery V 2),
    /// so sub-display jitter does not redraw the card.
    init(_ power: PowerReadings?) {
        func rounded(_ value: Double?, _ digits: Int) -> Double? {
            guard let value, value.isFinite else { return nil }
            let scale = pow(10, Double(digits))
            return (value * scale).rounded() / scale
        }
        adapterRatedWatts = rounded(power?.adapter?.ratedWatts, 0)
        adapterVoltage = rounded(power?.adapter?.voltage, 1)
        adapterCurrent = rounded(power?.adapter?.current, 2)
        batteryVoltage = rounded(power?.battery?.voltage, 2)
        batteryAmperage = rounded(power?.battery?.amperage, 2)
    }

    var hasAdapterDetails: Bool {
        adapterRatedWatts != nil || adapterVoltage != nil || adapterCurrent != nil
    }

    var hasBatteryDetails: Bool { batteryVoltage != nil || batteryAmperage != nil }
}

/// What the page shell needs to choose its layout.
struct PowerPageLayoutState: Equatable {
    /// No snapshot yet: the page shows a single loading card.
    let isLoading: Bool
    let hasBattery: Bool
    let hasElectricalDetails: Bool

    init(_ snapshot: HardwareSnapshot?) {
        isLoading = snapshot == nil
        hasBattery = snapshot?.power.battery != nil
        let electrical = PowerElectricalPresentation(snapshot?.power)
        hasElectricalDetails = electrical.hasAdapterDetails || electrical.hasBatteryDetails
    }
}
