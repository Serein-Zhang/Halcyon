import SwiftUI

/// Pure overlay placement: bounded to the plot, clear of endpoint halos whenever a corner fits.
enum ChartTooltipLayout {
    static func frame(plot: CGRect, scanX: CGFloat, size: CGSize, endpoints: [CGPoint]) -> CGRect {
        let width = min(size.width, plot.width)
        let height = min(size.height, plot.height)
        let left = plot.minX + min(8, max(0, (plot.width - width) / 2))
        let right = plot.maxX - width - min(16, max(0, (plot.width - width) / 2))
        let first = scanX > plot.midX ? left : right
        let second = scanX > plot.midX ? right : left
        var best = CGRect(x: first, y: plot.minY, width: width, height: height)
        var bestScore = Int.max
        for x in [first, second] {
            for y in [plot.minY, plot.maxY - height] {
                let candidate = CGRect(x: x, y: y, width: width, height: height)
                let score = endpoints.reduce(0) { count, point in
                    count + (candidate.insetBy(dx: -7, dy: -7).contains(point) ? 1 : 0)
                }
                if score < bestScore { best = candidate; bestScore = score }
                if score == 0 { return candidate }
            }
        }
        return best
    }
}
