import AppKit
import QuartzCore
import SwiftUI

/// A small self-drawn busy indicator: a short neutral arc over a faint ring.
///
/// The arc turns on the render server through one repeating Core Animation rotation, capped at
/// `BusyIndicator.framesPerSecond`, so the main thread does no per-frame work. It holds still,
/// drawn statically, while the hosting surface is hidden or covered (`surfaceIsActive`) and
/// whenever Reduce Motion is on. Colours are design tokens and follow light, dark and Increase
/// Contrast.
package struct BusyIndicator: View {
    /// Rotation frame-rate ceiling. A 10-point arc moves about 1.1 pt per frame at this rate.
    package static let framesPerSecond: Float = 20
    /// Seconds per revolution.
    package static let period: CFTimeInterval = 1.2

    let size: CGFloat
    let label: String

    @Environment(\.surfaceIsActive) private var surfaceIsActive
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    package init(size: CGFloat = 10, label: String = String(localized: "正在进行")) {
        self.size = size
        self.label = label
    }

    package var body: some View {
        BusyIndicatorRepresentable(spins: surfaceIsActive && !reduceMotion, size: size)
            .frame(width: size, height: size)
            .accessibilityElement()
            .accessibilityLabel(Text(verbatim: label))
            .accessibilityAddTraits(.updatesFrequently)
    }
}

private struct BusyIndicatorRepresentable: NSViewRepresentable {
    let spins: Bool
    let size: CGFloat

    func makeNSView(context: Context) -> BusyIndicatorView {
        let view = BusyIndicatorView(frame: NSRect(x: 0, y: 0, width: size, height: size))
        view.spins = spins
        return view
    }

    func updateNSView(_ view: BusyIndicatorView, context: Context) {
        view.spins = spins
    }
}

/// The ring is drawn in `draw(_:)`; the arc is drawn there too while still, so view caching and
/// offscreen captures show it. While turning, the drawn arc is omitted and a shape sublayer
/// carries it instead.
final class BusyIndicatorView: NSView {
    /// Fraction of the circle the arc covers.
    static let arcFraction: CGFloat = 0.28
    static let rotationKey = "halcyon.busy.rotation"

    let arcLayer = CAShapeLayer()

    var spins = false {
        didSet {
            guard spins != oldValue else { return }
            updateMotion()
        }
    }

    /// True while the rotation is attached.
    var isTurning: Bool { arcLayer.animation(forKey: Self.rotationKey) != nil }

    override init(frame: NSRect) {
        super.init(frame: frame)
        wantsLayer = true
        layerContentsRedrawPolicy = .onSetNeedsDisplay
        arcLayer.fillColor = nil
        arcLayer.lineCap = .round
        arcLayer.isHidden = true
        layer?.addSublayer(arcLayer)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("init(coder:) is unavailable") }

    override var isOpaque: Bool { false }

    var lineWidth: CGFloat { max(1.5, min(bounds.width, bounds.height) / 8) }

    private var ringRect: CGRect {
        let side = min(bounds.width, bounds.height)
        let inset = lineWidth / 2
        return CGRect(
            x: bounds.midX - side / 2 + inset, y: bounds.midY - side / 2 + inset,
            width: side - lineWidth, height: side - lineWidth)
    }

    /// The arc as a path starting at twelve o'clock and running clockwise, in an unflipped
    /// coordinate space centred on `center`.
    private func arcPath(center: CGPoint, radius: CGFloat) -> CGPath {
        let path = CGMutablePath()
        let start = CGFloat.pi / 2
        path.addArc(
            center: center, radius: radius, startAngle: start,
            endAngle: start - 2 * .pi * Self.arcFraction, clockwise: true)
        return path
    }

    override func layout() {
        super.layout()
        let rect = ringRect
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        arcLayer.bounds = CGRect(origin: .zero, size: bounds.size)
        arcLayer.position = CGPoint(x: bounds.midX, y: bounds.midY)
        arcLayer.lineWidth = lineWidth
        arcLayer.path = arcPath(
            center: CGPoint(x: bounds.width / 2, y: bounds.height / 2), radius: rect.width / 2)
        arcLayer.contentsScale = window?.backingScaleFactor ?? 2
        CATransaction.commit()
        needsDisplay = true
    }

    override func draw(_ dirtyRect: NSRect) {
        let rect = ringRect
        guard rect.width > 0, let context = NSGraphicsContext.current?.cgContext else { return }
        context.setLineWidth(lineWidth)
        context.setLineCap(.round)
        context.setStrokeColor(
            DesignTokens.Colors.textTertiaryNSColor.withAlphaComponent(0.28).cgColor)
        context.strokeEllipse(in: rect)
        guard !isTurning else { return }
        context.setStrokeColor(DesignTokens.Colors.textSecondaryNSColor.cgColor)
        context.addPath(arcPath(center: CGPoint(x: rect.midX, y: rect.midY), radius: rect.width / 2))
        context.strokePath()
    }

    override func viewDidChangeEffectiveAppearance() {
        super.viewDidChangeEffectiveAppearance()
        resolveColors()
        needsDisplay = true
    }

    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        resolveColors()
        updateMotion()
    }

    override func viewDidHide() {
        super.viewDidHide()
        updateMotion()
    }

    override func viewDidUnhide() {
        super.viewDidUnhide()
        updateMotion()
    }

    private func resolveColors() {
        effectiveAppearance.performAsCurrentDrawingAppearance {
            arcLayer.strokeColor = DesignTokens.Colors.textSecondaryNSColor.cgColor
        }
    }

    private func updateMotion() {
        let turn = spins && window != nil && !isHiddenOrHasHiddenAncestor
        guard turn != isTurning else { return }
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        if turn {
            let rotation = CABasicAnimation(keyPath: "transform.rotation.z")
            rotation.fromValue = 0
            rotation.toValue = -2 * Double.pi
            rotation.duration = BusyIndicator.period
            rotation.repeatCount = .infinity
            rotation.isRemovedOnCompletion = false
            rotation.preferredFrameRateRange = CAFrameRateRange(
                minimum: 8, maximum: BusyIndicator.framesPerSecond,
                preferred: BusyIndicator.framesPerSecond)
            arcLayer.add(rotation, forKey: Self.rotationKey)
            arcLayer.isHidden = false
        } else {
            arcLayer.removeAnimation(forKey: Self.rotationKey)
            arcLayer.isHidden = true
        }
        CATransaction.commit()
        needsDisplay = true
    }
}
