import Foundation
import Testing

@testable import HalcyonUI

@Test func yAxisTicksCoverShiftedRangesThatPreviouslyLostAllLabels() {
    for range in [-9.9...17.1, 0.9...5.1, 93.3...106.1, 0...80, -0.0099...0.0171] {
        let ticks = YAxisDomainCalculator.ticks(for: range)
        #expect((3...4).contains(ticks.count))
        #expect(ticks.allSatisfy(range.contains))
    }
}

@Test func yAxisTicksRemainFiniteOrderedBoundedAndEvenAcrossRandomUnits() {
    var generator = TickDomainGenerator()
    // Celsius, Fahrenheit, RPM, watts and byte rates exercise different offsets and magnitudes.
    let units: [(scale: Double, offset: Double)] = [(1, 0), (1.8, 32), (100, 0), (0.1, 0), (1_024, 0)]
    var denseAxes = 0
    var totalAxes = 0
    for _ in 0..<2_000 {
        let magnitude = pow(10, Double(Int.random(in: -9...12, using: &generator)))
        let lower = Double.random(in: -100...100, using: &generator) * magnitude
        let width = Double.random(in: 0.01...100, using: &generator) * magnitude
        for unit in units {
            let range = (lower * unit.scale + unit.offset)...((lower + width) * unit.scale + unit.offset)
            for maximum in [2, 3, 4, 6] {
                let ticks = YAxisDomainCalculator.ticks(for: range, maximumCount: maximum)
                #expect((2...maximum).contains(ticks.count))
                #expect(ticks.allSatisfy { $0.isFinite && range.contains($0) })
                #expect(zip(ticks, ticks.dropFirst()).allSatisfy { $0 < $1 })
                if ticks.count >= 3 {
                    let step = ticks[1] - ticks[0]
                    let tolerance = max(abs(range.lowerBound), abs(range.upperBound)) * 1e-12
                    #expect(zip(ticks, ticks.dropFirst()).allSatisfy { abs(($1 - $0) - step) <= tolerance })
                }
                if maximum == 4 {
                    totalAxes += 1
                    if ticks.count >= 3 { denseAxes += 1 }
                }
            }
        }
    }
    #expect(denseAxes > totalAxes * 95 / 100, "Ordinary telemetry domains should usually have 3–4 ticks")
}

@Test func yAxisTicksHandleRepresentableLimitsAndCollapsedDomains() {
    let limit = Double.greatestFiniteMagnitude
    let tiny = Double.leastNonzeroMagnitude
    for range in [-limit...limit, limit.nextDown...limit, -limit...(-limit).nextUp,
                  0...tiny, -tiny...tiny, 1...1.nextUp, -1...(-1).nextUp] {
        let ticks = YAxisDomainCalculator.ticks(for: range)
        #expect((2...4).contains(ticks.count))
        #expect(ticks.allSatisfy { $0.isFinite && range.contains($0) })
        #expect(zip(ticks, ticks.dropFirst()).allSatisfy { $0 < $1 })
    }
    for value in [-limit, -1, 0, 1, limit] {
        let ticks = YAxisDomainCalculator.ticks(for: value...value)
        #expect(ticks.count == 2)
        #expect(ticks.allSatisfy { $0.isFinite })
        #expect(ticks[0] < ticks[1])
        #expect(ticks.contains(value))
    }
    #expect(YAxisDomainCalculator.ticks(for: 0...1, maximumCount: 0).isEmpty)
    #expect(YAxisDomainCalculator.ticks(for: 0...1, maximumCount: 1) == [0])
    #expect(YAxisDomainCalculator.ticks(for: 0...Double.infinity).isEmpty)
}

private struct TickDomainGenerator: RandomNumberGenerator {
    private var state: UInt64 = 0x4841_4C43_594F_4E

    mutating func next() -> UInt64 {
        state = state &* 6_364_136_223_846_793_005 &+ 1_442_695_040_888_963_407
        return state
    }
}

@Test func yAxisPercentageAxisUsesFixedRangeAndThreeTicks() {
    let now = Date(timeIntervalSince1970: 1_000)
    let percentage = YAxisDomainCalculator.update(
        values: [-20, 40, 125], now: now,
        previous: YAxisDomainState(range: 10...70), scale: .percentage)
    #expect(percentage.range == 0...100)
    #expect(YAxisDomainCalculator.ticks(for: percentage.range, scale: .percentage) == [0, 50, 100])
    #expect(YAxisDomainCalculator.ticks(for: 5...17, maximumCount: 3).count <= 3)
}

@Test func yAxisAutomaticScaleTicksMatchDirectAlgorithm() {
    let range = -9.9...17.1
    let scale = LiveChartScale.automatic(minimumSpan: 1)
    #expect(YAxisDomainCalculator.ticks(for: range, scale: scale) == YAxisDomainCalculator.ticks(for: range))
}

@Test func yAxisAutomaticScaleKeepsSingleTemperatureSampleAwayFromZero() {
    let state = YAxisDomainCalculator.update(
        values: [87], now: Date(timeIntervalSince1970: 1_500),
        scale: .automatic(minimumSpan: 6))
    #expect(state.range.contains(87))
    #expect(!state.range.contains(0))
}

@Test func yAxisExpandsImmediatelyAndWaitsBeforeLargeShrink() {
    let start = Date(timeIntervalSince1970: 2_000)
    let scale = LiveChartScale.automatic(minimumSpan: 1, floor: 0)
    let initial = YAxisDomainState(range: 0...100)

    let expanded = YAxisDomainCalculator.update(
        values: [0, 150], now: start, previous: initial, scale: scale)
    #expect(expanded.range.upperBound > initial.range.upperBound)
    #expect(expanded.shrinkStartedAt == nil)

    let pending = YAxisDomainCalculator.update(
        values: [20, 40], now: start, previous: initial, scale: scale)
    #expect(pending.range == initial.range)
    #expect(pending.shrinkRange != nil)

    let beforeDelay = YAxisDomainCalculator.update(
        values: [20, 40], now: start.addingTimeInterval(29), previous: pending, scale: scale)
    #expect(beforeDelay.range == initial.range)

    let afterDelay = YAxisDomainCalculator.update(
        values: [20, 40], now: start.addingTimeInterval(30), previous: beforeDelay, scale: scale)
    #expect(afterDelay.range != initial.range)
    #expect(afterDelay.shrinkStartedAt == nil)
}

@Test func yAxisDoesNotShrinkForChangesOfTwentyPercentOrLess() {
    let now = Date(timeIntervalSince1970: 3_000)
    let scale = LiveChartScale.automatic(minimumSpan: 1, floor: 0)
    let initial = YAxisDomainState(range: 0...100)
    let afterThirtySeconds = YAxisDomainCalculator.update(
        values: [0, 90], now: now.addingTimeInterval(30), previous: initial, scale: scale)
    #expect(afterThirtySeconds.range == initial.range)
    #expect(afterThirtySeconds.shrinkStartedAt == nil)
}
