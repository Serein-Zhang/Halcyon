import Foundation

/// Shared by full charts and sparklines; gaps and invalid samples never set the fitted origin.
enum ChartTimeDomain {
    static func fitted(
        _ window: ClosedRange<Date>, firstSample: Date?, enabled: Bool
    ) -> ClosedRange<Date> {
        guard enabled, let firstSample, firstSample > window.lowerBound,
            firstSample < window.upperBound else { return window }
        return firstSample...window.upperBound
    }

    static func startLabel(for domain: ClosedRange<Date>) -> String {
        let formatter = DateComponentsFormatter()
        let duration = domain.upperBound.timeIntervalSince(domain.lowerBound)
        formatter.allowedUnits = duration >= 3_600 ? [.hour, .minute] : duration >= 60 ? [.minute] : [.second]
        formatter.unitsStyle = .short
        formatter.maximumUnitCount = 1
        return "−" + (formatter.string(from: duration) ?? "")
    }
}
