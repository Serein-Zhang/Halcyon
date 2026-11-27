import AppKit
import SwiftUI

struct LiveSeriesPoint: Equatable {
    let x: CGFloat
    let y: CGFloat
    let segment: Int
}

struct LiveSeriesLine {
    let id: String
    let points: [LiveSeriesPoint]
    let color: Color
    let lineWidth: CGFloat
    let dash: [CGFloat]
    let fillsArea: Bool
}

/// Reads the current Core Animation presentation offset only when an interaction occurs.
@MainActor
final class LiveSeriesController: ObservableObject {
    private weak var view: LiveSeriesCanvasView?

    var horizontalOffset: CGFloat { view?.horizontalOffset ?? 0 }

    fileprivate func attach(_ view: LiveSeriesCanvasView?) {
        self.view = view
    }
}

struct LiveSeriesCanvas: NSViewRepresentable {
    let lines: [LiveSeriesLine]
    let sourceDomain: ClosedRange<Date>
    let readingInterval: TimeInterval
    let animates: Bool
    let paletteRevision: Int
    let controller: LiveSeriesController?

    func makeNSView(context: Context) -> LiveSeriesCanvasView {
        let view = LiveSeriesCanvasView()
        view.controller = controller
        controller?.attach(view)
        return view
    }

    func updateNSView(_ view: LiveSeriesCanvasView, context: Context) {
        view.controller = controller
        controller?.attach(view)
        view.update(
            lines: lines, sourceDomain: sourceDomain, readingInterval: readingInterval,
            animates: animates, paletteRevision: paletteRevision)
    }

    static func dismantleNSView(_ view: LiveSeriesCanvasView, coordinator: ()) {
        view.controller?.attach(nil)
    }
}

@MainActor
final class LiveSeriesCanvasView: NSView {
    private final class Layers {
        let gradient = CAGradientLayer()
        let fillMask = CAShapeLayer()
        let stroke = CAShapeLayer()

        init(in parent: CALayer) {
            gradient.mask = fillMask
            // The mask lives in the gradient's own space; flipping the gradient as well would
            // mirror the fill away from its stroke.
            stroke.isGeometryFlipped = true
            // Unflipped gradient space: y = 1 is the top, where the fill meets the line.
            gradient.startPoint = CGPoint(x: 0.5, y: 1)
            gradient.endPoint = CGPoint(x: 0.5, y: 0)
            stroke.fillColor = NSColor.clear.cgColor
            parent.addSublayer(gradient)
            parent.addSublayer(stroke)
        }
    }

    fileprivate weak var controller: LiveSeriesController?
    fileprivate var horizontalOffset: CGFloat {
        let position = contentLayer.presentation()?.position.x ?? contentLayer.position.x
        return position - bounds.midX
    }

    private let contentLayer = CALayer()
    private var layerByID: [String: Layers] = [:]
    private var lines: [LiveSeriesLine] = []
    private var pointSnapshot: [String: [LiveSeriesPoint]] = [:]
    private var resolvedColors: [String: [CGFloat]] = [:]
    private var sourceDomain: ClosedRange<Date>?
    private var readingInterval: TimeInterval = 0
    private var targetOffsetFraction: CGFloat = 0
    private var animates = false
    private var paletteRevision = -1
    private var lastSize = CGSize.zero

    override var isFlipped: Bool { true }

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        wantsLayer = true
        layer?.isGeometryFlipped = true
        layer?.masksToBounds = true
        contentLayer.anchorPoint = CGPoint(x: 0.5, y: 0.5)
        contentLayer.isGeometryFlipped = true
        contentLayer.masksToBounds = true
        layer?.addSublayer(contentLayer)
        setAccessibilityElement(false)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("Use init(frame:)")
    }

    func update(
        lines: [LiveSeriesLine], sourceDomain: ClosedRange<Date>,
        readingInterval: TimeInterval, animates: Bool, paletteRevision: Int
    ) {
        let nextPoints = Dictionary(uniqueKeysWithValues: lines.map { ($0.id, $0.points) })
        let previousDomain = self.sourceDomain
        let previousPoints = pointSnapshot
        let nextColors = Dictionary(
            uniqueKeysWithValues: lines.map {
                ($0.id, resolvedComponents(for: $0.color))
            })
        let restyled = paletteRevision != self.paletteRevision || nextColors != resolvedColors
        let changed =
            (previousDomain.map { $0 != sourceDomain } ?? true)
            || nextPoints != previousPoints

        self.lines = lines
        self.sourceDomain = sourceDomain
        self.readingInterval = readingInterval.isFinite && readingInterval > 0 ? readingInterval : 0
        self.animates = animates && self.readingInterval > 0
        targetOffsetFraction =
            self.animates
            ? CGFloat(
                self.readingInterval
                    / max(sourceDomain.upperBound.timeIntervalSince(sourceDomain.lowerBound), 0.001)
            )
            : 0
        pointSnapshot = nextPoints
        resolvedColors = nextColors

        ensureLayers()
        if restyled { recolor() }

        let sizeChanged = bounds.size != lastSize
        if sizeChanged {
            lastSize = bounds.size
            setLayerGeometry()
        }
        if changed || sizeChanged {
            drawPaths()
        }

        let targetOffset = bounds.width * targetOffsetFraction
        guard changed || restyled || sizeChanged else { return }
        if sizeChanged || restyled || !self.animates || previousDomain == nil {
            setOffset(targetOffset, animated: false, duration: 0)
            return
        }

        let elapsed = sourceDomain.upperBound.timeIntervalSince(previousDomain!.upperBound)
        let span = sourceDomain.upperBound.timeIntervalSince(sourceDomain.lowerBound)
        guard elapsed > 0, span > 0, elapsed.isFinite else {
            setOffset(targetOffset, animated: false, duration: 0)
            return
        }
        let travel = bounds.width * CGFloat(elapsed / span)
        let startOffset = horizontalOffset + travel
        setOffset(targetOffset, animated: true, duration: self.readingInterval, from: startOffset)
    }

    override func layout() {
        super.layout()
        guard bounds.size != lastSize else { return }
        lastSize = bounds.size
        setLayerGeometry()
        drawPaths()
        setOffset(bounds.width * targetOffsetFraction, animated: false, duration: 0)
    }

    override func viewDidChangeEffectiveAppearance() {
        super.viewDidChangeEffectiveAppearance()
        recolor()
    }

    private func ensureLayers() {
        let ids = Set(lines.map(\.id))
        let obsolete = layerByID.keys.filter { !ids.contains($0) }
        for id in obsolete {
            guard let layers = layerByID.removeValue(forKey: id) else { continue }
            layers.gradient.removeFromSuperlayer()
            layers.stroke.removeFromSuperlayer()
        }
        for (index, line) in lines.enumerated() {
            let layers = layerByID[line.id] ?? Layers(in: contentLayer)
            layerByID[line.id] = layers
            layers.gradient.zPosition = CGFloat(index * 2)
            layers.stroke.zPosition = CGFloat(index * 2 + 1)
        }
    }

    private func setLayerGeometry() {
        let size = bounds.size
        contentLayer.bounds = CGRect(origin: .zero, size: size)
        contentLayer.position = CGPoint(x: bounds.midX, y: bounds.midY)
        for layers in layerByID.values {
            layers.gradient.frame = CGRect(origin: .zero, size: size)
            layers.fillMask.frame = layers.gradient.bounds
            layers.stroke.frame = CGRect(origin: .zero, size: size)
        }
    }

    private func drawPaths() {
        let rect = CGRect(origin: .zero, size: bounds.size)
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        for line in lines {
            guard let layers = layerByID[line.id] else { continue }
            let strokePath = makePath(line.points, in: rect, closeAtBottom: false)
            layers.stroke.path = strokePath
            layers.stroke.lineWidth = line.lineWidth
            layers.stroke.lineCap = .round
            layers.stroke.lineJoin = .round
            layers.stroke.lineDashPattern = line.dash.map { NSNumber(value: Double($0)) }
            layers.stroke.isHidden = strokePath.isEmpty
            if line.fillsArea {
                // A mask is not drawn through the flipped sublayer space the stroke uses, so
                // mirror the fill outline vertically to land under its stroke.
                var mirror = CGAffineTransform(
                    a: 1, b: 0, c: 0, d: -1, tx: 0, ty: rect.maxY + rect.minY)
                layers.fillMask.path = makePath(line.points, in: rect, closeAtBottom: true)
                    .copy(using: &mirror)
                layers.gradient.isHidden = layers.fillMask.path?.isEmpty ?? true
            } else {
                layers.fillMask.path = nil
                layers.gradient.isHidden = true
            }
        }
        CATransaction.commit()
    }

    private func setOffset(
        _ target: CGFloat, animated: Bool, duration: TimeInterval, from start: CGFloat? = nil
    ) {
        contentLayer.removeAnimation(forKey: "live-series-scroll")
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        contentLayer.position = CGPoint(x: bounds.midX + target, y: bounds.midY)
        CATransaction.commit()
        guard animated, duration > 0, let start else { return }
        let animation = CABasicAnimation(keyPath: "position.x")
        animation.fromValue = bounds.midX + start
        animation.toValue = bounds.midX + target
        animation.duration = duration
        animation.timingFunction = CAMediaTimingFunction(name: .linear)
        contentLayer.add(animation, forKey: "live-series-scroll")
    }

    private func recolor() {
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        for line in lines {
            guard let layers = layerByID[line.id] else { continue }
            var color: CGColor?
            var components: [CGFloat] = []
            effectiveAppearance.performAsCurrentDrawingAppearance {
                let resolved = NSColor(line.color).usingColorSpace(.sRGB) ?? NSColor(line.color)
                color = resolved.cgColor
                components = resolved.cgColor.components ?? []
            }
            guard let color else { continue }
            resolvedColors[line.id] = components
            layers.stroke.strokeColor = color
            let baseColor = NSColor(cgColor: color) ?? NSColor.clear
            let transparent = baseColor.withAlphaComponent(0).cgColor
            let fillColor = baseColor.withAlphaComponent(0.18).cgColor
            layers.gradient.colors = [fillColor, transparent]
            layers.gradient.locations = [NSNumber(value: 0), NSNumber(value: 1)]
        }
        paletteRevision = PaletteStore.shared.revision
        CATransaction.commit()
    }

    private func resolvedComponents(for color: Color) -> [CGFloat] {
        var components: [CGFloat] = []
        effectiveAppearance.performAsCurrentDrawingAppearance {
            let resolved = NSColor(color).usingColorSpace(.sRGB) ?? NSColor(color)
            components = resolved.cgColor.components ?? []
        }
        return components
    }

    private func makePath(_ points: [LiveSeriesPoint], in rect: CGRect, closeAtBottom: Bool)
        -> CGPath
    {
        let path = CGMutablePath()
        var start = 0
        while start < points.count {
            let segment = points[start].segment
            var end = start + 1
            while end < points.count, points[end].segment == segment { end += 1 }
            guard end - start > 1 else {
                start = end
                continue
            }

            let coordinates = points[start..<end].map {
                CGPoint(x: rect.minX + $0.x * rect.width, y: rect.maxY - $0.y * rect.height)
            }
            path.move(to: coordinates[0])
            appendMonotoneCurves(coordinates, to: path)
            if closeAtBottom {
                path.addLine(to: CGPoint(x: coordinates[coordinates.count - 1].x, y: rect.maxY))
                path.addLine(to: CGPoint(x: coordinates[0].x, y: rect.maxY))
                path.closeSubpath()
            }
            start = end
        }
        return path
    }

    private func appendMonotoneCurves(_ points: [CGPoint], to path: CGMutablePath) {
        let intervalCount = points.count - 1
        var widths = Array(repeating: CGFloat.zero, count: intervalCount)
        var slopes = Array(repeating: CGFloat.zero, count: intervalCount)
        for index in 0..<intervalCount {
            widths[index] = points[index + 1].x - points[index].x
            guard widths[index] > 0 else {
                for point in points.dropFirst() { path.addLine(to: point) }
                return
            }
            slopes[index] = (points[index + 1].y - points[index].y) / widths[index]
        }

        var tangents = Array(repeating: CGFloat.zero, count: points.count)
        tangents[0] = slopes[0]
        tangents[points.count - 1] = slopes[intervalCount - 1]
        if points.count > 2 {
            for index in 1..<(points.count - 1) {
                let previous = slopes[index - 1]
                let next = slopes[index]
                guard previous * next > 0 else { continue }
                let beforeWidth = widths[index - 1]
                let afterWidth = widths[index]
                let firstWeight = 2 * afterWidth + beforeWidth
                let secondWeight = afterWidth + 2 * beforeWidth
                tangents[index] =
                    (firstWeight + secondWeight)
                    / (firstWeight / previous + secondWeight / next)
            }
        }

        for index in 0..<intervalCount {
            let slope = slopes[index]
            if slope == 0 {
                tangents[index] = 0
                tangents[index + 1] = 0
                continue
            }
            let alpha = tangents[index] / slope
            let beta = tangents[index + 1] / slope
            let magnitude = alpha * alpha + beta * beta
            if magnitude > 9 {
                let scale = 3 / magnitude.squareRoot()
                tangents[index] = scale * alpha * slope
                tangents[index + 1] = scale * beta * slope
            }
        }

        for index in 0..<intervalCount {
            let width = widths[index]
            path.addCurve(
                to: points[index + 1],
                control1: CGPoint(
                    x: points[index].x + width / 3,
                    y: points[index].y + tangents[index] * width / 3),
                control2: CGPoint(
                    x: points[index + 1].x - width / 3,
                    y: points[index + 1].y - tangents[index + 1] * width / 3))
        }
    }
}
