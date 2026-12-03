import SwiftUI

/// Text-valued readout to accommodate units chosen by each page; nil means unknown and suppresses
/// both a numeric zero fallback and its unit.
///
/// Each character is a native text layer, so Core Animation runs digit transitions without
/// re-rasterizing animated SwiftUI text on the main thread.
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
                GeometryReader { geometry in
                    valueRow(size: selectedSize(for: geometry.size.width))
                        .frame(
                            maxWidth: .infinity, maxHeight: .infinity,
                            alignment: Alignment(horizontal: fit.alignment, vertical: .center))
                }
                .frame(
                    height: RollingNumberTextView.lineHeight(size: size, weight: .semibold))
            } else {
                valueRow(size: size)
            }
        }
        .accessibilityElement(children: .combine)
    }

    @MainActor
    private func selectedSize(for availableWidth: CGFloat) -> CGFloat {
        guard availableWidth.isFinite else { return size }
        let middleSize = size * (1 + fit.minimumScale) / 2
        if rowWidth(at: size) <= availableWidth { return size }
        if rowWidth(at: middleSize) <= availableWidth { return middleSize }
        return size * fit.minimumScale
    }

    @MainActor
    private func rowWidth(at size: CGFloat) -> CGFloat {
        let displayedValue = value ?? String(localized: "—")
        let digitsWidth = RollingNumberTextView.measureWidth(
            text: displayedValue, size: size, weight: .semibold)
        guard value != nil, let unit else { return digitsWidth }
        let unitWidth = RollingNumberTextView.measureTextWidth(
            text: unit, size: Self.unitSize(for: size), weight: .regular,
            monospacedDigits: false)
        return digitsWidth + DesignTokens.Spacing.x1 + unitWidth
    }

    private func valueRow(size: CGFloat) -> some View {
        let displayedValue = value ?? String(localized: "—")
        let rollingNumber = RollingNumberText(
            displayedValue, numericValue: numericValue, size: size,
            color: value == nil ? DesignTokens.Colors.textTertiary : color)
        return HStack(alignment: .firstTextBaseline, spacing: DesignTokens.Spacing.x1) {
            rollingNumber
                .alignmentGuide(.firstTextBaseline) { _ in rollingNumber.firstTextBaseline }
                .accessibilityLabel(Text(verbatim: Self.spokenValue(value)))
            if value != nil, let unit {
                Text(unit)
                    .font(.system(size: Self.unitSize(for: size), weight: .regular))
                    .foregroundStyle(DesignTokens.Colors.textSecondary)
            }
        }
        .lineLimit(1)
        .fixedSize(horizontal: true, vertical: true)
        // Strips inherited animations from the digits and the unit; colour flips are instant.
        .transaction { $0.animation = nil }
    }
}
