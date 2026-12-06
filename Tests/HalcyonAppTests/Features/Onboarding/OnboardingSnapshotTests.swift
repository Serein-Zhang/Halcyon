import AppKit
import Foundation
import SwiftUI
import Testing

@testable import HalcyonApp
@testable import HalcyonCore
@testable import HalcyonUI

/// The fourth onboarding step at its default window size, in both languages and appearances.
///
/// Run once per language with HALCYON_UI_SNAPSHOT_LANGUAGE set to `en` for English; unset it for
/// Chinese. Both runs write to their own HALCYON_UI_SNAPSHOT_DIR.
@Suite(.serialized)
struct OnboardingSnapshotTests {
    @Test(.enabled(if: ProcessInfo.processInfo.environment["HALCYON_UI_SNAPSHOT_DIR"] != nil))
    @MainActor
    func renderPermissionStep() throws {
        let directory = URL(
            fileURLWithPath: try #require(
                ProcessInfo.processInfo.environment["HALCYON_UI_SNAPSHOT_DIR"]),
            isDirectory: true)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        let language = try SnapshotLanguage.requested()
        try language.rendering {
            _ = NSApplication.shared
            let login = LaunchAtLoginController()
            let view = OnboardingView(initialStep: 3) {}
                .environmentObject(login)
                .environment(\.systemPermissionReader, .snapshotFixture)
            let languageName = language == .english ? "en" : "zh"
            for (appearanceName, appearance) in [("light", NSAppearance.Name.aqua), ("dark", .darkAqua)] {
                try render(
                    view, appearance: appearance,
                    to: directory.appendingPathComponent(
                        "onboarding-permission-step4-\(languageName)-\(appearanceName).png"))
            }
        }
    }

    @MainActor
    private func render<Content: View>(
        _ view: Content, appearance: NSAppearance.Name, to url: URL
    ) throws {
        let size = NSSize(width: 700, height: 540)
        let hosting = NSHostingView(
            rootView: view
                .font(DesignTokens.TypeSize.bodyFont)
                .environment(\.colorScheme, appearance == .darkAqua ? .dark : .light)
                .frame(width: size.width, height: size.height, alignment: .topLeading)
                .background(DesignTokens.Colors.canvas))
        hosting.sizingOptions = []
        let window = NSWindow(
            contentRect: NSRect(origin: .zero, size: size), styleMask: [.borderless],
            backing: .buffered, defer: false)
        window.appearance = NSAppearance(named: appearance)
        window.contentView = hosting
        window.setContentSize(size)
        hosting.frame = NSRect(origin: .zero, size: size)
        hosting.wantsLayer = true
        hosting.layoutSubtreeIfNeeded()
        RunLoop.main.run(until: Date().addingTimeInterval(0.4))
        hosting.layoutSubtreeIfNeeded()
        let bitmap = try #require(
            NSBitmapImageRep(
                bitmapDataPlanes: nil, pixelsWide: Int(size.width * 2),
                pixelsHigh: Int(size.height * 2), bitsPerSample: 8, samplesPerPixel: 4,
                hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB, bytesPerRow: 0,
                bitsPerPixel: 0))
        bitmap.size = size
        hosting.cacheDisplay(in: hosting.bounds, to: bitmap)
        try #require(bitmap.representation(using: .png, properties: [:])).write(to: url)
    }
}
