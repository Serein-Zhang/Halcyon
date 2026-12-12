import AppKit
import HalcyonCore
import SwiftUI

package struct ChartThresholdColoring: Equatable {
    package var threshold: Double
    package var below: Color
    package var above: Color
    package var transition: Double
    /// When set, values below the threshold take the scale's absolute-temperature color instead
    /// of the flat `below` color. Plotted values are in `rampUnit` and converted back to °C.
    package var ramp: TemperatureColorScale?
    package var rampUnit: TemperatureUnit

    package init(threshold: Double, below: Color, above: Color, transition: Double = 1) {
        self.threshold = threshold
        self.below = below
        self.above = above
        self.transition = transition
        ramp = nil
        rampUnit = .celsius
    }

    /// Ramp coloring: below the threshold each value is colored by `ramp` at its own temperature;
    /// across the threshold it blends to `above`. `below` is only the color for a value that has
    /// no temperature (non-finite), so it is the stable unknown-reading tertiary token; keeping it
    /// a shared static keeps two identical colorings equal for diffing and caches.
    package init(
        threshold: Double, ramp: TemperatureColorScale, unit: TemperatureUnit, above: Color,
        transition: Double = 1
    ) {
        self.threshold = threshold
        self.above = above
        self.transition = transition
        self.ramp = ramp
        rampUnit = unit
        below = DesignTokens.Colors.textTertiary
    }

    package static func temperature(threshold: Double) -> ChartThresholdColoring {
        .init(
            threshold: threshold,
            below: DesignTokens.Colors.accent,
            above: DesignTokens.Colors.statusAttention)
    }

    func resolvedColors(appearance: NSAppearance) -> (below: NSColor, above: NSColor) {
        ChartThresholdColorResolutionCache.shared.colors(for: self, appearance: appearance)
    }

    func resolvedColor(at value: Double, appearance: NSAppearance) -> NSColor {
        let colors = resolvedColors(appearance: appearance)
        if let ramp, value.isFinite {
            let scheme: ColorScheme =
                appearance.bestMatch(from: [.aqua, .darkAqua]) == .darkAqua ? .dark : .light
            let lower = ramp.nsColor(at: rampUnit.celsius(fromValue: value), scheme: scheme) ?? colors.below
            return resolvedColor(at: value, below: lower, above: colors.above)
        }
        return resolvedColor(at: value, below: colors.below, above: colors.above)
    }

    func resolvedColor(at value: Double, below lower: NSColor, above upper: NSColor) -> NSColor {
        guard value.isFinite, threshold.isFinite else { return lower }
        let width = transition.isFinite ? max(0, transition) : 0
        let fraction: Double
        if width == 0 {
            fraction = value >= threshold ? 1 : 0
        } else {
            fraction = min(1, max(0, (value - (threshold - width)) / (2 * width)))
        }
        return OKLabColor.interpolate(from: lower, to: upper, fraction: fraction) ?? lower
    }
}
struct ChartAppearanceCacheKey: Equatable {
    let appearanceName: String
    let paletteAppearanceName: String
    let themeID: String

    init(_ appearance: NSAppearance) {
        appearanceName = appearance.name.rawValue
        paletteAppearanceName =
            appearance.bestMatch(from: Self.paletteAppearances)?.rawValue ?? appearance.name.rawValue
        themeID = ThemeRegistry.activeThemeID.rawValue
    }

    private static let paletteAppearances: [NSAppearance.Name] = [
        .aqua, .darkAqua, .accessibilityHighContrastAqua, .accessibilityHighContrastDarkAqua,
    ]
}

private final class ChartThresholdColorResolutionCache: @unchecked Sendable {
    static let shared = ChartThresholdColorResolutionCache()

    private struct Entry {
        let coloring: ChartThresholdColoring
        let appearance: ChartAppearanceCacheKey
        let below: NSColor
        let above: NSColor
    }

    private let lock = NSLock()
    private var entries: [Entry] = []

    func colors(
        for coloring: ChartThresholdColoring, appearance: NSAppearance
    ) -> (below: NSColor, above: NSColor) {
        let appearanceKey = ChartAppearanceCacheKey(appearance)
        if let cached = cachedEntry(for: coloring, appearance: appearanceKey) {
            return (cached.below, cached.above)
        }

        let colors = (
            below: resolve(coloring.below, appearance: appearance),
            above: resolve(coloring.above, appearance: appearance)
        )
        store(
            Entry(
                coloring: coloring, appearance: appearanceKey,
                below: colors.below, above: colors.above))
        return colors
    }

    private func resolve(_ color: Color, appearance: NSAppearance) -> NSColor {
        var resolved = NSColor(color)
        appearance.performAsCurrentDrawingAppearance {
            resolved = resolved.usingColorSpace(.sRGB) ?? resolved
        }
        return resolved
    }

    private func cachedEntry(
        for coloring: ChartThresholdColoring, appearance: ChartAppearanceCacheKey
    ) -> Entry? {
        lock.lock()
        defer { lock.unlock() }
        guard let index = entries.firstIndex(where: {
            $0.coloring == coloring && $0.appearance == appearance
        }) else { return nil }
        let entry = entries.remove(at: index)
        entries.insert(entry, at: 0)
        return entry
    }

    private func store(_ entry: Entry) {
        lock.lock()
        defer { lock.unlock() }
        if let index = entries.firstIndex(where: {
            $0.coloring == entry.coloring && $0.appearance == entry.appearance
        }) {
            let existing = entries.remove(at: index)
            entries.insert(existing, at: 0)
            return
        }
        entries.insert(entry, at: 0)
        if entries.count > 12 {
            entries.removeLast()
        }
    }
}
