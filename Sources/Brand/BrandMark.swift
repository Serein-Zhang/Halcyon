import CoreGraphics

package enum BrandMark {
    package static let glyphBoundsInTile = CGRect(x: 0.0954, y: 0.2857, width: 0.8092, height: 0.5045)
    package static let paper = CGColor(srgbRed: 242 / 255, green: 238 / 255, blue: 230 / 255, alpha: 1)
    package static let ink = CGColor(srgbRed: 35 / 255, green: 39 / 255, blue: 44 / 255, alpha: 1)
    package static let edge = CGColor(srgbRed: 217 / 255, green: 211 / 255, blue: 199 / 255, alpha: 1)

    /// 单位图块中的图形只算一次。布尔并集很贵，而侧边栏图标每次布局、菜单栏图标每次重绘都会取路径；
    /// 之后每次只做缩放平移，与原先先在单位坐标求并集再变换的结果相同。
    /// `union` 返回不可变的 CGPath，这里只读不写，跨线程共享是安全的。
    nonisolated(unsafe) private static let unitGlyphPath: CGPath = makeUnitGlyphPath()

    package static func glyphPath(inTile tile: CGRect) -> CGPath {
        var transform = CGAffineTransform(a: tile.width, b: 0, c: 0, d: tile.height, tx: tile.minX, ty: tile.minY)
        return unitGlyphPath.copy(using: &transform)!
    }

    private static func makeUnitGlyphPath() -> CGPath {
        let path = CGMutablePath()
        let center = CGPoint(x: 0.5, y: -0.7321)
        let outer: CGFloat = 0.4464
        let inner: CGFloat = 0.125
        let flip = CGAffineTransform(scaleX: 1, y: -1)

        for index in 0..<6 {
            let start = CGFloat(25 + Double(index) * 22.1667) * .pi / 180
            let end = (CGFloat(25 + Double(index) * 22.1667) + 19.1667) * .pi / 180
            let sector = CGMutablePath()
            sector.move(to: CGPoint(x: center.x + outer * cos(start), y: center.y + outer * sin(start)))
            sector.addArc(center: center, radius: outer, startAngle: start, endAngle: end, clockwise: false)
            sector.addLine(to: CGPoint(x: center.x + inner * cos(end), y: center.y + inner * sin(end)))
            sector.addArc(center: center, radius: inner, startAngle: end, endAngle: start, clockwise: true)
            sector.closeSubpath()
            path.addPath(sector, transform: flip)
        }

        let pivot = CGPoint(x: 0.5, y: 0.75)
        let pivotPath = CGPath(ellipseIn: CGRect(x: pivot.x - 0.0402, y: pivot.y - 0.0402, width: 0.0804, height: 0.0804), transform: nil)
        var combined = path.union(pivotPath)
        for end in [CGPoint(x: 0.6133, y: 0.6793), CGPoint(x: 0.3867, y: 0.6793)] {
            let rib = CGMutablePath()
            rib.move(to: pivot)
            rib.addLine(to: end)
            combined = combined.union(rib.copy(strokingWithWidth: 0.0268, lineCap: .round, lineJoin: .round, miterLimit: 10))
        }
        return combined
    }

    package static func glyphPath(fitting rect: CGRect) -> CGPath {
        let bounds = glyphBoundsInTile
        let scale = min(rect.width / bounds.width, rect.height / bounds.height)
        let tile = CGRect(
            x: rect.midX - bounds.midX * scale,
            y: rect.midY - bounds.midY * scale,
            width: scale,
            height: scale
        )
        return glyphPath(inTile: tile)
    }
}
