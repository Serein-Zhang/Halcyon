import Foundation

/// A selectable telemetry history span from 30 seconds through 365 days.
package struct TelemetryRange: Hashable, Sendable, Identifiable {
    package let seconds: Int

    package var id: Int { seconds }

    package init(seconds: Int) {
        self.seconds = min(max(seconds, 30), 31_536_000)
    }

    package static let presets: [TelemetryRange] = [30, 60, 300, 900, 1_800, 3_600, 86_400]
        .map(TelemetryRange.init(seconds:))

    /// A localized compact label suitable for a range picker.
    package var title: String { Self.title(forSeconds: seconds) }

    package static func title(forSeconds seconds: Int) -> String {
        if seconds >= 172_800, seconds.isMultiple(of: 86_400) {
            return String(localized: "\(seconds / 86_400) 天")
        }
        if seconds >= 3_600, seconds.isMultiple(of: 3_600) {
            return String(localized: "\(seconds / 3_600) 小时")
        }
        if seconds >= 60, seconds.isMultiple(of: 60) {
            return String(localized: "\(seconds / 60) 分钟")
        }
        return String(localized: "\(seconds) 秒")
    }

    /// A localized negative offset suitable for a chart's leftmost time-axis tick.
    package var startLabel: String { Self.startLabel(forSeconds: seconds) }

    package static func startLabel(forSeconds seconds: Int) -> String {
        "−" + title(forSeconds: seconds)
    }
}

/// Query bounds and chart presentation metadata for a telemetry history range.
package struct TelemetryChartWindow: Sendable {
    package let start: Date
    package let end: Date
    package let domain: ClosedRange<Date>
    package let limitedByHistory: Bool
    /// Exclusive upper edge for archived points; the in-memory series owns this instant.
    package let archiveEnd: Date?
    package let startLabel: String

    package init(
        start: Date, end: Date, limitedByHistory: Bool, archiveEnd: Date?, startLabel: String
    ) {
        self.start = start
        self.end = end
        domain = start...end
        self.limitedByHistory = limitedByHistory
        self.archiveEnd = archiveEnd
        self.startLabel = startLabel
    }
}
