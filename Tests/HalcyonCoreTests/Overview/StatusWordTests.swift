import Foundation
import HalcyonPlatform
import Testing

@testable import HalcyonCore

private func snapshot(
    at date: Date = Date(timeIntervalSince1970: 10_000),
    pressure: ThermalPressure = .nominal,
    temperature: Double? = 45,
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

@Test func missingStatusWordInputsDoNotStandInForNormalReadings() {
    let both = StatusWordCalculator.evaluate(snapshot: snapshot(pressure: .unknown, temperature: nil))
    #expect(both.word == .attention(reason: String(localized: "暂无法判断：系统热压力未知，固定芯片温度暂不可用。")))
    let pressure = StatusWordCalculator.evaluate(snapshot: snapshot(pressure: .unknown))
    #expect(pressure.word == .attention(reason: String(localized: "暂无法判断：系统热压力未知。")))

    let unavailable: [Double?] = [nil, .nan, .infinity, -.infinity]
    for temperature in unavailable {
        let result = StatusWordCalculator.evaluate(snapshot: snapshot(temperature: temperature))
        #expect(result.word == .attention(reason: String(localized: "暂无法判断：固定芯片温度暂不可用。")))
    }
}

@Test func knownAttentionTakesPriorityOverMissingInputs() {
    let result = StatusWordCalculator.evaluate(
        snapshot: snapshot(pressure: .unknown, temperature: nil, memoryPressure: .warning))
    #expect(result.word == .attention(reason: String(localized: "系统报告内存压力偏高，请留意内存占用。")))
}

@Test func fanControlEventsCompeteBySeverityAndWinTies() {
    let reason = "test event"
    let failure: ControlStatus = .failed(reason)
    let fallback: ControlStatus = .fallback(reason)
    let failureWord = StatusWord.elevated(reason: String(localized: "风扇控制失败：\(reason)"))
    let fallbackWord = StatusWord.attention(reason: String(localized: "风扇已交回系统自动控制：\(reason)"))
    #expect(StatusWordCalculator.fanControlWord(failure) == failureWord)
    #expect(StatusWordCalculator.fanControlWord(fallback) == fallbackWord)
    #expect(StatusWordCalculator.evaluate(
        snapshot: snapshot(), fanControlStatus: failure).word == failureWord)
    #expect(StatusWordCalculator.evaluate(
        snapshot: snapshot(pressure: .serious), fanControlStatus: failure).word == failureWord)
    #expect(StatusWordCalculator.evaluate(
        snapshot: snapshot(pressure: .fair), fanControlStatus: fallback).word == fallbackWord)
    #expect(StatusWordCalculator.evaluate(
        snapshot: snapshot(pressure: .unknown, temperature: nil), fanControlStatus: fallback
    ).word == fallbackWord)

    let serious = StatusWordCalculator.evaluate(snapshot: snapshot(pressure: .serious))
    #expect(StatusWordCalculator.evaluate(
        snapshot: snapshot(pressure: .serious), fanControlStatus: fallback).word == serious.word)
    let critical = StatusWordCalculator.evaluate(snapshot: snapshot(pressure: .critical))
    #expect(StatusWordCalculator.evaluate(
        snapshot: snapshot(pressure: .critical), fanControlStatus: failure).word == critical.word)

    let ordinary: [ControlStatus] = [
        .automatic, .applying(.custom([0: 2_000])), .controlling(.custom([0: 2_000]), targets: [0: 2_000]),
        .unavailable(reason),
    ]
    for status in ordinary {
        #expect(StatusWordCalculator.fanControlWord(status) == nil)
        #expect(StatusWordCalculator.evaluate(snapshot: snapshot(), fanControlStatus: status).level == .clear)
    }
}

@Test func sustainedCPURequiresFiveMinutesOfContinuousValidSamples() {
    let start = Date(timeIntervalSince1970: 20_000)
    var history = TelemetryHistory(historyMinutes: 5, intervalSeconds: 60)
    for second in stride(from: 0, through: 300, by: 60) {
        history.record(snapshot(at: start.addingTimeInterval(Double(second)), cpu: 0.31))
    }
    let current = snapshot(at: start.addingTimeInterval(300), cpu: 0.31)
    #expect(StatusWordCalculator.evaluate(snapshot: current, history: history).level == .attention)
    for usage in [nil, 0.30, .nan, 1.01] as [Double?] {
        let latest = snapshot(at: current.sampledAt, cpu: usage)
        #expect(StatusWordCalculator.evaluate(snapshot: latest, history: history).level == .clear)
    }

    var interruptedHistory = TelemetryHistory(historyMinutes: 5, intervalSeconds: 60)
    for second in stride(from: 0, through: 300, by: 60) {
        let usage = second == 120 ? nil : 0.31
        interruptedHistory.record(snapshot(at: start.addingTimeInterval(Double(second)), cpu: usage))
    }
    #expect(StatusWordCalculator.evaluate(snapshot: current, history: interruptedHistory).level == .clear)
    #expect(StatusWordCalculator.evaluate(snapshot: current).level == .clear)
}

@Test func sustainedCPURespectsTheHistoryWindowAndGapBoundaries() {
    let start = Date(timeIntervalSince1970: 25_000)
    let current = snapshot(at: start.addingTimeInterval(300), cpu: 0.31)
    let cases: [(seconds: [Int], level: StatusWord.Level)] = [
        ([60, 180, 300], .attention), // Start, span and gaps at their respective limits.
        ([61, 180, 300], .clear),
        ([60, 181, 300], .clear),
        ([0, 120, 239], .clear), // Both ends are within tolerance, but the span is too short.
    ]
    for (seconds, level) in cases {
        var history = TelemetryHistory(historyMinutes: 10, intervalSeconds: 60)
        history.record(snapshot(at: start.addingTimeInterval(-1), cpu: 0.1))
        for second in seconds {
            history.record(snapshot(at: start.addingTimeInterval(Double(second)), cpu: 0.31))
        }
        history.record(snapshot(at: start.addingTimeInterval(301), cpu: 0.1))
        #expect(StatusWordCalculator.evaluate(snapshot: current, history: history).level == level)
    }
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
    let missing = snapshot(at: warm.sampledAt, temperature: nil)
    #expect(StatusWordCalculator.evaluate(snapshot: missing, history: warmHistory).word
        == .attention(reason: String(localized: "暂无法判断：固定芯片温度暂不可用。")))
    let cooled = snapshot(at: warm.sampledAt, temperature: 80)
    #expect(StatusWordCalculator.evaluate(snapshot: cooled, history: warmHistory).level == .clear)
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

@Test func aMissingReadingRestartsWindRecovery() {
    let start = Date(timeIntervalSince1970: 50_000)
    let failure = StatusWordCalculator.evaluate(
        snapshot: snapshot(at: start), fanControlStatus: .failed("test event"))
    let recovering = StatusWordCalculator.evaluate(
        snapshot: snapshot(at: start.addingTimeInterval(1)), previous: failure, fanControlStatus: .automatic)
    #expect(recovering.recoveryStartedAt == start.addingTimeInterval(1))

    let missing = StatusWordCalculator.evaluate(
        snapshot: snapshot(at: start.addingTimeInterval(59), temperature: nil), previous: recovering)
    #expect(missing.word == .attention(reason: String(localized: "暂无法判断：固定芯片温度暂不可用。")))
    #expect(missing.recoveryStartedAt == nil)
    #expect(missing.holdsClearUntilStable)

    let restartedAt = start.addingTimeInterval(61)
    let restarted = StatusWordCalculator.evaluate(snapshot: snapshot(at: restartedAt), previous: missing)
    #expect(restarted.level == .attention)
    #expect(restarted.recoveryStartedAt == restartedAt)

    let stable = StatusWordCalculator.evaluate(
        snapshot: snapshot(at: restartedAt.addingTimeInterval(60)), previous: restarted)
    #expect(stable.level == .clear)
}
