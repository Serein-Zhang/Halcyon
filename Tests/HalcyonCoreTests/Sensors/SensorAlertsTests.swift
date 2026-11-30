import Foundation
import HalcyonPlatform
import Testing
@testable import HalcyonCore

@Test func sensorThresholdCooldownIsIndependentAndRequiresValidReadings() {
    var policy = SensorThresholdPolicy()
    let now = Date(timeIntervalSinceReferenceDate: 10_000)
    let limits = ["a": 50.0, "b": 70.0]
    #expect(policy.triggered(values: ["a": 50, "b": 69], thresholds: limits, now: now) == ["a"])
    #expect(policy.triggered(values: ["a": 51, "b": 70], thresholds: limits, now: now.addingTimeInterval(1)) == ["b"])
    #expect(policy.triggered(values: ["a": 51, "b": .nan], thresholds: limits, now: now.addingTimeInterval(599)).isEmpty)
    #expect(policy.triggered(values: ["a": 51, "b": 71], thresholds: limits, now: now.addingTimeInterval(600)) == ["a"])
    #expect(policy.triggered(values: ["a": 51, "b": 71], thresholds: limits, now: now.addingTimeInterval(601)) == ["b"])
}

private func fan(_ rpm: Double?, target: Double? = 2400) -> FanReadings {
    .available([FanReading(id: 0, rpm: rpm, minimumRPM: 2000, maximumRPM: 7000, targetRPM: target)])
}

@Test func fanAnomaliesRequireThirtyContinuousSeconds() {
    var policy = FanAnomalyPolicy()
    let start = Date(timeIntervalSinceReferenceDate: 0)
    for second in stride(from: 0, through: 25, by: 5) {
        #expect(policy.evaluate(fan(999), now: start.addingTimeInterval(Double(second)), interval: 5).isEmpty)
    }
    #expect(policy.evaluate(fan(999), now: start.addingTimeInterval(30), interval: 5) == [.slow(0)])
    #expect(policy.evaluate(fan(999), now: start.addingTimeInterval(35), interval: 5).isEmpty)
    #expect(policy.evaluate(fan(999, target: 1000), now: start.addingTimeInterval(40), interval: 5).isEmpty)
    for second in stride(from: 45, through: 70, by: 5) {
        #expect(policy.evaluate(fan(nil), now: start.addingTimeInterval(Double(second)), interval: 5).isEmpty)
    }
    #expect(policy.evaluate(fan(nil), now: start.addingTimeInterval(75), interval: 5) == [.unavailable(0)])
    #expect(policy.evaluate(.fanless, now: start.addingTimeInterval(80), interval: 5).isEmpty)
    #expect(policy.evaluate(.unavailable, now: start.addingTimeInterval(100), interval: 5).isEmpty)
    #expect(policy.evaluate(.unavailable, now: start.addingTimeInterval(130), interval: 5).isEmpty)
}

@Test func aSkippedFanSampleResetsTheUnavailableAnomalyTimer() {
    var policy = FanAnomalyPolicy()
    let start = Date(timeIntervalSinceReferenceDate: 0)
    #expect(policy.evaluate(.unavailable, now: start, interval: 5).isEmpty)
    #expect(policy.evaluate(.notSampled, now: start.addingTimeInterval(5), interval: 5).isEmpty)
    for second in stride(from: 10, through: 35, by: 5) {
        #expect(policy.evaluate(.unavailable, now: start.addingTimeInterval(Double(second)), interval: 5).isEmpty)
    }
    #expect(policy.evaluate(.unavailable, now: start.addingTimeInterval(40), interval: 5) == [.unavailable(nil)])
}
