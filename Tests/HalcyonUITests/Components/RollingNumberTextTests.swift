import AppKit
import CoreText
import QuartzCore
import SwiftUI
import Testing

@testable import HalcyonUI

@Suite(.serialized)
struct RollingNumberTextTests {
    @MainActor
    @Test
    func glyphLayerUsesSystemFontInsteadOfTimes() throws {
        _ = NSApplication.shared
        let size: CGFloat = 24
        let weight = NSFont.Weight.semibold
        let view = RollingNumberTextView(
            frame: NSRect(x: 0, y: 0, width: 32, height: 32))
        view.configure(
            text: "8", numericValue: 8, size: size, weight: weight, color: .black,
            surfaceIsActive: false, reduceMotion: false)
        view.layoutSubtreeIfNeeded()
        let rootLayer = try #require(view.layer)
        rootLayer.displayIfNeeded()
        let glyphLayer = try #require(rootLayer.sublayers?.compactMap { $0 as? CATextLayer }.first)
        let fontReference = try #require(glyphLayer.font)
        try #require(CFGetTypeID(fontReference) == CTFontGetTypeID())
        let font = fontReference as! CTFont
        let familyName = CTFontCopyFamilyName(font) as String
        let expectedFamilyName = CTFontCopyFamilyName(
            NSFont.monospacedDigitSystemFont(ofSize: size, weight: weight) as CTFont) as String


        #expect(glyphLayer.string as? String == "8")
        #expect(familyName == expectedFamilyName)
        #expect(familyName.caseInsensitiveCompare("Times") != .orderedSame)
    }

    @MainActor
    @Test(.enabled(if: ProcessInfo.processInfo.environment["HALCYON_UI_SNAPSHOT_DIR"] != nil))
    func nativeTextLayersAppearInOffscreenCacheDisplay() throws {
        _ = NSApplication.shared
        let size = NSSize(width: 180, height: 84)
        let content = DesignReadout(value: "8,888.8", unit: "°C", size: 44, color: .black)
            .frame(width: size.width, height: size.height)
            .background(Color.white)
        let hosting = NSHostingView(rootView: content)
        let window = NSWindow(
            contentRect: NSRect(origin: .zero, size: size), styleMask: [.borderless],
            backing: .buffered, defer: false)
        window.appearance = NSAppearance(named: .aqua)
        window.contentView = hosting
        hosting.frame = NSRect(origin: .zero, size: size)
        hosting.wantsLayer = true
        hosting.layoutSubtreeIfNeeded()

        let bitmap = try #require(NSBitmapImageRep(
            bitmapDataPlanes: nil, pixelsWide: Int(size.width * 2), pixelsHigh: Int(size.height * 2),
            bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true, isPlanar: false,
            colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0))
        bitmap.size = size
        hosting.cacheDisplay(in: hosting.bounds, to: bitmap)

        let containsDarkGlyph = (0..<bitmap.pixelsHigh).contains { y in
            (0..<bitmap.pixelsWide).contains { x in
                guard let color = bitmap.colorAt(x: x, y: y)?.usingColorSpace(.deviceRGB) else {
                    return false
                }
                return color.redComponent < 0.4
                    && color.greenComponent < 0.4
                    && color.blueComponent < 0.4
            }
        }
        #expect(containsDarkGlyph)
        window.contentView = nil
    }
}
