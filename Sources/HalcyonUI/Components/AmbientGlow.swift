import AppKit
import HalcyonCore
import QuartzCore
import SwiftUI

/// A radial status glow rendered and animated by Core Animation while its surface is visible.
package struct AmbientGlow: View {
    private let color: Color?
    private let temperature: Double?
    private let fallback: Color
    private let height: CGFloat

    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.surfaceIsActive) private var surfaceIsActive
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    package init(color: Color, state: String, height: CGFloat = 240) {
        self.color = color
        self.temperature = nil
        self.fallback = color
        self.height = max(1, height)
        _ = state
    }

    package init(temperature celsius: Double?, fallback: Color, height: CGFloat = 240) {
        self.color = nil
        self.temperature = celsius.flatMap { $0.isFinite ? $0 : nil }
        self.fallback = fallback
        self.height = max(1, height)
    }

    package var body: some View {
        let glowColor = temperature.map {
            TemperatureRamp.glowColor(celsius: $0, scheme: colorScheme)
        } ?? color ?? fallback
        AmbientGlowSurface(
            color: glowColor, colorScheme: colorScheme, active: surfaceIsActive,
            reduceMotion: reduceMotion)
            .frame(height: height)
            .allowsHitTesting(false)
            .accessibilityHidden(true)
    }
}

private struct AmbientGlowSurface: NSViewRepresentable {
    let color: Color
    let colorScheme: ColorScheme
    let active: Bool
    let reduceMotion: Bool

    func makeNSView(context: Context) -> AmbientGlowLayerView {
        AmbientGlowLayerView()
    }

    func updateNSView(_ view: AmbientGlowLayerView, context: Context) {
        view.configure(
            color: color, colorScheme: colorScheme, active: active, reduceMotion: reduceMotion)
    }

    static func dismantleNSView(_ view: AmbientGlowLayerView, coordinator: ()) {
        view.detach()
    }
}

private final class GlowWindowVisibilityObservation: @unchecked Sendable {
    let tokens: [NSObjectProtocol]
    init(_ tokens: [NSObjectProtocol]) { self.tokens = tokens }
    deinit {
        tokens.forEach { NotificationCenter.default.removeObserver($0) }
    }
}

@MainActor
private enum GlowClipViewBoundsNotifications {
    private final class Registration {
        weak var clipView: NSClipView?
        let originalPostsBoundsChangedNotifications: Bool
        var observerCount = 0

        init(clipView: NSClipView) {
            self.clipView = clipView
            originalPostsBoundsChangedNotifications = clipView.postsBoundsChangedNotifications
        }
    }

    private static var registrations: [ObjectIdentifier: Registration] = [:]

    static func addObserver(for clipView: NSClipView) {
        let identifier = ObjectIdentifier(clipView)
        if let registration = registrations[identifier], registration.clipView === clipView {
            registration.observerCount += 1
        } else {
            let registration = Registration(clipView: clipView)
            registration.observerCount = 1
            registrations[identifier] = registration
        }
        clipView.postsBoundsChangedNotifications = true
    }

    static func removeObserver(for clipView: NSClipView) {
        let identifier = ObjectIdentifier(clipView)
        guard let registration = registrations[identifier], registration.clipView === clipView
        else { return }
        registration.observerCount -= 1
        guard registration.observerCount == 0 else { return }
        clipView.postsBoundsChangedNotifications = registration.originalPostsBoundsChangedNotifications
        registrations.removeValue(forKey: identifier)
    }
}

@MainActor
private final class AmbientGlowLayerView: NSView {
    private static let opacityAnimationKey = "ambient-glow-opacity"
    private static let scaleAnimationKey = "ambient-glow-scale"
    private static let colorAnimationKey = "ambient-glow-color"
    private static let foregroundFrameRateRange = CAFrameRateRange(
        minimum: 8, maximum: 20, preferred: 15)
    private static let backgroundFrameRateRange = CAFrameRateRange(
        minimum: 4, maximum: 8, preferred: 6)

    private let motionLayer = CALayer()
    private let gradient = CAGradientLayer()
    private var color: Color = .clear
    private var resolvedColor: NSColor?
    private var colorScheme: ColorScheme = .light
    private var active = false
    private var reduceMotion = false
    private var peakOpacity: Float = 0.10
    private var hasColor = false
    private var hasConfiguration = false
    private var motionAnimationStartTime: CFTimeInterval?
    private var motionAnimationIsForKeyWindow: Bool?
    private var motionAnimationPeakOpacity: Float?
    private var lastLayoutSize = CGSize.zero
    private var visibilityObserver: GlowWindowVisibilityObservation?
    private var scrollBoundsObserver: NSObjectProtocol?
    private weak var observedClipView: NSClipView?

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        wantsLayer = true
        guard let root = layer else { return }
        root.addSublayer(motionLayer)
        motionLayer.addSublayer(gradient)
        gradient.type = .radial
        gradient.startPoint = CGPoint(x: 0.5, y: 0.5)
        // Radial radii come from both axes of endPoint − startPoint; a zero y offset draws nothing.
        gradient.endPoint = CGPoint(x: 1, y: 1)
        gradient.locations = [0, 0.3, 0.65, 1]
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("Use init(frame:)") }

    private var isSurfaceVisible: Bool {
        active && !visibleRect.isEmpty && !isHiddenOrHasHiddenAncestor
            && window?.isVisible == true && window?.occlusionState.contains(.visible) == true
    }
    private var mayAnimate: Bool { isSurfaceVisible && !reduceMotion }

    func configure(
        color: Color, colorScheme: ColorScheme, active: Bool, reduceMotion: Bool
    ) {
        let appearanceChanged = self.colorScheme != colorScheme
        let colorInputChanged = self.color != color
        let activeChanged = self.active != active
        let reduceMotionChanged = self.reduceMotion != reduceMotion
        guard !hasConfiguration || colorInputChanged || appearanceChanged || activeChanged
            || reduceMotionChanged
        else { return }

        let nextColor = colorInputChanged || appearanceChanged || !hasColor
            ? resolve(color, colorScheme: colorScheme)
            : nil
        let colorChanged = nextColor.map { candidate in
            resolvedColor.map { $0.cgColor != candidate.cgColor } ?? true
        } ?? false
        let motionChanged = activeChanged || reduceMotionChanged || appearanceChanged

        self.color = color
        self.colorScheme = colorScheme
        self.active = active
        self.reduceMotion = reduceMotion
        peakOpacity = colorScheme == .dark ? 0.16 : 0.10
        hasConfiguration = true

        if colorChanged, let nextColor {
            setColor(nextColor, animated: mayAnimate)
        } else if !mayAnimate, gradient.animation(forKey: Self.colorAnimationKey) != nil {
            gradient.removeAnimation(forKey: Self.colorAnimationKey)
        }
        if motionChanged || motionLayer.animation(forKey: Self.opacityAnimationKey) == nil {
            updateMotion()
        }
    }

    override func layout() {
        super.layout()
        guard bounds.size != lastLayoutSize else { return }
        lastLayoutSize = bounds.size
        motionLayer.frame = bounds
        let diameter = max(1, bounds.height)
        gradient.bounds = CGRect(x: 0, y: 0, width: diameter, height: diameter)
        gradient.position = CGPoint(x: motionLayer.bounds.midX, y: motionLayer.bounds.midY)
        gradient.transform = CATransform3DMakeScale(bounds.width / diameter, 1, 1)
    }

    override func viewDidMoveToSuperview() {
        super.viewDidMoveToSuperview()
        updateScrollBoundsObservation()
        refreshMotionForVisibility()
    }


    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        visibilityObserver = nil
        updateScrollBoundsObservation()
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
                        self?.refreshMotionForVisibility()
                    }
                }
            }
            visibilityObserver = GlowWindowVisibilityObservation(tokens)
        }
        refreshMotionForVisibility()
    }

    private func updateScrollBoundsObservation() {
        let nextClipView = enclosingScrollView?.contentView
        guard observedClipView !== nextClipView else { return }
        removeScrollBoundsObservation()
        guard let nextClipView else { return }
        GlowClipViewBoundsNotifications.addObserver(for: nextClipView)
        observedClipView = nextClipView
        scrollBoundsObserver = NotificationCenter.default.addObserver(
            forName: NSView.boundsDidChangeNotification, object: nextClipView, queue: .main
        ) { [weak self] _ in
            MainActor.assumeIsolated {
                self?.refreshMotionForVisibility()
            }
        }
    }

    private func removeScrollBoundsObservation() {
        if let scrollBoundsObserver {
            NotificationCenter.default.removeObserver(scrollBoundsObserver)
            self.scrollBoundsObserver = nil
        }
        if let observedClipView {
            GlowClipViewBoundsNotifications.removeObserver(for: observedClipView)
            self.observedClipView = nil
        }
    }

    private func refreshMotionForVisibility() {
        if isSurfaceVisible { updateMotion() }
        else { stop() }
    }

    func detach() {
        removeScrollBoundsObservation()
        visibilityObserver = nil
        stop()
    }

    override func viewDidHide() {
        super.viewDidHide()
        stop()
    }

    override func viewDidUnhide() {
        super.viewDidUnhide()
        refreshMotionForVisibility()
    }

    override func viewDidChangeEffectiveAppearance() {
        super.viewDidChangeEffectiveAppearance()
        guard hasColor else { return }
        let appearanceScheme: ColorScheme =
            effectiveAppearance.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua ? .dark : .light
        guard appearanceScheme != colorScheme else { return }
        colorScheme = appearanceScheme
        peakOpacity = appearanceScheme == .dark ? 0.16 : 0.10
        if let nextColor = resolve(color, colorScheme: appearanceScheme) {
            setColor(nextColor, animated: mayAnimate)
        }
        updateMotion()
    }

    func stop() {
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        motionLayer.removeAnimation(forKey: Self.opacityAnimationKey)
        motionLayer.removeAnimation(forKey: Self.scaleAnimationKey)
        gradient.removeAnimation(forKey: Self.colorAnimationKey)
        motionLayer.opacity = peakOpacity
        motionLayer.transform = CATransform3DIdentity
        motionAnimationStartTime = nil
        motionAnimationIsForKeyWindow = nil
        CATransaction.commit()
    }

    private func resolve(_ color: Color, colorScheme: ColorScheme) -> NSColor? {
        guard let appearance = NSAppearance(
            named: colorScheme == .dark ? .darkAqua : .aqua)
        else { return nil }
        var resolved: NSColor?
        appearance.performAsCurrentDrawingAppearance {
            resolved = NSColor(color).usingColorSpace(.sRGB)
        }
        return resolved
    }

    private func colors(for color: NSColor) -> [CGColor] {
        [1.0, 0.55, 0.12, 0.0].map { color.withAlphaComponent($0).cgColor }
    }

    private func setColor(_ nextColor: NSColor, animated: Bool) {
        let targetColors = colors(for: nextColor)
        let currentColors = (gradient.presentation() as? CAGradientLayer)?.colors as? [CGColor]
            ?? gradient.colors as? [CGColor]
        resolvedColor = nextColor
        hasColor = true

        CATransaction.begin()
        CATransaction.setDisableActions(true)
        gradient.colors = targetColors
        CATransaction.commit()

        gradient.removeAnimation(forKey: Self.colorAnimationKey)
        guard animated, let currentColors else { return }
        let animation = CABasicAnimation(keyPath: "colors")
        animation.fromValue = currentColors
        animation.toValue = targetColors
        animation.duration = 1.2
        animation.timingFunction = CAMediaTimingFunction(name: .easeInEaseOut)
        animation.preferredFrameRateRange = CAFrameRateRange(
            minimum: 8, maximum: 20, preferred: 15)
        gradient.add(animation, forKey: Self.colorAnimationKey)
    }

    private func updateMotion() {
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        if mayAnimate {
            motionLayer.opacity = peakOpacity
            let isWindowKey = window?.isKeyWindow == true
            let hasOpacityAnimation =
                motionLayer.animation(forKey: Self.opacityAnimationKey) != nil
            let hasScaleAnimation = motionLayer.animation(forKey: Self.scaleAnimationKey) != nil
            if !hasOpacityAnimation || !hasScaleAnimation
                || motionAnimationIsForKeyWindow != isWindowKey
                || motionAnimationPeakOpacity != peakOpacity
            {
                let now = motionLayer.convertTime(CACurrentMediaTime(), from: nil)
                let beginTime = hasOpacityAnimation && hasScaleAnimation
                    ? motionAnimationStartTime ?? now
                    : now
                installMotionAnimations(beginTime: beginTime, forKeyWindow: isWindowKey)
            }
        } else {
            motionLayer.removeAnimation(forKey: Self.opacityAnimationKey)
            motionLayer.removeAnimation(forKey: Self.scaleAnimationKey)
            motionLayer.opacity = peakOpacity
            motionLayer.transform = CATransform3DIdentity
            motionAnimationStartTime = nil
            motionAnimationIsForKeyWindow = nil
            motionAnimationPeakOpacity = nil
        }
        CATransaction.commit()
    }
    private func installMotionAnimations(
        beginTime: CFTimeInterval, forKeyWindow isWindowKey: Bool
    ) {
        let frameRateRange = isWindowKey
            ? Self.foregroundFrameRateRange
            : Self.backgroundFrameRateRange

        let opacity = CABasicAnimation(keyPath: "opacity")
        opacity.fromValue = peakOpacity * 0.62
        opacity.toValue = peakOpacity
        opacity.beginTime = beginTime
        opacity.duration = 2.8
        opacity.autoreverses = true
        opacity.repeatCount = .infinity
        opacity.timingFunction = CAMediaTimingFunction(name: .easeInEaseOut)
        opacity.preferredFrameRateRange = frameRateRange

        let scale = CABasicAnimation(keyPath: "transform.scale")
        scale.fromValue = 0.97
        scale.toValue = 1.03
        scale.beginTime = beginTime
        scale.duration = 2.8
        scale.autoreverses = true
        scale.repeatCount = .infinity
        scale.timingFunction = CAMediaTimingFunction(name: .easeInEaseOut)
        scale.preferredFrameRateRange = frameRateRange

        motionLayer.removeAnimation(forKey: Self.opacityAnimationKey)
        motionLayer.removeAnimation(forKey: Self.scaleAnimationKey)
        motionLayer.add(opacity, forKey: Self.opacityAnimationKey)
        motionLayer.add(scale, forKey: Self.scaleAnimationKey)
        motionAnimationStartTime = beginTime
        motionAnimationIsForKeyWindow = isWindowKey
        motionAnimationPeakOpacity = peakOpacity
    }
}

extension TemperatureRamp {
    package static func glowColor(celsius: Double, scheme: ColorScheme) -> Color {
        let palette: [(temperature: Double, color: Color)] = [
            (55, DesignTokens.Colors.accent),
            (80, DesignTokens.Colors.statusAttention),
            (92, DesignTokens.Colors.statusElevated),
            (100, DesignTokens.Colors.statusCritical),
        ]
        let value = celsius.isFinite ? celsius : 55
        guard let appearance = NSAppearance(
            named: scheme == .dark ? .darkAqua : .aqua)
        else { return palette[0].color }

        func resolve(_ color: Color) -> NSColor? {
            var resolved: NSColor?
            appearance.performAsCurrentDrawingAppearance {
                resolved = NSColor(color).usingColorSpace(.sRGB)
            }
            return resolved
        }
        if value <= palette[0].temperature {
            return resolve(palette[0].color).map(Color.init(nsColor:)) ?? palette[0].color
        }
        if value >= palette[palette.count - 1].temperature {
            let terminal = palette[palette.count - 1].color
            return resolve(terminal).map(Color.init(nsColor:)) ?? terminal
        }

        for index in 1..<palette.count where value <= palette[index].temperature {
            let lower = palette[index - 1]
            let upper = palette[index]
            guard let lowerColor = resolve(lower.color), let upperColor = resolve(upper.color) else {
                return lower.color
            }
            let fraction = (value - lower.temperature) / (upper.temperature - lower.temperature)
            let interpolated = OKLabColor.interpolate(
                from: lowerColor, to: upperColor, fraction: fraction, preservingChroma: true)
            return interpolated.map(Color.init(nsColor:)) ?? lower.color
        }
        return palette[0].color
    }
}
