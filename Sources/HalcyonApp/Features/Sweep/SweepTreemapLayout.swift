import Foundation

enum SweepTreemapLayout {
    static func squarify(_ weights: [Double], in rect: CGRect) -> [CGRect] {
        guard !weights.isEmpty else { return [] }
        guard rect.width > 0, rect.height > 0 else { return Array(repeating: .zero, count: weights.count) }
        let validTotal = weights.reduce(0.0) { $0 + (($1.isFinite && $1 > 0) ? $1 : 0) }
        guard validTotal > 0, validTotal.isFinite else { return Array(repeating: .zero, count: weights.count) }
        let totalArea = Double(rect.width) * Double(rect.height)
        guard totalArea.isFinite, totalArea > 0 else { return Array(repeating: .zero, count: weights.count) }

        var output = Array(repeating: CGRect.zero, count: weights.count)
        var remaining = CGRect(x: rect.minX, y: rect.minY, width: rect.width, height: rect.height)
        let areas = weights.map { weight -> Double in
            guard weight.isFinite && weight > 0 else { return 0 }
            return totalArea * weight / validTotal
        }
        var positive = weights.indices.filter { areas[$0] > 0 }

        while !positive.isEmpty {
            let side = min(Double(remaining.width), Double(remaining.height))
            guard side > 0 else { break }
            var row: [Int] = [positive[0]]
            var rowArea = areas[positive[0]]
            var cursor = 1
            while cursor < positive.count {
                let candidate = positive[cursor]
                let proposed = rowArea + areas[candidate]
                if worst(row: row + [candidate], areas: areas, side: side) <= worst(row: row, areas: areas, side: side) {
                    row.append(candidate)
                    rowArea = proposed
                    cursor += 1
                } else { break }
            }
            let consumed = min(rowArea, Double(remaining.width) * Double(remaining.height))
            if remaining.width >= remaining.height {
                let stripWidth = min(Double(remaining.width), consumed / Double(remaining.height))
                var y = Double(remaining.minY)
                for (position, index) in row.enumerated() {
                    let height = position == row.count - 1
                        ? Double(remaining.maxY) - y : Double(remaining.height) * areas[index] / consumed
                    output[index] = CGRect(x: remaining.minX, y: CGFloat(y), width: CGFloat(stripWidth), height: CGFloat(max(0, height)))
                    y += height
                }
                remaining.origin.x += CGFloat(stripWidth)
                remaining.size.width = max(0, remaining.width - CGFloat(stripWidth))
            } else {
                let stripHeight = min(Double(remaining.height), consumed / Double(remaining.width))
                var x = Double(remaining.minX)
                for (position, index) in row.enumerated() {
                    let width = position == row.count - 1
                        ? Double(remaining.maxX) - x : Double(remaining.width) * areas[index] / consumed
                    output[index] = CGRect(x: CGFloat(x), y: remaining.minY, width: CGFloat(max(0, width)), height: CGFloat(stripHeight))
                    x += width
                }
                remaining.origin.y += CGFloat(stripHeight)
                remaining.size.height = max(0, remaining.height - CGFloat(stripHeight))
            }
            positive.removeFirst(row.count)
        }
        return output
    }

    private static func worst(row: [Int], areas: [Double], side: Double) -> Double {
        guard let maximum = row.map({ areas[$0] }).max(), let minimum = row.map({ areas[$0] }).min(), minimum > 0 else { return .infinity }
        let sum = row.reduce(0.0) { $0 + areas[$1] }
        return max(side * side * maximum / (sum * sum), (sum * sum) / (side * side * minimum))
    }
}
