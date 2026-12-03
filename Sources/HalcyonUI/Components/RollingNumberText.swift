import AppKit
import CoreText
import QuartzCore
import SwiftUI

/// A compact numeric label whose glyph changes are composited by Core Animation.
///
/// One text layer per character lets a stable-width number roll only the digits that changed.
/// String, font, colour and layout work happens once per SwiftUI update; Core Animation executes
/// the transition without a Swift callback on each frame.
package struct RollingNumberText: NSViewRepresentable {
    let text: String
    let numericValue: Double?
    let size: CGFloat
    let weight: NSFont.Weight
    let color: Color

    @Environment(\.surfaceIsActive) private var surfaceIsActive
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    package init(
        _ text: String, numericValue: Double? = nil, size: CGFloat,
        weight: NSFont.Weight = .semibold, color: Color
    ) {
        self.text = text
        self.numericValue = numericValue
        self.size = size
        self.weight = weight
        self.color = color
    }

    package func makeNSView(context: Context) -> RollingNumberTextView {
        let view = RollingNumberTextView()
        view.configure(
            text: text, numericValue: numericValue, size: size, weight: weight,
            color: color, surfaceIsActive: surfaceIsActive, reduceMotion: reduceMotion)
        return view
    }

    package func updateNSView(_ view: RollingNumberTextView, context: Context) {
        view.configure(
            text: text, numericValue: numericValue, size: size, weight: weight,
            color: color, surfaceIsActive: surfaceIsActive, reduceMotion: reduceMotion)
    }

    package func sizeThatFits(
        _ proposal: ProposedViewSize, nsView: RollingNumberTextView, context: Context
    ) -> CGSize? {
        RollingNumberTextView.measure(text: text, size: size, weight: weight)
    }

    /// Baseline from the top of the measured line box, matching NSFont's glyph metrics.
    package var firstTextBaseline: CGFloat {
        RollingNumberTextView.firstTextBaseline(size: size, weight: weight)
    }
}

@MainActor
package final class RollingNumberTextView: NSView {
    private struct Metrics {
        var widths: [CGFloat] = []
        var origins: [CGFloat] = []
        var width: CGFloat = 0
        var height: CGFloat = 0
        var tracking: CGFloat = 0
    }
    private struct FontMetrics {
        var firstTextBaseline: CGFloat
        var lineHeight: CGFloat
    }

    private struct FontRecord {
        var font: CTFont
        var metrics: FontMetrics
    }
    private struct FontKey: Hashable {
        var size: CGFloat
        var weight: CGFloat
        var monospacedDigits: Bool
    }

    private struct GlyphWidthKey: Hashable {
        var character: Character
        var font: FontKey
    }

    private enum TextWidthKind: Hashable {
        case glyphs
        case typographic
    }

    private struct TextWidthKey: Hashable {
        var text: String
        var font: FontKey
        var kind: TextWidthKind
    }

    private static var fontCache: [FontKey: FontRecord] = [:]
    private static var glyphWidthCache: [GlyphWidthKey: CGFloat] = [:]
    private static var textWidthCache: [TextWidthKey: CGFloat] = [:]


    private static let transitionKey = "halcyon.rolling-number.transition"
    private static let opacityKey = "halcyon.rolling-number.opacity"
    private static let transitionDuration: CFTimeInterval = 0.28
    private static let reducedMotionDuration: CFTimeInterval = 0.15

    private var glyphLayers: [CATextLayer] = []
    private var reusableGlyphLayers: [CATextLayer] = []

    private var characters: [Character] = []
    private var displayedText = ""
    private var directionValue: Double?
    private var metrics = Metrics()
    private var fontSize: CGFloat = 0
    private var fontWeight: NSFont.Weight = .regular
    private var currentColor: CGColor?
    private var configuredColor: Color?
    private var surfaceIsActive = true
    private var reduceMotion = false
    private var isConfigured = false
    private weak var observedWindow: NSWindow?

    override init(frame: NSRect) {
        super.init(frame: frame)
        wantsLayer = true
        setAccessibilityElement(false)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("Use init(frame:)") }

    package override var isOpaque: Bool { false }

    package override var intrinsicContentSize: NSSize {
        NSSize(width: metrics.width, height: metrics.height)
    }

    package override func layout() {
        super.layout()
        guard glyphLayers.count == metrics.widths.count else { return }
        let scale = contentsScale
        let lineHeight = metrics.height
        let originY = max(0, (bounds.height - lineHeight) / 2)

        CATransaction.begin()
        CATransaction.setDisableActions(true)
        for index in glyphLayers.indices {
            let glyph = glyphLayers[index]
            glyph.contentsScale = scale
            glyph.frame = CGRect(
                x: metrics.origins[index], y: originY,
                width: metrics.widths[index], height: lineHeight)
        }
        for glyph in reusableGlyphLayers {
            glyph.contentsScale = scale
        }
        CATransaction.commit()

    }

    package override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        if let observedWindow {
            NotificationCenter.default.removeObserver(
                self, name: NSWindow.didChangeOcclusionStateNotification, object: observedWindow)
        }
        observedWindow = window
        if let window {
            NotificationCenter.default.addObserver(
                self, selector: #selector(windowOcclusionDidChange(_:)),
                name: NSWindow.didChangeOcclusionStateNotification, object: window)
        }
        cancelTransitions()
        updateContentsScale()
    }

    package override func viewDidHide() {
        super.viewDidHide()
        cancelTransitions()
    }

    package override func viewDidUnhide() {
        super.viewDidUnhide()
        updateContentsScale()
    }

    package override func viewDidChangeEffectiveAppearance() {
        super.viewDidChangeEffectiveAppearance()
        refreshColor()
    }

    @objc private func windowOcclusionDidChange(_ notification: Notification) {
        if !surfaceIsActive || !isWindowVisible { cancelTransitions() }
    }

    func configure(
        text: String, numericValue: Double?, size: CGFloat, weight: NSFont.Weight,
        color: Color, surfaceIsActive: Bool, reduceMotion: Bool
    ) {
        let fontChanged = !isConfigured || fontSize != size || fontWeight != weight
        let textChanged = !isConfigured || displayedText != text
        let nextCharacters = textChanged ? Array(text) : characters
        let overlapCount = min(characters.count, nextCharacters.count)
        let removedCount = characters.count - overlapCount
        let addedCount = nextCharacters.count - overlapCount
        let nextDirectionValue = Self.numericValue(in: text, preferred: numericValue)

        if isConfigured && !textChanged && !fontChanged && configuredColor == color {
            let shouldCancelExisting =
                !surfaceIsActive || !isWindowVisible || (reduceMotion && !self.reduceMotion)
            self.surfaceIsActive = surfaceIsActive
            self.reduceMotion = reduceMotion
            directionValue = nextDirectionValue
            if shouldCancelExisting { cancelTransitions() }
            return
        }

        let nextMetrics = fontChanged || textChanged
            ? Self.metrics(for: nextCharacters, size: size, weight: weight) : metrics
        let colorUnchanged = isConfigured && configuredColor == color
        let resolvedColor: CGColor
        if colorUnchanged, let cachedColor = currentColor {
            resolvedColor = cachedColor
        } else {
            resolvedColor = resolve(color)
        }
        let colorChanged = currentColor.map { $0 != resolvedColor } ?? true
        let direction = Self.direction(from: directionValue, to: nextDirectionValue)
        let mayRoll =
            isConfigured && textChanged && !fontChanged
            && surfaceIsActive && isWindowVisible
        let shouldCancelExisting =
            !surfaceIsActive || !isWindowVisible || fontChanged
            || (textChanged && !mayRoll)
            || (reduceMotion && !self.reduceMotion)

        self.surfaceIsActive = surfaceIsActive
        self.reduceMotion = reduceMotion
        configuredColor = color

        CATransaction.begin()
        CATransaction.setDisableActions(true)
        if shouldCancelExisting {
            cancelTransitions(excludingTransaction: true)
        }

        let oldCharacters = characters
        let oldGlyphLayers = glyphLayers
        var addedGlyphLayers: [CATextLayer] = []
        addedGlyphLayers.reserveCapacity(addedCount)
        for _ in 0..<addedCount {
            let glyph = reusableGlyphLayers.popLast() ?? makeGlyphLayer()
            glyph.removeAnimation(forKey: Self.transitionKey)
            glyph.removeAnimation(forKey: Self.opacityKey)
            glyph.opacity = 1
            if glyph.superlayer == nil {
                layer?.addSublayer(glyph)
            }
            addedGlyphLayers.append(glyph)
        }

        let removedGlyphLayers = Array(oldGlyphLayers.prefix(removedCount))
        reusableGlyphLayers.append(contentsOf: removedGlyphLayers)
        var nextGlyphLayers = addedGlyphLayers
        nextGlyphLayers.append(contentsOf: oldGlyphLayers.suffix(overlapCount))
        glyphLayers = nextGlyphLayers

        let coreTextFont: CTFont? = fontChanged || addedCount > 0
            ? Self.systemFont(
                for: FontKey(size: size, weight: weight.rawValue, monospacedDigits: true))
            : nil
        for glyph in removedGlyphLayers {
            glyph.removeAnimation(forKey: Self.transitionKey)
            if colorChanged {
                glyph.foregroundColor = resolvedColor
            }

            glyph.removeAnimation(forKey: Self.opacityKey)
            if mayRoll {
                let fromOpacity = glyph.presentation()?.opacity ?? glyph.opacity
                glyph.opacity = 0
                glyph.add(
                    opacityAnimation(
                        from: fromOpacity, to: 0,
                        duration: reduceMotion ? Self.reducedMotionDuration : Self.transitionDuration,
                        timingFunction: CAMediaTimingFunction(name: .easeInEaseOut)),
                    forKey: Self.opacityKey)
            } else {
                glyph.opacity = 0
            }
        }

        for index in nextCharacters.indices {
            let glyph = glyphLayers[index]
            let character = nextCharacters[index]
            let isAdded = index < addedCount
            let oldIndex = removedCount + index - addedCount
            let oldCharacter = isAdded ? nil : oldCharacters[oldIndex]
            let changed = isAdded || oldCharacter != character

            if changed {
                glyph.removeAnimation(forKey: Self.transitionKey)
                glyph.removeAnimation(forKey: Self.opacityKey)
                if mayRoll {
                    if isAdded {
                        glyph.add(
                            opacityAnimation(
                                from: 0, to: 1,
                                duration: reduceMotion
                                    ? Self.reducedMotionDuration : Self.transitionDuration,
                                timingFunction: CAMediaTimingFunction(name: .easeInEaseOut)),
                            forKey: Self.opacityKey)
                    } else if let oldCharacter,
                              Self.isDigit(oldCharacter), Self.isDigit(character), direction != 0
                    {
                        let transition = transition(for: direction)
                        glyph.add(transition, forKey: Self.transitionKey)
                        if !reduceMotion {
                            glyph.add(
                                opacityAnimation(
                                    from: 0, to: 1, duration: Self.transitionDuration,
                                    timingFunction: transition.timingFunction
                                        ?? CAMediaTimingFunction(name: .easeInEaseOut)),
                                forKey: Self.opacityKey)
                        }
                    }
                }
                glyph.string = String(character)
            }
            if let coreTextFont {
                glyph.font = coreTextFont
                glyph.fontSize = size
            }
            if colorChanged || isAdded {
                glyph.foregroundColor = resolvedColor
            }
        }

        characters = nextCharacters
        displayedText = text
        directionValue = nextDirectionValue
        if fontChanged || textChanged {
            let dimensionsChanged =
                metrics.width != nextMetrics.width || metrics.height != nextMetrics.height
            let layoutChanged =
                dimensionsChanged || metrics.widths != nextMetrics.widths
                || metrics.origins != nextMetrics.origins
            metrics = nextMetrics
            if dimensionsChanged { invalidateIntrinsicContentSize() }
            if layoutChanged { needsLayout = true }
        }

        fontSize = size
        fontWeight = weight
        currentColor = resolvedColor
        isConfigured = true
        CATransaction.commit()
    }


    static func measure(text: String, size: CGFloat, weight: NSFont.Weight) -> CGSize {
        CGSize(
            width: measureWidth(text: text, size: size, weight: weight),
            height: lineHeight(size: size, weight: weight))
    }


    static func firstTextBaseline(size: CGFloat, weight: NSFont.Weight) -> CGFloat {
        let key = FontKey(size: size, weight: weight.rawValue, monospacedDigits: true)
        return fontMetrics(for: key).firstTextBaseline
    }

    static func measureWidth(text: String, size: CGFloat, weight: NSFont.Weight) -> CGFloat {
        let fontKey = FontKey(size: size, weight: weight.rawValue, monospacedDigits: true)
        let cacheKey = TextWidthKey(text: text, font: fontKey, kind: .glyphs)
        if let width = textWidthCache[cacheKey] { return width }

        let font = systemFont(for: fontKey)
        let tracking: CGFloat = size >= 40 ? -0.5 : 0
        var width: CGFloat = 0
        var count = 0
        for character in text {
            width += glyphWidth(for: character, font: font, key: fontKey)
            count += 1
        }
        let measuredWidth = count == 0 ? 0 : width + tracking * CGFloat(count - 1)
        if textWidthCache.count >= 64 {
            textWidthCache.removeAll(keepingCapacity: true)
        }
        textWidthCache[cacheKey] = measuredWidth
        return measuredWidth
    }

    static func measureTextWidth(
        text: String, size: CGFloat, weight: NSFont.Weight, monospacedDigits: Bool
    ) -> CGFloat {
        let fontKey = FontKey(
            size: size, weight: weight.rawValue, monospacedDigits: monospacedDigits)
        let key = TextWidthKey(text: text, font: fontKey, kind: .typographic)
        if let width = textWidthCache[key] { return width }
        let width = typographicWidth(of: text, font: systemFont(for: fontKey))
        if textWidthCache.count >= 64 {
            textWidthCache.removeAll(keepingCapacity: true)
        }
        textWidthCache[key] = width
        return width
    }

    static func lineHeight(size: CGFloat, weight: NSFont.Weight) -> CGFloat {
        let key = FontKey(size: size, weight: weight.rawValue, monospacedDigits: true)
        return fontMetrics(for: key).lineHeight
    }

    private var contentsScale: CGFloat {
        window?.backingScaleFactor ?? NSScreen.main?.backingScaleFactor ?? 2
    }

    private var isWindowVisible: Bool {
        !isHiddenOrHasHiddenAncestor
            && window?.isVisible == true
            && window?.occlusionState.contains(.visible) == true
    }

    private static func metrics(for characters: [Character], size: CGFloat, weight: NSFont.Weight)
        -> Metrics
    {
        let key = FontKey(size: size, weight: weight.rawValue, monospacedDigits: true)
        let font = systemFont(for: key)
        var result = Metrics()
        result.tracking = size >= 40 ? -0.5 : 0
        result.widths.reserveCapacity(characters.count)
        result.origins.reserveCapacity(characters.count)
        var cursor: CGFloat = 0
        for character in characters {
            let width = glyphWidth(for: character, font: font, key: key)
            result.widths.append(width)
            result.origins.append(cursor)
            cursor += width + result.tracking
        }
        result.width = characters.isEmpty ? 0 : cursor - result.tracking
        result.height = fontMetrics(for: key).lineHeight
        return result
    }

    private static func fontRecord(for key: FontKey) -> FontRecord {
        if let record = fontCache[key] { return record }
        let font: NSFont = key.monospacedDigits
            ? .monospacedDigitSystemFont(ofSize: key.size, weight: NSFont.Weight(rawValue: key.weight))
            : .systemFont(ofSize: key.size, weight: NSFont.Weight(rawValue: key.weight))
        let coreTextFont = font as CTFont
        let record = FontRecord(
            font: coreTextFont,
            metrics: FontMetrics(
                firstTextBaseline: font.ascender,
                lineHeight: CTFontGetAscent(coreTextFont) + CTFontGetDescent(coreTextFont)))
        if fontCache.count >= 32 {
            fontCache.removeAll(keepingCapacity: true)
        }
        fontCache[key] = record
        return record
    }

    private static func fontMetrics(for key: FontKey) -> FontMetrics {
        fontRecord(for: key).metrics
    }

    private static func systemFont(for key: FontKey) -> CTFont {
        fontRecord(for: key).font
    }

    private static func glyphWidth(for character: Character, font: CTFont, key: FontKey) -> CGFloat {
        let cacheKey = GlyphWidthKey(character: character, font: key)
        if let width = glyphWidthCache[cacheKey] { return width }
        let width = typographicWidth(of: String(character), font: font)
        if glyphWidthCache.count >= 256 {
            glyphWidthCache.removeAll(keepingCapacity: true)
        }
        glyphWidthCache[cacheKey] = width
        return width
    }

    private static func typographicWidth(of text: String, font: CTFont) -> CGFloat {
        let attributedText = NSAttributedString(
            string: text,
            attributes: [NSAttributedString.Key(kCTFontAttributeName as String): font])
        let line = CTLineCreateWithAttributedString(attributedText as CFAttributedString)
        return CGFloat(CTLineGetTypographicBounds(line, nil, nil, nil))
    }

    private func opacityAnimation(
        from: Float, to: Float, duration: CFTimeInterval,
        timingFunction: CAMediaTimingFunction
    ) -> CABasicAnimation {
        let animation = CABasicAnimation(keyPath: "opacity")
        animation.fromValue = from
        animation.toValue = to
        animation.duration = duration
        animation.timingFunction = timingFunction
        return animation
    }

    private func makeGlyphLayer() -> CATextLayer {
        let textLayer = CATextLayer()
        textLayer.alignmentMode = .left
        textLayer.truncationMode = .none
        textLayer.isWrapped = false
        textLayer.contentsScale = contentsScale
        return textLayer
    }

    private func resolve(_ color: Color) -> CGColor {
        var resolved = NSColor(color)
        effectiveAppearance.performAsCurrentDrawingAppearance {
            resolved = resolved.usingColorSpace(.deviceRGB) ?? resolved
        }
        return resolved.cgColor
    }

    private func refreshColor() {
        guard let configuredColor else { return }
        let resolved = resolve(configuredColor)
        guard currentColor.map({ $0 != resolved }) ?? true else { return }

        CATransaction.begin()
        CATransaction.setDisableActions(true)
        (glyphLayers + reusableGlyphLayers).forEach { $0.foregroundColor = resolved }
        currentColor = resolved
        CATransaction.commit()
    }

    private func updateContentsScale() {
        let scale = contentsScale
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        (glyphLayers + reusableGlyphLayers).forEach { $0.contentsScale = scale }
        CATransaction.commit()
    }

    private func cancelTransitions(excludingTransaction: Bool = false) {
        if !excludingTransaction {
            CATransaction.begin()
            CATransaction.setDisableActions(true)
        }
        for glyph in glyphLayers + reusableGlyphLayers {
            glyph.removeAnimation(forKey: Self.transitionKey)
            glyph.removeAnimation(forKey: Self.opacityKey)
        }
        if !excludingTransaction { CATransaction.commit() }
    }

    private func transition(for direction: Int) -> CATransition {
        let transition = CATransition()
        if reduceMotion {
            transition.type = .fade
            transition.duration = Self.reducedMotionDuration
            transition.timingFunction = CAMediaTimingFunction(name: .easeInEaseOut)
        } else {
            transition.type = .push
            transition.subtype = direction > 0 ? .fromBottom : .fromTop
            transition.duration = Self.transitionDuration
            transition.timingFunction = CAMediaTimingFunction(
                controlPoints: 0.2, 0.8, 0.2, 1)
        }
        return transition
    }


    private static func isDigit(_ character: Character) -> Bool {
        character.wholeNumberValue != nil
    }

    private static func direction(from previous: Double?, to next: Double?) -> Int {
        guard let previous, let next, previous.isFinite, next.isFinite else { return 0 }
        if next > previous { return 1 }
        if next < previous { return -1 }
        return 0
    }

    private static func numericValue(in text: String, preferred: Double?) -> Double? {
        if let preferred, preferred.isFinite { return preferred }
        var normalized = text.trimmingCharacters(in: .whitespacesAndNewlines)
        while let first = normalized.first, first == "↑" || first == "↓" || first == "↔" {
            normalized.removeFirst()
            normalized = normalized.trimmingCharacters(in: .whitespacesAndNewlines)
        }
        normalized = normalized
            .replacingOccurrences(of: ",", with: "")
            .replacingOccurrences(of: "−", with: "-")
        guard let value = Double(normalized), value.isFinite else { return nil }
        return value
    }
}
