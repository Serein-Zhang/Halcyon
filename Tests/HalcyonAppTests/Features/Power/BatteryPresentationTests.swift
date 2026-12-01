import Foundation
import HalcyonUI
import HalcyonPlatform
import Testing

@testable import HalcyonApp

@Test func batteryLevelSeverityUsesInclusiveBoundaries() {
    let cases: [(Double, BatteryLevelSeverity)] = [
        (0, .critical), (8, .critical), (10, .critical),
        (10.01, .attention), (20, .attention), (20.01, .normal), (100, .normal),
    ]
    for (percent, severity) in cases {
        #expect(BatteryLevelSeverity(percent: percent) == severity)
    }
    #expect(BatteryLevelSeverity.normal.warningTitle == nil)
    #expect(BatteryLevelSeverity.normal.readoutColor == DesignTokens.Colors.textPrimary)
    #expect(BatteryLevelSeverity.critical.warningTitle != nil)
    #expect(BatteryLevelSeverity.attention.warningTitle != nil)
}

@Test func fullBatteryKeepsOneHundredPercentAndNeutralReadout() throws {
    var battery = try #require(BatteryReadings.parse(["CurrentCapacity": 100, "MaxCapacity": 100]))
    battery.fullyCharged = true
    battery.isCharging = false
    battery.externalConnected = true
    let presentation = BatteryPresentation(battery)
    #expect(presentation.percent == 100)
    #expect(presentation.fraction == 1)
    #expect(presentation.severity == .normal)
    #expect(presentation.chargeStatus == .full)
    #expect(presentation.chargeStatus.color == DesignTokens.Colors.textPrimary)
    #expect(presentation.severity.readoutColor == DesignTokens.Colors.textPrimary)
}

@Test func lowBatteryAndChargingStayIndependent() throws {
    var battery = try #require(BatteryReadings.parse(["CurrentCapacity": 8, "MaxCapacity": 100]))
    battery.externalConnected = false
    battery.isCharging = false
    let discharging = BatteryPresentation(battery)
    #expect(discharging.severity == .critical)
    #expect(discharging.chargeStatus == .onBattery)
    #expect(discharging.severity.readoutColor == DesignTokens.Colors.statusCritical)
    #expect(discharging.chargeStatus.color == DesignTokens.Colors.textPrimary)

    battery.externalConnected = true
    battery.isCharging = true
    let chargingLow = BatteryPresentation(battery)
    #expect(chargingLow.percent == 8)
    #expect(chargingLow.severity == .critical)
    #expect(chargingLow.severity.warningTitle != nil)
    #expect(chargingLow.severity.readoutColor == DesignTokens.Colors.statusCritical)
    #expect(chargingLow.chargeStatus == .charging)
    #expect(chargingLow.chargeStatus.color == DesignTokens.Colors.statusNormal)

    battery.chargePercent = 50
    let charging = BatteryPresentation(battery)
    #expect(charging.severity == .normal)
    #expect(charging.severity.warningTitle == nil)
    #expect(charging.severity.readoutColor == DesignTokens.Colors.textPrimary)
    #expect(charging.chargeStatus == .charging)
}

@Test func invalidBatteryLevelsRemainUnknownEvenWhenCharging() throws {
    var battery = try #require(BatteryReadings.parse(["CurrentCapacity": 50, "MaxCapacity": 100]))
    battery.isCharging = true
    let invalid: [Double?] = [nil, .nan, .infinity, -.infinity, -1, 101]
    for percent in invalid {
        battery.chargePercent = percent
        let presentation = BatteryPresentation(battery)
        #expect(presentation.percent == nil)
        #expect(presentation.fraction == nil)
        #expect(presentation.severity == .unknown)
        #expect(presentation.severity.warningTitle == nil)
        #expect(presentation.severity.readoutColor == DesignTokens.Colors.textTertiary)
        #expect(presentation.chargeStatus == .charging)
    }
    let missing = BatteryPresentation(nil)
    #expect(missing.percent == nil)
    #expect(missing.fraction == nil)
    #expect(missing.severity == .unknown)
    #expect(missing.chargeStatus == .unknown)
    #expect(missing.chargeStatus.color == DesignTokens.Colors.textTertiary)
}

@Test func incompleteChargingFlagsDoNotInventAPowerSource() throws {
    var battery = try #require(BatteryReadings.parse(["CurrentCapacity": 50, "MaxCapacity": 100]))
    #expect(ChargeStatus(battery) == .unknown)
    battery.isCharging = false
    #expect(ChargeStatus(battery) == .unknown)
    battery.externalConnected = true
    #expect(ChargeStatus(battery) == .pluggedInNotCharging)
    #expect(ChargeStatus(battery).color == DesignTokens.Colors.textPrimary)
    battery.externalConnected = false
    #expect(ChargeStatus(battery) == .onBattery)
}

@Test func remainingTimeLabelFollowsChargeStatus() {
    #expect(ChargeStatus.charging.remainingTimeTitle == String(localized: "充满还需"))
    #expect(ChargeStatus.onBattery.remainingTimeTitle == String(localized: "可用时间"))
    for status in [ChargeStatus.full, .pluggedInNotCharging, .unknown] {
        #expect(status.remainingTimeTitle == String(localized: "剩余时间"))
    }
}
