import Foundation
import HalcyonPlatform
import Testing

@testable import HalcyonCore

private func snapshot(
    at date: Date = Date(timeIntervalSince1970: 10_000),
    pressure: ThermalPressure = .nominal,
    temperature: Double? = nil,
    cpu: Double? = nil,
    memoryPressure: MemoryPressure? = nil,
    diskAvailable: UInt64? = nil,
    diskTotal: UInt64? = nil
) -> HardwareSnapshot {
    var system = SystemMetrics()
    system.cpuUsage = cpu
    system.memoryPressure = memoryPressure
    system.diskAvailableBytes = diskAvailable
    system.diskTotalBytes = diskTotal
    return HardwareSnapshot(
        model: "Test Mac", pressure: pressure,
        temperature: temperature.map { TemperatureReading(label: "test", celsius: $0) },
        fans: .unavailable, cpuUsage: cpu, system: system, sampledAt: date)
}

@Test func statusWordFollowsThermalAndMemoryPressureLevels() {
    #expect(StatusWordCalculator.evaluate(snapshot: snapshot(pressure: .nominal)).level == .clear)
    #expect(StatusWordCalculator.evaluate(snapshot: snapshot(pressure: .fair)).level == .attention)
    #expect(StatusWordCalculator.evaluate(snapshot: snapshot(pressure: .serious)).level == .elevated)
    #expect(StatusWordCalculator.evaluate(snapshot: snapshot(pressure: .critical)).level == .critical)

    #expect(StatusWordCalculator.evaluate(snapshot: snapshot(memoryPressure: .normal)).level == .clear)
    #expect(StatusWordCalculator.evaluate(snapshot: snapshot(memoryPressure: .warning)).level == .attention)
    #expect(StatusWordCalculator.evaluate(snapshot: snapshot(memoryPressure: .critical)).level == .elevated)
    #expect(StatusWordCalculator.evaluate(snapshot: snapshot(memoryPressure: nil)).level == .clear)
}

@Test func statusWordDiskSpaceThresholdsAreStrictAndIgnoreInvalidMetrics() {
    #expect(StatusWordCalculator.evaluate(snapshot: snapshot(diskAvailable: 150, diskTotal: 1_000)).level == .clear)
    #expect(StatusWordCalculator.evaluate(snapshot: snapshot(diskAvailable: 149, diskTotal: 1_000)).level == .attention)
    #expect(StatusWordCalculator.evaluate(snapshot: snapshot(diskAvailable: 50, diskTotal: 1_000)).level == .attention)
    #expect(StatusWordCalculator.evaluate(snapshot: snapshot(diskAvailable: 49, diskTotal: 1_000)).level == .elevated)
    #expect(StatusWordCalculator.evaluate(snapshot: snapshot(diskAvailable: 0, diskTotal: 0)).level == .clear)
    #expect(StatusWordCalculator.evaluate(snapshot: snapshot(diskAvailable: 1_001, diskTotal: 1_000)).level == .clear)
}

@Test func sustainedCPURequiresFiveMinutesOfContinuousValidSamples() {
    let start = Date(timeIntervalSince1970: 20_000)
    var history = TelemetryHistory(historyMinutes: 5, intervalSeconds: 60)
    for second in stride(from: 0, through: 300, by: 60) {
        history.record(snapshot(at: start.addingTimeInterval(Double(second)), cpu: 0.31))
    }
    let current = snapshot(at: start.addingTimeInterval(300), cpu: 0.31)
    #expect(StatusWordCalculator.evaluate(snapshot: current, history: history).level == .attention)

    var interruptedHistory = TelemetryHistory(historyMinutes: 5, intervalSeconds: 60)
    for second in stride(from: 0, through: 300, by: 60) {
        let usage = second == 120 ? nil : 0.31
        interruptedHistory.record(snapshot(at: start.addingTimeInterval(Double(second)), cpu: usage))
    }
    #expect(StatusWordCalculator.evaluate(snapshot: current, history: interruptedHistory).level == .clear)
    #expect(StatusWordCalculator.evaluate(snapshot: current).level == .clear)
}

@Test func highTemperatureNeedsSustainedEvidenceAndCriticalTemperatureUsesSafetyWindow() {
    let start = Date(timeIntervalSince1970: 30_000)
    var normalHistory = TelemetryHistory(historyMinutes: 1, intervalSeconds: 10)
    for second in stride(from: 0, through: 60, by: 10) {
        normalHistory.record(snapshot(at: start.addingTimeInterval(Double(second)), temperature: 80))
    }
    let atThreshold = snapshot(at: start.addingTimeInterval(60), temperature: 80)
    #expect(StatusWordCalculator.evaluate(snapshot: atThreshold, history: normalHistory).level == .clear)

    var warmHistory = TelemetryHistory(historyMinutes: 1, intervalSeconds: 10)
    for second in stride(from: 0, through: 60, by: 10) {
        warmHistory.record(snapshot(at: start.addingTimeInterval(Double(second)), temperature: 80.1))
    }
    let warm = snapshot(at: start.addingTimeInterval(60), temperature: 80.1)
    #expect(StatusWordCalculator.evaluate(snapshot: warm, history: warmHistory).level == .attention)
    #expect(StatusWordCalculator.evaluate(snapshot: snapshot(temperature: 95)).level == .clear)

    let criticalStart = start.addingTimeInterval(100)
    var criticalHistory = TelemetryHistory(historyMinutes: 1, intervalSeconds: 2)
    for second in stride(from: 0, through: 6, by: 2) {
        criticalHistory.record(
            snapshot(at: criticalStart.addingTimeInterval(Double(second)), temperature: 95))
    }
    let critical = snapshot(at: criticalStart.addingTimeInterval(6), temperature: 95)
    #expect(StatusWordCalculator.evaluate(snapshot: critical, history: criticalHistory).level == .elevated)
}

@Test func strongestConditionSuppliesTheReasonAndStatusWord() {
    let result = StatusWordCalculator.evaluate(
        snapshot: snapshot(pressure: .critical, diskAvailable: 1, diskTotal: 1_000))
    #expect(result.title == String(localized: "风起"))
    #expect(result.level == .critical)
    #expect(result.reason.contains("macOS"))
}
@Test func windStatusRecoversOnlyAfterAStableMinute() {
    let start = Date(timeIntervalSince1970: 40_000)
    let previous = StatusWordAssessment(
        word: .elevated(reason: "temperature"), holdsClearUntilStable: true)

    let firstClear = StatusWordCalculator.evaluate(snapshot: snapshot(at: start), previous: previous)
    #expect(firstClear.level == .attention)
    #expect(firstClear.recoveryStartedAt == start)

    let beforeStable = StatusWordCalculator.evaluate(
        snapshot: snapshot(at: start.addingTimeInterval(59)), previous: firstClear)
    #expect(beforeStable.level == .attention)
    #expect(beforeStable.holdsClearUntilStable)

    let stable = StatusWordCalculator.evaluate(
        snapshot: snapshot(at: start.addingTimeInterval(60)), previous: beforeStable)
    #expect(stable.level == .clear)
    #expect(!stable.holdsClearUntilStable)
}
