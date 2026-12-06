import HalcyonCore
import HalcyonUI
import HalcyonPlatform
import SwiftUI

/// Presentation-only interpretation. Charging direction never overrides a low-level warning.
struct BatteryPresentation: Equatable {
    let percent: Double?
    let severity: BatteryLevelSeverity
    let chargeStatus: ChargeStatus

    init(_ battery: BatteryReadings?) {
        percent = Self.validPercent(battery?.chargePercent)
        severity = BatteryLevelSeverity(
            percent: percent,
            atCriticalLevel: battery?.atCriticalLevel)
        chargeStatus = ChargeStatus(battery)
    }

    var fraction: Double? { percent.map { $0 / 100 } }

    static func validPercent(_ value: Double?) -> Double? {
        guard let value, value.isFinite, (0...100).contains(value) else { return nil }
        return value
    }
}

enum BatteryLevelSeverity: Equatable {
    case critical, attention, normal, unknown

    init(percent: Double?, atCriticalLevel: Bool? = nil) {
        if atCriticalLevel == true {
            self = .critical
            return
        }
        guard let percent = BatteryPresentation.validPercent(percent) else {
            self = .unknown
            return
        }
        switch percent {
        case ...10: self = .critical
        case ...20: self = .attention
        default: self = .normal
        }
    }

    var warningTitle: String? {
        switch self {
        case .critical: String(localized: "电量危急")
        case .attention: String(localized: "电量偏低")
        case .normal, .unknown: nil
        }
    }

    var readoutColor: Color {
        switch self {
        case .critical: DesignTokens.Colors.statusCritical
        case .attention: DesignTokens.Colors.statusAttention
        case .normal: DesignTokens.Colors.textPrimary
        case .unknown: DesignTokens.Colors.textTertiary
        }
    }
}

enum ChargeStatus: Equatable {
    case charging, full, pluggedInNotCharging, pluggedInDischarging, onBattery, unknown

    init(_ battery: BatteryReadings?) {
        if battery?.isCharging == true {
            self = .charging
        } else if battery?.externalConnected == true,
            let watts = battery?.watts, watts.isFinite, watts < -0.5
        {
            self = .pluggedInDischarging
        } else if battery?.fullyCharged == true {
            self = .full
        } else if battery?.externalConnected == true, battery?.isCharging == false {
            self = .pluggedInNotCharging
        } else if battery?.externalConnected == false {
            self = .onBattery
        } else {
            self = .unknown
        }
    }

    var badgeTitle: String {
        switch self {
        case .charging: String(localized: "正在充电")
        case .full: String(localized: "已充满")
        case .pluggedInNotCharging: String(localized: "充电已暂停")
        case .pluggedInDischarging: String(localized: "电池辅助供电")
        case .onBattery: String(localized: "使用电池")
        case .unknown: String(localized: "状态未知")
        }
    }

    var title: String {
        switch self {
        case .charging: String(localized: "正在充电")
        case .full: String(localized: "已充满")
        case .pluggedInNotCharging: String(localized: "已接通电源，未充电")
        case .pluggedInDischarging: String(localized: "电池辅助供电")
        case .onBattery: String(localized: "使用电池")
        case .unknown: DisplayFormat.unavailable
        }
    }

    var remainingTimeTitle: String {
        switch self {
        case .charging: String(localized: "充满还需")
        case .pluggedInDischarging, .onBattery: String(localized: "可用时间")
        case .full, .pluggedInNotCharging, .unknown: String(localized: "剩余时间")
        }
    }

    var color: Color {
        switch self {
        case .charging: DesignTokens.Colors.statusNormal
        case .unknown: DesignTokens.Colors.textTertiary
        case .full, .pluggedInNotCharging, .pluggedInDischarging, .onBattery:
            DesignTokens.Colors.textPrimary
        }
    }
}
