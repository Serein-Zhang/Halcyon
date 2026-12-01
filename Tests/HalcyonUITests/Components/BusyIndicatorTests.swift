import AppKit
import QuartzCore
import SwiftUI
import Testing

@testable import HalcyonUI

@MainActor
private func windowed(_ view: NSView, size: NSSize = NSSize(width: 40, height: 40)) -> NSWindow {
    let window = NSWindow(
        contentRect: NSRect(origin: .zero, size: size), styleMask: [.borderless],
        backing: .buffered, defer: false)
    window.contentView = view
    view.frame = NSRect(origin: .zero, size: size)
    return window
}

@MainActor
@Test func busyIndicatorTurnsOnlyWhileRequestedAndAttachedToAVisibleView() throws {
    let view = BusyIndicatorView(frame: NSRect(x: 0, y: 0, width: 10, height: 10))
    view.spins = true
    #expect(!view.isTurning) // No window yet: nothing to animate.

    let window = windowed(view)
    #expect(view.isTurning)
    let rotation = try #require(
        view.arcLayer.animation(forKey: BusyIndicatorView.rotationKey) as? CABasicAnimation)
    #expect(rotation.repeatCount == .infinity)
    #expect(rotation.preferredFrameRateRange.maximum <= 20)
    #expect(rotation.preferredFrameRateRange.preferred == BusyIndicator.framesPerSecond)
    #expect(!view.arcLayer.isHidden)

    view.isHidden = true
    #expect(!view.isTurning)
    view.isHidden = false
    #expect(view.isTurning)

    // An inactive surface or Reduce Motion clears `spins`; the drawn arc takes over.
    view.spins = false
    #expect(!view.isTurning)
    #expect(view.arcLayer.isHidden)
    window.contentView = nil
}

@MainActor
@Test func busyIndicatorStaticFrameDrawsTheArcInTheSecondaryTextColor() throws {
    for (appearanceName, scheme) in [
        (NSAppearance.Name.aqua, ColorScheme.light), (.darkAqua, .dark),
    ] {
        let size = NSSize(width: 20, height: 20)
        let hosting = NSHostingView(
            rootView: BusyIndicator(size: 20)
                .frame(width: 20, height: 20)
                .environment(\.colorScheme, scheme)
                .environment(\.surfaceIsActive, false))
        let window = windowed(hosting, size: size)
        window.appearance = NSAppearance(named: appearanceName)
        hosting.layoutSubtreeIfNeeded()
        let bitmap = try #require(hosting.bitmapImageRepForCachingDisplay(in: hosting.bounds))
        hosting.cacheDisplay(in: hosting.bounds, to: bitmap)
        // Twelve o'clock is where the still arc starts; nine o'clock is bare ring.
        let scale = CGFloat(bitmap.pixelsWide) / size.width
        func pixel(_ x: CGFloat, _ y: CGFloat) throws -> NSColor {
            try #require(
                bitmap.colorAt(x: Int(x * scale), y: Int(y * scale))?.usingColorSpace(.sRGB))
        }
        let arc = try pixel(12.5, 1.5)
        let ring = try pixel(1.5, 10)
        var expected = DesignTokens.Colors.textSecondaryNSColor
        NSAppearance(named: appearanceName)!.performAsCurrentDrawingAppearance {
            expected = DesignTokens.Colors.textSecondaryNSColor.usingColorSpace(.sRGB)!
        }
        #expect(arc.alphaComponent > 0.6)
        #expect(abs(arc.redComponent - expected.redComponent) < 0.12)
        #expect(abs(arc.blueComponent - expected.blueComponent) < 0.12)
        // The ring stays quieter than the arc so the arc reads as the moving part.
        #expect(ring.alphaComponent < arc.alphaComponent)
        window.contentView = nil
    }
}
