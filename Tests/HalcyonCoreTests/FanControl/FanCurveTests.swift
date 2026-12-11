import HalcyonTestSupport
import Foundation
import HalcyonPlatform
import Testing

@testable import HalcyonCore

/// Two fans with the Mac17,9 range 2317…7826 RPM.
private let fans = [
    FanReading(id: 0, rpm: 3800, minimumRPM: 2317, maximumRPM: 7826),
    FanReading(id: 1, rpm: 3800, minimumRPM: 2317, maximumRPM: 7826),
]

/// 50 °C → 0 %, 65 → 5, 80 → 45, 90 → 80, 98 → 100.
private let template = FanCurve.template(name: "默认").points

private func point(_ celsius: Double, _ percent: Double) -> FanCurvePoint {
    FanCurvePoint(celsius: celsius, percent: percent)
}

private let start = Date(timeIntervalSinceReferenceDate: 1_000)
private func at(_ seconds: TimeInterval) -> Date { start.addingTimeInterval(seconds) }

@Test func curvesInterpolateBetweenPointsAndHoldBeyondThem() {
    let curve = FanCurve.template(name: "默认")
    #expect(curve.percent(at: 30) == 0)
    #expect(curve.percent(at: 50) == 0)
    #expect(curve.percent(at: 57.5) == 2.5)
    #expect(curve.percent(at: 72.5) == 25)
    #expect(curve.percent(at: 85) == 62.5)
    #expect(curve.percent(at: 98) == 100)
    #expect(curve.percent(at: 120) == 100)

    // A share of each fan's own range, in whole hundreds.
    #expect(curve.targets(at: 40, for: fans) == [0: 2317, 1: 2317])
    #expect(curve.targets(at: 85, for: fans) == [0: 5800, 1: 5800])
    #expect(curve.targets(at: 105, for: fans) == [0: 7800, 1: 7800])
    #expect(curve.targets(at: 85, for: [FanReading(id: 0, rpm: nil, minimumRPM: nil, maximumRPM: 7826)]) == nil)
    #expect(curve.targets(at: 85, for: []) == nil)
}

@Test func curvesReadTheirOwnSensor() {
    let snapshot = HardwareSnapshot(
        model: "Mac17,9", pressure: .nominal,
        temperature: TemperatureReading(label: "PMU tdie 最高读数", celsius: 71),
        fans: .available(fans),
        sensors: [
            TemperatureSensor(
                id: "hid:NAND CH0 temp", name: "固态硬盘 NAND CH0", source: "NAND CH0 temp",
                group: .storage, celsius: 44)
        ])
    var curve = FanCurve.template(name: "默认")
    #expect(curve.reading(in: snapshot) == 71)
    curve.sensorID = "hid:NAND CH0 temp"
    #expect(curve.reading(in: snapshot) == 44)
    #expect(FanCurve.sensorName(curve.sensorID, in: snapshot) == "固态硬盘 NAND CH0")
    curve.sensorID = "smc:TB0T"
    #expect(curve.reading(in: snapshot) == nil)
    #expect(curve.reading(in: nil) == nil)
    #expect(FanCurve.sensorName(curve.sensorID, in: snapshot) == "TB0T")
    #expect(curve.smcKey == "TB0T")
}

@Test func curvePointsMustRiseInTemperatureAndNeverFallInOutput() {
    #expect(FanCurveEditing.isValid(template))
    #expect(!FanCurveEditing.isValid([point(50, 0)]))
    #expect(!FanCurveEditing.isValid((0..<9).map { point(30 + Double($0) * 5, 50) }))
    #expect(!FanCurveEditing.isValid([point(50, 0), point(50, 10)]))
    #expect(!FanCurveEditing.isValid([point(50, 20), point(60, 10)]))
    #expect(!FanCurveEditing.isValid([point(15, 0), point(60, 10)]))
    #expect(!FanCurveEditing.isValid([point(50, 0), point(60, 101)]))
    #expect(!FanCurveEditing.isValid([point(50, .nan), point(60, 10)]))
    #expect(FanCurveEditing.isValid([point(20, 0), point(110, 0)]))
}

@Test func draggedPointsStayBetweenTheirNeighbors() {
    // 80 °C / 45 % sits between 65 / 5 and 90 / 80.
    func moved(_ target: FanCurvePoint) -> FanCurvePoint {
        FanCurveEditing.moving(template, index: 2, to: target)[2]
    }
    #expect(moved(point(40, 45)) == point(66, 45))
    #expect(moved(point(95, 45)) == point(89, 45))
    #expect(moved(point(80, 95)) == point(80, 80))
    #expect(moved(point(80, 1)) == point(80, 5))
    #expect(moved(point(72.4, 33.6)) == point(72, 34))

    // The ends stop at the axes.
    #expect(FanCurveEditing.moving(template, index: 0, to: point(10, -5))[0] == point(20, 0))
    #expect(FanCurveEditing.moving(template, index: 4, to: point(130, 120))[4] == point(110, 100))

    // Only the dragged point moves, and the curve stays valid.
    let dragged = FanCurveEditing.moving(template, index: 2, to: point(40, 95))
    #expect(dragged.enumerated().allSatisfy { $0.offset == 2 || $0.element == template[$0.offset] })
    #expect(FanCurveEditing.isValid(dragged))
    #expect(FanCurveEditing.moving(template, index: 2, to: point(.nan, 50)) == template)
    #expect(FanCurveEditing.moving(template, index: 9, to: point(70, 50)) == template)
}

@Test func pointsAreAddedOnFreeDegreesAndNeverBelowTwo() throws {
    let added = try #require(FanCurveEditing.inserting(template, celsius: 72.4))
    #expect(added.count == 6)
    #expect(added[2] == point(72, 24))
    #expect(FanCurveEditing.isValid(added))
    // A requested output is held between the neighbors.
    #expect(FanCurveEditing.inserting(template, celsius: 70, percent: 90)?[2] == point(70, 45))
    #expect(FanCurveEditing.inserting(template, celsius: 65.3) == nil)
    #expect(FanCurveEditing.inserting(template, celsius: 10) == nil)
    let full = (0..<8).map { point(30 + Double($0) * 10, Double($0) * 10) }
    #expect(FanCurveEditing.inserting(full, celsius: 35) == nil)

    let gap = [point(40, 0), point(60, 20), point(100, 100)]
    #expect(FanCurveEditing.insertingInWidestGap(gap)?[2] == point(80, 60))
    #expect(FanCurveEditing.insertingInWidestGap([point(60, 0), point(61, 100)]) == nil)

    #expect(FanCurveEditing.removing(template, at: 1)?.map(\.celsius) == [50, 80, 90, 98])
    #expect(FanCurveEditing.removing([point(40, 0), point(60, 20)], at: 0) == nil)
}

@Test func curvesSaveByIdWithUniqueTrimmedNames() throws {
    let first = FanCurve.template(name: "安静")
    let saved = try #require(FanCurveEditing.saving(first, in: []))
    var renamed = saved[0]
    renamed.name = "  夜间 \n"
    let updated = try #require(FanCurveEditing.saving(renamed, in: saved))
    #expect(updated.map(\.id) == [first.id])
    #expect(updated[0].name == "夜间")

    var second = FanCurve.template(name: " 夜间 ")
    #expect(FanCurveEditing.saving(second, in: updated) == nil)
    second.name = ""
    #expect(FanCurveEditing.saving(second, in: updated) == nil)
    second.name = "工作"
    second.points = [point(50, 0)]
    #expect(FanCurveEditing.saving(second, in: updated) == nil)
    let firstDefault = String(localized: "曲线 \(1)")
    let secondDefault = String(localized: "曲线 \(2)")
    #expect(FanCurveEditing.newName(in: updated) == firstDefault)
    #expect(FanCurveEditing.newName(in: [FanCurve.template(name: firstDefault)]) == secondDefault)
}

@Test func unreadableOrInvalidCurveDataIsNotOverwritten() throws {
    let isolatedDefaults = IsolatedDefaults(prefix: "halcyon.tests.curves")
    defer { isolatedDefaults.remove() }
    let defaults = isolatedDefaults.defaults
    let store = FanCurveStore(defaults: defaults)
    let curves = [FanCurve.template(name: "安静")]
    try store.write(curves)
    #expect(try store.load() == curves)

    var broken = FanCurve.template(name: "坏")
    broken.points = [point(60, 50), point(50, 60)]
    let invalid = try JSONEncoder().encode([broken])
    defaults.set(invalid, forKey: FanCurve.storageKey)
    #expect(throws: SavedListError.self) { try store.load() }
    #expect(throws: SavedListError.self) { try store.write(curves) }
    #expect(defaults.data(forKey: FanCurve.storageKey) == invalid)
}

/// One sample with fixed output targets, so only the rules under test decide.
private func decide(
    _ governor: inout FanCurveGovernor, _ celsius: Double?, at seconds: TimeInterval,
    _ targets: [Int: Int]?
) -> FanCurveGovernor.Decision {
    governor.decide(celsius: celsius, at: at(seconds)) { _ in targets }
}

@Test func governorSmoothsOverTheSampleIntervalAndRestartsAfterAGap() throws {
    var governor = FanCurveGovernor(applied: [0: 4000], celsius: 60, at: at(0))
    #expect(governor.smoothed == 60)
    _ = decide(&governor, 70, at: 10, [0: 4000])
    let afterTen = 60 + 10 * (1 - exp(-1.0))
    let first = try #require(governor.smoothed)
    #expect(abs(first - afterTen) < 1e-9)
    _ = decide(&governor, 70, at: 12, [0: 4000])
    let afterTwelve = afterTen + (1 - exp(-0.2)) * (70 - afterTen)
    let second = try #require(governor.smoothed)
    #expect(abs(second - afterTwelve) < 1e-9)
    // An unreadable sample drops the history; the next reading starts afresh.
    _ = decide(&governor, nil, at: 14, nil)
    #expect(governor.smoothed == nil)
    _ = decide(&governor, 50, at: 16, [0: 4000])
    #expect(governor.smoothed == 50)
}

@Test func governorSendsLargeRisesAtOnceAndSmallOnesOnceTheyLast() {
    var governor = FanCurveGovernor(applied: [0: 4000, 1: 4000], celsius: 70, at: at(0))
    #expect(decide(&governor, 70, at: 1, [0: 4000, 1: 4000]) == .hold)
    // 300 RPM higher goes at once, but never within 5 s of the last request.
    #expect(decide(&governor, 70, at: 3, [0: 4300, 1: 4300]) == .hold)
    #expect(decide(&governor, 70, at: 5, [0: 4300, 1: 4300]) == .send([0: 4300, 1: 4300]))
    governor.didApply([0: 4300, 1: 4300], celsius: 70, at: at(5))
    // Less than 300 higher goes once it has lasted 20 s.
    #expect(decide(&governor, 70, at: 10, [0: 4500, 1: 4500]) == .hold)
    #expect(decide(&governor, 70, at: 29, [0: 4400, 1: 4400]) == .hold)
    #expect(decide(&governor, 70, at: 30, [0: 4500, 1: 4500]) == .send([0: 4500, 1: 4500]))

    // Falling back to the targets sent restarts the wait.
    var interrupted = FanCurveGovernor(applied: [0: 4000], celsius: 70, at: at(0))
    #expect(decide(&interrupted, 70, at: 10, [0: 4200]) == .hold)
    #expect(decide(&interrupted, 70, at: 20, [0: 4000]) == .hold)
    #expect(decide(&interrupted, 70, at: 30, [0: 4200]) == .hold)
    #expect(decide(&interrupted, 70, at: 49, [0: 4100]) == .hold)
    #expect(decide(&interrupted, 70, at: 50, [0: 4100]) == .send([0: 4100]))
}

@Test func governorLowersOnlyAfterTheSmoothedReadingClearlyFalls() {
    // Readings two degrees lower never take the smoothed reading three below.
    var slight = FanCurveGovernor(applied: [0: 5000], celsius: 80, at: at(0))
    #expect(decide(&slight, 78, at: 100, [0: 4800]) == .hold)

    // A larger drop goes 20 s after the last request: at 10 s the smoothed reading is already
    // 73.7 °C, but it waits.
    var governor = FanCurveGovernor(applied: [0: 5000], celsius: 80, at: at(0))
    #expect(decide(&governor, 70, at: 10, [0: 4000]) == .hold)
    #expect(decide(&governor, 70, at: 20, [0: 4000]) == .send([0: 4000]))
}

@Test func governorRetriesARefusalOnlyAfterTheMinimumInterval() {
    var governor = FanCurveGovernor(applied: [0: 4000], celsius: 70, at: at(0))
    #expect(decide(&governor, 70, at: 5, [0: 4500]) == .send([0: 4500]))
    // The helper refused, so nothing was applied; the next samples wait out the interval.
    #expect(decide(&governor, 70, at: 7, [0: 4500]) == .hold)
    #expect(decide(&governor, 70, at: 10, [0: 4500]) == .send([0: 4500]))
}

@Test func governorReleasesAfterTenSecondsWithoutAReading() {
    var governor = FanCurveGovernor(applied: [0: 4000], celsius: 70, at: at(0))
    #expect(decide(&governor, nil, at: 2, nil) == .hold)
    #expect(decide(&governor, nil, at: 9, nil) == .hold)
    #expect(decide(&governor, nil, at: 10, nil) == .release)

    // A reading in between starts the count again.
    var recovered = FanCurveGovernor(applied: [0: 4000], celsius: 70, at: at(0))
    #expect(decide(&recovered, nil, at: 8, nil) == .hold)
    #expect(decide(&recovered, 70, at: 9, [0: 4000]) == .hold)
    #expect(decide(&recovered, nil, at: 18, nil) == .hold)
    #expect(decide(&recovered, nil, at: 19, nil) == .release)
}
