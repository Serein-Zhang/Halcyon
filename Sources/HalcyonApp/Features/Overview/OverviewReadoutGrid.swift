import Foundation
import HalcyonUI
import SwiftUI

/// Key readouts in as few rows as the width allows, spread as evenly as possible: up to five
/// across when wide, three when narrow, and never so many that a tile's title or reading would
/// not fit (long English titles fold sooner). A shorter last row shares the full width, so no
/// row ends in an empty slot. The 712-point breakpoint is a 980-point window minus the
/// 220-point sidebar and the 48-point page inset.
struct OverviewReadoutGrid: Layout {
    private let spacing = DesignTokens.Spacing.cardGap

    /// Sampled readouts can change their intrinsic widths every second. Re-measure at most every
    /// five seconds for a stable tile count, but adopt a wider result as soon as it is measured
    /// so newly wider content is not kept clipped.
    private static let minimumWidthRefreshInterval: TimeInterval = 5

    struct Cache {
        var minimumItemWidth: CGFloat
        var subviewCount: Int
        var measuredAt: TimeInterval
    }

    func makeCache(subviews: Subviews) -> Cache {
        let minimumItemWidth = Self.minimumWidth(subviews)
        return Cache(
            minimumItemWidth: minimumItemWidth, subviewCount: subviews.count,
            measuredAt: ProcessInfo.processInfo.systemUptime)
    }

    func updateCache(_ cache: inout Cache, subviews: Subviews) {
        let now = ProcessInfo.processInfo.systemUptime
        guard cache.subviewCount != subviews.count
            || now - cache.measuredAt > Self.minimumWidthRefreshInterval
        else { return }

        cache.minimumItemWidth = Self.minimumWidth(subviews)
        cache.subviewCount = subviews.count
        cache.measuredAt = now
    }

    /// Items per row, top to bottom. `minimumItemWidth` is the narrowest width any item can
    /// take without clipping.
    static func rows(count: Int, width: CGFloat, minimumItemWidth: CGFloat = 0) -> [Int] {
        guard count > 0 else { return [] }
        let spacing = DesignTokens.Spacing.cardGap
        let fitting = Int((width + spacing) / (max(minimumItemWidth, 1) + spacing))
        let maximumColumns = max(1, min(width >= 712 ? 5 : 3, fitting))
        let rowCount = (count + maximumColumns - 1) / maximumColumns
        let columns = (count + rowCount - 1) / rowCount
        return stride(from: 0, to: count, by: columns).map { min(columns, count - $0) }
    }

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout Cache) -> CGSize {
        let width = max(proposal.width ?? 900, 0)
        var height: CGFloat = 0
        var start = 0
        for (row, count) in Self.rows(
            count: subviews.count, width: width, minimumItemWidth: cache.minimumItemWidth
        ).enumerated() {
            if row > 0 { height += spacing }
            height += rowHeight(subviews[start..<start + count], width: cellWidth(width, count))
            start += count
        }
        return CGSize(width: width, height: height)
    }

    func placeSubviews(
        in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout Cache
    ) {
        var y = bounds.minY
        var start = 0
        for count in Self.rows(
            count: subviews.count, width: bounds.width, minimumItemWidth: cache.minimumItemWidth
        ) {
            let width = cellWidth(bounds.width, count)
            let row = subviews[start..<start + count]
            let height = rowHeight(row, width: width)
            for (column, subview) in row.enumerated() {
                subview.place(
                    at: CGPoint(x: bounds.minX + CGFloat(column) * (width + spacing), y: y),
                    anchor: .topLeading, proposal: ProposedViewSize(width: width, height: height))
            }
            y += height + spacing
            start += count
        }
    }

    /// A zero-width proposal returns what cannot shrink: fixed titles, readings and padding.
    private static func minimumWidth(_ subviews: Subviews) -> CGFloat {
        subviews.map { $0.sizeThatFits(ProposedViewSize(width: 0, height: nil)).width }.max() ?? 0
    }

    private func cellWidth(_ width: CGFloat, _ count: Int) -> CGFloat {
        max(0, (width - CGFloat(count - 1) * spacing) / CGFloat(count))
    }

    private func rowHeight(_ row: Subviews.SubSequence, width: CGFloat) -> CGFloat {
        row.map { $0.sizeThatFits(ProposedViewSize(width: width, height: nil)).height }.max() ?? 0
    }
}
