import AppKit
import SwiftUI

// Per-sample motion runs in Core Animation: the render server interpolates it, so a new reading
// costs the app no per-frame work. The same motion as SwiftUI animations re-renders the whole
// window on every display frame, which measured about +20% CPU on a 165 Hz display.

@MainActor
private enum LayerMotion {
    static let gaugeDuration: CFTimeInterval = 0.5
    static let rollDuration: CFTimeInterval = 0.3

    static func perform(animated: Bool, _ changes: () -> Void) {
        CATransaction.begin()
        if animated {
            CATransaction.setAnimationDuration(gaugeDuration)
            CATransaction.setAnimationTimingFunction(CAMediaTimingFunction(name: .easeInEaseOut))
        } else {
            CATransaction.setDisableActions(true)
        }
        changes()
        CATransaction.commit()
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

/// 读数布局在每次 SwiftUI 测量和每次 layout 时都会重算；逐字符的 CoreText 测量是热点。
/// 同一字体下同一字符的宽度不变，按字体与文本缓存测量结果，未命中时仍用原来的测量方式。
@MainActor
enum TextWidthCache {
    private struct Key: Hashable {
        let font: NSFont
        let text: String
    }

    /// 读数只用少数字体和字符；超过上限时整体清空，防止异常输入让缓存无限增长。
    static let limit = 1024
    private static var widths: [Key: CGFloat] = [:]

    static var count: Int { widths.count }

    static func width(of text: String, font: NSFont) -> CGFloat {
        let key = Key(font: font, text: text)
        if let width = widths[key] { return width }
        let width = (text as NSString).size(withAttributes: [.font: font]).width
        if widths.count >= limit { widths.removeAll(keepingCapacity: true) }
        widths[key] = width
        return width
    }
}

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
        RollingTextView.Layout(content).size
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

        @MainActor init(_ content: Content) {
            let unitFont = content.unit == nil ? content.font : content.unitFont
            let ascent = max(content.font.ascender, unitFont.ascender)
            let descent = max(-content.font.descender, -unitFont.descender)
            let baseline = ceil(descent)
            func frame(x: CGFloat, width: CGFloat, font: NSFont) -> CGRect {
                let height = ceil(font.ascender - font.descender)
                return CGRect(x: x, y: baseline + font.ascender - height, width: width, height: height)
            }
            var x: CGFloat = 0
            var frames: [CGRect] = []
            characters = Array(content.text)
            frames.reserveCapacity(characters.count)
            for character in characters {
                let width = TextWidthCache.width(of: String(character), font: content.font)
                frames.append(frame(x: x, width: ceil(width), font: content.font))
                x += width
            }
            self.frames = frames
            if let unit = content.unit {
                x += Self.unitSpacing
                let width = TextWidthCache.width(of: unit, font: unitFont)
                unitFrame = frame(x: x, width: ceil(width), font: unitFont)
                x += width
            } else {
                unitFrame = nil
            }
            size = CGSize(width: ceil(x), height: baseline + ceil(ascent))
        }
    }

    private var content: Content?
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

    override var intrinsicContentSize: NSSize { content.map { Layout($0).size } ?? .zero }

    func update(_ new: Content, animated: Bool) {
        guard new != content else { return }
        let old = content
        content = new
        invalidateIntrinsicContentSize()
        let sameStyle =
            old.map {
                $0.font == new.font && $0.color == new.color && $0.unit == new.unit
                    && $0.unitFont == new.unitFont && $0.unitColor == new.unitColor
            } ?? false
        rebuild(from: old, animated: animated && sameStyle && window != nil)
    }

    override func layout() {
        super.layout()
        guard let content else { return }
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        place(Layout(content))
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
        guard let content, let host = layer else { return }
        let layout = Layout(content)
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
        for (glyph, frame) in zip(glyphs, layout.frames) { glyph.frame = frame.offsetBy(dx: 0, dy: dy) }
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

    func makeNSView(context: Context) -> GaugeBarView { GaugeBarView() }

    func updateNSView(_ view: GaugeBarView, context: Context) {
        view.update(
            fraction: fraction, range: range, secondary: secondary, target: target,
            tint: tint, barHeight: barHeight, animated: context.environment.animatesReadings)
    }
}

@MainActor
final class GaugeBarView: NSView {
    private let track = CALayer()
    private let rangeLayer = CALayer()
    private let mainMarker = CALayer()
    private let secondaryMarker = CALayer()
    private let targetMarker = CALayer()
    private var fraction: Double?
    private var range: ClosedRange<Double>?
    private var secondary: Double?
    private var target: Double?
    private var tint: NSColor?
    private var barHeight: CGFloat = 4

    override init(frame: NSRect) {
        super.init(frame: frame)
        wantsLayer = true
        for sublayer in [track, rangeLayer, secondaryMarker, targetMarker, mainMarker] {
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
        tint: NSColor, barHeight: CGFloat, animated: Bool
    ) {
        let restyled = tint != self.tint || barHeight != self.barHeight
        self.fraction = fraction
        self.range = range
        self.secondary = secondary
        self.target = target
        self.tint = tint
        self.barHeight = barHeight
        if restyled { recolor() }
        LayerMotion.perform(animated: animated && !restyled && window != nil) { place() }
    }

    override func layout() {
        super.layout()
        LayerMotion.perform(animated: false) { place() }
    }

    override func viewDidChangeEffectiveAppearance() {
        super.viewDidChangeEffectiveAppearance()
        recolor()
    }

    private func place() {
        let width = max(bounds.width, 0)
        let y = (bounds.height - barHeight) / 2
        track.frame = CGRect(x: 0, y: y, width: width, height: barHeight)
        track.cornerRadius = barHeight / 2
        if let range, range.lowerBound.isFinite, range.upperBound.isFinite {
            let start = min(max(range.lowerBound, 0), 1)
            let end = min(max(range.upperBound, 0), 1)
            rangeLayer.opacity = 1
            rangeLayer.frame = CGRect(
                x: width * start, y: y, width: width * (end - start), height: barHeight)
            rangeLayer.cornerRadius = barHeight / 2
        } else {
            rangeLayer.opacity = 0
        }
        placeMarker(mainMarker, fraction: fraction, width: 2, height: 12)
        placeMarker(secondaryMarker, fraction: secondary, width: 1, height: 8)
        placeMarker(targetMarker, fraction: target, width: 2, height: 8)
    }

    private func placeMarker(_ layer: CALayer, fraction: Double?, width: CGFloat, height: CGFloat) {
        guard let fraction, fraction.isFinite else {
            layer.opacity = 0
            return
        }
        let position = min(max(fraction, 0), 1)
        layer.opacity = 1
        layer.frame = CGRect(
            x: min(max(bounds.width * position - width / 2, 0), max(bounds.width - width, 0)),
            y: (bounds.height - height) / 2, width: width, height: height)
    }

    private func recolor() {
        guard let tint else { return }
        effectiveAppearance.performAsCurrentDrawingAppearance {
            track.backgroundColor = Theme.trackColor.cgColor
            rangeLayer.backgroundColor = NSColor.secondaryLabelColor.withAlphaComponent(0.35).cgColor
            mainMarker.backgroundColor = tint.cgColor
            secondaryMarker.backgroundColor = NSColor.secondaryLabelColor.cgColor
            targetMarker.backgroundColor = NSColor.controlAccentColor.cgColor
        }
    }
}
