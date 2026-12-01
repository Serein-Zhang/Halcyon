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
            // The subtitle (a sensor or interface name) is the first thing to give way: it shows
            // whole or not at all, and stays in the tooltip. The title never truncates.
            ViewThatFits(in: .horizontal) {
                header(showingSubtitle: true)
                header(showingSubtitle: false)
            }
            .frame(height: 16, alignment: .leading)
            .help(subtitle ?? "")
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

    private func header(showingSubtitle: Bool) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: DesignTokens.Spacing.x1) {
            Text(title)
                .font(DesignTokens.TypeSize.cardTitleFont)
                .foregroundStyle(DesignTokens.Colors.textSecondary)
                .fixedSize(horizontal: true, vertical: false)
            if showingSubtitle, let subtitle {
                Text(subtitle)
                    .font(DesignTokens.TypeSize.metadataFont)
                    .foregroundStyle(DesignTokens.Colors.textTertiary)
                    .lineLimit(1)
                    .fixedSize(horizontal: true, vertical: false)
            }
            Spacer(minLength: 0)
            if action != nil {
                Image(systemName: "chevron.right")
                    .font(DesignTokens.TypeSize.disclosureFont)
                    .foregroundStyle(DesignTokens.Colors.textTertiary)
                    .accessibilityHidden(true)
            }
        }
    }
}

