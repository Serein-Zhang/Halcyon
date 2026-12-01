import HalcyonCore
import HalcyonPlatform
import HalcyonUI
import SwiftUI

/// Readings and their trends always select the same power metric.
struct OverviewPowerMetric {
    let value: String
    let numericValue: Double?
    let title: String
    let unit: String
    let caption: String
    let points: [SeriesPoint]
    let chargeFraction: Double?
    let levelSeverity: BatteryLevelSeverity
    let chargeStatus: ChargeStatus

    /// Watts share the whole-machine power tile's range, so a 1 W wobble never fills the height.
    var chartScale: LiveChartScale {
        chargeFraction != nil ? .percentage : .automatic(minimumSpan: 2, floor: 0)
    }

    var readoutColor: Color {
        chargeFraction != nil
            ? levelSeverity.readoutColor
            : numericValue == nil
                ? DesignTokens.Colors.textTertiary : DesignTokens.Colors.textPrimary
    }

    init(power: PowerReadings?, samples: [TelemetrySample], maximumGap: TimeInterval) {
        let battery = power?.battery
        let presentation = BatteryPresentation(battery)
        let fraction = presentation.fraction
        chargeFraction = fraction
        levelSeverity = presentation.severity
        chargeStatus = presentation.chargeStatus
        if let fraction {
            title = String(localized: "电池电量")
            numericValue = fraction * 100
            value = DisplayFormat.percentValue(fraction)
            unit = "%"
            caption = String(localized: "整机功耗 \(DisplayFormat.watts(power?.systemWatts))")
            points = TelemetryHistory.series(samples, maximumGap: maximumGap) {
                BatteryPresentation.validPercent($0.batteryPercent)
            }
        } else {
            title = String(localized: "整机功耗")
            numericValue = power?.systemWatts.flatMap { $0.isFinite && $0 >= 0 ? $0 : nil }
            value = DisplayFormat.wattsValue(numericValue)
            unit = "W"
            let context =
                battery == nil
                ? String(localized: "适配器输入 \(DisplayFormat.watts(power?.adapterInputWatts))")
                : String(localized: "电池电量") + " " + DisplayFormat.unavailable
            caption = String(localized: "整机功耗") + " · " + context
            points = TelemetryHistory.series(samples, maximumGap: maximumGap) {
                $0.systemWatts.flatMap { $0.isFinite && $0 >= 0 ? $0 : nil }
            }
        }
    }
}
