import HalcyonCore
import HalcyonUI
import SwiftUI

/// One labelled reading in an overview summary card.
struct SummaryReading: Identifiable {
    let id: String
    let label: String
    let value: String
    /// Semantic color for a known value (the temperature ramp); nil reads as primary text.
    var color: Color? = nil
    var help: String? = nil
    /// Spoken instead of "label value" when the label alone is ambiguous.
    var accessibilityLabel: String? = nil

    var isUnknown: Bool { value == DisplayFormat.unavailable }
}

/// A label–value list in a narrow card. Once every reading has a column's worth of room, the
/// readings sit in equal columns divided by hairlines, label above value: a full-width card
/// would otherwise leave each value a thousand points from its label.
struct SummaryReadings: View {
    let readings: [SummaryReading]

    private static let minimumColumnWidth: CGFloat = 168
    private static let columnGap = DesignTokens.Spacing.x4

    var body: some View {
        let count = CGFloat(readings.count)
        ViewThatFits(in: .horizontal) {
            columns
                .frame(
                    minWidth: max(0, count * Self.minimumColumnWidth + (count - 1) * 2 * Self.columnGap),
                    maxWidth: .infinity, alignment: .leading)
            rows
        }
    }

    private var rows: some View {
        VStack(alignment: .leading, spacing: DesignTokens.Spacing.x3) {
            ForEach(readings) { reading in
                ViewThatFits(in: .horizontal) {
                    HStack(alignment: .firstTextBaseline, spacing: DesignTokens.Spacing.x3) {
                        Text(reading.label)
                            .foregroundStyle(DesignTokens.Colors.textSecondary)
                            .fixedSize(horizontal: true, vertical: false)
                        Spacer(minLength: DesignTokens.Spacing.x2)
                        value(reading)
                            .fixedSize(horizontal: true, vertical: false)
                    }
                    VStack(alignment: .leading, spacing: DesignTokens.Spacing.x1) {
                        Text(reading.label)
                            .foregroundStyle(DesignTokens.Colors.textSecondary)
                            .fixedSize(horizontal: true, vertical: false)
                        value(reading)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                }
                .font(DesignTokens.TypeSize.bodyFont)
                .modifier(SummaryReadingAccessibility(reading: reading))
            }
        }
    }

    private var columns: some View {
        HStack(alignment: .top, spacing: Self.columnGap) {
            ForEach(Array(readings.enumerated()), id: \.element.id) { index, reading in
                if index > 0 {
                    HairlineDivider(.vertical)
                }
                VStack(alignment: .leading, spacing: DesignTokens.Spacing.x1) {
                    Text(reading.label)
                        .font(DesignTokens.TypeSize.metadataFont)
                        .foregroundStyle(DesignTokens.Colors.textTertiary)
                        .lineLimit(1)
                    value(reading)
                        .font(.app(.title3))
                        .lineLimit(2)
                        .fixedSize(horizontal: false, vertical: true)
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .modifier(SummaryReadingAccessibility(reading: reading))
            }
        }
        // Lets the vertical hairlines take the height of the tallest column.
        .fixedSize(horizontal: false, vertical: true)
    }

    private func value(_ reading: SummaryReading) -> some View {
        Text(verbatim: reading.value)
            .monospacedDigit()
            .foregroundStyle(
                reading.isUnknown
                    ? DesignTokens.Colors.textTertiary
                    : reading.color ?? DesignTokens.Colors.textPrimary)
    }
}

private struct SummaryReadingAccessibility: ViewModifier {
    let reading: SummaryReading

    func body(content: Content) -> some View {
        if let label = reading.accessibilityLabel {
            content
                .help(reading.help ?? "")
                .accessibilityElement(children: .ignore)
                .accessibilityLabel(label)
        } else {
            content
                .help(reading.help ?? "")
                .accessibilityElement(children: .combine)
        }
    }
}
