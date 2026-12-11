import HalcyonTestSupport
import AppKit
import Foundation
import SwiftUI
import Testing

@testable import HalcyonApp
@testable import HalcyonCore
@testable import HalcyonPlatform
@testable import HalcyonUI

@Suite(.serialized)
struct FanAutoTuneSheetSnapshotTests {
    @Test(.enabled(if: ProcessInfo.processInfo.environment["HALCYON_FAN_AUTOTUNE_SHEET_SNAPSHOT_DIR"] != nil))
    @MainActor
    func renderEntrySnapshots() async throws {
        let directory = URL(
            fileURLWithPath: try #require(
                ProcessInfo.processInfo.environment["HALCYON_FAN_AUTOTUNE_SHEET_SNAPSHOT_DIR"]),
            isDirectory: true)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        _ = NSApplication.shared

        let fixture = try await FanMenuBarFixture(.readyAuto)
        defer { withExtendedLifetime(fixture) {} }

        let isolatedDefaults = IsolatedDefaults(prefix: "halcyon.fan-autotune-sheet-snapshot")
        defer { isolatedDefaults.remove() }
        let defaults = isolatedDefaults.defaults
        defaults.set(TemperatureUnit.celsius.rawValue, forKey: SettingsKey.temperatureUnit)

        let controller = FanAutoTuneController(
            state: fixture.state,
            presets: { [] },
            recentHistory: { [] },
            archivedHistory: nil)

        for language in [SnapshotLanguage.chinese, .english] {
            try await language.rendering {
                for appearance in FanMenuBarAppearance.allCases {
                    let languageName = language.rawValue == "en" ? "en" : "zh"
                    let filename = "autotune-sheet-entry-\(languageName)-\(appearance.rawValue).png"
                    try await Self.render(
                        controller: controller, defaults: defaults, appearance: appearance,
                        to: directory.appendingPathComponent(filename))
                }
            }
        }
    }

    @MainActor
    private static func render(
        controller: FanAutoTuneController,
        defaults: UserDefaults,
        appearance: FanMenuBarAppearance,
        to url: URL
    ) async throws {
        let isDark = appearance.rawValue == "dark"
        let appearanceName: NSAppearance.Name = isDark ? .darkAqua : .aqua
        let colorScheme: ColorScheme = isDark ? .dark : .light
        let target = NSSize(width: 820, height: 900)
        let rootView = FanAutoTuneSheet(makeController: controller, onQuit: {})
            .environment(\.colorScheme, colorScheme)
            .defaultAppStorage(defaults)
            .frame(width: target.width, height: target.height, alignment: .topLeading)
            .background(DesignTokens.Colors.canvas)
            .transaction { $0.animation = nil }
        let hosting = NSHostingView(rootView: rootView)
        hosting.sizingOptions = []
        hosting.wantsLayer = true
        hosting.frame = NSRect(origin: .zero, size: target)

        let window = NSWindow(
            contentRect: NSRect(
                x: -target.width - 200, y: -target.height - 200,
                width: target.width, height: target.height),
            styleMask: [.borderless], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        window.appearance = try #require(NSAppearance(named: appearanceName))
        window.contentView = hosting
        window.setContentSize(target)
        hosting.frame = NSRect(origin: .zero, size: target)
        window.alphaValue = 0
        window.ignoresMouseEvents = true
        window.orderFront(nil)
        defer {
            window.orderOut(nil)
            window.close()
        }

        hosting.layoutSubtreeIfNeeded()
        for _ in 0..<4 {
            try await Task.sleep(for: .milliseconds(100))
            hosting.layoutSubtreeIfNeeded()
        }

        let nameFieldEditor = window.firstResponder as? NSTextView
        #expect(nameFieldEditor?.isFieldEditor != true,
                "自动调优面板初始显示时不应聚焦曲线名称输入框。")

        let bitmap = try #require(
            NSBitmapImageRep(
                bitmapDataPlanes: nil, pixelsWide: Int(target.width * 2),
                pixelsHigh: Int(target.height * 2), bitsPerSample: 8, samplesPerPixel: 4,
                hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB, bytesPerRow: 0,
                bitsPerPixel: 0))
        bitmap.size = target
        hosting.cacheDisplay(in: hosting.bounds, to: bitmap)
        let data = try #require(bitmap.representation(using: .png, properties: [:]))
        try data.write(to: url)
    }
}
