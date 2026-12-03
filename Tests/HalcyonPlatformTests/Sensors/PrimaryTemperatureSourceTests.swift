import Foundation
import Testing

@testable import HalcyonPlatform

private func temperatureSensor(
    _ name: String, group: TemperatureSensorGroup, celsius: Double, source: String? = nil
) -> TemperatureSensor {
    TemperatureSensor(
        id: "test:\(name)", name: name, source: source ?? name, group: group, celsius: celsius)
}

private func temperatureReading(_ label: String, _ celsius: Double) -> TemperatureReading {
    TemperatureReading(label: label, celsius: celsius)
}

@Test func cpuAverageAndMaximumUseOnlyCPUGroup() {
    let sensors = [
        temperatureSensor("CPU Core 1", group: .cpu, celsius: 60),
        temperatureSensor("CPU Core 2", group: .cpu, celsius: 80),
        temperatureSensor("GPU Die", group: .gpu, celsius: 120),
    ]

    let average = PrimaryTemperatureSource.cpuAverage.reading(chip: nil, sensors: sensors)
    let maximum = PrimaryTemperatureSource.cpuMaximum.reading(chip: nil, sensors: sensors)

    #expect(average?.celsius == 70)
    #expect(average?.label == String(localized: "CPU 平均温度"))
    #expect(maximum?.celsius == 80)
    #expect(maximum?.label == "CPU Core 2")
}

@Test func isolatedHighPointNeedsTwentyDegreeGapAndFiveDegreeNeighborBand() {
    let isolated = [
        temperatureSensor("CPU A", group: .cpu, celsius: 40),
        temperatureSensor("CPU B", group: .cpu, celsius: 45),
        temperatureSensor("CPU C", group: .cpu, celsius: 65),
    ]
    let exactlyTwentyDegrees = PrimaryTemperatureSource.cpuMaximum.reading(
        chip: nil, sensors: isolated)
    #expect(exactlyTwentyDegrees?.celsius == 45)
    #expect(exactlyTwentyDegrees?.label == "CPU B")

    let gapUnderThreshold = [
        temperatureSensor("CPU A", group: .cpu, celsius: 40),
        temperatureSensor("CPU B", group: .cpu, celsius: 45),
        temperatureSensor("CPU C", group: .cpu, celsius: 64.9),
    ]
    #expect(
        PrimaryTemperatureSource.cpuMaximum.reading(chip: nil, sensors: gapUnderThreshold)?.celsius
            == 64.9)

    let neighborsNotClustered = [
        temperatureSensor("CPU A", group: .cpu, celsius: 40),
        temperatureSensor("CPU B", group: .cpu, celsius: 46),
        temperatureSensor("CPU C", group: .cpu, celsius: 66),
    ]
    #expect(
        PrimaryTemperatureSource.cpuMaximum.reading(chip: nil, sensors: neighborsNotClustered)?
            .celsius == 66)
}

@Test func cpuPeakSharedByMultipleSensorsIsNotDiscarded() {
    let sensors = [
        temperatureSensor("CPU Core 1", group: .cpu, celsius: 50),
        temperatureSensor("CPU Core 2", group: .cpu, celsius: 51),
        temperatureSensor("CPU Core 3", group: .cpu, celsius: 80),
        temperatureSensor("CPU Core 4", group: .cpu, celsius: 82),
    ]

    let average = PrimaryTemperatureSource.cpuAverage.reading(chip: nil, sensors: sensors)
    let maximum = PrimaryTemperatureSource.cpuMaximum.reading(chip: nil, sensors: sensors)

    #expect(average?.celsius == 65.75)
    #expect(maximum?.celsius == 82)
    #expect(maximum?.label == "CPU Core 4")
}

@Test func chipMaximumUsesFilteredSoCDiesAndPreservesIntelFallbackLabel() {
    let sensors = [
        temperatureSensor("SoC Die 1", group: .soc, celsius: 40),
        temperatureSensor("SoC Die 2", group: .soc, celsius: 42),
        temperatureSensor("SoC Die 3", group: .soc, celsius: 44),
        temperatureSensor("SoC Die 4", group: .soc, celsius: 65),
    ]
    let observed = PrimaryTemperatureSource.chipMaximum.reading(
        chip: temperatureReading("Fixed chip maximum", 65), sensors: sensors)
    #expect(observed?.celsius == 44)
    #expect(observed?.label == "SoC Die 3")

    let intelFallback = PrimaryTemperatureSource.chipMaximum.reading(
        chip: temperatureReading("CPU proximity", 72), sensors: [])
    #expect(intelFallback?.label == "CPU proximity")
    #expect(intelFallback?.celsius == 72)
}

@Test func overallMaximumExcludesUnknownRawAndSemanticallyUnknownSensors() {
    let chip = temperatureReading("SoC die 1", 70)
    let unknowns = [
        temperatureSensor("TCMb", group: .smcRaw, celsius: 145, source: "TCMb"),
        temperatureSensor("Unclassified HID", group: .other, celsius: 140),
    ]

    let result = PrimaryTemperatureSource.allMaximum.reading(chip: chip, sensors: unknowns)

    #expect(result?.label == "SoC die 1")
    #expect(result?.celsius == 70)
}

@Test func overallMaximumIncludesVerifiedGroupsAndKeepsWinningSensorLabel() {
    let sensors = [
        temperatureSensor("CPU Core 2", group: .cpu, celsius: 75),
        temperatureSensor("GPU Edge", group: .gpu, celsius: 85),
        temperatureSensor("NAND CH0", group: .storage, celsius: 80),
        temperatureSensor("Battery", group: .battery, celsius: 35),
        temperatureSensor("TCMb", group: .smcRaw, celsius: 149, source: "TCMb"),
        temperatureSensor("Unclassified HID", group: .other, celsius: 148),
    ]

    let result = PrimaryTemperatureSource.allMaximum.reading(
        chip: temperatureReading("SoC die 1", 70), sensors: sensors)

    #expect(result?.label == "GPU Edge")
    #expect(result?.celsius == 85)
}

@Test func missingCPUReadingsStayMissingInsteadOfFallingBackToChip() {
    let chip = temperatureReading("CPU proximity", 70)

    #expect(PrimaryTemperatureSource.cpuAverage.reading(chip: chip, sensors: []) == nil)
    #expect(PrimaryTemperatureSource.cpuMaximum.reading(chip: chip, sensors: []) == nil)
    #expect(PrimaryTemperatureSource.chipMaximum.reading(chip: chip, sensors: [])?.label == "CPU proximity")
    #expect(PrimaryTemperatureSource.allMaximum.reading(chip: nil, sensors: []) == nil)
}

@Test func snapshotDefaultsToChipAndKeepsItsFixedControlReading() {
    let fixed = temperatureReading("CPU proximity", 65)
    let snapshot = HardwareSnapshot(
        model: "Fixture", pressure: .nominal, temperature: fixed, fans: .unavailable)

    #expect(snapshot.temperature?.label == "CPU proximity")
    #expect(snapshot.temperature?.celsius == 65)
    #expect(snapshot.primaryTemperatureSource.rawValue == PrimaryTemperatureSource.chipMaximum.rawValue)
    #expect(snapshot.primaryTemperature?.label == "CPU proximity")
    #expect(snapshot.primaryTemperature?.celsius == 65)
}

@Test func snapshotDerivesSelectedReadingWithoutChangingFixedFanTemperature() {
    let fixed = temperatureReading("CPU proximity", 55)
    let snapshot = HardwareSnapshot(
        model: "Fixture", pressure: .nominal, temperature: fixed, fans: .unavailable,
        sensors: [
            temperatureSensor("CPU Core 1", group: .cpu, celsius: 60),
            temperatureSensor("CPU Core 2", group: .cpu, celsius: 80),
        ], primaryTemperatureSource: .cpuMaximum)

    #expect(snapshot.temperature?.label == "CPU proximity")
    #expect(snapshot.temperature?.celsius == 55)
    #expect(snapshot.primaryTemperatureSource.rawValue == PrimaryTemperatureSource.cpuMaximum.rawValue)
    #expect(snapshot.primaryTemperature?.label == "CPU Core 2")
    #expect(snapshot.primaryTemperature?.celsius == 80)
}
