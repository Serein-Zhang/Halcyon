import AppKit
import SwiftUI

// Per-sample motion runs in Core Animation: the render server interpolates it, so a new reading
// costs the app no per-frame work. The same motion as SwiftUI animations re-renders the whole
// window on every display frame, which measured about +20% CPU on a 165 Hz display.

@MainActor
private enum LayerMotion {
    static let rollDuration: CFTimeInterval = 0.3

    static func duration(for readingInterval: TimeInterval) -> CFTimeInterval {
        guard readingInterval.isFinite, readingInterval > 0 else { return 1.8 }
        return min(max(readingInterval * 0.9, 0.25), 4.5)
    }

    static func setFrame(
        _ layer: CALayer, to frame: CGRect, animated: Bool, duration: CFTimeInterval
    ) {
        let bounds = CGRect(origin: .zero, size: frame.size)
        let position = CGPoint(x: frame.midX, y: frame.midY)
        if layer.bounds != bounds {
            setValue(
                layer, keyPath: "bounds", from: layer.presentation()?.bounds, to: bounds,
                animated: animated, duration: duration
            ) {
                layer.bounds = bounds
            }
        }
        if layer.position != position {
            setValue(
                layer, keyPath: "position", from: layer.presentation()?.position, to: position,
                animated: animated, duration: duration
            ) {
                layer.position = position
            }
        }
    }

    static func setOpacity(
        _ layer: CALayer, to opacity: Float, animated: Bool, duration: CFTimeInterval
    ) {
        guard layer.opacity != opacity else { return }
        setValue(
            layer, keyPath: "opacity",
            from: layer.presentation().map { NSNumber(value: $0.opacity) },
            to: NSNumber(value: opacity), animated: animated, duration: duration
        ) {
            layer.opacity = opacity
        }
    }

    static func setStrokeEnd(
        _ layer: CAShapeLayer, to strokeEnd: CGFloat, animated: Bool, duration: CFTimeInterval
    ) {
        guard layer.strokeEnd != strokeEnd else { return }
        setValue(
            layer, keyPath: "strokeEnd",
            from: layer.presentation().map { NSNumber(value: Double($0.strokeEnd)) },
            to: NSNumber(value: Double(strokeEnd)), animated: animated, duration: duration
        ) {
            layer.strokeEnd = strokeEnd
        }
    }
    static func cancelAnimations(on layer: CALayer) {
        layer.removeAnimation(forKey: "halcyon.bounds")
        layer.removeAnimation(forKey: "halcyon.position")
        layer.removeAnimation(forKey: "halcyon.opacity")
        layer.removeAnimation(forKey: "halcyon.strokeEnd")
    }

    private static func setValue(
        _ layer: CALayer, keyPath: String, from: Any?, to: Any,
        animated: Bool, duration: CFTimeInterval, setModelValue: () -> Void
    ) {
        let animationKey = "halcyon.\(keyPath)"
        guard animated, let from else {
            layer.removeAnimation(forKey: animationKey)
            CATransaction.begin()
            CATransaction.setDisableActions(true)
            setModelValue()
            CATransaction.commit()
            return
        }

        CATransaction.begin()
        CATransaction.setDisableActions(true)
        setModelValue()
        CATransaction.commit()

        let animation = CABasicAnimation(keyPath: keyPath)
        animation.fromValue = from
        animation.toValue = to
        animation.duration = duration
        animation.timingFunction = CAMediaTimingFunction(name: .linear)
        layer.add(animation, forKey: animationKey)
    }
}

extension EnvironmentValues {
    /// Readings animate while their surface is on screen and Reduce Motion is off.
    var animatesReadings: Bool { surfaceIsActive && !accessibilityReduceMotion }
}

extension NSFont {
    package static func instrumentDigits(size: CGFloat, weight: NSFont.Weight) -> NSFont {
        .monospacedDigitSystemFont(ofSize: size + Theme.fontIncrease, weight: weight)
    }
}

// MARK: - Rolling text

/// A reading whose changed characters roll in from below, drawn by Core Animation. An optional
/// unit sits on the same baseline and never rolls.
package struct RollingReadout: View {
    let text: String
    let font: NSFont
    var color: NSColor = .labelColor
    var unit: String? = nil
    var unitFont: NSFont? = nil

    package init(
        text: String, font: NSFont, color: NSColor = .labelColor,
        unit: String? = nil, unitFont: NSFont? = nil
    ) {
        self.text = text
        self.font = font
        self.color = color
        self.unit = unit
        self.unitFont = unitFont
    }

    package var body: some View {
        RollingTextRepresentable(
            content: RollingTextView.Content(
                text: text, font: font, color: color, unit: unit, unitFont: unitFont ?? font,
                unitColor: .secondaryLabelColor)
        )
        .accessibilityRepresentation {
            Text(verbatim: unit.map { "\(text) \($0)" } ?? text)
        }
    }
}

private struct RollingTextRepresentable: NSViewRepresentable {
    let content: RollingTextView.Content

    func makeNSView(context: Context) -> RollingTextView { RollingTextView() }

    func updateNSView(_ view: RollingTextView, context: Context) {
        view.update(content, animated: context.environment.animatesReadings)
    }

    func sizeThatFits(
        _ proposal: ProposedViewSize, nsView: RollingTextView, context: Context
    ) -> CGSize? {
        nsView.measuredLayout(for: content).size
    }
}

@MainActor
private final class RollingTextView: NSView {
    struct Content: Equatable {
        var text: String
        var font: NSFont
        var color: NSColor
        var unit: String?
        var unitFont: NSFont
        var unitColor: NSColor
    }

    /// Character frames on a shared baseline, in bottom-up layer coordinates.
    struct Layout {
        static let unitSpacing: CGFloat = 3

        let characters: [Character]
        let frames: [CGRect]
        let unitFrame: CGRect?
        let size: CGSize

        init(_ content: Content) {
            let unitFont = content.unit == nil ? content.font : content.unitFont
            let ascent = max(content.font.ascender, unitFont.ascender)
            let descent = max(-content.font.descender, -unitFont.descender)
            let baseline = ceil(descent)
            func frame(x: CGFloat, width: CGFloat, font: NSFont) -> CGRect {
                let height = ceil(font.ascender - font.descender)
                return CGRect(
                    x: x, y: baseline + font.ascender - height, width: width, height: height)
            }
            var x: CGFloat = 0
            var frames: [CGRect] = []
            characters = Array(content.text)
            for character in characters {
                let width = (String(character) as NSString).size(withAttributes: [
                    .font: content.font
                ])
                .width
                frames.append(frame(x: x, width: ceil(width), font: content.font))
                x += width
            }
            self.frames = frames
            if let unit = content.unit {
                x += Self.unitSpacing
                let width = (unit as NSString).size(withAttributes: [.font: unitFont]).width
                unitFrame = frame(x: x, width: ceil(width), font: unitFont)
                x += width
            } else {
                unitFrame = nil
            }
            size = CGSize(width: ceil(x), height: baseline + ceil(ascent))
        }
    }

    private var content: Content?
    private var contentLayout: Layout?
    private var measurement: (content: Content, layout: Layout)?
    private var glyphs: [CATextLayer] = []
    private let unitLayer = CATextLayer()
    /// Characters rolled out by the last change; invisible, removed on the next change.
    private var retired: [CATextLayer] = []

    override init(frame: NSRect) {
        super.init(frame: frame)
        wantsLayer = true
        layer?.masksToBounds = false
        unitLayer.isHidden = true
        layer?.addSublayer(unitLayer)
        setAccessibilityElement(false)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("Use init(frame:)")
    }

    override var intrinsicContentSize: NSSize {
        contentLayout?.size ?? .zero
    }

    /// SwiftUI probes a representable repeatedly during layout. Color-only changes do not
    /// change glyph metrics, so measure each text/font combination once per view.
    func measuredLayout(for content: Content) -> Layout {
        if let measurement,
            measurement.content.text == content.text,
            measurement.content.font == content.font,
            measurement.content.unit == content.unit,
            measurement.content.unitFont == content.unitFont
        {
            return measurement.layout
        }
        let layout = Layout(content)
        measurement = (content, layout)
        return layout
    }

    func update(_ new: Content, animated: Bool) {
        guard new != content else { return }
        let old = content
        let previousSize = contentLayout?.size
        let layout = measuredLayout(for: new)
        content = new
        contentLayout = layout
        if previousSize != layout.size {
            invalidateIntrinsicContentSize()
        }
        let sameStyle =
            old.map {
                $0.font == new.font && $0.color == new.color && $0.unit == new.unit
                    && $0.unitFont == new.unitFont && $0.unitColor == new.unitColor
            } ?? false
        rebuild(from: old, animated: animated && sameStyle && window != nil)
    }

    override func layout() {
        super.layout()
        guard let contentLayout else { return }
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        place(contentLayout)
        CATransaction.commit()
    }

    override func viewDidChangeEffectiveAppearance() {
        super.viewDidChangeEffectiveAppearance()
        recolor()
    }

    override func viewDidChangeBackingProperties() {
        super.viewDidChangeBackingProperties()
        let scale = backingScale
        for layer in glyphs + [unitLayer] { layer.contentsScale = scale }
    }

    private var backingScale: CGFloat {
        window?.backingScaleFactor ?? NSScreen.main?.backingScaleFactor ?? 2
    }

    private func rebuild(from old: Content?, animated: Bool) {
        guard let content, let layout = contentLayout, let host = layer else { return }
        let previous = old.map { Array($0.text) } ?? []
        let rolls = animated && previous.count == layout.characters.count
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        retired.forEach { $0.removeFromSuperlayer() }
        retired = []
        var next: [CATextLayer] = []
        var entering: [CATextLayer] = []
        var leaving: [CATextLayer] = []
        for (index, character) in layout.characters.enumerated() {
            if rolls, previous[index] == character, glyphs.indices.contains(index) {
                next.append(glyphs[index])
                continue
            }
            let glyph = makeLayer(String(character), font: content.font, color: content.color)
            host.addSublayer(glyph)
            next.append(glyph)
            entering.append(glyph)
            if rolls, glyphs.indices.contains(index) { leaving.append(glyphs[index]) }
        }
        if !rolls {
            leaving = glyphs
            if !animated { leaving.forEach { $0.removeFromSuperlayer() } }
        }
        glyphs = next
        if let unit = content.unit {
            configure(unitLayer, string: unit, font: content.unitFont, color: content.unitColor)
            unitLayer.isHidden = false
        } else {
            unitLayer.isHidden = true
        }
        place(layout)
        CATransaction.commit()
        guard animated else { return }
        // Changed characters rise into place; a change of length crossfades instead.
        let distance = rolls ? layout.size.height * 0.3 : 0
        for glyph in entering { animate(glyph, from: -distance, appearing: true) }
        for glyph in leaving { animate(glyph, from: 0, to: distance, appearing: false) }
        retired = leaving
    }

    private func place(_ layout: Layout) {
        let dy = max(0, (bounds.height - layout.size.height) / 2)
        for (glyph, frame) in zip(glyphs, layout.frames) {
            glyph.frame = frame.offsetBy(dx: 0, dy: dy)
        }
        if let unitFrame = layout.unitFrame { unitLayer.frame = unitFrame.offsetBy(dx: 0, dy: dy) }
    }

    private func animate(_ glyph: CATextLayer, from: CGFloat, to: CGFloat = 0, appearing: Bool) {
        let position = glyph.position
        let move = CABasicAnimation(keyPath: "position.y")
        move.fromValue = position.y + from
        move.toValue = position.y + to
        let fade = CABasicAnimation(keyPath: "opacity")
        fade.fromValue = appearing ? 0 : 1
        fade.toValue = appearing ? 1 : 0
        let group = CAAnimationGroup()
        group.animations = [move, fade]
        group.duration = LayerMotion.rollDuration
        group.timingFunction = CAMediaTimingFunction(name: .easeOut)
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        glyph.opacity = appearing ? 1 : 0
        glyph.position.y = position.y + to
        CATransaction.commit()
        glyph.add(group, forKey: "roll")
    }

    private func makeLayer(_ string: String, font: NSFont, color: NSColor) -> CATextLayer {
        let glyph = CATextLayer()
        configure(glyph, string: string, font: font, color: color)
        return glyph
    }

    /// An attributed string keeps the exact system font and tabular digits.
    private func configure(_ layer: CATextLayer, string: String, font: NSFont, color: NSColor) {
        var resolved: CGColor?
        effectiveAppearance.performAsCurrentDrawingAppearance { resolved = color.cgColor }
        layer.string = NSAttributedString(
            string: string,
            attributes: [
                .font: font,
                NSAttributedString.Key(kCTForegroundColorAttributeName as String): resolved
                    ?? color.cgColor,
            ])
        layer.isWrapped = false
        layer.alignmentMode = .left
        layer.contentsScale = backingScale
    }

    private func recolor() {
        guard let content else { return }
        for (glyph, character) in zip(glyphs, content.text) {
            configure(glyph, string: String(character), font: content.font, color: content.color)
        }
        if let unit = content.unit {
            configure(unitLayer, string: unit, font: content.unitFont, color: content.unitColor)
        }
    }
}

// MARK: - Scale markers

/// The scale's range and markers glide in Core Animation between samples.
struct GaugeBar: NSViewRepresentable {
    let fraction: Double?
    let range: ClosedRange<Double>?
    let secondary: Double?
    let target: Double?
    let tint: NSColor
    let barHeight: CGFloat
    /// Fills up to `fraction` with the temperature scale's colors (`TemperatureScale.stops`).
    let temperature: Bool

    func makeNSView(context: Context) -> GaugeBarView { GaugeBarView() }

    func updateNSView(_ view: GaugeBarView, context: Context) {
        view.update(
            fraction: fraction, range: range, secondary: secondary, target: target,
            tint: tint, barHeight: barHeight, temperature: temperature,
            animated: context.environment.animatesReadings,
            readingInterval: context.environment.readingInterval)
    }
}

@MainActor
final class GaugeBarView: NSView {
    private let track = CALayer()
    private let fillLayer = CAGradientLayer()
    private let fillMask = CALayer()
    private let rangeLayer = CALayer()
    private let mainMarker = CALayer()
    private let secondaryMarker = CALayer()
    private let targetMarker = CALayer()
    private var fraction: Double?
    private var range: ClosedRange<Double>?
    private var secondary: Double?
    private var target: Double?
    private var tint: NSColor?
    /// The tint resolved in the current appearance; dynamic and blended colors arrive as new
    /// objects every sample, so restyling compares what they draw.
    private var tintComponents: [CGFloat]?
    private var temperature = false
    private var gaugeStyle = TemperatureGaugeStyle.gradient
    private var temperatureRole: PaletteRole?
    private var paletteRevision = -1
    private var barHeight: CGFloat = 4
    private var hasUpdated = false

    override init(frame: NSRect) {
        super.init(frame: frame)
        wantsLayer = true
        fillMask.backgroundColor = NSColor.black.cgColor
        fillLayer.mask = fillMask
        for sublayer in [track, fillLayer, rangeLayer, secondaryMarker, targetMarker, mainMarker] {
            layer?.addSublayer(sublayer)
        }
        setAccessibilityElement(false)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("Use init(frame:)")
    }

    func update(
        fraction: Double?, range: ClosedRange<Double>?, secondary: Double?, target: Double?,
        tint: NSColor, barHeight: CGFloat, temperature: Bool, animated: Bool,
        readingInterval: TimeInterval
    ) {
        let components = resolvedComponents(tint)
        let revision = PaletteStore.shared.revision
        let gaugeStyle = temperature ? Palette.temperatureGaugeStyle : .gradient
        let temperatureRole =
            temperature && gaugeStyle == .current
            ? TemperatureScale.statusRole(atGaugeFraction: fraction) : nil
        let tintChanged = components != tintComponents
        let roleChanged = temperatureRole != self.temperatureRole
        let restyled =
            !hasUpdated || barHeight != self.barHeight || temperature != self.temperature
            || gaugeStyle != self.gaugeStyle || revision != paletteRevision
        self.fraction = fraction
        self.range = range
        self.secondary = secondary
        self.target = target
        self.tint = tint
        tintComponents = components
        self.temperature = temperature
        self.gaugeStyle = gaugeStyle
        self.temperatureRole = temperatureRole
        paletteRevision = revision
        if restyled {
            recolor()
        } else {
            if roleChanged && temperature && gaugeStyle == .current { recolorCurrentFill() }
            if tintChanged { recolorMarkers() }
        }
        let shouldAnimate = animated && !restyled && window != nil
        if !shouldAnimate {
            LayerMotion.cancelAnimations(on: track)
            LayerMotion.cancelAnimations(on: fillLayer)
            LayerMotion.cancelAnimations(on: fillMask)
            LayerMotion.cancelAnimations(on: rangeLayer)
            LayerMotion.cancelAnimations(on: mainMarker)
            LayerMotion.cancelAnimations(on: secondaryMarker)
            LayerMotion.cancelAnimations(on: targetMarker)
        }
        place(
            animated: shouldAnimate,
            duration: LayerMotion.duration(for: readingInterval)
        )
        hasUpdated = true
    }

    override func layout() {
        super.layout()
        place(animated: false, duration: 0)
    }

    override func viewDidChangeEffectiveAppearance() {
        super.viewDidChangeEffectiveAppearance()
        LayerMotion.cancelAnimations(on: track)
        LayerMotion.cancelAnimations(on: fillLayer)
        LayerMotion.cancelAnimations(on: fillMask)
        LayerMotion.cancelAnimations(on: rangeLayer)
        LayerMotion.cancelAnimations(on: mainMarker)
        LayerMotion.cancelAnimations(on: secondaryMarker)
        LayerMotion.cancelAnimations(on: targetMarker)
        recolor()
    }

    private func place(animated: Bool, duration: CFTimeInterval) {
        let width = max(bounds.width, 0)
        let y = (bounds.height - barHeight) / 2
        LayerMotion.setFrame(
            track, to: CGRect(x: 0, y: y, width: width, height: barHeight),
            animated: animated, duration: duration)
        track.cornerRadius = barHeight / 2
        if let range, range.lowerBound.isFinite, range.upperBound.isFinite {
            let start = min(max(range.lowerBound, 0), 1)
            let end = min(max(range.upperBound, 0), 1)
            LayerMotion.setOpacity(rangeLayer, to: 1, animated: animated, duration: duration)
            LayerMotion.setFrame(
                rangeLayer,
                to: CGRect(
                    x: width * start, y: y, width: width * (end - start), height: barHeight),
                animated: animated, duration: duration
            )
            rangeLayer.cornerRadius = barHeight / 2
        } else {
            LayerMotion.setOpacity(rangeLayer, to: 0, animated: false, duration: 0)
        }
        LayerMotion.setFrame(
            fillLayer, to: CGRect(x: 0, y: y, width: width, height: barHeight),
            animated: animated, duration: duration
        )
        if let fraction, fraction.isFinite {
            let fillWidth = width * CGFloat(min(max(fraction, 0), 1))
            LayerMotion.setFrame(
                fillMask, to: CGRect(x: 0, y: 0, width: fillWidth, height: barHeight),
                animated: animated, duration: duration
            )
            fillMask.cornerRadius = barHeight / 2
            LayerMotion.setOpacity(
                fillLayer, to: fillWidth > 0 && temperature ? 1 : 0,
                animated: animated, duration: duration
            )
        } else {
            LayerMotion.setOpacity(fillLayer, to: 0, animated: false, duration: 0)
            LayerMotion.setFrame(
                fillMask, to: CGRect(x: 0, y: 0, width: 0, height: barHeight),
                animated: false, duration: 0
            )
        }
        placeMarker(
            mainMarker, fraction: fraction, width: 2, height: 12,
            animated: animated, duration: duration)
        placeMarker(
            secondaryMarker, fraction: secondary, width: 1, height: 8,
            animated: animated, duration: duration)
        placeMarker(
            targetMarker, fraction: target, width: 2, height: 8,
            animated: animated, duration: duration)
    }

    private func placeMarker(
        _ layer: CALayer, fraction: Double?, width: CGFloat, height: CGFloat,
        animated: Bool, duration: CFTimeInterval
    ) {
        guard let fraction, fraction.isFinite else {
            LayerMotion.setOpacity(layer, to: 0, animated: false, duration: 0)
            return
        }
        let position = CGFloat(min(max(fraction, 0), 1))
        LayerMotion.setOpacity(layer, to: 1, animated: animated, duration: duration)
        LayerMotion.setFrame(
            layer,
            to: CGRect(
                x: min(max(bounds.width * position - width / 2, 0), max(bounds.width - width, 0)),
                y: (bounds.height - height) / 2, width: width, height: height),
            animated: animated, duration: duration
        )
    }

    private func resolvedComponents(_ color: NSColor) -> [CGFloat]? {
        var components: [CGFloat]?
        effectiveAppearance.performAsCurrentDrawingAppearance {
            components = color.usingColorSpace(.sRGB)?.cgColor.components
        }
        return components
    }

    private func recolor() {
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        effectiveAppearance.performAsCurrentDrawingAppearance {
            track.backgroundColor = Theme.trackColor.cgColor
            rangeLayer.backgroundColor =
                NSColor.secondaryLabelColor.withAlphaComponent(0.35).cgColor
            if temperature {
                if gaugeStyle == .current {
                    setCurrentFillColor()
                } else {
                    let stops = TemperatureScale.stops(for: gaugeStyle)
                    fillLayer.colors = stops.map {
                        let color = NSColor($0.color)
                        return (color.usingColorSpace(.sRGB) ?? color).cgColor
                    }
                    fillLayer.locations = stops.map { NSNumber(value: Double($0.location)) }
                }
                fillLayer.startPoint = CGPoint(x: 0, y: 0.5)
                fillLayer.endPoint = CGPoint(x: 1, y: 0.5)
            }
            recolorMarkersWithoutTransaction()
        }
        CATransaction.commit()
    }

    private func setCurrentFillColor() {
        let color = Palette.nsColor(temperatureRole ?? .statusNormal)
        let cgColor = (color.usingColorSpace(.sRGB) ?? color).cgColor
        fillLayer.colors = [cgColor, cgColor]
        fillLayer.locations = [0, 1]
    }

    private func recolorCurrentFill() {
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        effectiveAppearance.performAsCurrentDrawingAppearance { setCurrentFillColor() }
        CATransaction.commit()
    }

    private func recolorMarkersWithoutTransaction() {
        guard let tint else { return }
        mainMarker.backgroundColor = tint.cgColor
        secondaryMarker.backgroundColor = NSColor.secondaryLabelColor.cgColor
        targetMarker.backgroundColor = NSColor.controlAccentColor.cgColor
    }

    private func recolorMarkers() {
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        effectiveAppearance.performAsCurrentDrawingAppearance { recolorMarkersWithoutTransaction() }
        CATransaction.commit()
    }
}
struct ReadingProgressBar: NSViewRepresentable {
    enum Style: Equatable {
        case meter(temperature: Bool)
        case fan(controlling: Bool)
    }

    let fraction: Double?
    let target: Double?
    let tint: NSColor
    let barHeight: CGFloat
    let style: Style
    let animated: Bool
    let readingInterval: TimeInterval

    func makeNSView(context: Context) -> ReadingProgressBarView { ReadingProgressBarView() }

    func updateNSView(_ view: ReadingProgressBarView, context: Context) {
        view.update(
            fraction: fraction, target: target, tint: tint, barHeight: barHeight, style: style,
            animated: animated, readingInterval: readingInterval
        )
    }
}

@MainActor
final class ReadingProgressBarView: NSView {
    private let track = CALayer()
    private let fill = CAGradientLayer()
    private let fillMask = CALayer()
    private let targetMarker = CALayer()
    private var fraction: Double?
    private var target: Double?
    private var tint: NSColor?
    private var tintComponents: [CGFloat]?
    private var style: ReadingProgressBar.Style = .meter(temperature: false)
    private var barHeight: CGFloat = 6
    private var paletteRevision = -1
    private var gaugeStyle = TemperatureGaugeStyle.gradient
    private var temperatureRole: PaletteRole?
    private var hasUpdated = false

    override init(frame: NSRect) {
        super.init(frame: frame)
        wantsLayer = true
        fillMask.backgroundColor = NSColor.black.cgColor
        fill.mask = fillMask
        for sublayer in [track, fill, targetMarker] {
            layer?.addSublayer(sublayer)
        }
        setAccessibilityElement(false)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("Use init(frame:)")
    }

    func update(
        fraction: Double?, target: Double?, tint: NSColor, barHeight: CGFloat,
        style: ReadingProgressBar.Style, animated: Bool, readingInterval: TimeInterval
    ) {
        let components = resolvedComponents(tint)
        let revision = PaletteStore.shared.revision
        let isTemperature: Bool
        if case .meter(let temperature) = style {
            isTemperature = temperature
        } else {
            isTemperature = false
        }
        let gaugeStyle = isTemperature ? Palette.temperatureGaugeStyle : .gradient
        let temperatureRole =
            isTemperature && gaugeStyle == .current
            ? TemperatureScale.statusRole(atGaugeFraction: fraction) : nil
        let tintChanged = components != tintComponents
        let roleChanged = temperatureRole != self.temperatureRole
        let restyled =
            !hasUpdated || barHeight != self.barHeight || style != self.style
            || gaugeStyle != self.gaugeStyle || revision != paletteRevision
        self.fraction = fraction
        self.target = target
        self.tint = tint
        tintComponents = components
        self.barHeight = barHeight
        self.style = style
        self.gaugeStyle = gaugeStyle
        self.temperatureRole = temperatureRole
        paletteRevision = revision
        if restyled {
            recolor()
        } else if roleChanged && isTemperature && gaugeStyle == .current {
            recolorCurrentFill()
        } else if tintChanged && !isTemperature {
            recolor()
        }
        let shouldAnimate = animated && hasUpdated && !restyled && window != nil
        if !shouldAnimate {
            LayerMotion.cancelAnimations(on: track)
            LayerMotion.cancelAnimations(on: fill)
            LayerMotion.cancelAnimations(on: fillMask)
            LayerMotion.cancelAnimations(on: targetMarker)
        }
        place(
            animated: shouldAnimate,
            duration: LayerMotion.duration(for: readingInterval)
        )
        hasUpdated = true
    }

    override func layout() {
        super.layout()
        place(animated: false, duration: 0)
    }

    override func viewDidChangeEffectiveAppearance() {
        super.viewDidChangeEffectiveAppearance()
        LayerMotion.cancelAnimations(on: track)
        LayerMotion.cancelAnimations(on: fill)
        LayerMotion.cancelAnimations(on: fillMask)
        LayerMotion.cancelAnimations(on: targetMarker)
        recolor()
    }

    private func place(animated: Bool, duration: CFTimeInterval) {
        let width = max(bounds.width, 0)
        let isFan: Bool
        if case .fan = style {
            isFan = true
        } else {
            isFan = false
        }
        let height: CGFloat = isFan ? 7 : barHeight
        let y = (bounds.height - height) / 2
        LayerMotion.setFrame(
            track, to: CGRect(x: 0, y: y, width: width, height: height),
            animated: animated, duration: duration
        )
        track.cornerRadius = height / 2

        let usableFraction = fraction.flatMap { $0.isFinite ? min(max($0, 0), 1) : nil }
        if let usableFraction {
            let fillWidth: CGFloat
            if !isFan, usableFraction > 0 {
                fillWidth = max(height, width * CGFloat(usableFraction))
            } else {
                fillWidth = width * CGFloat(usableFraction)
            }
            let isTemperature: Bool
            if case .meter(let temperature) = style {
                isTemperature = temperature
            } else {
                isTemperature = false
            }
            let fillFrameWidth = isTemperature ? width : fillWidth
            LayerMotion.setOpacity(fill, to: 1, animated: false, duration: 0)
            LayerMotion.setFrame(
                fill, to: CGRect(x: 0, y: y, width: fillFrameWidth, height: height),
                animated: animated, duration: duration
            )
            LayerMotion.setFrame(
                fillMask, to: CGRect(x: 0, y: 0, width: fillWidth, height: height),
                animated: animated, duration: duration
            )
            fillMask.cornerRadius = height / 2
        } else {
            LayerMotion.setOpacity(fill, to: 0, animated: false, duration: 0)
            LayerMotion.setFrame(
                fillMask, to: CGRect(x: 0, y: 0, width: 0, height: height),
                animated: false, duration: 0
            )
        }

        if isFan, let target, target.isFinite {
            let markerWidth: CGFloat = 2
            let position = CGFloat(min(max(target, 0), 1))
            LayerMotion.setOpacity(targetMarker, to: 1, animated: animated, duration: duration)
            LayerMotion.setFrame(
                targetMarker,
                to: CGRect(
                    x: min(max(width * position - markerWidth / 2, 0), max(width - markerWidth, 0)),
                    y: (bounds.height - 14) / 2, width: markerWidth, height: 14
                ),
                animated: animated, duration: duration
            )
            targetMarker.cornerRadius = 1
        } else {
            LayerMotion.setOpacity(targetMarker, to: 0, animated: false, duration: 0)
        }
    }

    private func resolvedComponents(_ color: NSColor) -> [CGFloat]? {
        var components: [CGFloat]?
        effectiveAppearance.performAsCurrentDrawingAppearance {
            components = color.usingColorSpace(.sRGB)?.cgColor.components
        }
        return components
    }

    private func recolor() {
        guard let tint else { return }
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        effectiveAppearance.performAsCurrentDrawingAppearance {
            track.backgroundColor = Theme.trackColor.cgColor
            switch style {
            case .meter(let temperature):
                if temperature {
                    if gaugeStyle == .current {
                        setCurrentFillColor()
                    } else {
                        let stops = TemperatureScale.stops(for: gaugeStyle)
                        fill.colors = stops.map {
                            let color = NSColor($0.color)
                            return (color.usingColorSpace(.sRGB) ?? color).cgColor
                        }
                        fill.locations = stops.map { NSNumber(value: Double($0.location)) }
                    }
                } else {
                    fill.colors = [tint.withAlphaComponent(0.7).cgColor, tint.cgColor]
                    fill.locations = [0, 1]
                }
            case .fan:
                fill.colors = [tint.cgColor, tint.cgColor]
                fill.locations = [0, 1]
            }
            fill.startPoint = CGPoint(x: 0, y: 0.5)
            fill.endPoint = CGPoint(x: 1, y: 0.5)
            if case .fan(let controlling) = style, controlling {
                targetMarker.backgroundColor = NSColor(Theme.accent).cgColor
            } else {
                targetMarker.backgroundColor = NSColor.secondaryLabelColor.cgColor
            }
        }
        CATransaction.commit()
    }

    private func setCurrentFillColor() {
        let color = Palette.nsColor(temperatureRole ?? .statusNormal)
        let cgColor = (color.usingColorSpace(.sRGB) ?? color).cgColor
        fill.colors = [cgColor, cgColor]
        fill.locations = [0, 1]
    }

    private func recolorCurrentFill() {
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        effectiveAppearance.performAsCurrentDrawingAppearance { setCurrentFillColor() }
        CATransaction.commit()
    }
    override func hitTest(_ point: NSPoint) -> NSView? { nil }
}

struct RingGaugeLayer: NSViewRepresentable {
    let fraction: Double?
    let style: TemperatureGaugeStyle?
    let animated: Bool
    let readingInterval: TimeInterval

    func makeNSView(context: Context) -> RingGaugeLayerView { RingGaugeLayerView() }

    func updateNSView(_ view: RingGaugeLayerView, context: Context) {
        view.update(
            fraction: fraction, style: style, animated: animated,
            readingInterval: readingInterval
        )
    }
}

@MainActor
final class RingGaugeLayerView: NSView {
    private static let nominalLineWidth: CGFloat = 12
    private let track = CAShapeLayer()
    private let valueArc = CAShapeLayer()
    private let gradient = CAGradientLayer()
    private var paletteRevision = -1
    private var hasUpdated = false
    private var gaugeStyle = TemperatureGaugeStyle.gradient
    private var temperatureRole: PaletteRole?

    override init(frame: NSRect) {
        super.init(frame: frame)
        wantsLayer = true
        track.fillColor = nil
        track.strokeEnd = 1
        track.lineWidth = Self.nominalLineWidth
        track.lineCap = .round
        valueArc.fillColor = nil
        valueArc.strokeColor = NSColor.white.cgColor
        valueArc.strokeEnd = 0
        valueArc.lineWidth = Self.nominalLineWidth
        valueArc.lineCap = .round
        gradient.type = .conic
        // Core Animation's conic gradient runs counter-clockwise from the start→end direction.
        // Starting it at the bottom, inside the ring's 90° gap, keeps its seam away from the arc.
        gradient.startPoint = CGPoint(x: 0.5, y: 0.5)
        gradient.endPoint = CGPoint(x: 0.5, y: 0)
        gradient.mask = valueArc
        layer?.addSublayer(track)
        layer?.addSublayer(gradient)
        setAccessibilityElement(false)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("Use init(frame:)")
    }
    func update(
        fraction: Double?, style: TemperatureGaugeStyle?, animated: Bool,
        readingInterval: TimeInterval
    ) {
        let revision = PaletteStore.shared.revision
        let gaugeStyle = style ?? Palette.temperatureGaugeStyle
        let temperatureRole =
            gaugeStyle == .current ? TemperatureScale.statusRole(atGaugeFraction: fraction) : nil
        let paletteChanged = revision != paletteRevision
        let styleChanged = gaugeStyle != self.gaugeStyle
        let roleChanged = temperatureRole != self.temperatureRole
        paletteRevision = revision
        if paletteChanged || styleChanged || roleChanged {
            self.gaugeStyle = gaugeStyle
            self.temperatureRole = temperatureRole
            recolor()
        }
        if styleChanged { updatePath() }
        let shouldAnimate =
            animated && hasUpdated && !paletteChanged && !styleChanged && window != nil
        if !shouldAnimate {
            LayerMotion.cancelAnimations(on: valueArc)
        }
        if let fraction, fraction.isFinite {
            LayerMotion.setOpacity(valueArc, to: 1, animated: false, duration: 0)
            LayerMotion.setStrokeEnd(
                valueArc, to: CGFloat(min(max(fraction, 0), 1)),
                animated: shouldAnimate,
                duration: LayerMotion.duration(for: readingInterval)
            )
        } else {
            LayerMotion.setStrokeEnd(valueArc, to: 0, animated: false, duration: 0)
            LayerMotion.setOpacity(valueArc, to: 0, animated: false, duration: 0)
        }
        hasUpdated = true
    }

    override func layout() {
        super.layout()
        updatePath()
    }

    private func updatePath() {
        let localBounds = CGRect(origin: .zero, size: bounds.size)
        let center = CGPoint(x: localBounds.midX, y: localBounds.midY)
        let diameter = max(0, min(localBounds.width, localBounds.height))
        let nominalWidth: CGFloat = gaugeStyle == .current ? 10 : Self.nominalLineWidth
        let lineWidth = min(nominalWidth, diameter / 2)
        // A centered stroke and its round caps must fit within the gradient mask's bounds.
        let radius = (diameter - lineWidth) / 2
        let path = CGMutablePath()
        path.addArc(
            center: center, radius: radius, startAngle: 5 * .pi / 4,
            endAngle: -.pi / 4, clockwise: true
        )
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        track.lineWidth = lineWidth
        valueArc.lineWidth = lineWidth
        track.frame = localBounds
        valueArc.frame = localBounds
        track.path = path
        valueArc.path = path
        gradient.frame = localBounds
        CATransaction.commit()
    }

    override func viewDidChangeEffectiveAppearance() {
        super.viewDidChangeEffectiveAppearance()
        LayerMotion.cancelAnimations(on: valueArc)
        recolor()
    }

    private func recolor() {
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        effectiveAppearance.performAsCurrentDrawingAppearance {
            track.strokeColor = Theme.trackColor.cgColor
            if gaugeStyle == .current {
                let color = Palette.nsColor(temperatureRole ?? .statusNormal)
                let cgColor = (color.usingColorSpace(.sRGB) ?? color).cgColor
                gradient.colors = [cgColor, cgColor]
                gradient.locations = [0, 1]
            } else {
                // The arc runs clockwise from 225° (20 °C) to -45° (110 °C). Arc fraction f sits at
                // conic location 1 - (45° + 270° f) / 360°, so the scale is laid out in reverse.
                let stops = TemperatureScale.stops(for: gaugeStyle).reversed().map {
                    stop -> (Double, CGColor) in
                    let color = NSColor(stop.color)
                    return (
                        1 - (45 + 270 * Double(stop.location)) / 360,
                        (color.usingColorSpace(.sRGB) ?? color).cgColor
                    )
                }
                guard let first = stops.first, let last = stops.last else { return }
                let ordered = [(0, first.1)] + stops + [(1, last.1)]
                gradient.colors = ordered.map(\.1)
                gradient.locations = ordered.map { NSNumber(value: $0.0) }
            }
        }
        CATransaction.commit()
    }

    override func hitTest(_ point: NSPoint) -> NSView? { nil }
}
