import Foundation
import Testing

@testable import MistCore

@Test func hidProductsAreClassifiedOnlyBySelfDescribedNames() {
    #expect(TemperatureSensorCatalog.classify(product: "PMU tdie1") == (.soc, String(localized: "芯片 die \("1")")))
    #expect(TemperatureSensorCatalog.classify(product: "PMU tdie14") == (.soc, String(localized: "芯片 die \("14")")))
    #expect(TemperatureSensorCatalog.classify(product: "NAND CH0 temp") == (.storage, String(localized: "固态硬盘 \("NAND CH0")")))
    #expect(TemperatureSensorCatalog.classify(product: "gas gauge battery") == (.battery, String(localized: "电池")))
    #expect(TemperatureSensorCatalog.classify(product: "PMU tcal") == (.other, "PMU tcal"))
    #expect(TemperatureSensorCatalog.classify(product: "PMU tdie") == (.other, "PMU tdie"))
    #expect(TemperatureSensorCatalog.classify(product: "PMU tdiex") == (.other, "PMU tdiex"))
}

@Test func invalidHIDLevelsAreRejectedNotZeroed() {
    let sensors = TemperatureSensorCatalog.hidSensors([
        ("PMU tdev1", -9200), ("als-temp", -1), ("PMU tdie3", 0), ("PMU tdie4", .nan),
        ("PMU tdie5", .infinity), ("PMU tdie6", 150), ("", 40), ("PMU tcal", 51.8),
    ])
    #expect(sensors.map(\.id) == ["hid:PMU tcal"])
    #expect(sensors.first?.celsius == 51.8)
}

@Test func duplicateProductsAggregateToTheHottestValidLevel() {
    let sensors = TemperatureSensorCatalog.hidSensors([
        ("PMU tdie1", 73.5), ("PMU tdie1", 85.1), ("PMU tdie1", -9200), ("PMU tdie1", 80),
    ])
    #expect(sensors.count == 1)
    #expect(sensors.first?.id == "hid:PMU tdie1")
    #expect(sensors.first?.source == "PMU tdie1")
    #expect(sensors.first?.celsius == 85.1)
}

@Test func sensorsSortByGroupThenNaturalName() {
    let sensors = TemperatureSensorCatalog.hidSensors([
        ("gas gauge battery", 34), ("PMU tcal", 51.8), ("PMU tdie10", 70), ("NAND CH0 temp", 52),
        ("PMU tdie2", 71), ("PMU tdie1", 72),
    ])
    #expect(
        sensors.map(\.source) == [
            "PMU tdie1", "PMU tdie2", "PMU tdie10", "NAND CH0 temp", "gas gauge battery", "PMU tcal",
        ])
    #expect(TemperatureSensorCatalog.naturallyPrecedes("tdie2", "tdie10"))
    #expect(!TemperatureSensorCatalog.naturallyPrecedes("tdie10", "tdie2"))
    #expect(TemperatureSensorCatalog.naturallyPrecedes("TB0T", "TB1T"))
    #expect(TemperatureSensorCatalog.naturallyPrecedes("a", "a1"))
    #expect(!TemperatureSensorCatalog.naturallyPrecedes("x", "x"))
}

@Test func rawSMCTemperaturesRejectZeroAndImplausibleValues() {
    func flt(_ value: Float) -> SMCValue {
        let bits = value.bitPattern
        return SMCValue(
            type: "flt ",
            bytes: [0, 8, 16, 24].map { UInt8(truncatingIfNeeded: bits >> $0) }, attributes: 0x80)
    }
    let sensors = TemperatureSensorCatalog.smcSensors([
        ("Tp10", flt(45.5)), ("Tp2", flt(0)), ("TTPD", flt(-3e8)), ("Tp01", flt(.nan)),
        ("TB0T", SMCValue(type: "sp78", bytes: [0x22, 0x80], attributes: 0x80)),
    ])
    #expect(sensors.map(\.id) == ["smc:TB0T", "smc:Tp10"])
    #expect(sensors.map(\.celsius) == [34.5, 45.5])
    #expect(sensors.allSatisfy { $0.group == .smcRaw && $0.name == $0.source })
}

@Test func powerReadingsAcceptGenuineZeroButRejectImplausibleValues() {
    func flt(_ value: Float) -> SMCValue {
        let bits = value.bitPattern
        return SMCValue(
            type: "flt ",
            bytes: [0, 8, 16, 24].map { UInt8(truncatingIfNeeded: bits >> $0) }, attributes: 0x80)
    }
    #expect(flt(70.5).watts == 70.5)
    #expect(flt(0).watts == 0)
    #expect(flt(-1).watts == nil)
    #expect(flt(1000.5).watts == nil)
    #expect(flt(.nan).watts == nil)
    #expect(flt(.infinity).watts == nil)
    #expect(SMCValue(type: "ui32", bytes: [0, 0, 0, 0], attributes: 0x80).watts == nil)
}

@Test func cpuUsageIsTheBusyShareOfTickDeltas() {
    // Two CPUs × (user, system, idle, nice).
    let previous: [UInt32] = [100, 50, 800, 0, 10, 10, 900, 0]
    let current: [UInt32] = [130, 60, 850, 10, 30, 10, 960, 0]
    // Busy = 30+10+10 + 20 = 70; total = 70 + 50 + 60 = 180.
    #expect(CPUUsageSampler.busyFraction(previous: previous, current: current) == 70.0 / 180.0)
}

@Test func cpuUsageHandlesCounterWrapAndRejectsUnusableSamples() {
    let wrapped = CPUUsageSampler.busyFraction(
        previous: [UInt32.max - 9, 0, 0, 0], current: [10, 0, 20, 0])
    #expect(wrapped == 20.0 / 40.0)
    #expect(CPUUsageSampler.busyFraction(previous: [1, 2, 3, 4], current: [1, 2, 3, 4]) == nil)
    #expect(CPUUsageSampler.busyFraction(previous: [1, 2, 3, 4], current: [1, 2, 3, 4, 5, 6, 7, 8]) == nil)
    #expect(CPUUsageSampler.busyFraction(previous: [], current: []) == nil)
    #expect(CPUUsageSampler.busyFraction(previous: [1, 2, 3], current: [2, 3, 4]) == nil)
}
