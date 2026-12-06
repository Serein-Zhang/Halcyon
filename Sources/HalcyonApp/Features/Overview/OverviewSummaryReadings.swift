import AppKit
import HalcyonCore
import HalcyonUI
import SwiftUI

/// One labelled reading in an overview summary card.
struct SummaryReading: Identifiable, Equatable {
    let id: String
    let label: String
    let value: String
    var numericValue: Double? = nil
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
                        value(reading, size: DesignTokens.TypeSize.body, weight: .regular)
                            .fixedSize(horizontal: true, vertical: false)
                    }
                    VStack(alignment: .leading, spacing: DesignTokens.Spacing.x1) {
                        Text(reading.label)
                            .foregroundStyle(DesignTokens.Colors.textSecondary)
                            .fixedSize(horizontal: true, vertical: false)
                        value(reading, size: DesignTokens.TypeSize.body, weight: .regular)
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
                        .lineLimit(2)
                        .fixedSize(horizontal: false, vertical: true)
                        .help(reading.label)
                    value(reading, size: 17, weight: .semibold)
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

    @ViewBuilder
    private func value(
        _ reading: SummaryReading, size: CGFloat, weight: NSFont.Weight
    ) -> some View {
        let color =
            reading.isUnknown
            ? DesignTokens.Colors.textTertiary
            : reading.color ?? DesignTokens.Colors.textPrimary
        if let numericValue = reading.numericValue, !reading.isUnknown {
            let rollingNumber = RollingNumberText(
                reading.value, numericValue: numericValue, size: size, weight: weight,
                color: color)
            rollingNumber
                .alignmentGuide(.firstTextBaseline) { _ in rollingNumber.firstTextBaseline }
                .accessibilityLabel(Text(verbatim: reading.value))
        } else {
            Text(verbatim: reading.value)
                .monospacedDigit()
                .foregroundStyle(color)
                .accessibilityLabel(
                    Text(verbatim: DesignReadout.spokenValue(
                        reading.isUnknown ? nil : reading.value)))
        }
    }
}

private struct SummaryReadingAccessibility: ViewModifier {
    let reading: SummaryReading

    private var helpText: String {
        guard let detail = reading.help, !detail.isEmpty, detail != reading.label else {
            return reading.label
        }
        return "\(reading.label)\n\(detail)"
    }

    private var accessibilityLabel: String? {
        guard let label = reading.accessibilityLabel else { return nil }
        guard reading.isUnknown else { return label }
        return label.replacingOccurrences(
            of: DisplayFormat.unavailable, with: DesignReadout.unknownSpokenValue)
    }

    func body(content: Content) -> some View {
        if let accessibilityLabel {
            content
                .help(helpText)
                .accessibilityElement(children: .ignore)
                .accessibilityLabel(accessibilityLabel)
        } else {
            content
                .help(helpText)
                .accessibilityElement(children: .combine)
        }
    }
}
