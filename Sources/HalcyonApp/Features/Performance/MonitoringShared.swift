import Foundation
import HalcyonCore
import HalcyonUI
import SwiftUI

// Shared by the three monitoring pages (性能、散热、电源) so their rows, chart windows and notes
// read the same way. Page-specific views stay in their own folders.

/// The time window a monitoring chart shows: the chosen range, never longer than the history.
struct MonitoringChartWindow {
    let start: Date
    let end: Date
    /// Minutes actually shown, after the history limit.
    let minutes: Int
    /// The chosen range is longer than the retained history, so the chart is shorter than asked.
    let limitedByHistory: Bool

    init(history: TelemetryHistory, minutes requested: Int, historyLength: HistoryLength) {
        end = history.latest?.date ?? Date()
        minutes = min(requested, historyLength.rawValue)
        start = end.addingTimeInterval(-Double(minutes) * 60)
        limitedByHistory = requested > historyLength.rawValue
    }

    init(history: TelemetryHistory, range: ChartRange, historyLength: HistoryLength) {
        self.init(history: history, minutes: range.rawValue, historyLength: historyLength)
    }

    var domain: ClosedRange<Date> { start...end }

    /// The X axis origin, e.g. “−15 分”.
    var startLabel: String { String(localized: "−\(minutes) 分") }
}

/// Shared formatting for monitoring charts.
enum MonitoringFormat {
    /// An axis tick with only the decimals it needs, at most two: nice steps include 1.5, 2.5 and
    /// 7.5, so a whole-number label would round “82.5” to a value the tick does not mark.
    static func axis(_ value: Double) -> String {
        value.formatted(.number.precision(.fractionLength(0...2)))
    }
}

/// Shown where a time range is chosen, when that range is longer than the retained history.
struct HistoryLimitNote: View {
    let historyLength: HistoryLength

    var body: some View {
        Label(
            String(localized: "历史长度设置为 \(historyLength.title)，图表最多显示这么长。"),
            systemImage: "info.circle")
            .font(DesignTokens.TypeSize.metadataFont)
            .foregroundStyle(DesignTokens.Colors.textSecondary)
            .fixedSize(horizontal: false, vertical: true)
    }
}

/// A label leading and its value trailing. When the two do not fit on one line (a long interface
/// name, a long English label) the value moves under the label and may wrap; numbers never
/// truncate. An unknown value is a tertiary dash without a unit, read aloud as “不可用”.
struct FactRow: View {
    let label: String
    let value: String?
    var unit: String? = nil
    var color: Color = DesignTokens.Colors.textPrimary

    var body: some View {
        ViewThatFits(in: .horizontal) {
            HStack(alignment: .firstTextBaseline, spacing: DesignTokens.Spacing.x3) {
                labelText
                Spacer(minLength: DesignTokens.Spacing.x2)
                reading.fixedSize()
            }
            VStack(alignment: .leading, spacing: DesignTokens.Spacing.x1) {
                labelText
                reading.fixedSize(horizontal: false, vertical: true)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .font(DesignTokens.TypeSize.bodyFont)
        .accessibilityElement(children: .combine)
    }

    private var labelText: some View {
        Text(label)
            .foregroundStyle(DesignTokens.Colors.textSecondary)
            .fixedSize(horizontal: false, vertical: true)
    }

    private var reading: some View {
        HStack(alignment: .firstTextBaseline, spacing: 3) {
            if let value {
                Text(verbatim: value)
                    .fontWeight(.medium)
                    .monospacedDigit()
                    .foregroundStyle(color)
                if let unit {
                    Text(verbatim: unit)
                        .font(.system(size: DesignTokens.TypeSize.metadata, weight: .regular))
                        .foregroundStyle(DesignTokens.Colors.textSecondary)
                        .fixedSize()
                }
            } else {
                Text(verbatim: DisplayFormat.unavailable)
                    .foregroundStyle(DesignTokens.Colors.textTertiary)
                    .accessibilityLabel(Text("不可用"))
            }
        }
    }
}

extension FactRow {
    /// A byte count with its unit split off, so the unit takes the unit style.
    init(label: String, bytes: UInt64?, style: ByteCountFormatter.CountStyle) {
        let parts = SystemValue.byteParts(bytes, style: style)
        self.init(label: label, value: parts?.value, unit: parts?.unit)
    }
}

extension Text {
    /// A card's source or scope note: metadata size, wrapping. These notes carry content (where a
    /// reading comes from), so they take the secondary color, which keeps 4.5:1 on every surface;
    /// light textTertiary falls to about 3.7:1 on the canvas.
    func monitoringFootnote() -> some View {
        font(DesignTokens.TypeSize.metadataFont)
            .foregroundStyle(DesignTokens.Colors.textSecondary)
            .fixedSize(horizontal: false, vertical: true)
    }
}
