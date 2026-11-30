import SwiftUI

/// Text-valued readout to accommodate units chosen by each page; nil means unknown and suppresses
/// both a numeric zero fallback and its unit.
package struct DesignReadout: View {
    let label: String?
    let value: String?
    let numericValue: Double?
    let unit: String?
    let size: CGFloat
    let color: Color

    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    package init(
        label: String? = nil, value: String?, numericValue: Double? = nil,
        unit: String? = nil, size: CGFloat = DesignTokens.TypeSize.cardReadout,
        color: Color = DesignTokens.Colors.textPrimary
    ) {
        self.label = label
        self.value = value
        self.numericValue = numericValue
        self.unit = unit
        self.size = size
        self.color = color
    }

    package var body: some View {
        VStack(alignment: .leading, spacing: DesignTokens.Spacing.x1) {
            if let label {
                Text(label)
                    .font(DesignTokens.TypeSize.metadataFont)
                    .foregroundStyle(DesignTokens.Colors.textTertiary)
            }
            HStack(alignment: .firstTextBaseline, spacing: DesignTokens.Spacing.x1) {
                readingText
                    .font(.system(size: size, weight: .semibold))
                    .monospacedDigit()
                    .tracking(size >= 40 ? -0.5 : 0)
                    .foregroundStyle(value == nil ? DesignTokens.Colors.textTertiary : color)
                    .lineLimit(1)
                    .fixedSize(horizontal: true, vertical: false)
                if value != nil, let unit {
                    Text(unit)
                        .font(.system(size: max(11, size * 0.52), weight: .regular))
                        .foregroundStyle(DesignTokens.Colors.textSecondary)
                        .lineLimit(1)
                        .fixedSize(horizontal: true, vertical: false)
                }
            }
        }
        .animation(
            reduceMotion
                ? nil : DesignTokens.Motion.animation(for: .standard, reduceMotion: false),
            value: numericValue
        )
        .accessibilityElement(children: .combine)
    }

    @ViewBuilder
    private var readingText: some View {
        let displayed = value ?? String(localized: "—")
        if #available(macOS 14.0, *), let numericValue, !reduceMotion {
            Text(verbatim: displayed)
                .contentTransition(.numericText(value: numericValue))
        } else {
            Text(verbatim: displayed)
        }
    }
}

