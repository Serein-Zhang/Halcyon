import HalcyonTestSupport
import AppKit
import Testing

@testable import HalcyonApp

@Suite
struct MainWindowFrameStoreTests {
    private let primary = NSRect(x: 0, y: 24, width: 1440, height: 850)
    private let secondary = NSRect(x: -1920, y: 65, width: 1920, height: 1015)

    @Test func restoresTheSavedSizeAndPositionAcrossStoreInstances() throws {
        let isolatedDefaults = IsolatedDefaults(prefix: "halcyon.tests.window-frame")
        defer { isolatedDefaults.remove() }
        let defaults = isolatedDefaults.defaults
        let saved = NSRect(x: -975, y: 130, width: 955, height: 690)
        MainWindowFrameStore(defaults: defaults).save(saved)

        let reopened = MainWindowFrameStore(defaults: defaults)
        #expect(reopened.restoredFrame(visibleFrames: [primary, secondary], current: primary) == saved)
        #expect(reopened.restoredFrame(visibleFrames: [primary], current: primary)
            == NSRect(x: 242.5, y: 104, width: 955, height: 690))
    }

    @Test func pullsAPartiallyVisibleFrameBackOntoTheScreen() throws {
        let isolatedDefaults = IsolatedDefaults(prefix: "halcyon.tests.window-frame")
        defer { isolatedDefaults.remove() }
        let defaults = isolatedDefaults.defaults
        let store = MainWindowFrameStore(defaults: defaults)
        store.save(NSRect(x: 1390, y: 760, width: 1100, height: 710))

        #expect(store.restoredFrame(visibleFrames: [primary, secondary], current: secondary)
            == NSRect(x: 340, y: 164, width: 1100, height: 710))
    }

    @Test func enforcesMinimumSizeExceptOnAScreenSmallerThanTheMinimum() throws {
        let isolatedDefaults = IsolatedDefaults(prefix: "halcyon.tests.window-frame")
        defer { isolatedDefaults.remove() }
        let defaults = isolatedDefaults.defaults
        let store = MainWindowFrameStore(defaults: defaults)
        store.save(NSRect(x: 380, y: 90, width: 420, height: 300))

        #expect(store.restoredFrame(visibleFrames: [primary], current: primary)
            == NSRect(x: 380, y: 90, width: 900, height: 600))
        let smallScreen = NSRect(x: 0, y: 24, width: 800, height: 530)
        #expect(store.restoredFrame(visibleFrames: [smallScreen], current: smallScreen) == smallScreen)
    }
}
