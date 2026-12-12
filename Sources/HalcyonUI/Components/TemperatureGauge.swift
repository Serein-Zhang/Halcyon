import AppKit
import HalcyonCore
import QuartzCore
import SwiftUI

/// Absolute-temperature arc. Core Animation reveals a fixed temperature colour ramp through a
/// stroke mask; unknown readings leave only the neutral track and an em dash.
package struct TemperatureGauge: View {
    let celsius: Double?
    let range: ClosedRange<Double>
    let lineWidth: CGFloat
    let unit: TemperatureUnit
    let fractionDigits: Int
    let scale: TemperatureColorScale

    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.surfaceIsActive) private var surfaceIsActive
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    package init(
        celsius: Double?, range: ClosedRange<Double> = TemperatureRamp.gaugeRange,
        lineWidth: CGFloat = 8, unit: TemperatureUnit = .celsius,
        fractionDigits: Int = 0, scale: TemperatureColorScale = .standard
    ) {
        self.celsius = celsius
        self.range = range
        self.lineWidth = lineWidth
        self.unit = unit
        self.fractionDigits = max(0, fractionDigits)
        self.scale = scale
    }

    package var body: some View {
        let value = celsius.flatMap { $0.isFinite ? $0 : nil }
        let readoutSize: CGFloat = fractionDigits > 0 ? 30 : 44
        ZStack {
            TemperatureGaugeSurface(
                celsius: value, range: range, lineWidth: lineWidth, colorScheme: colorScheme,
                active: surfaceIsActive, reduceMotion: reduceMotion, scale: scale)
                .accessibilityHidden(true)
            DesignReadout(
                value: value.map {
                    DisplayFormat.temperatureValue($0, unit: unit, fractionDigits: fractionDigits)
                },
                numericValue: value.map(unit.value(fromCelsius:)),
                unit: unit.symbol, size: readoutSize,
                color: value.flatMap { scale.color(at: $0, scheme: colorScheme) }
                    ?? DesignTokens.Colors.textTertiary
            )
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .center)
        }
        .aspectRatio(1, contentMode: .fit)
        .accessibilityElement(children: .combine)
        .accessibilityLabel(String(localized: "温度"))
    }
}

private struct TemperatureGaugeSurface: NSViewRepresentable {
    let celsius: Double?
    let range: ClosedRange<Double>
    let lineWidth: CGFloat
    let colorScheme: ColorScheme
    let active: Bool
    let reduceMotion: Bool
    let scale: TemperatureColorScale

    func makeNSView(context: Context) -> TemperatureGaugeLayerView {
        TemperatureGaugeLayerView()
    }

    func updateNSView(_ view: TemperatureGaugeLayerView, context: Context) {
        view.configure(
            celsius: celsius, range: range, lineWidth: lineWidth, colorScheme: colorScheme,
            active: active, reduceMotion: reduceMotion, scale: scale)
    }

    static func dismantleNSView(_ view: TemperatureGaugeLayerView, coordinator: ()) {
        view.stop()
    }
}

private final class GaugeWindowVisibilityObservation: @unchecked Sendable {
    let tokens: [NSObjectProtocol]
    init(_ tokens: [NSObjectProtocol]) { self.tokens = tokens }
    deinit {
        tokens.forEach { NotificationCenter.default.removeObserver($0) }
    }
}

@MainActor
private final class TemperatureGaugeLayerView: NSView {
    private static let arcAnimationKey = "temperature-gauge-stroke"
    private static let foregroundFrameRateRange = CAFrameRateRange(
        minimum: 8, maximum: 20, preferred: 15)
    private static let backgroundFrameRateRange = CAFrameRateRange(
        minimum: 4, maximum: 8, preferred: 6)

    /// Arc and conic angles are written y-down; this container flips them so the opening sits at
    /// the bottom inside AppKit's y-up backing layer.
    private let dial = CALayer()
    private let track = CAShapeLayer()
    private let gradient = CAGradientLayer()
    private let fillMask = CAShapeLayer()
    private var range = TemperatureRamp.gaugeRange
    private var lineWidth: CGFloat = 8
    private var scale = TemperatureColorScale.standard
    private var colorScheme: ColorScheme = .light
    private var active = false
    private var reduceMotion = false
    private var hasPalette = false
    private var hasConfigured = false
    private var lastLayoutSize = CGSize.zero
    private var visibilityObserver: GaugeWindowVisibilityObservation?
    private var arcAnimationStartTime: CFTimeInterval?
    private var arcAnimationFromFraction: CGFloat?
    private var arcAnimationToFraction: CGFloat?
    private var arcAnimationIsForKeyWindow: Bool?

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        wantsLayer = true
        guard let root = layer else { return }
        root.addSublayer(dial)
        dial.addSublayer(track)
        gradient.type = .conic
        gradient.startPoint = CGPoint(x: 0.5, y: 0.5)
        let startAngle = CGFloat.pi * 3 / 4
        gradient.endPoint = CGPoint(
            x: 0.5 + cos(startAngle) * 0.5, y: 0.5 + sin(startAngle) * 0.5)
        gradient.mask = fillMask
        dial.addSublayer(gradient)
        track.fillColor = nil
        track.lineCap = .round
        fillMask.fillColor = nil
        fillMask.strokeColor = NSColor.white.cgColor
        fillMask.lineCap = .round
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("Use init(frame:)") }

    private var isSurfaceVisible: Bool {
        active && !isHiddenOrHasHiddenAncestor && window?.isVisible == true
            && window?.occlusionState.contains(.visible) == true
    }

    private var mayAnimate: Bool { isSurfaceVisible && !reduceMotion }

    func configure(
        celsius: Double?, range: ClosedRange<Double>, lineWidth: CGFloat,
        colorScheme: ColorScheme, active: Bool, reduceMotion: Bool, scale: TemperatureColorScale
    ) {
        let nextRange = range
        let nextLineWidth = max(0, lineWidth)
        let nextCelsius = celsius.flatMap { $0.isFinite ? $0 : nil }
        let nextFraction = nextCelsius.flatMap { TemperatureRamp.fraction($0, in: nextRange) } ?? 0
        let paletteChanged = !hasPalette || self.range != nextRange
            || self.colorScheme != colorScheme || self.scale != scale
        let geometryChanged = self.lineWidth != nextLineWidth
        let valueChanged = nextFraction != fillMask.strokeEnd
        let configurationChanged = !hasConfigured || paletteChanged || geometryChanged || valueChanged
            || self.active != active || self.reduceMotion != reduceMotion
        guard configurationChanged else { return }

        let presentationFraction = (fillMask.presentation() as? CAShapeLayer)?.strokeEnd
            ?? fillMask.strokeEnd

        self.range = nextRange
        self.lineWidth = nextLineWidth
        self.scale = scale
        self.colorScheme = colorScheme
        self.active = active
        self.reduceMotion = reduceMotion
        let shouldAnimate = hasConfigured && valueChanged && nextCelsius != nil && mayAnimate
            && arcLengthInPixels(
                from: presentationFraction, to: nextFraction, lineWidth: nextLineWidth) >= 1

        CATransaction.begin()
        CATransaction.setDisableActions(true)
        if geometryChanged { updateGeometry() }
        track.lineWidth = nextLineWidth
        fillMask.lineWidth = nextLineWidth
        if paletteChanged { updatePalette() }
        if valueChanged || !mayAnimate || !hasConfigured {
            fillMask.removeAnimation(forKey: Self.arcAnimationKey)
            arcAnimationStartTime = nil
            arcAnimationFromFraction = nil
            arcAnimationToFraction = nil
            arcAnimationIsForKeyWindow = nil
            fillMask.strokeEnd = nextFraction
        }
        CATransaction.commit()
        hasConfigured = true

        guard shouldAnimate else { return }
        let beginTime = fillMask.convertTime(CACurrentMediaTime(), from: nil)
        let isWindowKey = window?.isKeyWindow == true
        let animation = makeArcAnimation(
            from: presentationFraction, to: nextFraction, beginTime: beginTime,
            isWindowKey: isWindowKey)
        arcAnimationStartTime = beginTime
        arcAnimationFromFraction = presentationFraction
        arcAnimationToFraction = nextFraction
        arcAnimationIsForKeyWindow = isWindowKey
        fillMask.add(animation, forKey: Self.arcAnimationKey)
    }

    override func layout() {
        super.layout()
        guard bounds.size != lastLayoutSize else { return }
        lastLayoutSize = bounds.size
        updateGeometry()
    }

    private func updateGeometry() {
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        dial.frame = bounds
        dial.sublayerTransform = CATransform3DMakeScale(1, -1, 1)
        track.frame = bounds
        gradient.frame = bounds
        fillMask.frame = bounds
        let path = makeArcPath(in: bounds)
        track.path = path
        fillMask.path = path
        CATransaction.commit()
    }

    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        visibilityObserver = nil
        if let window {
            let names: [Notification.Name] = [
                NSWindow.didChangeOcclusionStateNotification,
                NSWindow.didBecomeKeyNotification,
                NSWindow.didResignKeyNotification,
            ]
            let tokens = names.map { name in
                NotificationCenter.default.addObserver(
                    forName: name, object: window, queue: .main
                ) { [weak self] _ in
                    MainActor.assumeIsolated {
                        guard let self else { return }
                        if self.isSurfaceVisible { self.refreshAnimationFrameRate() }
                        else { self.stop() }
                    }
                }
            }
            visibilityObserver = GaugeWindowVisibilityObservation(tokens)
        }
        if !isSurfaceVisible { stop() }
        else { refreshAnimationFrameRate() }
        refreshAppearance()
    }

    override func viewDidHide() {
        super.viewDidHide()
        stop()
    }

    override func viewDidUnhide() {
        super.viewDidUnhide()
        if !isSurfaceVisible { stop() }
    }

    override func viewDidChangeEffectiveAppearance() {
        super.viewDidChangeEffectiveAppearance()
        refreshAppearance()
    }

    func stop() {
        fillMask.removeAnimation(forKey: Self.arcAnimationKey)
        arcAnimationStartTime = nil
        arcAnimationFromFraction = nil
        arcAnimationToFraction = nil
        arcAnimationIsForKeyWindow = nil
    }

    private func refreshAppearance() {
        let appearanceScheme: ColorScheme =
            effectiveAppearance.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua ? .dark : .light
        guard colorScheme != appearanceScheme else {
            updateTrackColor()
            return
        }
        colorScheme = appearanceScheme
        hasPalette = false
        updatePalette()
    }
    private func refreshAnimationFrameRate() {
        guard fillMask.animation(forKey: Self.arcAnimationKey) != nil,
            let beginTime = arcAnimationStartTime,
            let from = arcAnimationFromFraction,
            let to = arcAnimationToFraction
        else { return }
        let isWindowKey = window?.isKeyWindow == true
        guard arcAnimationIsForKeyWindow != isWindowKey else { return }
        let animation = makeArcAnimation(
            from: from, to: to, beginTime: beginTime, isWindowKey: isWindowKey)
        fillMask.removeAnimation(forKey: Self.arcAnimationKey)
        fillMask.add(animation, forKey: Self.arcAnimationKey)
        arcAnimationIsForKeyWindow = isWindowKey
    }

    private func makeArcAnimation(
        from: CGFloat, to: CGFloat, beginTime: CFTimeInterval, isWindowKey: Bool
    ) -> CABasicAnimation {
        let animation = CABasicAnimation(keyPath: "strokeEnd")
        animation.fromValue = from
        animation.toValue = to
        animation.beginTime = beginTime
        animation.duration = 0.6
        animation.timingFunction = CAMediaTimingFunction(
            controlPoints: 0.22, 1, 0.36, 1)
        animation.preferredFrameRateRange = isWindowKey
            ? Self.foregroundFrameRateRange
            : Self.backgroundFrameRateRange
        return animation
    }

    private func arcLengthInPixels(
        from startFraction: CGFloat, to endFraction: CGFloat, lineWidth: CGFloat
    ) -> CGFloat {
        let radius = max(0, min(bounds.width, bounds.height) / 2 - lineWidth / 2)
        return abs(endFraction - startFraction) * radius * (CGFloat.pi * 1.5)
            * (window?.backingScaleFactor ?? 1)
    }

    private func updatePalette() {
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        let span = range.upperBound - range.lowerBound
        guard range.lowerBound.isFinite, range.upperBound.isFinite,
            span.isFinite, span > 0
        else {
            let neutral = DesignTokens.Colors.textTertiaryNSColor.cgColor
            gradient.colors = [neutral, neutral, neutral]
            gradient.locations = [0, 0.75, 1]
            updateTrackColor()
            hasPalette = true
            CATransaction.commit()
            return
        }

        let subdivisions = max(1, min(180, Int(ceil(span))))
        var colors: [CGColor] = []
        var locations: [NSNumber] = []
        colors.reserveCapacity(subdivisions + 3)
        locations.reserveCapacity(subdivisions + 3)
        for index in 0...subdivisions {
            let fraction = Double(index) / Double(subdivisions)
            let temperature = range.lowerBound + span * fraction
            guard let color = scale.nsColor(at: temperature, scheme: colorScheme) else {
                continue
            }
            colors.append(color.cgColor)
            locations.append(NSNumber(value: fraction * 0.75))
        }
        // The 90° gap behind the opening is split: the end cap keeps the hottest colour while the
        // start cap, which overhangs the seam, keeps the coolest one instead of wrapping to red.
        if let firstColor = colors.first, let lastColor = colors.last,
            let lastLocation = locations.last
        {
            colors.append(lastColor)
            locations.append(NSNumber(value: max(0.75, lastLocation.doubleValue)))
            colors.append(lastColor)
            locations.append(0.875)
            colors.append(firstColor)
            locations.append(0.875)
            colors.append(firstColor)
            locations.append(1)
        }
        gradient.locations = locations
        gradient.colors = colors
        updateTrackColor()
        hasPalette = true
        CATransaction.commit()
    }

    private func updateTrackColor() {
        effectiveAppearance.performAsCurrentDrawingAppearance {
            track.strokeColor = DesignTokens.Colors.hairlineNSColor.cgColor
        }
    }

    private func makeArcPath(in bounds: CGRect) -> CGPath {
        let radius = max(0, min(bounds.width, bounds.height) / 2 - lineWidth / 2)
        let center = CGPoint(x: bounds.midX, y: bounds.midY)
        let path = CGMutablePath()
        let start = CGFloat.pi * 3 / 4
        let quarterTurn = CGFloat.pi / 2
        let controlDistance = (4.0 / 3.0) * tan(quarterTurn / 4) * radius
        func point(_ angle: CGFloat) -> CGPoint {
            CGPoint(x: center.x + radius * cos(angle), y: center.y + radius * sin(angle))
        }
        func tangent(_ angle: CGFloat) -> CGPoint {
            CGPoint(x: -sin(angle), y: cos(angle))
        }
        path.move(to: point(start))
        for index in 0..<3 {
            let firstAngle = start + CGFloat(index) * quarterTurn
            let lastAngle = firstAngle + quarterTurn
            let first = point(firstAngle)
            let last = point(lastAngle)
            let firstTangent = tangent(firstAngle)
            let lastTangent = tangent(lastAngle)
            path.addCurve(
                to: last,
                control1: CGPoint(
                    x: first.x + controlDistance * firstTangent.x,
                    y: first.y + controlDistance * firstTangent.y),
                control2: CGPoint(
                    x: last.x - controlDistance * lastTangent.x,
                    y: last.y - controlDistance * lastTangent.y))
        }
        return path
    }
}
