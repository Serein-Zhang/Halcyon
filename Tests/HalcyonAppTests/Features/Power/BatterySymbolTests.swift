import Testing

@testable import HalcyonApp

@Test func batterySymbolUsesQuarterChargeBands() {
    let cases: [(Double, String)] = [
        (0, "battery.0percent"),
        (12.49, "battery.0percent"),
        (12.5, "battery.25percent"),
        (37.49, "battery.25percent"),
        (37.5, "battery.50percent"),
        (62.49, "battery.50percent"),
        (62.5, "battery.75percent"),
        (87.49, "battery.75percent"),
        (87.5, "battery.100percent"),
        (100, "battery.100percent"),
    ]

    for (percent, expectedName) in cases {
        #expect(
            BatterySymbolChoice.select(percent: percent, chargeStatus: .onBattery).name
                == expectedName)
    }
}

@Test func batterySymbolShowsChargingWithoutChangingItsLevel() {
    for (percent, expectedName) in [
        (0.0, "battery.0percent"),
        (25.0, "battery.25percent"),
        (50.0, "battery.50percent"),
        (75.0, "battery.75percent"),
        (100.0, "battery.100percent"),
    ] {
        let charging = BatterySymbolChoice.select(percent: percent, chargeStatus: .charging)
        #expect(charging.name == expectedName)
        #expect(charging.isCharging)

        let onBattery = BatterySymbolChoice.select(percent: percent, chargeStatus: .onBattery)
        #expect(onBattery.name == expectedName)
        #expect(!onBattery.isCharging)
    }
}

@Test func batterySymbolKeepsZeroLevelFallbackForUnknownPercent() {
    let unknownPercents: [Double?] = [nil, .nan, .infinity, -.infinity, -1, 101]

    for percent in unknownPercents {
        let unknown = BatterySymbolChoice.select(percent: percent, chargeStatus: .unknown)
        #expect(unknown.name == "battery.0percent")
        #expect(!unknown.isCharging)

        let charging = BatterySymbolChoice.select(percent: percent, chargeStatus: .charging)
        #expect(charging.name == "battery.0percent")
        #expect(charging.isCharging)
    }
}
