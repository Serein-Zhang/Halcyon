import Foundation

/// Pure, deterministic axis range calculation. Percentages are fixed; other units expand as soon
/// as needed and shrink only after a >20% reduction has remained eligible for 30 seconds.
package enum YAxisDomainCalculator {
    package static let shrinkDelay: TimeInterval = 30
    package static let minimumShrinkFraction = 0.20
    package static let maximumTickCount = 4

    /// Only nearby warning thresholds belong in the local data domain. Do not flatten a cool,
    /// stable series merely to display a distant upper warning limit.
    package static func visibleThreshold(
        _ threshold: Double?, low: Double, high: Double, scale: LiveChartScale
    ) -> Double? {
        guard let threshold, threshold.isFinite, low.isFinite, high.isFinite, low <= high else { return nil }
        let minimumSpan: Double
        switch scale {
        case .percentage:
            guard (0...100).contains(threshold) else { return nil }
            minimumSpan = 0
        case .automatic(let requested, _):
            minimumSpan = requested.isFinite ? max(requested, 0) : 0
        }
        return threshold - high <= max((high - low) * 0.5, minimumSpan) ? threshold : nil
    }

    package static func update(
        values: [Double], now: Date, previous: YAxisDomainState? = nil,
        scale: LiveChartScale, threshold: Double? = nil
    ) -> YAxisDomainState {
        if case .percentage = scale {
            return YAxisDomainState(range: 0...100)
        }

        guard case .automatic(let requestedMinimumSpan, let floor) = scale else {
            return YAxisDomainState(range: previous?.range ?? 0...1)
        }
        let minimumSpan = requestedMinimumSpan.isFinite ? max(requestedMinimumSpan, 0) : 0
        var low = Double.infinity
        var high = -Double.infinity
        for value in values where value.isFinite {
            low = min(low, value)
            high = max(high, value)
        }
        if let threshold = visibleThreshold(threshold, low: low, high: high, scale: scale) {
            low = min(low, threshold)
            high = max(high, threshold)
        }
        guard low.isFinite, high.isFinite else {
            return previous ?? YAxisDomainState(range: 0...max(minimumSpan, 1))
        }
        let candidate = niceRange(low: low, high: high, minimumSpan: minimumSpan, floor: floor)
        guard let previous else { return YAxisDomainState(range: candidate) }

        let expandsLower = candidate.lowerBound < previous.range.lowerBound
        let expandsUpper = candidate.upperBound > previous.range.upperBound
        if expandsLower || expandsUpper {
            let expandedLower = min(candidate.lowerBound, previous.range.lowerBound)
            let expandedUpper = max(candidate.upperBound, previous.range.upperBound)
            return YAxisDomainState(range: expandedLower...expandedUpper)
        }

        let previousSpan = previous.range.upperBound - previous.range.lowerBound
        let candidateSpan = candidate.upperBound - candidate.lowerBound
        guard previousSpan.isFinite, previousSpan > 0,
            candidateSpan < previousSpan * (1 - minimumShrinkFraction)
        else {
            return YAxisDomainState(range: previous.range)
        }

        // Jitter between two eligible nice ranges must not restart the 30-second clock.
        // Retain the union so the eventual shrink still contains every intervening sample.
        let pending: ClosedRange<Double>
        let startedAt: Date
        if let existing = previous.shrinkRange, let start = previous.shrinkStartedAt,
            now >= start
        {
            pending = min(existing.lowerBound, candidate.lowerBound)...max(existing.upperBound, candidate.upperBound)
            startedAt = start
        } else {
            pending = candidate
            startedAt = now
        }
        guard pending.upperBound - pending.lowerBound < previousSpan * (1 - minimumShrinkFraction) else {
            return YAxisDomainState(range: previous.range, shrinkRange: candidate, shrinkStartedAt: now)
        }
        guard now.timeIntervalSince(startedAt) >= shrinkDelay else {
            return YAxisDomainState(
                range: previous.range, shrinkRange: pending, shrinkStartedAt: startedAt)
        }
        return YAxisDomainState(range: pending)
    }

    package static func ticks(for range: ClosedRange<Double>, scale: LiveChartScale) -> [Double] {
        switch scale {
        case .percentage:
            return [0, 50, 100]
        case .automatic(_, _):
            return ticks(for: range)
        }
    }

    package static func ticks(
        for range: ClosedRange<Double>, maximumCount: Int = maximumTickCount
    ) -> [Double] {
        guard range.lowerBound.isFinite, range.upperBound.isFinite, maximumCount > 0 else { return [] }
        if maximumCount == 1 { return [range.lowerBound] }
        // A collapsed domain still needs a visible axis. At the representable limits only one
        // neighbouring value is finite; the chart expands its domain to include these ticks.
        guard range.lowerBound < range.upperBound else {
            let value = range.lowerBound
            return value.nextUp.isFinite ? [value, value.nextUp] : [value.nextDown, value]
        }
        let span = range.upperBound - range.lowerBound
        // Subtraction can overflow even when both bounds are finite. In that case (or when
        // decimal steps underflow), the two finite endpoints remain a valid axis.
        let power = pow(10, floor(log10(span / Double(maximumCount - 1))))
        var twoTicks: [Double]?
        // Intermediate nice steps cover shifted ranges where a decade step yields five ticks
        // but the next step yields only two. Prefer 3–4; never discard a usable pair.
        for factor in [0.1, 0.2, 0.25, 0.5, 1, 1.5, 2, 2.5, 3, 4, 5, 7.5, 10] {
            let step = factor * power
            guard step.isFinite, step > 0 else { continue }
            let first = ceil(range.lowerBound / step)
            let last = floor(range.upperBound / step)
            let count = last - first + 1
            guard count >= 2, count <= Double(maximumCount) else { continue }
            let ticks = (0..<Int(count)).map { (first + Double($0)) * step }
            guard ticks.allSatisfy({ $0.isFinite && range.contains($0) }),
                zip(ticks, ticks.dropFirst()).allSatisfy({ $0 < $1 })
            else { continue }
            if ticks.count >= min(3, maximumCount) { return ticks }
            twoTicks = ticks
        }
        return twoTicks ?? [range.lowerBound, range.upperBound]
    }

    private static func niceRange(
        low: Double, high: Double, minimumSpan: Double, floor minimumBound: Double?
    ) -> ClosedRange<Double> {
        let rawSpan = max(high - low, minimumSpan)
        let span = rawSpan > 0 ? rawSpan : max(minimumSpan, 1)
        let padding = max(span * 0.08, minimumSpan * 0.05)
        let finiteFloor = minimumBound.flatMap { $0.isFinite ? $0 : nil }
        let rawLower = max(low - padding, finiteFloor ?? -.infinity)
        let rawUpper = max(high + padding, rawLower + max(minimumSpan, 1e-9))
        let step = niceStep((rawUpper - rawLower) / Double(maximumTickCount - 1))
        let lower = max(finiteFloor ?? -.infinity, Foundation.floor(rawLower / step) * step)
        let upper = max(ceil(rawUpper / step) * step, lower + step)
        return lower...upper
    }

    private static func niceStep(_ raw: Double) -> Double {
        guard raw.isFinite, raw > 0 else { return 1 }
        let power = pow(10, floor(log10(raw)))
        let normalized = raw / power
        let step: Double
        if normalized <= 1 { step = 1 }
        else if normalized <= 2 { step = 2 }
        else if normalized <= 5 { step = 5 }
        else { step = 10 }
        return step * power
    }
}
