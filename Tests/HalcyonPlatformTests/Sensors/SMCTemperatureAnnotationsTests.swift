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
