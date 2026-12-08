import HalcyonUI
import SwiftUI

struct PerformanceCardsLayout: Layout {
    var minimumColumnWidth: CGFloat
    var spacing: CGFloat = DesignTokens.Spacing.cardGap

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        let width = proposal.width ?? minimumColumnWidth
        let columns = columnCount(width: width, subviews: subviews)
        let result = frames(width: width, columns: columns, subviews: subviews)
        return CGSize(width: width, height: result.height)
    }

    func placeSubviews(
        in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()
    ) {
        let columns = columnCount(width: bounds.width, subviews: subviews)
        let result = frames(width: bounds.width, columns: columns, subviews: subviews)

        for (card, frame) in zip(subviews.dropLast(), result.frames) {
            card.place(
                at: CGPoint(x: bounds.minX + frame.minX, y: bounds.minY + frame.minY),
                anchor: .topLeading,
                proposal: ProposedViewSize(width: frame.width, height: nil))
        }
    }

    /// Computes card positions from heights already measured at their final widths.
    static func frames(
        heights: [CGFloat], fullWidth: [Bool], width: CGFloat, columns: Int, spacing: CGFloat
    ) -> (frames: [CGRect], height: CGFloat) {
        let cellWidth = (width - CGFloat(columns - 1) * spacing) / CGFloat(columns)
        var columnBottoms = Array(repeating: CGFloat.zero, count: columns)
        var frames: [CGRect] = []
        frames.reserveCapacity(heights.count)
        var columnIndex = 0

        for (index, height) in heights.enumerated() {
            if fullWidth[index] {
                let y = columnBottoms.max() ?? 0
                frames.append(CGRect(x: 0, y: y, width: width, height: height))
                let nextY = y + height + spacing
                columnBottoms = Array(repeating: nextY, count: columns)
                columnIndex = 0
            } else {
                let column = columnIndex % columns
                let x = CGFloat(column) * (cellWidth + spacing)
                let y = columnBottoms[column]
                frames.append(CGRect(x: x, y: y, width: cellWidth, height: height))
                columnBottoms[column] = y + height + spacing
                columnIndex += 1
            }
        }

        let contentHeight = max(0, (columnBottoms.max() ?? 0) - spacing)
        return (frames, contentHeight)
    }

    private func frames(
        width: CGFloat, columns: Int, subviews: Subviews
    ) -> (frames: [CGRect], height: CGFloat) {
        let cellWidth = (width - CGFloat(columns - 1) * spacing) / CGFloat(columns)
        let cards = subviews.dropLast()
        var heights: [CGFloat] = []
        var fullWidth: [Bool] = []
        heights.reserveCapacity(cards.count)
        fullWidth.reserveCapacity(cards.count)

        for card in cards {
            let spansFullWidth = card[PerformanceCardFullWidthKey.self]
            fullWidth.append(spansFullWidth)
            let cardWidth = spansFullWidth ? width : cellWidth
            heights.append(card.sizeThatFits(ProposedViewSize(width: cardWidth, height: nil)).height)
        }

        return Self.frames(
            heights: heights, fullWidth: fullWidth, width: width, columns: columns, spacing: spacing)
    }

    private func columnCount(width: CGFloat, subviews: Subviews) -> Int {
        // Two columns are possible only when every compact pressure header fits on one line.
        // A narrower card can then wrap its header without misaligning a neighbouring card.
        let headerWidth = subviews.last?.sizeThatFits(.unspecified).width ?? 0
        let minimumWidth = max(minimumColumnWidth, headerWidth + 2 * DesignTokens.Spacing.cardPadding)
        return width >= minimumWidth * 2 + spacing ? 2 : 1
    }
}

private struct PerformanceCardFullWidthKey: LayoutValueKey {
    static let defaultValue = false
}

extension View {
    func performanceCardFullWidth(_ fullWidth: Bool) -> some View {
        layoutValue(key: PerformanceCardFullWidthKey.self, value: fullWidth)
    }
}
