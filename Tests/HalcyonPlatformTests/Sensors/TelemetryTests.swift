import Foundation
import Testing

@testable import HalcyonPlatform

@Test func hidProductsAreClassifiedOnlyBySelfDescribedNames() {
    #expect(
        TemperatureSensorCatalog.classify(product: "PMU tdie1") == (
            .soc, String(localized: "芯片 die \("1")")
        ))
    #expect(
        TemperatureSensorCatalog.classify(product: "PMU tdie14") == (
            .soc, String(localized: "芯片 die \("14")")
        ))
    #expect(
        TemperatureSensorCatalog.classify(product: "NAND CH0 temp") == (
            .storage, String(localized: "固态硬盘 \("NAND CH0")")
        ))
    #expect(
        TemperatureSensorCatalog.classify(product: "gas gauge battery") == (
            .battery, String(localized: "电池")
        ))
    #expect(TemperatureSensorCatalog.classify(product: "PMU tcal") == (.other, "PMU tcal"))
    #expect(TemperatureSensorCatalog.classify(product: "PMU tdie") == (.other, "PMU tdie"))
    #expect(TemperatureSensorCatalog.classify(product: "PMU tdiex") == (.other, "PMU tdiex"))
}

@Test func invalidHIDLevelsAreRejectedNotZeroed() {
    let services: [(product: String, isPMUDie: Bool)] = [
        ("PMU tdev1", false), ("als-temp", false), ("PMU tdie3", true), ("PMU tdie4", true),
        ("PMU tdie5", true), ("PMU tdie6", true), ("", false), ("PMU tcal", false),
    ]
    let levels: [Double] = [-9200, -1, 0, .nan, .infinity, 150, 40, 51.8]
    var catalog = HIDTemperatureCatalog(services: services)
    let sample = catalog.sample(includeAuxiliary: true) { levels[$0] }
    #expect(sample.hottestDie == nil)
    #expect(sample.sensors.map(\.id) == ["hid:PMU tcal"])
    #expect(sample.sensors.first?.celsius == 51.8)
}

@Test func duplicateProductsAggregateToTheHottestValidLevel() {
    let services: [(product: String, isPMUDie: Bool)] = [
        ("PMU tdie1", false), ("PMU tdie1", true), ("gas gauge battery", true),
        ("PMU tdie9", false), ("", true), ("PMU tdie1", true),
    ]
    var levels: [Double] = [95, 70, 80, 130, 90, -9200]
    var catalog = HIDTemperatureCatalog(services: services)
    var reads: [Int] = []
    let full = catalog.sample(includeAuxiliary: true) { index in
        reads.append(index)
        return levels[index]
    }
    #expect(reads == [0, 1, 2, 3, 4, 5])
    #expect(full.hottestDie == 90)
    #expect(full.sensors.map(\.source) == ["PMU tdie1", "PMU tdie9", "gas gauge battery"])
    #expect(full.sensors.map(\.celsius) == [95, 130, 80])
    #expect(full.sensors.first?.id == "hid:PMU tdie1")
    #expect(full.sensors.first?.group == .soc)
    #expect(full.sensors.first?.name == String(localized: "芯片 die \("1")"))

    reads.removeAll()
    let dieOnly = catalog.sample(includeAuxiliary: false) { index in
        reads.append(index)
        return levels[index]
    }
    #expect(reads == [1, 2, 4, 5])
    #expect(dieOnly.hottestDie == 90)
    #expect(dieOnly.sensors.map(\.source) == ["PMU tdie1", "gas gauge battery"])
    #expect(dieOnly.sensors.map(\.celsius) == [70, 80])

    levels[1] = .nan
    let invalid = catalog.sample(includeAuxiliary: false) { levels[$0] }
    #expect(invalid.sensors.map(\.source) == ["gas gauge battery"])
    levels[1] = 72
    let recovered = catalog.sample(includeAuxiliary: false) { levels[$0] }
    #expect(recovered.sensors.map(\.source) == ["PMU tdie1", "gas gauge battery"])
    #expect(recovered.sensors.map(\.celsius) == [72, 80])
}

@Test func sensorsSortByGroupThenNaturalName() {
    let services: [(product: String, isPMUDie: Bool)] = [
        ("gas gauge battery", false), ("PMU tcal", false), ("PMU tdie10", true),
        ("NAND CH0 temp", false), ("PMU tdie2", true), ("PMU tdie1", true), ("NAND CH0", false),
    ]
    let levels: [Double] = [34, 51.8, 70, 52, 71, 72, 53]
    var catalog = HIDTemperatureCatalog(services: services)
    let sensors = catalog.sample(includeAuxiliary: true) { levels[$0] }.sensors
    #expect(
        sensors.map(\.source) == [
            "PMU tdie1", "PMU tdie2", "PMU tdie10", "NAND CH0", "NAND CH0 temp",
            "gas gauge battery", "PMU tcal",
        ])
    #expect(TemperatureSensorCatalog.naturallyPrecedes("tdie2", "tdie10"))
    #expect(!TemperatureSensorCatalog.naturallyPrecedes("tdie10", "tdie2"))
    #expect(TemperatureSensorCatalog.naturallyPrecedes("TB0T", "TB1T"))
    #expect(TemperatureSensorCatalog.naturallyPrecedes("a", "a1"))
    #expect(!TemperatureSensorCatalog.naturallyPrecedes("x", "x"))
}

@Test func hidCatalogDoesNotReuseTemperaturesAndRechecksDormantServices() {
    let services: [(product: String, isPMUDie: Bool)] = [
        ("NAND CH0 temp", false), ("PMU tdie1", true),
    ]
    var catalog = HIDTemperatureCatalog(services: services)
    var levels: [Double] = [40, 70]
    var reads: [Int] = []
    let first = catalog.sample(includeAuxiliary: true) { index in
        reads.append(index)
        return levels[index]
    }
    #expect(reads == [0, 1])
    #expect(first.hottestDie == 70)
    #expect(first.sensors.map(\.celsius) == [70, 40])

    levels = [.nan, .nan]
    reads.removeAll()
    let invalid = catalog.sample(includeAuxiliary: true) { index in
        reads.append(index)
        return levels[index]
    }
    #expect(reads == [0, 1])
    #expect(invalid.hottestDie == nil)
    #expect(invalid.sensors.isEmpty)

    levels = [55, 72]
    for _ in 2..<60 {
        reads.removeAll()
        let skipped = catalog.sample(includeAuxiliary: true) { index in
            reads.append(index)
            return levels[index]
        }
        #expect(reads == [1])
        #expect(skipped.hottestDie == 72)
        #expect(skipped.sensors.map(\.celsius) == [72])
    }
    reads.removeAll()
    let recovered = catalog.sample(includeAuxiliary: true) { index in
        reads.append(index)
        return levels[index]
    }
    #expect(reads == [0, 1])
    #expect(recovered.sensors.map(\.celsius) == [72, 55])

    levels = [56, 73]
    reads.removeAll()
    let next = catalog.sample(includeAuxiliary: true) { index in
        reads.append(index)
        return levels[index]
    }
    #expect(reads == [0, 1])
    #expect(next.hottestDie == 73)
    #expect(next.sensors.map(\.celsius) == [73, 56])
}

@Test func hidCatalogCountsDisabledTicksWithoutReadingAuxiliaryServices() {
    let services: [(product: String, isPMUDie: Bool)] = [
        ("NAND CH0 temp", false), ("PMU tdie1", true),
    ]
    var catalog = HIDTemperatureCatalog(services: services)
    var levels: [Double] = [-1, 45]
    var reads: [Int] = []
    let initial = catalog.sample(includeAuxiliary: true) { index in
        reads.append(index)
        return levels[index]
    }
    #expect(reads == [0, 1])
    #expect(initial.sensors.map(\.celsius) == [45])

    levels = [42, 46]
    for _ in 1..<61 {
        reads.removeAll()
        let sample = catalog.sample(includeAuxiliary: false) { index in
            reads.append(index)
            return levels[index]
        }
        #expect(reads == [1])
        #expect(sample.hottestDie == 46)
        #expect(sample.sensors.map(\.celsius) == [46])
    }
    for _ in 61..<120 {
        reads.removeAll()
        let sample = catalog.sample(includeAuxiliary: true) { index in
            reads.append(index)
            return levels[index]
        }
        #expect(reads == [1])
        #expect(sample.sensors.map(\.celsius) == [46])
    }
    reads.removeAll()
    let recovered = catalog.sample(includeAuxiliary: true) { index in
        reads.append(index)
        return levels[index]
    }
    #expect(reads == [0, 1])
    #expect(recovered.sensors.map(\.celsius) == [46, 42])
}

@Test func rawSMCTemperaturesRejectZeroAndImplausibleValues() {
    func flt(_ value: Float) -> SMCValue {
        let bits = value.bitPattern
        return SMCValue(
            type: "flt ",
            bytes: [0, 8, 16, 24].map { UInt8(truncatingIfNeeded: bits >> $0) }, attributes: 0x80)
    }
    let sensors = TemperatureSensorCatalog.smcSensors([
        ("TB0T", SMCValue(type: "sp78", bytes: [0x22, 0x80], attributes: 0x80)),
        ("TTPD", flt(-3e8)), ("Tp01", flt(.nan)), ("Tp2", flt(40)), ("Tp3", flt(0)),
        ("Tp10", flt(45.5)),
    ])
    #expect(sensors.map(\.id) == ["smc:TB0T", "smc:Tp2", "smc:Tp10"])
    #expect(sensors.map(\.celsius) == [34.5, 40, 45.5])
    #expect(sensors.allSatisfy { $0.group == .smcRaw && $0.name == $0.source })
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
    #expect(
        CPUUsageSampler.busyFraction(previous: [1, 2, 3, 4], current: [1, 2, 3, 4, 5, 6, 7, 8])
            == nil)
    #expect(CPUUsageSampler.busyFraction(previous: [], current: []) == nil)
    #expect(CPUUsageSampler.busyFraction(previous: [1, 2, 3], current: [2, 3, 4]) == nil)
}
