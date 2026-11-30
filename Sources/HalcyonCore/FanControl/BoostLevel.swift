import Foundation
import HalcyonPlatform

/// Target arithmetic for fixed-RPM requests. The helper re-checks every target against the fan's limits.
package enum FanTargetMath {
    static let step = 100

    /// Rounds to the nearest `step` RPM, then clamps into the supported range.
    package static func rounded(_ raw: Double, in range: ClosedRange<Int>) -> Int {
        guard raw.isFinite else { return range.lowerBound }
        let rounded = Int((raw / Double(step)).rounded()) * step
        return min(max(rounded, range.lowerBound), range.upperBound)
    }

    /// The RPM at `fraction` of the way from the minimum to the maximum.
    package static func target(fraction: Double, in range: ClosedRange<Int>) -> Int {
        let span = Double(range.upperBound - range.lowerBound)
        return rounded(Double(range.lowerBound) + fraction * span, in: range)
    }

    /// Each fan's target at `fraction` of its own range; nil while any range is unknown.
    static func targets(fraction: Double, for fans: [FanReading]) -> [Int: Int]? {
        guard !fans.isEmpty else { return nil }
        var targets: [Int: Int] = [:]
        targets.reserveCapacity(fans.count)
        for fan in fans {
            guard let range = FixedRPMPresetEditing.range(for: fan) else { return nil }
            targets[fan.id] = target(fraction: fraction, in: range)
        }
        return targets
    }

    /// Maps a target to another fan's range at the same position; identical ranges copy it exactly.
    static func mapped(_ value: Int, from source: ClosedRange<Int>, to destination: ClosedRange<Int>)
        -> Int
    {
        if source == destination { return min(max(value, source.lowerBound), source.upperBound) }
        let span = source.upperBound - source.lowerBound
        let fraction = span == 0 ? 1 : Double(value - source.lowerBound) / Double(span)
        let mapped =
            Double(destination.lowerBound)
            + min(max(fraction, 0), 1) * Double(destination.upperBound - destination.lowerBound)
        return min(max(Int(mapped.rounded()), destination.lowerBound), destination.upperBound)
    }
}

package enum BoostLevel: Int, CaseIterable, Codable, Sendable {
    case balanced = 50
    case strong = 75
    case full = 100

    var fraction: Double { Double(rawValue) / 100 }

    package var title: String {
        switch self {
        case .balanced: String(localized: "均衡")
        case .strong: String(localized: "强劲")
        case .full: String(localized: "全速")
        }
    }

    /// Each fan's target at this share of its own range; nil while any range is unknown.
    package func targets(for fans: [FanReading]) -> [Int: Int]? {
        FanTargetMath.targets(fraction: fraction, for: fans)
    }
}
