import Foundation
import Testing

@testable import HalcyonPlatform

@Test func smcAnnotationsCoverEverySupportedGeneration() {
    let cases: [(chip: String, key: String, name: String, group: TemperatureSensorGroup)] = [
        ("Apple M1", "Tp01", String(localized: "CPU 性能核 \(1)"), .cpu),
        ("Apple M2", "Tg0f", String(localized: "GPU \(1)"), .gpu),
        ("Apple M3", "Te05", String(localized: "CPU 能效核 \(1)"), .cpu),
        ("Apple M4", "Tm0p", String(localized: "内存邻近 \(1)"), .other),
        ("Apple M5", "Tp00", String(localized: "CPU 超级核 \(1)"), .cpu),
    ]

    for item in cases {
        let label = SMCTemperatureAnnotations(chipBrand: item.chip)[item.key]
        #expect(label?.name == item.name)
        #expect(label?.group == item.group)
    }
}

@Test func smcAnnotationsDoNotCarryFourCharacterKeysAcrossGenerations() {
    let m1 = SMCTemperatureAnnotations(chipBrand: "Apple M1")
    let m2 = SMCTemperatureAnnotations(chipBrand: "Apple M2")

    #expect(m1["Tp09"]?.name == String(localized: "CPU 能效核 \(1)"))
    #expect(m2["Tp09"]?.name == String(localized: "CPU 性能核 \(3)"))
    #expect(m1["Tp0D"]?.name == String(localized: "CPU 性能核 \(3)"))
    #expect(m2["Tp0D"]?.name == String(localized: "CPU 性能核 \(4)"))
}

@Test func smcAnnotationsHonorM5ProAndMaxSourceApplicability() {
    let pro = SMCTemperatureAnnotations(chipBrand: "Apple M5 Pro")
    let max = SMCTemperatureAnnotations(chipBrand: "Apple M5 Max")

    #expect(pro["Tp00"]?.name == String(localized: "CPU 超级核 \(1)"))
    #expect(max["Tg0U"]?.name == String(localized: "GPU \(1)"))
    #expect(pro.keys == max.keys)
}

@Test func smcAnnotationsLeaveUnknownChipsKeysAndCaseRaw() {
    let known = SMCTemperatureAnnotations(chipBrand: "Apple M5 Pro")
    let unknown = SMCTemperatureAnnotations(chipBrand: "Apple M6")

    #expect(known["TXYZ"] == nil)
    #expect(known["TCMb"] == nil)
    #expect(known["TCMz"] == nil)
    #expect(known["tp00"] == nil)
    #expect(unknown["Tp00"] == nil)
    #expect(unknown.keys.isEmpty)
}

@Test func smcFullInventoryFailureStillReadsFavoritesAndPrimaryDependencies() {
    let annotations = SMCTemperatureAnnotations(chipBrand: "Apple M1")
    let cpuKeys = Set(annotations.keys.filter { annotations[$0]?.group == .cpu })
    let available = ["Tfav", "Tp01"]
    let temperatures = ["Tfav": 74.0, "Tp01": 63.0]
    var infoRequests: [String] = []
    let reader = makeSMCTemperatureKeyReader(
        inventory: [], keyCount: { throw SMCError.invalidValue },
        infoForKey: { key in
            infoRequests.append(key)
            guard available.contains(key) else { throw SMCError.missingKey }
            return makeSMCKeyInfo(key)
        },
        infoForCode: { _ in throw SMCError.invalidKey },
        readTemperature: { temperatures[$0.key] })
    let monitor = HardwareMonitor(temperatureKeyReader: reader, chipBrand: "Apple M1")

    let sensors = monitor.smcTemperatureSensors(
        includeAll: true, selected: ["Tfav"], source: .cpuMaximum)

    #expect(Set(infoRequests) == cpuKeys.union(["Tfav"]))
    #expect(Set(sensors.map(\.source)) == Set(available))
}

@Test func smcSingleKeyTemporaryFailureIsRetriedForSameRequest() {
    var attempts = 0
    let reader = makeSMCTemperatureKeyReader(
        inventory: [],
        infoForKey: { key in
            attempts += 1
            if attempts == 1 { throw SMCError.invalidValue }
            return makeSMCKeyInfo(key)
        },
        infoForCode: { _ in throw SMCError.invalidKey },
        readTemperature: { _ in 68.0 })
    let monitor = HardwareMonitor(temperatureKeyReader: reader, chipBrand: "Apple M1")

    let failed = monitor.smcTemperatureSensors(
        includeAll: false, selected: ["Tp01"], source: .chipMaximum)
    let recovered = monitor.smcTemperatureSensors(
        includeAll: false, selected: ["Tp01"], source: .chipMaximum)

    #expect(failed.isEmpty)
    #expect(attempts == 2)
    #expect(recovered.first?.celsius == 68.0)
}

@Test func smcSuccessfulInventoryReplacesStaleSingleKeyNegativeCache() {
    let reader = makeSMCTemperatureKeyReader(
        inventory: ["Tp01"],
        infoForKey: { _ in throw SMCError.missingKey },
        infoForCode: { key in makeSMCKeyInfo(key) },
        readTemperature: { _ in 61.0 })
    let monitor = HardwareMonitor(temperatureKeyReader: reader, chipBrand: "Apple M1")

    let initiallyMissing = monitor.smcTemperatureSensors(
        includeAll: false, selected: ["Tp01"], source: .chipMaximum)
    let fullInventory = monitor.smcTemperatureSensors(
        includeAll: true, selected: ["Tp01"], source: .chipMaximum)
    let selectedAgain = monitor.smcTemperatureSensors(
        includeAll: false, selected: ["Tp01"], source: .chipMaximum)

    #expect(initiallyMissing.isEmpty)
    #expect(fullInventory.map(\.source) == ["Tp01"])
    #expect(selectedAgain.map(\.source) == ["Tp01"])
}

@Test func smcPartialInventoryIsRetriedAndKeepsNaturalOrder() {
    var inventoryAttempts = 0
    var failTp01Once = true
    let reader = makeSMCTemperatureKeyReader(
        inventory: ["Tp09", "Tp01", "Tg05"],
        keyCount: {
            inventoryAttempts += 1
            return 3
        },
        infoForKey: { _ in throw SMCError.missingKey },
        infoForCode: { key in
            if key == "Tp01" && failTp01Once {
                failTp01Once = false
                throw SMCError.invalidValue
            }
            return makeSMCKeyInfo(key)
        },
        readTemperature: { _ in 55.0 })
    var now = ContinuousClock.now
    let monitor = HardwareMonitor(
        temperatureKeyReader: reader, chipBrand: "Apple M1", now: { now })

    let partial = monitor.smcTemperatureSensors(
        includeAll: true, selected: [], source: .chipMaximum)
    let throttled = monitor.smcTemperatureSensors(
        includeAll: true, selected: [], source: .chipMaximum)
    now = now.advanced(by: .seconds(5))
    let recovered = monitor.smcTemperatureSensors(
        includeAll: true, selected: [], source: .chipMaximum)
    let cached = monitor.smcTemperatureSensors(
        includeAll: true, selected: [], source: .chipMaximum)

    #expect(partial.map(\.source) == ["Tg05", "Tp09"])
    #expect(throttled.map(\.source) == ["Tg05", "Tp09"])
    #expect(recovered.map(\.source) == ["Tg05", "Tp01", "Tp09"])
    #expect(cached.map(\.source) == ["Tg05", "Tp01", "Tp09"])
    #expect(inventoryAttempts == 2)
}

private func makeSMCTemperatureKeyReader(
    inventory: [String], keyCount: (() throws -> Int)? = nil,
    infoForKey: @escaping (String) throws -> SMCKeyInfo,
    infoForCode: @escaping (String) throws -> SMCKeyInfo,
    readTemperature: @escaping (SMCKeyInfo) -> Double?
) -> SMCTemperatureKeyReader {
    let keysByCode = Dictionary(uniqueKeysWithValues: inventory.map { (smcTestKeyCode($0), $0) })
    return SMCTemperatureKeyReader(
        keyCount: { try keyCount?() ?? inventory.count },
        keyCode: { index in
            guard inventory.indices.contains(index) else { throw SMCError.invalidKey }
            return smcTestKeyCode(inventory[index])
        },
        keyInfo: { code in
            guard let key = keysByCode[code] else { throw SMCError.invalidKey }
            return try infoForCode(key)
        },
        keyInfoForKey: infoForKey,
        readTemperature: readTemperature)
}

private func makeSMCKeyInfo(_ key: String) -> SMCKeyInfo {
    SMCKeyInfo(code: smcTestKeyCode(key), key: key, type: "sp78", size: 2, attributes: 0)
}

private func smcTestKeyCode(_ key: String) -> UInt32 {
    key.utf8.reduce(UInt32(0)) { ($0 << 8) | UInt32($1) }
}
