import SwiftUI

/// The breakpoint includes the shell's 220-point sidebar and 48-point page inset.
struct OverviewReadoutGrid: Layout {
    private let spacing: CGFloat = 16

    private func columnCount(for count: Int, width: CGFloat) -> Int {
        guard count > 0 else { return 1 }
        switch count {
        case 1...3: return count
        case 4: return width >= 712 ? 4 : 2
        default: return width >= 712 ? 5 : 3
        }
    }

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        let width = max(proposal.width ?? 900, 0)
        let columns = columnCount(for: subviews.count, width: width)
        let cellWidth = max(0, (width - CGFloat(columns - 1) * spacing) / CGFloat(columns))
        var totalHeight: CGFloat = 0
        var rowHeight: CGFloat = 0
        for (index, view) in subviews.enumerated() {
            rowHeight = max(
                rowHeight, view.sizeThatFits(ProposedViewSize(width: cellWidth, height: nil)).height
            )
            if index % columns == columns - 1 || index == subviews.count - 1 {
                if totalHeight > 0 { totalHeight += spacing }
                totalHeight += rowHeight
                rowHeight = 0
            }
        }
        return CGSize(width: width, height: totalHeight)
    }

    func placeSubviews(
        in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()
    ) {
        let columns = columnCount(for: subviews.count, width: bounds.width)
        let width = max(0, (bounds.width - CGFloat(columns - 1) * spacing) / CGFloat(columns))
        var y = bounds.minY
        for rowStart in stride(from: 0, to: subviews.count, by: columns) {
            let rowEnd = min(rowStart + columns, subviews.count)
            var height: CGFloat = 0
            for index in rowStart..<rowEnd {
                height = max(
                    height,
                    subviews[index].sizeThatFits(ProposedViewSize(width: width, height: nil)).height
                )
            }
            for index in rowStart..<rowEnd {
                subviews[index].place(
                    at: CGPoint(
                        x: bounds.minX + CGFloat(index - rowStart) * (width + spacing), y: y),
                    anchor: .topLeading, proposal: ProposedViewSize(width: width, height: height))
            }
            y += height + spacing
        }
    }
}
