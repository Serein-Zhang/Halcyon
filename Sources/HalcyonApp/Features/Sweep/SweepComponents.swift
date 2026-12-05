import AppKit
import HalcyonCore
import HalcyonPlatform
import HalcyonUI
import SwiftUI

struct SweepSafetyBadge: View {
    let safety: SweepSafetyStyle
    var isCompact = false

    private var displayTitle: String {
        safety.title == String(localized: "会重置应用状态")
            ? String(localized: "会重置")
            : safety.title
    }

    var body: some View {
        Group {
            if isCompact {
                Image(systemName: safety.symbol)
            } else {
                HStack(spacing: DesignTokens.Spacing.x1) {
                    Image(systemName: safety.symbol)
                    Text(displayTitle)
                        .fixedSize(horizontal: true, vertical: false)
                }
            }
        }
        .font(DesignTokens.TypeSize.metadataFont)
        .foregroundStyle(safety.tint)
        .help(safety.title)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(safety.title)
    }
}

struct SweepSelectionMark: View {
    let isSelected: Bool
    var isCovered = false
    var isPartial = false
    @Environment(\.colorSchemeContrast) private var contrast

    var body: some View {
        ZStack {
            Circle()
                .fill(fillColor)
                .overlay {
                    Circle()
                        .strokeBorder(
                            isSelected || isPartial ? Color.clear : DesignTokens.Colors.textTertiary,
                            lineWidth: contrast == .increased ? 2 : 1.25)
                }
            if isSelected || isPartial {
                Image(systemName: isPartial ? "minus" : "checkmark")
                    .font(.system(size: 10, weight: .bold))
                    .foregroundStyle(isPartial ? DesignTokens.Colors.accentText : DesignTokens.Colors.primaryButtonForeground)
            }
        }
        .frame(width: 18, height: 18)
        .opacity(isCovered ? (contrast == .increased ? 0.78 : 0.56) : 1)
        .accessibilityHidden(true)
    }

    private var fillColor: Color {
        if isSelected { return DesignTokens.Colors.accentFill }
        if isPartial { return DesignTokens.Colors.accentSurface }
        return Color.clear
    }
}

struct SweepAllocationBar: View {
    let value: Int64?
    let total: Int64?
    let tint: Color
    let height: CGFloat
    let width: CGFloat

    var body: some View {
        GeometryReader { geometry in
            ZStack(alignment: .leading) {
                Capsule().fill(DesignTokens.Colors.hoverFill)
                if let fraction, fraction > 0 {
                    Capsule()
                        .fill(tint)
                        .frame(width: geometry.size.width * fraction)
                }
            }
        }
        .frame(width: width, height: height)
        .accessibilityHidden(true)
    }

    private var fraction: CGFloat? {
        guard let value, let total, total > 0, value > 0 else { return nil }
        return CGFloat(min(max(Double(value) / Double(total), 0), 1))
    }
}

@MainActor
struct SweepOwnerIcon: View {
    let owner: SweepOwner
    let size: CGFloat
    /// Map tiles may omit unresolved icons; lists use a node-type fallback.
    var showsPlaceholder: Bool
    /// Space after the icon, dropped with it when nothing is drawn.
    var trailingGap: CGFloat
    let fallbackSymbol: String
    let fallbackTint: Color
    @State private var icon: NSImage?

    init(owner: SweepOwner, size: CGFloat, showsPlaceholder: Bool = true, trailingGap: CGFloat = 0) {
        self.init(owner: owner, size: size, showsPlaceholder: showsPlaceholder, trailingGap: trailingGap,
                  fallbackSymbol: "folder.fill")
    }

    init(
        owner: SweepOwner, size: CGFloat, showsPlaceholder: Bool = true, trailingGap: CGFloat = 0,
        fallbackSymbol: String, fallbackTint: Color = DesignTokens.Colors.textSecondary
    ) {
        self.owner = owner
        self.size = size
        self.showsPlaceholder = showsPlaceholder
        self.trailingGap = trailingGap
        self.fallbackSymbol = fallbackSymbol
        self.fallbackTint = fallbackTint
    }

    var body: some View {
        Group {
            if let icon {
                Image(nsImage: icon)
                    .resizable()
                    .aspectRatio(contentMode: .fit)
                    .frame(width: size, height: size)
                    .padding(.trailing, trailingGap)
            } else if showsPlaceholder {
                Image(systemName: fallbackSymbol)
                    .font(.system(size: size * 0.78, weight: .medium))
                    .foregroundStyle(fallbackTint)
                    .frame(width: size, height: size)
                    .padding(.trailing, trailingGap)
            } else {
                Color.clear.frame(width: 0, height: size)
            }
        }
        .onAppear {
            if icon == nil { icon = SweepApplications.icon(for: owner) }
        }
        .onChange(of: owner) { icon = SweepApplications.icon(for: $0) }
        .accessibilityHidden(true)
    }
}

/// Wraps fixed-size legend items onto as many lines as the width needs.
struct SweepFlowLayout: Layout {
    var spacing: CGFloat
    var lineSpacing: CGFloat

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        let rows = arrange(subviews, width: proposal.width ?? .infinity)
        let width = rows.map(\.width).max() ?? 0
        let height = rows.map(\.height).reduce(0, +) + lineSpacing * CGFloat(max(0, rows.count - 1))
        return CGSize(width: proposal.width ?? width, height: height)
    }

    func placeSubviews(
        in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()
    ) {
        var y = bounds.minY
        for row in arrange(subviews, width: bounds.width) {
            var x = bounds.minX
            for index in row.indices {
                let size = subviews[index].sizeThatFits(.unspecified)
                subviews[index].place(
                    at: CGPoint(x: x, y: y + (row.height - size.height) / 2),
                    proposal: ProposedViewSize(size))
                x += size.width + spacing
            }
            y += row.height + lineSpacing
        }
    }

    private func arrange(_ subviews: Subviews, width: CGFloat) -> [(indices: [Int], width: CGFloat, height: CGFloat)] {
        var rows: [(indices: [Int], width: CGFloat, height: CGFloat)] = []
        for index in subviews.indices {
            let size = subviews[index].sizeThatFits(.unspecified)
            if let last = rows.last, last.width + spacing + size.width <= width {
                rows[rows.count - 1].indices.append(index)
                rows[rows.count - 1].width += spacing + size.width
                rows[rows.count - 1].height = max(last.height, size.height)
            } else {
                rows.append(([index], size.width, size.height))
            }
        }
        return rows
    }
}

/// The map colour an item wears, repeated beside its size so a row and its tile read as one.
struct SweepSwatch: View {
    let color: Color

    var body: some View {
        RoundedRectangle(cornerRadius: 2, style: .continuous)
            .fill(color)
            .frame(width: 8, height: 8)
            .accessibilityHidden(true)
    }
}
