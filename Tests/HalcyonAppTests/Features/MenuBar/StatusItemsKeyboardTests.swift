import HalcyonTestSupport
import AppKit
import Foundation
import SwiftUI
import Testing

@testable import HalcyonApp
@testable import HalcyonCore
@testable import HalcyonUI

/// Drives the real 「菜单栏项目」 settings section with synthesized key events: Tab has to reach a
/// row and draw its ring, ⌥↓ / ⌥↑ have to move the focused row while it keeps focus, a plain arrow
/// moves focus between rows, and ⌫ removes the focused row. Real-window routing through
/// `NSApplication` and the system 「键盘导航」 setting still need a manual check.
extension OffscreenKeyboardTests {
    @Suite
    @MainActor
    struct StatusItemsKeyboardTests {
        private typealias Kind = StatusItemsConfiguration.Kind

        @Test(arguments: [NSAppearance.Name.aqua, .darkAqua])
        func tabReachesARowAndOptionArrowsMoveIt(appearance: NSAppearance.Name) throws {
            let storageKey = StatusItemsConfiguration.defaultsKey
            let standard = UserDefaults.standard
            let previous = standard.object(forKey: storageKey)
            defer {
                if let previous {
                    standard.set(previous, forKey: storageKey)
                } else {
                    standard.removeObject(forKey: storageKey)
                }
            }
            StatusItemsConfiguration(
                items: [.init(kind: .temperature), .init(kind: .cpu), .init(kind: .fastestFan)],
                showIcons: true
            ).save()
            let start: [Kind] = [.temperature, .cpu, .fastestFan]
            #expect(order() == start)

            let isolatedDefaults = IsolatedDefaults(prefix: "halcyon.statusitems-keyboard")
            defer { isolatedDefaults.remove() }
            let defaults = isolatedDefaults.defaults
            let state = PanelState(client: nil, installer: nil, defaults: defaults)
            let keyboard = OffscreenKeyboard(
                MenuBarItemsSection().environmentObject(state).padding(24),
                size: NSSize(width: 720, height: 860), appearance: appearance)
            defer { keyboard.close() }

            // Tab forward until a row holds focus: only a focused row enables ⌥↓.
            var tabs = 0
            while order() == start, tabs < 30 {
                keyboard.press(.tab)
                tabs += 1
                keyboard.press(.down, option: true)
            }
            #expect(order() == [.cpu, .temperature, .fastestFan], "Tab never reached the first row")
            guard order() == [.cpu, .temperature, .fastestFan] else { return }

            // The moved row keeps focus: its ring follows it and the next shortcut moves it again.
            keyboard.settle(0.6)
            try keyboard.snapshot("statusitems-keyboard-focused-after-move")
            keyboard.press(.down, option: true)
            #expect(order() == [.cpu, .fastestFan, .temperature])
            keyboard.press(.down, option: true)
            #expect(order() == [.cpu, .fastestFan, .temperature], "the last row cannot move down")
            keyboard.press(.up, option: true)
            keyboard.press(.up, option: true)
            #expect(order() == start)
            keyboard.press(.up, option: true)
            #expect(order() == start, "the first row cannot move up")

            // A plain arrow moves focus to the next row; ⌥↑ then moves that row, and ⌫ removes it.
            keyboard.press(.down)
            keyboard.press(.up, option: true)
            #expect(order() == [.cpu, .temperature, .fastestFan])
            keyboard.press(.delete)
            #expect(order() == [.temperature, .fastestFan])
        }

        private func order() -> [Kind] {
            StatusItemsConfiguration.load().items.map(\.kind)
        }
    }
}
