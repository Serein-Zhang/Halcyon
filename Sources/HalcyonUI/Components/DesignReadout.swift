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
    /// How the readout sits in its slot.
    package struct Fit: Equatable {
        /// Alignment of the label and the value row.
        package var alignment: HorizontalAlignment
        /// Smallest scale the label, digits and unit may shrink to in a narrow slot; 1 keeps the
        /// readout at its natural width.
        package var minimumScale: CGFloat

        package init(alignment: HorizontalAlignment = .leading, minimumScale: CGFloat = 1) {
            self.alignment = alignment
            self.minimumScale = min(max(minimumScale, 0.5), 1)
        }

        /// Leading, natural width: cards and pages.
        package static var standard: Fit { Fit() }
        /// Centred in an equal-width column and allowed to shrink to 80%: the menu bar panel's
        /// reading strip.
        package static var compact: Fit { Fit(alignment: .center, minimumScale: 0.8) }
    }

    /// What VoiceOver says for an unknown value instead of reading the dash as punctuation.
    package static let unknownSpokenValue = String(localized: "暂无读数")

    /// What VoiceOver says for a displayed value: the value itself, or `unknownSpokenValue`.
    package static func spokenValue(_ value: String?) -> String { value ?? unknownSpokenValue }

    let label: String?
    let value: String?
    let numericValue: Double?
    let unit: String?
    let size: CGFloat
    let color: Color
    let fit: Fit

    package init(
        label: String? = nil, value: String?, numericValue: Double? = nil,
        unit: String? = nil, size: CGFloat = DesignTokens.TypeSize.cardReadout,
        color: Color = DesignTokens.Colors.textPrimary, fit: Fit = .standard
    ) {
        self.label = label
        self.value = value
        self.numericValue = numericValue
        self.unit = unit
        self.size = size
        self.color = color
        self.fit = fit
    }

    /// Unit size: 0.52 of the digits, never below the 11-point metadata size.
    package static func unitSize(for size: CGFloat) -> CGFloat { max(11, size * 0.52) }

    private var scales: Bool { fit.minimumScale < 1 }

    package var body: some View {
        VStack(alignment: fit.alignment, spacing: DesignTokens.Spacing.x1) {
            if let label {
                Text(label)
                    .font(DesignTokens.TypeSize.metadataFont)
                    .foregroundStyle(DesignTokens.Colors.textTertiary)
                    .lineLimit(scales ? 1 : nil)
                    .minimumScaleFactor(fit.minimumScale)
            }
            if scales {
                // Digits and unit shrink together, in two steps, so a narrow column never
                // truncates the number.
                ViewThatFits(in: .horizontal) {
                    valueRow(size: size)
                    valueRow(size: size * (1 + fit.minimumScale) / 2)
                    valueRow(size: size * fit.minimumScale)
                }
            } else {
                valueRow(size: size)
            }
        }
        .accessibilityElement(children: .combine)
    }

    private func valueRow(size: CGFloat) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: DesignTokens.Spacing.x1) {
            Text(verbatim: value ?? String(localized: "—"))
                .font(.system(size: size, weight: .semibold))
                .monospacedDigit()
                .tracking(size >= 40 ? -0.5 : 0)
                .foregroundStyle(value == nil ? DesignTokens.Colors.textTertiary : color)
                .accessibilityLabel(Text(verbatim: Self.spokenValue(value)))
            if value != nil, let unit {
                Text(unit)
                    .font(.system(size: Self.unitSize(for: size), weight: .regular))
                    .foregroundStyle(DesignTokens.Colors.textSecondary)
            }
        }
        .lineLimit(1)
        .fixedSize(horizontal: true, vertical: false)
        // Strips inherited animations from the digits and the unit; colour flips are instant.
        .transaction { $0.animation = nil }
    }
}
