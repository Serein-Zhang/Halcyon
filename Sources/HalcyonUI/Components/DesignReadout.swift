import SwiftUI

/// Text-valued readout to accommodate units chosen by each page; nil means unknown and suppresses
/// both a numeric zero fallback and its unit.
///
/// Digits change in place, like an instrument, even inside an animated parent such as the
/// gauge's arc spring. Any animated text change (a per-glyph numeric transition or the default
/// cross-fade) re-rasterizes the drawing layer on the main thread for every frame it runs;
/// offscreen that cost about 20–25 ms of every 30 ms while the overview's readouts settled,
/// which alone breaks the window's CPU budget. `numericValue` stays part of the interface.
package struct DesignReadout: View {
    let label: String?
    let value: String?
    let numericValue: Double?
    let unit: String?
    let size: CGFloat
    let color: Color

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
                Text(verbatim: value ?? String(localized: "—"))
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
            // Strips inherited animations from the digits and the unit; colour flips are instant.
            .transaction { $0.animation = nil }
        }
        .accessibilityElement(children: .combine)
    }
}

