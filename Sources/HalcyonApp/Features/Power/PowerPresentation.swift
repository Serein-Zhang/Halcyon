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

    /// "52 分钟", "4 小时", "4 小时 12 分钟"; nil when the system gave no estimate.
    static func remainingTime(_ minutes: Int?) -> String? {
        guard let minutes, minutes >= 0 else { return nil }
        if minutes < 60 { return String(localized: "\(minutes) 分钟") }
        let hours = minutes / 60
        let remainder = minutes % 60
        return remainder == 0
            ? String(localized: "\(hours) 小时")
            : String(localized: "\(hours) 小时 \(remainder) 分钟")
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
    /// A battery is installed but its power is unreadable.
    case unknown
    /// No battery is installed (or none is reported).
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
            adapter = input.map { .watts($0) } ?? .notApplicable
            battery = .absent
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

    init(_ snapshot: HardwareSnapshot?) {
        let reading = snapshot?.power.battery
        battery = reading.map { BatteryPresentation($0) }
        statusSentence = battery.map {
            Self.statusSentence(
                $0.chargeStatus, remainingMinutes: reading?.timeRemainingMinutes,
                externalConnected: reading?.externalConnected)
        }
        flow = PowerFlowPresentation(snapshot?.power)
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
            return String(localized: "已接通电源，暂未充电")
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
        let health = battery?.healthPercent.flatMap {
            $0.isFinite && $0 > 0 ? ($0 * 10).rounded() / 10 : nil
        }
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
