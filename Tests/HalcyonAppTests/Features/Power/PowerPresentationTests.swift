import Foundation
import HalcyonCore
import Testing

@testable import HalcyonApp
@testable import HalcyonPlatform

private func makeBattery(
    externalConnected: Bool? = nil,
    isCharging: Bool? = nil,
    watts: Double? = nil,
    healthPercent: Double? = nil,
    voltage: Double? = nil,
    timeRemainingMinutes: Int? = nil
) throws -> BatteryReadings {
    var battery = try #require(BatteryReadings.parse([:]))
    battery.externalConnected = externalConnected
    battery.isCharging = isCharging
    battery.watts = watts
    battery.healthPercent = healthPercent
    battery.voltage = voltage
    battery.timeRemainingMinutes = timeRemainingMinutes
    return battery
}

private func makeSnapshot(power: PowerReadings) -> HardwareSnapshot {
    HardwareSnapshot(
        model: "Test Mac", pressure: .unknown, temperature: nil,
        fans: .unavailable, power: power
    )
}

@Test func adapterInputDistinguishesDisconnectedUnknownAndNotApplicable() throws {
    let disconnected = try makeBattery(externalConnected: false)
    #expect(
        PowerFlowPresentation(
            PowerReadings(adapterInputWatts: 0, battery: disconnected, batteryPresence: .present)
        ).adapter == .notConnected
    )
    // A positive input reading wins over a stale "not connected" flag.
    #expect(
        PowerFlowPresentation(
            PowerReadings(adapterInputWatts: 30.04, battery: disconnected, batteryPresence: .present)
        ).adapter == .watts(30.0)
    )

    for externalConnected in [true, nil] {
        for input in [Double?.none, .some(.nan), .some(-1)] {
            let battery = try makeBattery(externalConnected: externalConnected)
            #expect(
                PowerFlowPresentation(
                    PowerReadings(
                        adapterInputWatts: input, battery: battery, batteryPresence: .present
                    )
                ).adapter == .unknown
            )
        }
    }

    #expect(
        PowerFlowPresentation(PowerReadings(batteryPresence: .absent)).adapter == .notApplicable
    )
    for presence in [BatteryPresence.present, .unreadable, .unsampled] {
        #expect(
            PowerFlowPresentation(PowerReadings(batteryPresence: presence)).adapter == .unknown
        )
    }
    #expect(
        PowerFlowPresentation(
            PowerReadings(adapterInputWatts: 22.44, batteryPresence: .absent)
        ).adapter == .watts(22.4)
    )
}

@Test func batteryFlowUsesDirectionThresholdAndRoundedMagnitude() throws {
    for watts in [0.04, -0.04] {
        let battery = try makeBattery(watts: watts)
        #expect(
            PowerFlowPresentation(PowerReadings(battery: battery, batteryPresence: .present))
                .battery == .idle
        )
    }

    let discharging = try makeBattery(watts: -14.03)
    #expect(
        PowerFlowPresentation(
            PowerReadings(battery: discharging, batteryPresence: .present)
        ).battery == .discharging(14.0)
    )

    let charging = try makeBattery(watts: 28.26)
    #expect(
        PowerFlowPresentation(
            PowerReadings(battery: charging, batteryPresence: .present)
        ).battery == .charging(28.3)
    )

    for watts in [Double?.none, .some(.nan)] {
        let battery = try makeBattery(watts: watts)
        #expect(
            PowerFlowPresentation(PowerReadings(battery: battery, batteryPresence: .present))
                .battery == .unknown
        )
    }

    #expect(
        PowerFlowPresentation(PowerReadings(batteryPresence: .absent)).battery == .absent
    )
    for presence in [BatteryPresence.present, .unreadable, .unsampled] {
        #expect(
            PowerFlowPresentation(PowerReadings(batteryPresence: presence)).battery == .unknown
        )
    }
    #expect(PowerFlowPresentation(nil).battery == .unknown)
}

@Test func systemPowerRejectsInvalidValuesAndRoundsDisplayPrecision() {
    for watts in [Double.nan, -1] {
        #expect(
            PowerFlowPresentation(
                PowerReadings(systemWatts: watts, batteryPresence: .unsampled)
            ).systemWatts == nil
        )
    }
    #expect(
        PowerFlowPresentation(
            PowerReadings(systemWatts: 36.44, batteryPresence: .unsampled)
        ).systemWatts == 36.4
    )
}

@Test func batteryHealthBandsClampCapacityAndKeepUnknownValuesUnknown() throws {
    let newBattery = try makeBattery(healthPercent: 105)
    let newHealth = BatteryHealthPresentation(battery: newBattery, sensors: [])
    #expect(newHealth.healthPercent == 105)
    #expect(newHealth.capacityFraction == 1)
    #expect(newHealth.level == .good)

    let reducedBattery = try makeBattery(healthPercent: 79.9)
    #expect(BatteryHealthPresentation(battery: reducedBattery, sensors: []).level == .reduced)

    let lowBattery = try makeBattery(healthPercent: 59.9)
    #expect(BatteryHealthPresentation(battery: lowBattery, sensors: []).level == .low)

    for healthPercent in [Double?.none, .some(0)] {
        let battery = try makeBattery(healthPercent: healthPercent)
        let health = BatteryHealthPresentation(battery: battery, sensors: [])
        #expect(health.level == .unknown)
        #expect(health.capacityFraction == nil)
    }

    // 5,906 / 6,249 mAh is 94.51 %: the card shows 95, not 94 from rounding 94.5 a second time.
    let realBattery = try makeBattery(healthPercent: 5_906.0 / 6_249 * 100)
    #expect(BatteryHealthPresentation(battery: realBattery, sensors: []).displayedHealthPercent == 95)
}

@Test func batteryHealthUsesOnlyFuelGaugeTemperatureAndReportsEmptyState() throws {
    let unrelatedSensor = TemperatureSensor(
        id: "sensor:other", name: "Battery", source: "battery temperature",
        group: .battery, celsius: 91
    )
    let withoutFuelGauge = BatteryHealthPresentation(
        battery: try makeBattery(), sensors: [unrelatedSensor]
    )
    #expect(withoutFuelGauge.temperatureCelsius == nil)
    #expect(withoutFuelGauge.hasAnyReading == false)

    let fuelGaugeSensor = TemperatureSensor(
        id: "sensor:gauge", name: "Gauge", source: "gas gauge battery",
        group: .other, celsius: 32.264
    )
    let withFuelGauge = BatteryHealthPresentation(
        battery: try makeBattery(), sensors: [unrelatedSensor, fuelGaugeSensor]
    )
    #expect(withFuelGauge.temperatureCelsius == 32.26)
    #expect(withFuelGauge.hasAnyReading)
}

@Test func heroStatusSentencesReflectEstimateAvailability() throws {
    let chargingTime = try #require(PowerFormat.remainingTime(42))
    let compoundTime = try #require(PowerFormat.remainingTime(95))
    #expect(compoundTime.contains("\u{00A0}"))
    #expect(!compoundTime.contains(" "))
    let chargingWithTime = PowerHeroPresentation.statusSentence(.charging, remainingMinutes: 42)
    let chargingWithoutTime = PowerHeroPresentation.statusSentence(.charging, remainingMinutes: nil)
    #expect(chargingWithTime.contains(chargingTime))
    #expect(chargingWithTime != chargingWithoutTime)

    let batteryTime = try #require(PowerFormat.remainingTime(75))
    let onBatteryWithTime = PowerHeroPresentation.statusSentence(.onBattery, remainingMinutes: 75)
    let onBatteryWithoutTime = PowerHeroPresentation.statusSentence(.onBattery, remainingMinutes: nil)
    #expect(onBatteryWithTime.contains(batteryTime))
    #expect(onBatteryWithTime != onBatteryWithoutTime)

    #expect(
        PowerHeroPresentation.statusSentence(.unknown, remainingMinutes: nil)
            == String(localized: "充电状态暂不可读")
    )
    // An unreadable direction keeps a readable estimate instead of dropping it.
    let unknownTime = try #require(PowerFormat.remainingTime(42))
    #expect(PowerHeroPresentation.statusSentence(.unknown, remainingMinutes: 42).contains(unknownTime))
    // "Full" only mentions external power when the battery confirms it.
    #expect(
        PowerHeroPresentation.statusSentence(.full, remainingMinutes: nil, externalConnected: nil)
            != PowerHeroPresentation.statusSentence(
                .full, remainingMinutes: nil, externalConnected: true))
}

@Test func heroExplainsBatteryAssistanceWhilePluggedIn() throws {
    let battery = try makeBattery(
        externalConnected: true, isCharging: false, watts: -3, timeRemainingMinutes: 75)
    let presentation = PowerHeroPresentation(
        makeSnapshot(power: PowerReadings(battery: battery, batteryPresence: .present)))
    let time = try #require(PowerFormat.remainingTime(75))
    #expect(presentation.battery?.chargeStatus == .pluggedInDischarging)
    #expect(
        presentation.statusSentence
            == String(localized: "电源功率不足，电池正在补充供电，预计还可使用 \(time)"))
    #expect(presentation.pauseHint == nil)
    #expect(
        PowerHeroPresentation.statusSentence(.pluggedInDischarging, remainingMinutes: nil)
            == String(localized: "电源功率不足，电池正在补充供电"))
}
@Test func pausedChargingExplainsWhyAndUsesUpdatedStatusSentence() throws {
    let battery = try makeBattery(externalConnected: true, isCharging: false)
    let presentation = PowerHeroPresentation(
        makeSnapshot(power: PowerReadings(battery: battery, batteryPresence: .present))
    )
    #expect(presentation.statusSentence == String(localized: "已接通电源，充电已暂停"))
    #expect(
        presentation.pauseHint
            == String(localized: "macOS 会因「优化电池充电」或电池温度暂缓，稍后自动恢复。")
    )
    #expect(
        PowerHeroPresentation.statusSentence(.pluggedInNotCharging, remainingMinutes: nil)
            == String(localized: "已接通电源，充电已暂停")
    )
}

@Test func heroSourceNoteReflectsBatteryPresence() {
    let cases: [(BatteryPresence, PowerSourceNote, String)] = [
        (.absent, .noBattery, String(localized: "此 Mac 没有内置电池，由电源直接供电。")),
        (.unreadable, .batteryUnreadable, String(localized: "暂时读不到电池信息，先只显示整机功耗。")),
        (.present, .batteryUnreadable, String(localized: "暂时读不到电池信息，先只显示整机功耗。")),
        (.unsampled, .batteryNotSampled, String(localized: "正在读取电池信息…")),
    ]
    for (presence, expected, text) in cases {
        let presentation = PowerHeroPresentation(
            makeSnapshot(power: PowerReadings(batteryPresence: presence))
        )
        #expect(presentation.sourceNote == expected)
        #expect(presentation.sourceNote?.text == text)
    }

    #expect(PowerHeroPresentation(nil).sourceNote == nil)
}

@Test func powerWindowStatsUseTimeWeightedAveragesAndTrapezoidalEnergy() {
    let start = Date(timeIntervalSince1970: 0)
    let stats = PowerWindowStats(points: [
        (date: start, watts: 0),
        (date: start.addingTimeInterval(10), watts: 10),
        (date: start.addingTimeInterval(30), watts: 10),
    ], maxGap: 20)
    // 50 + 200 = 250 W·s; 250 / 30 = 8.3 W; peak = 10 W; 250 / 3600 = 0.07 Wh.
    #expect(stats.averageWatts == 8.3)
    #expect(stats.peakWatts == 10.0)
    #expect(stats.energyWattHours == 0.07)
}

@Test func powerWindowStatsExcludeLongGapsFromAverageAndEnergy() {
    let start = Date(timeIntervalSince1970: 0)
    let stats = PowerWindowStats(points: [
        (date: start, watts: 2),
        (date: start.addingTimeInterval(5), watts: 6),
        (date: start.addingTimeInterval(30), watts: 100),
        (date: start.addingTimeInterval(35), watts: 10),
    ], maxGap: 10)
    // 20 + 275 = 295 W·s; 295 / 10 = 29.5 W; peak = 100 W; 295 / 3600 = 0.08 Wh.
    #expect(stats.averageWatts == 29.5)
    #expect(stats.peakWatts == 100.0)
    #expect(stats.energyWattHours == 0.08)

    let defaultGap = PowerWindowStats(points: [
        (date: start, watts: 0),
        (date: start.addingTimeInterval(10), watts: 10),
        (date: start.addingTimeInterval(30), watts: 10),
    ])
    // Only 50 W·s over 10 s is usable: 5 W; peak = 10 W; 50 / 3600 = 0.01 Wh.
    #expect(defaultGap.averageWatts == 5.0)
    #expect(defaultGap.peakWatts == 10.0)
    #expect(defaultGap.energyWattHours == 0.01)
}

@Test func powerWindowStatsBreakAtMissingReadings() {
    let start = Date(timeIntervalSince1970: 0)
    let stats = PowerWindowStats(points: [
        (date: start, watts: 2),
        (date: start.addingTimeInterval(2), watts: 6),
        (date: start.addingTimeInterval(4), watts: nil),
        (date: start.addingTimeInterval(6), watts: 20),
        (date: start.addingTimeInterval(8), watts: 40),
    ])
    // 8 + 60 = 68 W·s over 4 s: 17 W; peak = 40 W; 68 / 3600 = 0.02 Wh.
    #expect(stats.averageWatts == 17.0)
    #expect(stats.peakWatts == 40.0)
    #expect(stats.energyWattHours == 0.02)

    let reordered = PowerWindowStats(points: [
        (date: start.addingTimeInterval(6), watts: 20),
        (date: start.addingTimeInterval(2), watts: 6),
        (date: start.addingTimeInterval(8), watts: 40),
        (date: start, watts: 2),
        (date: start.addingTimeInterval(4), watts: nil),
    ])
    // Sorting retains the gap: 68 W·s, 17 W average, 40 W peak and 0.02 Wh.
    #expect(reordered == stats)
}

@Test func powerWindowStatsFallBackToSampleMeanWithoutAnInterval() {
    let start = Date(timeIntervalSince1970: 0)
    let withNil = PowerWindowStats(points: [
        (date: start, watts: 10),
        (date: start.addingTimeInterval(5), watts: nil),
        (date: start.addingTimeInterval(10), watts: 10),
    ])
    // No integral segment; mean = (10 + 10) / 2 = 10 W; peak = 10 W.
    #expect(withNil.averageWatts == 10.0)
    #expect(withNil.peakWatts == 10.0)
    #expect(withNil.energyWattHours == nil)

    let oneSample = PowerWindowStats(points: [
        (date: start, watts: nil),
        (date: start.addingTimeInterval(1), watts: 4),
        (date: start.addingTimeInterval(2), watts: .nan),
    ])
    // The sole valid sample has mean and peak 4 W; it cannot form an integral.
    #expect(oneSample.averageWatts == 4.0)
    #expect(oneSample.peakWatts == 4.0)
    #expect(oneSample.energyWattHours == nil)

    let noUsableInterval = PowerWindowStats(
        points: [(date: start, watts: 2), (date: start.addingTimeInterval(20), watts: 4)],
        maxGap: 10
    )
    // The gap is too long: mean = (2 + 4) / 2 = 3 W; peak = 4 W; energy is unknown.
    #expect(noUsableInterval.averageWatts == 3.0)
    #expect(noUsableInterval.peakWatts == 4.0)
    #expect(noUsableInterval.energyWattHours == nil)

    let noSamples = PowerWindowStats(points: [
        (date: start, watts: nil), (date: start.addingTimeInterval(1), watts: -1),
    ])
    #expect(noSamples.averageWatts == nil)
    #expect(noSamples.peakWatts == nil)
    #expect(noSamples.energyWattHours == nil)
}

@Test @MainActor func powerWindowStatsCacheFollowsHistoryAndWindowChanges() {
    let start = Date(timeIntervalSince1970: 0)
    func history(middleWatts: Double) -> TelemetryHistory {
        var history = TelemetryHistory(historyMinutes: 15, intervalSeconds: 5)
        for (seconds, watts) in [(0.0, 10.0), (5.0, middleWatts), (10.0, 10.0)] {
            history.record(HardwareSnapshot(
                model: "Test Mac", pressure: .unknown, temperature: nil, fans: .unavailable,
                power: PowerReadings(systemWatts: watts),
                sampledAt: start.addingTimeInterval(seconds)))
        }
        return history
    }
    let source = SampledValue(history(middleWatts: 10))
    let cache = PowerWindowStatsCache()
    let fullWindow = start...start.addingTimeInterval(10)
    let initial = cache.statistics(source: source, domain: fullWindow, maxGap: 10)
    // 100 W·s over 10 s = 10 W; peak = 10 W; 100 / 3600 = 0.03 Wh.
    #expect(initial.averageWatts == 10)
    #expect(initial.peakWatts == 10)
    #expect(initial.energyWattHours == 0.03)

    // The replacement keeps the same count, first and last samples but changes the interior.
    source.modify { $0 = history(middleWatts: 30) }
    let replaced = cache.statistics(source: source, domain: fullWindow, maxGap: 10)
    // 200 W·s over 10 s = 20 W; peak = 30 W; 200 / 3600 = 0.06 Wh.
    #expect(replaced.averageWatts == 20)
    #expect(replaced.peakWatts == 30)
    #expect(replaced.energyWattHours == 0.06)

    let lastPair = start.addingTimeInterval(5)...start.addingTimeInterval(10)
    let shortened = cache.statistics(source: source, domain: lastPair, maxGap: 10)
    // 100 W·s over 5 s = 20 W; peak = 30 W; 100 / 3600 = 0.03 Wh.
    #expect(shortened.averageWatts == 20)
    #expect(shortened.peakWatts == 30)
    #expect(shortened.energyWattHours == 0.03)

    let interrupted = cache.statistics(source: source, domain: lastPair, maxGap: 4)
    // A 5 s gap exceeds the limit: mean = (30 + 10) / 2 = 20 W; peak = 30 W.
    #expect(interrupted.averageWatts == 20)
    #expect(interrupted.peakWatts == 30)
    #expect(interrupted.energyWattHours == nil)

    let otherSource = SampledValue(history(middleWatts: 50))
    let switched = cache.statistics(source: otherSource, domain: lastPair, maxGap: 10)
    // 150 W·s over 5 s = 30 W; peak = 50 W; 150 / 3600 = 0.04 Wh.
    #expect(switched.averageWatts == 30)
    #expect(switched.peakWatts == 50)
    #expect(switched.energyWattHours == 0.04)
}

@Test func pageLayoutRecognizesLoadingAndBatteryElectricalDetails() throws {
    #expect(PowerPageLayoutState(nil).isLoading)

    let battery = try makeBattery(voltage: 11.4)
    let snapshot = HardwareSnapshot(
        model: "Test Mac", pressure: .unknown, temperature: nil, fans: .unavailable,
        power: PowerReadings(battery: battery, batteryPresence: .present)
    )
    let layout = PowerPageLayoutState(snapshot)
    #expect(layout.isLoading == false)
    #expect(layout.hasElectricalDetails)
}
