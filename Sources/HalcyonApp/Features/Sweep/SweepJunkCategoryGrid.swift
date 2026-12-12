import HalcyonPlatform
import HalcyonUI
import SwiftUI

struct SweepJunkCategoryGrid: View {
    @ObservedObject var junk: SweepJunkModel
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        DesignCard(hoverable: false) {
            CardHeaderRow(String(localized: "按类别查看"), symbol: "square.grid.2x2") {
                if junk.query.category != nil {
                    Button(String(localized: "显示全部类别"), action: showAllCategories)
                        .buttonStyle(QuietButtonStyle())
                }
            }
        } content: {
            LazyVGrid(
                columns: [
                    GridItem(
                        .adaptive(minimum: 220, maximum: 320),
                        spacing: DesignTokens.Spacing.x2,
                        alignment: .top)
                ],
                spacing: DesignTokens.Spacing.x2
            ) {
                ForEach(junk.browse.categories) { entry in
                    SweepJunkCategoryTile(entry: entry, junk: junk)
                }
            }
        }
    }

    private func showAllCategories() {
        withAnimation(DesignTokens.Motion.animation(for: .standard, reduceMotion: reduceMotion)) {
            junk.focus(nil)
        }
    }
}

private struct SweepJunkCategoryTile: View {
    let entry: SweepJunkBrowse.CategoryEntry
    @ObservedObject var junk: SweepJunkModel

    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.accessibilityReduceTransparency) private var reduceTransparency
    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.colorSchemeContrast) private var colorSchemeContrast
    @State private var isHovered = false

    private var isFocused: Bool {
        junk.query.category == entry.category
    }

    private var isUnmatched: Bool {
        junk.query.isNarrowing && entry.matchCount == 0
    }

    private var risk: SweepJunkRisk {
        entry.highestRisk ?? .safe
    }

    private var selectedTotals: SweepJunkPlan.Totals {
        junk.selectionSummary.byCategory[entry.category] ?? .zero
    }

    private var selectedShare: CGFloat {
        let denominator = entry.totals.allocated
        guard denominator > 0 else { return 0 }
        let share = Double(selectedTotals.allocated) / Double(denominator)
        return CGFloat(min(max(share, 0), 1))
    }

    private var countText: String {
        if junk.query.isNarrowing {
            return String(localized: "匹配 \(entry.matchCount) 项")
        }
        return String(localized: "\(entry.itemCount) 项")
    }

    private var backgroundColor: Color {
        if isFocused {
            return reduceTransparency
                ? DesignTokens.Colors.surfaceRaised
                : DesignTokens.Colors.accentSurface
        }
        if isHovered {
            return reduceTransparency
                ? DesignTokens.Colors.surfaceRaised
                : DesignTokens.Colors.hoverFill
        }
        return .clear
    }

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: DesignTokens.Corner.control, style: .continuous)

        Button(action: toggleFocus) {
            VStack(alignment: .leading, spacing: DesignTokens.Spacing.x1) {
                VStack(alignment: .leading, spacing: DesignTokens.Spacing.x1) {
                    HStack(spacing: DesignTokens.Spacing.x1) {
                        Image(systemName: entry.category.symbolName)
                            .font(.system(size: 15, weight: .medium))
                            .foregroundStyle(
                                isHovered
                                    ? DesignTokens.Colors.textPrimary
                                    : DesignTokens.Colors.textSecondary)
                            .frame(width: 18, height: 18)
                            .accessibilityHidden(true)

                        Text(entry.category.title)
                            .font(DesignTokens.TypeSize.cardTitleFont)
                            .foregroundStyle(DesignTokens.Colors.textPrimary)
                            .lineLimit(2)
                            .truncationMode(.tail)
                            .layoutPriority(1)

                        Spacer(minLength: DesignTokens.Spacing.x1)

                        Text(SweepJunkFormat.totals(entry.totals))
                            .font(SweepRowMetrics.sizeFont)
                            .foregroundStyle(DesignTokens.Colors.textPrimary)
                            .monospacedDigit()
                            .lineLimit(1)
                            .fixedSize(horizontal: true, vertical: false)
                    }

                    HStack(spacing: DesignTokens.Spacing.x1) {
                        countLabel
                        Spacer(minLength: DesignTokens.Spacing.x1)
                        riskIndicator
                    }
                }
                .opacity(isUnmatched ? 0.55 : 1)

                GeometryReader { geometry in
                    Capsule()
                        .fill(DesignTokens.Colors.hairline)
                        .overlay(alignment: .leading) {
                            if entry.totals.allocated > 0, selectedShare > 0 {
                                Capsule()
                                    .fill(DesignTokens.Colors.accentFill)
                                    .frame(width: geometry.size.width * selectedShare)
                            }
                        }
                }
                .frame(height: 3)
            }
            .padding(.horizontal, DesignTokens.Spacing.x2)
            .padding(.vertical, DesignTokens.Spacing.x2)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background { shape.fill(backgroundColor) }
            .overlay {
                if isFocused {
                    shape.strokeBorder(DesignTokens.Colors.accentFill, lineWidth: 1)
                } else if colorScheme == .dark || colorSchemeContrast == .increased {
                    shape.strokeBorder(DesignTokens.Colors.hairline, lineWidth: 1)
                }
            }
            .contentShape(shape)
        }
        .buttonStyle(.plain)
        .onHover { isHovered = $0 }
        .animation(
            DesignTokens.Motion.animation(
                for: isHovered ? .hoverIn : .hoverOut, reduceMotion: reduceMotion),
            value: isHovered)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(entry.category.title)
        .accessibilityValue(accessibilityValue)
        .accessibilityAddTraits(isFocused ? .isSelected : [])
        .accessibilityHint(String(localized: "聚焦此类别"))
    }

    private var countLabel: some View {
        Text(countText)
            .font(DesignTokens.TypeSize.metadataFont)
            .foregroundStyle(isHovered ? DesignTokens.Colors.textPrimary : DesignTokens.Colors.textSecondary)
            .monospacedDigit()
            .lineLimit(1)
            .fixedSize(horizontal: true, vertical: false)
    }

    private var riskIndicator: some View {
        HStack(spacing: DesignTokens.Spacing.x1) {
            Circle()
                .fill(risk.tint)
                .frame(width: 6, height: 6)
                .accessibilityHidden(true)

            if risk != .safe {
                Text(risk.shortLabel)
                    .font(DesignTokens.TypeSize.metadataFont)
                    .foregroundStyle(isHovered ? DesignTokens.Colors.textPrimary : DesignTokens.Colors.textSecondary)
                    .lineLimit(1)
                    .fixedSize(horizontal: true, vertical: false)
            }
        }
        .fixedSize(horizontal: true, vertical: false)
    }

    private var accessibilityValue: String {
        let total = SweepJunkFormat.totals(entry.totals)
        let selected = SweepJunkFormat.totals(selectedTotals)
        return String(
            localized:
                "\(total)，\(entry.itemCount) 项，已勾选 \(selected)，\(risk.shortLabel)")
    }

    private func toggleFocus() {
        let category = isFocused ? nil : entry.category
        withAnimation(DesignTokens.Motion.animation(for: .standard, reduceMotion: reduceMotion)) {
            junk.focus(category)
        }
    }
}
