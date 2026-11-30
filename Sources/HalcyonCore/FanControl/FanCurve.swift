import Foundation
import HalcyonPlatform

/// At `celsius`, the fans run `percent` of the way from their minimum to their maximum speed.
package struct FanCurvePoint: Codable, Hashable, Sendable {
    package var celsius: Double
    package var percent: Double
    package init(celsius: Double, percent: Double) {
        self.celsius = celsius
        self.percent = percent
    }
}

/// Fan speed as a function of one temperature sensor. Halcyon evaluates it after every sample and
/// sends the resulting fixed targets to the helper, so a curve only runs while Halcyon is open.
package struct FanCurve: Codable, Identifiable, Hashable, Sendable {
    static let storageKey = "halcyon.fanCurves.v1"
    /// The snapshot's primary temperature: the hottest chip die.
    package static let primarySensorID = "primary"

    package let id: UUID
    package var name: String
    package var sensorID: String
    package var points: [FanCurvePoint]

    /// The starting point for a new curve: quiet when cool, full speed just below 100 °C.
    package static func template(id: UUID = UUID(), name: String) -> FanCurve {
        FanCurve(
            id: id, name: name, sensorID: primarySensorID,
            points: [
                FanCurvePoint(celsius: 50, percent: 0),
                FanCurvePoint(celsius: 65, percent: 5),
                FanCurvePoint(celsius: 80, percent: 45),
                FanCurvePoint(celsius: 90, percent: 80),
                FanCurvePoint(celsius: 98, percent: 100),
            ])
    }

    /// Linear between points and held at the first or last point beyond them.
    package func percent(at celsius: Double) -> Double {
        Self.percent(at: celsius, points: points)
    }

    package static func percent(at celsius: Double, points: [FanCurvePoint]) -> Double {
        // A valid curve always has points; full speed is the safe answer for one that has none.
        guard let first = points.first, let last = points.last else { return 100 }
        if celsius <= first.celsius { return first.percent }
        if celsius >= last.celsius { return last.percent }
        for (low, high) in zip(points, points.dropFirst()) where celsius <= high.celsius {
            let position = (celsius - low.celsius) / (high.celsius - low.celsius)
            return low.percent + position * (high.percent - low.percent)
        }
        return last.percent
    }

    /// Every fan's target for the output at `celsius`; nil while any fan's range is unknown.
    package func targets(at celsius: Double, for fans: [FanReading]) -> [Int: Int]? {
        FanTargetMath.targets(fraction: percent(at: celsius) / 100, for: fans)
    }

    /// This curve's sensor in `snapshot`; nil when it is missing or unreadable.
    package func reading(in snapshot: HardwareSnapshot?) -> Double? {
        Self.reading(sensorID, in: snapshot)
    }

    package static func reading(_ sensorID: String, in snapshot: HardwareSnapshot?) -> Double? {
        let celsius =
            sensorID == primarySensorID
            ? snapshot?.temperature?.celsius
            : snapshot?.sensors.first { $0.id == sensorID }?.celsius
        guard let celsius, celsius.isFinite else { return nil }
        return celsius
    }

    /// The sensor's display name; one missing from `snapshot` shows its raw source.
    package static func sensorName(_ sensorID: String, in snapshot: HardwareSnapshot?) -> String {
        if sensorID == primarySensorID { return String(localized: "芯片最高温度") }
        if let sensor = snapshot?.sensors.first(where: { $0.id == sensorID }) { return sensor.name }
        guard let colon = sensorID.firstIndex(of: ":") else { return sensorID }
        return String(sensorID[sensorID.index(after: colon)...])
    }

    /// The raw SMC key this curve reads, if any; the sampler only reads such keys on request.
    var smcKey: String? {
        let prefix = "smc:"
        guard sensorID.hasPrefix(prefix) else { return nil }
        return String(sensorID.dropFirst(prefix.count))
    }
}

/// Edits that keep a curve valid: 2–8 points at whole degrees inside 20…110 °C, strictly rising
/// in temperature, with whole percentages that never decrease.
package enum FanCurveEditing {
    package static let temperatureRange: ClosedRange<Double> = 20...110
    package static let pointCount: ClosedRange<Int> = 2...8

    static func isValid(_ points: [FanCurvePoint]) -> Bool {
        guard pointCount.contains(points.count) else { return false }
        for (index, point) in points.enumerated() {
            guard point.celsius.isFinite, point.percent.isFinite,
                temperatureRange.contains(point.celsius), (0...100).contains(point.percent)
            else { return false }
            if index > 0 {
                let previous = points[index - 1]
                guard point.celsius > previous.celsius, point.percent >= previous.percent else {
                    return false
                }
            }
        }
        return true
    }

    /// Moves one point toward `target`, rounded to whole units and held between its neighbors:
    /// at least one degree from each, and no lower or higher than their percentages.
    package static func moving(_ points: [FanCurvePoint], index: Int, to target: FanCurvePoint)
        -> [FanCurvePoint]
    {
        guard points.indices.contains(index), target.celsius.isFinite, target.percent.isFinite else {
            return points
        }
        let previous = index > 0 ? points[index - 1] : nil
        let next = index + 1 < points.count ? points[index + 1] : nil
        let lowest = previous.map { $0.celsius + 1 } ?? temperatureRange.lowerBound
        let highest = next.map { $0.celsius - 1 } ?? temperatureRange.upperBound
        var moved = points
        // Neighbors one degree apart leave the point no room to move sideways.
        if lowest <= highest {
            moved[index].celsius = min(max(target.celsius.rounded(), lowest), highest)
        }
        moved[index].percent = min(
            max(target.percent.rounded(), previous?.percent ?? 0), next?.percent ?? 100)
        return moved
    }

    /// Adds a point at `celsius` with `percent`, or the curve's own value there when nil, held
    /// between its neighbors. Nil when the curve is full or the degree is taken or out of range.
    package static func inserting(_ points: [FanCurvePoint], celsius: Double, percent: Double? = nil)
        -> [FanCurvePoint]?
    {
        guard points.count < pointCount.upperBound, celsius.isFinite else { return nil }
        let degree = celsius.rounded()
        guard temperatureRange.contains(degree), !points.contains(where: { abs($0.celsius - degree) < 1 })
        else { return nil }
        let index = points.firstIndex { $0.celsius > degree } ?? points.count
        let low = index > 0 ? points[index - 1].percent : 0
        let high = index < points.count ? points[index].percent : 100
        let value = (percent.flatMap { $0.isFinite ? $0 : nil } ?? FanCurve.percent(at: degree, points: points))
            .rounded()
        var inserted = points
        inserted.insert(FanCurvePoint(celsius: degree, percent: min(max(value, low), high)), at: index)
        return inserted
    }

    /// Adds a point on the line halfway across the widest gap; nil when nothing fits.
    package static func insertingInWidestGap(_ points: [FanCurvePoint]) -> [FanCurvePoint]? {
        let widest = zip(points, points.dropFirst()).max {
            $0.1.celsius - $0.0.celsius < $1.1.celsius - $1.0.celsius
        }
        guard let widest else { return nil }
        return inserting(points, celsius: (widest.0.celsius + widest.1.celsius) / 2)
    }

    /// Nil when the curve would drop below two points.
    package static func removing(_ points: [FanCurvePoint], at index: Int) -> [FanCurvePoint]? {
        guard points.count > pointCount.lowerBound, points.indices.contains(index) else { return nil }
        var removed = points
        removed.remove(at: index)
        return removed
    }

    package static func hasName(_ name: String, in curves: [FanCurve], excluding id: UUID? = nil) -> Bool {
        curves.contains { $0.id != id && $0.name.caseInsensitiveCompare(name) == .orderedSame }
    }

    /// 「曲线 1」, 「曲线 2」, …: the first name no saved curve uses.
    package static func newName(in curves: [FanCurve]) -> String {
        var number = 1
        while hasName(String(localized: "曲线 \(number)"), in: curves) { number += 1 }
        return String(localized: "曲线 \(number)")
    }

    /// The curves with `curve` saved in place or appended, its name trimmed. Nil when the name is
    /// empty or used by another curve, the sensor is unnamed, or the points are invalid.
    static func saving(_ curve: FanCurve, in curves: [FanCurve]) -> [FanCurve]? {
        var saved = curve
        saved.name = FixedRPMPresetEditing.normalizedName(curve.name)
        guard !saved.name.isEmpty, !hasName(saved.name, in: curves, excluding: curve.id),
            !saved.sensorID.isEmpty, isValid(saved.points)
        else { return nil }
        var updated = curves
        if let index = updated.firstIndex(where: { $0.id == curve.id }) {
            updated[index] = saved
        } else {
            updated.append(saved)
        }
        return updated
    }
}

struct FanCurveStore {
    let defaults: UserDefaults

    init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
    }

    func load() throws -> [FanCurve] {
        guard let stored = defaults.object(forKey: FanCurve.storageKey) else { return [] }
        guard let data = stored as? Data,
            let curves = try? JSONDecoder().decode([FanCurve].self, from: data),
            Set(curves.map(\.id)).count == curves.count,
            curves.allSatisfy({ FanCurveEditing.isValid($0.points) })
        else { throw SavedListError.unreadable }
        return curves
    }

    func write(_ curves: [FanCurve]) throws {
        // Refuse to replace data that has become unreadable since the last load.
        _ = try load()
        let data = try JSONEncoder().encode(curves)
        defaults.set(data, forKey: FanCurve.storageKey)
        guard defaults.data(forKey: FanCurve.storageKey) == data else {
            throw SavedListError.writeNotAccepted
        }
    }
}
