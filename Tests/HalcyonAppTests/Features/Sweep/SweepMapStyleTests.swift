import AppKit
import Foundation
import SwiftUI
import Testing

@testable import HalcyonApp
@testable import HalcyonPlatform
@testable import HalcyonUI

@Suite struct SweepMapStyleTests {
    private func node(_ name: String, _ bytes: Int64?, kind: SweepNode.Kind = .folder, children: [SweepNode] = []) -> SweepNode {
        SweepNode(
            id: .item(URL(fileURLWithPath: "/tmp/\(name)")), name: name, kind: kind,
            usage: bytes.map { SweepUsage(allocated: $0, logical: $0) }, children: children, safety: .safe)
    }

    @Test func tilesTooSmallForANameShowOnlyTheSizeOrNothing() {
        #expect(SweepTileLabel.layout(for: CGSize(width: 140, height: 80), reservesBadge: true)
            == SweepTileLabel(content: .nameAndSize, clearance: .trailing))
        #expect(SweepTileLabel.layout(for: CGSize(width: 140, height: 28), reservesBadge: false).content == .name)
        #expect(SweepTileLabel.layout(for: CGSize(width: 50, height: 28), reservesBadge: false).content == .size)
        #expect(SweepTileLabel.layout(for: CGSize(width: 40, height: 28), reservesBadge: false).content == .none)
        #expect(SweepTileLabel.layout(for: CGSize(width: 200, height: 12), reservesBadge: false).content == .none)
    }

    /// A narrow, tall tile keeps its name by moving it below the corner mark instead of losing it:
    /// eight characters fit across the full width but not beside the mark.
    @Test func narrowTallTilesPlaceTheLabelBelowTheCornerMark() {
        let label = SweepTileLabel.layout(
            for: CGSize(width: 80, height: 120), reservesBadge: true, name: "Pictures")
        #expect(label == SweepTileLabel(content: .nameAndSize, clearance: .top))
        let short = SweepTileLabel.layout(for: CGSize(width: 50, height: 30), reservesBadge: true)
        #expect(short.content == .none || short.clearance != .none)
    }

    @Test func huesFollowStableNameOrderAndSkipItemsWithoutASize() {
        let small = node("a-small", 10)
        let unknown = node("unknown", nil)
        let large = node("z-large", 1_000)
        let aggregate = SweepNode(
            id: .aggregate(parent: URL(fileURLWithPath: "/tmp")), name: "", kind: .aggregate,
            usage: SweepUsage(allocated: 500, logical: 500), isComplete: false)
        let hues = SweepMapPalette.hueIndices(for: [large, unknown, small, aggregate], startingAt: 3)
        #expect(hues[small.id] == 3)
        #expect(hues[large.id] == 4)
        #expect(hues[unknown.id] == nil)
        #expect(hues[aggregate.id] == nil)
    }

    @Test func changingSizesDoesNotChangeNodeHues() {
        let first = node("alpha", 10)
        let second = node("beta", 1_000)
        let initial = SweepMapPalette.hueIndices(for: [first, second], startingAt: 2)
        let rescanned = SweepMapPalette.hueIndices(
            for: [node("beta", 5), node("alpha", 2_000)], startingAt: 2)
        #expect(rescanned == initial)
    }

    /// Drilling into a tile keeps its colour on the largest item inside, so the zoom reads as one place.
    @Test func drilledLevelStartsAtTheHueItsFolderWore() throws {
        let inner = node("inner", 50)
        let second = node("a-second", 400, children: [inner])
        let first = node("z-first", 900)
        let root = node("root", 1_300, children: [first, second])
        let rootHues = SweepMapPalette.hueIndices(for: root.children, startingAt: 0)
        let secondHue = try #require(rootHues[second.id])
        #expect(SweepMapPalette.offset(root: root, path: [second]) == secondHue)
        #expect(SweepMapPalette.hueIndices(for: second.children, startingAt: secondHue)[inner.id] == secondHue)
    }

    @Test func previewsAndResultsUseTheSameStartingHue() {
        let folder = node("z-folder", 100, children: [node("inner", 50)])
        let sibling = node("a-sibling", 200)
        let root = node("root", 300, children: [folder, sibling])
        let size = CGSize(width: 300, height: 200)
        let preview = SweepMapSnapshot.make(
            root: root, level: folder, size: size, path: [folder], source: .preview(1))
        let result = SweepMapSnapshot.make(
            root: root, level: folder, size: size, path: [folder], source: .result(1))
        #expect(preview.hues == result.hues)
    }

    @Test func snapshotCategoryBreakdownMatchesDirectGrouping() throws {
        let parentURL = URL(fileURLWithPath: "/tmp/snapshot-category-breakdown")
        let children = [
            SweepNode(
                id: .item(parentURL.appendingPathComponent("cache")), name: "cache",
                kind: .folder, usage: SweepUsage(allocated: 100, logical: 100),
                category: .cache, safety: .safe),
            SweepNode(
                id: .item(parentURL.appendingPathComponent("unknown-cache")), name: "unknown",
                kind: .folder, usage: nil, isComplete: false,
                category: .cache, safety: .safe),
            SweepNode(
                id: .item(parentURL.appendingPathComponent("partial-log")), name: "partial",
                kind: .folder, usage: SweepUsage(allocated: 50, logical: 50), isComplete: false,
                category: .log, safety: .safe),
            SweepNode(
                id: .item(parentURL.appendingPathComponent("unknown-only")), name: "unknown-only",
                kind: .folder, usage: nil, category: .applicationData, safety: .safe),
            SweepNode(
                id: .item(parentURL.appendingPathComponent("known-zero")), name: "known-zero",
                kind: .folder, usage: SweepUsage(allocated: 0, logical: 0),
                category: .download, safety: .safe),
            SweepNode(
                id: .item(parentURL.appendingPathComponent("unknown-download")), name: "unknown-download",
                kind: .folder, usage: nil, category: .download, safety: .safe),
            SweepNode(
                id: .item(parentURL.appendingPathComponent("zero-only")), name: "zero-only",
                kind: .folder, usage: SweepUsage(allocated: 0, logical: 0),
                category: .largeFile, safety: .safe),
            SweepNode(
                id: .aggregate(parent: parentURL), name: "", kind: .aggregate,
                usage: SweepUsage(allocated: 500, logical: 500),
                category: .cache, safety: .protectedReadOnly),
        ]
        let level = SweepNode(
            id: .item(parentURL), name: "root", kind: .folder,
            usage: SweepUsage(allocated: 650, logical: 650), children: children, safety: .safe)
        let snapshot = SweepMapSnapshot.make(
            root: level, level: level, size: CGSize(width: 300, height: 200))
        let direct = SweepGrouping.categoryBreakdown(of: level)

        #expect(snapshot.categoryBreakdown.map(\.category) == direct.map(\.category))
        #expect(snapshot.categoryBreakdown.map(\.allocated) == direct.map(\.allocated))
        let cache = try #require(snapshot.categoryBreakdown.first { $0.category == .cache })
        #expect(cache.allocated == 100)
        #expect(cache.hasUnknownSize)
        #expect(cache.isLowerBound)
        let log = try #require(snapshot.categoryBreakdown.first { $0.category == .log })
        #expect(log.allocated == 50)
        #expect(!log.hasUnknownSize)
        let unknownOnly = try #require(snapshot.categoryBreakdown.first { $0.category == .applicationData })
        #expect(unknownOnly.allocated == nil)
        #expect(unknownOnly.hasUnknownSize)
        #expect(unknownOnly.isLowerBound)
        #expect(snapshot.categoryBreakdown.last?.category == .applicationData)
        let zeroAndUnknown = try #require(snapshot.categoryBreakdown.first { $0.category == .download })
        #expect(zeroAndUnknown.allocated == 0)
        #expect(zeroAndUnknown.hasUnknownSize)
        #expect(zeroAndUnknown.isLowerBound)
        let zeroOnly = try #require(snapshot.categoryBreakdown.first { $0.category == .largeFile })
        #expect(zeroOnly.allocated == 0)
        #expect(!zeroOnly.hasUnknownSize)
        #expect(!zeroOnly.isLowerBound)
        #expect(log.isLowerBound)
    }

    @Test func folderNamesTruncateAtTheEndAndFileNamesInTheMiddle() {
        #expect(node("Group Containers", 1).nameTruncation == .tail)
        #expect(node("Installer.dmg", 1, kind: .file).nameTruncation == .middle)
        #expect(node("Final Cut Backups.fcpbundle", 1, kind: .package).nameTruncation == .middle)
    }

    @Test @MainActor func tileNamesBreakOnlyBetweenWords() throws {
        let font = NSFont.systemFont(ofSize: 12, weight: .semibold)
        let applicationWidth = ceil(("Application" as NSString).size(withAttributes: [.font: font]).width) + 1
        let lines = try #require(SweepWrappedTileName.split("Application Support", width: applicationWidth, font: font))
        #expect(lines.0 == "Application")
        #expect(lines.1 == "Support")

        let longWord = "Downloads"
        let narrow = ("Down" as NSString).size(withAttributes: [.font: font]).width
        #expect(SweepWrappedTileName.split(longWord, width: narrow, font: font).map { _ in true } == nil)
        let withLongWord = try #require(SweepWrappedTileName.split("Downloads Archive.dmg", width: narrow, font: font))
        #expect(withLongWord.0 == "Downloads")
        #expect(withLongWord.1 == "Archive.dmg")
    }

    @Test func mapToneTargetsKeepReadableTextInBothThemes() throws {
        let appearances: [(NSAppearance.Name, ColorScheme, ColorSchemeContrast)] = [
            (.aqua, .light, .standard),
            (.darkAqua, .dark, .standard),
            (.accessibilityHighContrastAqua, .light, .increased),
            (.accessibilityHighContrastDarkAqua, .dark, .increased),
        ]
        for (appearance, scheme, contrast) in appearances {
            let palette = DesignTokens.Colors.palette(matching: appearance)
            let surface = palette.nsColor(palette.surface)
            let text = palette.nsColor(palette.textPrimary)
            let metadata = palette.nsColor(palette.textSecondary)
            let hues = [
                palette.cpu, palette.memory, palette.fan1, palette.networkUpload,
                palette.networkDownload, palette.power, palette.gpu,
            ].map { palette.nsColor($0) }

            for (hueIndex, hue) in hues.enumerated() {
                for opacity in [
                    SweepMapTone.fill(scheme, contrast: contrast),
                    SweepMapTone.hoverFill(scheme, contrast: contrast),
                ] {
                    let background = try mapComposite(hue, over: surface, opacity: opacity)
                    let ratio = try mapContrastRatio(text, background)
                    #expect(ratio >= 4.5, "Hue \(hueIndex), \(appearance), opacity \(opacity)")
                    let metadataRatio = try mapContrastRatio(metadata, background)
                    #expect(metadataRatio >= 3, "Metadata hue \(hueIndex), \(appearance), opacity \(opacity)")
                }

                // Preview tiles receive an extra tint when pointed; keep that state readable too.
                let hoverOpacity = SweepMapTone.hoverFill(scheme, contrast: contrast)
                #expect(hoverOpacity > SweepMapTone.fill(scheme, contrast: contrast))
                for step in 0..<3 {
                    let base = SweepMapTone.previewFill(step, scheme, contrast: contrast)
                    for isHovered in [false, true] {
                        let opacity = isHovered ? max(base, hoverOpacity) : base
                        let background = try mapComposite(hue, over: surface, opacity: opacity)
                        let ratio = try mapContrastRatio(text, background)
                        #expect(ratio >= 4.5, "Preview hue \(hueIndex), step \(step), \(appearance), opacity \(opacity)")
                        let metadataRatio = try mapContrastRatio(metadata, background)
                        #expect(metadataRatio >= 3, "Preview metadata hue \(hueIndex), step \(step), \(appearance), opacity \(opacity)")
                    }
                }
            }
        }
    }

    @Test func tileLabelProminenceStartsAtRoomyNameAndSizeBounds() {
        let standard = SweepTileLabel.layout(
            for: CGSize(width: 139, height: 200), selectionMark: false, warningMark: false)
        let large = SweepTileLabel.layout(
            for: CGSize(width: 140, height: 88), selectionMark: false, warningMark: false)
        let hero = SweepTileLabel.layout(
            for: CGSize(width: 220, height: 150), selectionMark: false, warningMark: false)
        let nameOnly = SweepTileLabel.layout(
            for: CGSize(width: 140, height: 22), selectionMark: false, warningMark: false)

        #expect(standard.content == .nameAndSize)
        #expect(standard.prominence == .standard)
        #expect(large.prominence == .large)
        #expect(hero.prominence == .hero)
        #expect(nameOnly.content == .name)
        #expect(nameOnly.prominence == .standard)
    }

    private func mapComposite(_ foreground: NSColor, over background: NSColor, opacity: Double) throws -> NSColor {
        let front = try #require(foreground.usingColorSpace(.sRGB))
        let back = try #require(background.usingColorSpace(.sRGB))
        let alpha = CGFloat(opacity)
        return NSColor(
            srgbRed: front.redComponent * alpha + back.redComponent * (1 - alpha),
            green: front.greenComponent * alpha + back.greenComponent * (1 - alpha),
            blue: front.blueComponent * alpha + back.blueComponent * (1 - alpha),
            alpha: 1)
    }

    private func mapContrastRatio(_ foreground: NSColor, _ background: NSColor) throws -> Double {
        func luminance(_ color: NSColor) throws -> Double {
            let rgb = try #require(color.usingColorSpace(.sRGB))
            func linear(_ component: CGFloat) -> Double {
                let value = Double(component)
                return value <= 0.04045 ? value / 12.92 : pow((value + 0.055) / 1.055, 2.4)
            }
            let red = linear(rgb.redComponent)
            let green = linear(rgb.greenComponent)
            let blue = linear(rgb.blueComponent)
            return red * 0.2126 + green * 0.7152 + blue * 0.0722
        }

        let foregroundLuminance = try luminance(foreground)
        let backgroundLuminance = try luminance(background)
        return (max(foregroundLuminance, backgroundLuminance) + 0.05)
            / (min(foregroundLuminance, backgroundLuminance) + 0.05)
    }

    @Test func mapToneLayersStayOrderedAcrossAppearances() {
        for scheme in [ColorScheme.light, .dark] {
            for contrast in [ColorSchemeContrast.standard, .increased] {
                let frame = SweepMapTone.frameFill(scheme, contrast: contrast)
                let fill = SweepMapTone.fill(scheme, contrast: contrast)
                let hover = SweepMapTone.hoverFill(scheme, contrast: contrast)
                let pressed = SweepMapTone.pressedFill(scheme, contrast: contrast)
                let removed = SweepMapTone.removedFill(scheme, contrast: contrast)
                let edge = SweepMapTone.topEdge(scheme, contrast: contrast)

                #expect(removed < frame)
                #expect(frame <= fill)
                #expect(fill < hover)
                #expect(hover < pressed)
                #expect(pressed <= 1)

                if scheme == .light {
                    #expect(edge == 0)
                } else {
                    #expect(edge >= 0.08)
                    #expect(edge <= 0.20)
                }
            }
        }

        for scheme in [ColorScheme.light, .dark] {
            #expect(
                SweepMapTone.frameFill(scheme, contrast: .increased)
                    >= SweepMapTone.frameFill(scheme, contrast: .standard))
            #expect(
                SweepMapTone.fill(scheme, contrast: .increased)
                    >= SweepMapTone.fill(scheme, contrast: .standard))
            #expect(
                SweepMapTone.hoverFill(scheme, contrast: .increased)
                    >= SweepMapTone.hoverFill(scheme, contrast: .standard))
            #expect(
                SweepMapTone.pressedFill(scheme, contrast: .increased)
                    >= SweepMapTone.pressedFill(scheme, contrast: .standard))
            #expect(
                SweepMapTone.removedFill(scheme, contrast: .increased)
                    >= SweepMapTone.removedFill(scheme, contrast: .standard))
            #expect(
                SweepMapTone.topEdge(scheme, contrast: .increased)
                    >= SweepMapTone.topEdge(scheme, contrast: .standard))
        }
    }

    @Test func pressedTilesKeepReadableText() throws {
        let appearances: [(NSAppearance.Name, ColorScheme, ColorSchemeContrast)] = [
            (.aqua, .light, .standard),
            (.darkAqua, .dark, .standard),
            (.accessibilityHighContrastAqua, .light, .increased),
            (.accessibilityHighContrastDarkAqua, .dark, .increased),
        ]
        for (appearance, scheme, contrast) in appearances {
            let palette = DesignTokens.Colors.palette(matching: appearance)
            let surface = palette.nsColor(palette.surface)
            let text = palette.nsColor(palette.textPrimary)
            let metadata = palette.nsColor(palette.textSecondary)
            let hues = [
                palette.cpu, palette.memory, palette.fan1, palette.networkUpload,
                palette.networkDownload, palette.power, palette.gpu,
            ].map { palette.nsColor($0) }
            let opacity = SweepMapTone.pressedFill(scheme, contrast: contrast)

            for (hueIndex, hue) in hues.enumerated() {
                let background = try mapComposite(hue, over: surface, opacity: opacity)
                #expect(try mapContrastRatio(text, background) >= 4.5, "Hue \(hueIndex), \(appearance)")
                #expect(try mapContrastRatio(metadata, background) >= 3, "Metadata hue \(hueIndex), \(appearance)")
            }
        }
    }

    @Test func mapAnimationsStopWhenReduceMotionIsEnabled() {
        if case nil = SweepMapMotion.geometryAnimation(reduceMotion: true) {} else {
            Issue.record("Geometry animation must be disabled.")
        }
        if case nil = SweepMapMotion.hoverAnimation(reduceMotion: true) {} else {
            Issue.record("Hover animation must be disabled.")
        }
        if case nil = SweepMapMotion.drillAnimation(reduceMotion: true) {} else {
            Issue.record("Drill animation must be disabled.")
        }
    }
}
