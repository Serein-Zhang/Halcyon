import HalcyonCore
import SwiftUI

/// A compact key metric card with a 32-point gap-aware trend line.
package struct KeyReadoutTile: View {
    let title: String
    let value: String?
    let numericValue: Double?
    let unit: String?
    let points: [SeriesPoint]
    let domain: ClosedRange<Date>
    let tint: Color
    let readoutColor: Color?
    let subtitle: String?
    let scale: LiveChartScale?
    let action: (() -> Void)?

    package init(
        title: String, value: String?, numericValue: Double? = nil, unit: String? = nil,
        points: [SeriesPoint], domain: ClosedRange<Date>, tint: Color,
        readoutColor: Color? = nil, subtitle: String? = nil,
        scale: LiveChartScale? = nil, action: (() -> Void)? = nil
    ) {
        self.title = title
        self.value = value
        self.numericValue = numericValue
        self.unit = unit
        self.points = points
        self.domain = domain
        self.tint = tint
        self.readoutColor = readoutColor
        self.subtitle = subtitle
        self.scale = scale
        self.action = action
    }

    package var body: some View {
        DesignCard(tint: tint, action: action) {
            HStack(alignment: .firstTextBaseline, spacing: 4) {
                Text(title)
                    .font(DesignTokens.TypeSize.cardTitleFont)
                    .foregroundStyle(DesignTokens.Colors.textSecondary)
                    .fixedSize(horizontal: true, vertical: false)
                    .layoutPriority(1)
                if let subtitle {
                    Text(subtitle)
                        .font(.system(size: 10.5, weight: .medium))
                        .foregroundStyle(DesignTokens.Colors.textTertiary)
                        .lineLimit(1)
                        .truncationMode(.tail)
                        .help(subtitle)
                }
                Spacer(minLength: 0)
                if action != nil {
                    Image(systemName: "chevron.right")
                        .font(.system(size: 9, weight: .semibold))
                        .foregroundStyle(DesignTokens.Colors.textTertiary.opacity(0.75))
                        .accessibilityHidden(true)
                }
            }
            .frame(height: 16, alignment: .leading)
        } content: {
            VStack(alignment: .leading, spacing: 0) {
                DesignReadout(
                    value: value, numericValue: numericValue, unit: unit, size: 24,
                    color: readoutColor ?? DesignTokens.Colors.textPrimary)
                Spacer(minLength: DesignTokens.Spacing.x3)
                Sparkline(points: points, domain: domain, tint: tint, scale: scale)
                    .frame(height: 32)
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        }
    }
}

