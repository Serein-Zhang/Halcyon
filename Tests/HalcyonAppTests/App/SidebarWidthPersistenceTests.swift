import HalcyonTestSupport
import Foundation
import Testing

@testable import HalcyonApp

@Suite
struct SidebarWidthPersistenceTests {
    @Test func sidebarWidthDefaultsTo220AndRestoresAUserDrag() throws {
        let isolatedDefaults = IsolatedDefaults(prefix: "halcyon.sidebar.width")
        defer { isolatedDefaults.remove() }
        let suite = isolatedDefaults.suiteName
        let defaults = isolatedDefaults.defaults

        let preferences = SidebarWidthPreferences(defaults: defaults)
        #expect(preferences.width == 220)
        preferences.saveDraggedWidth(276)
        let reopened = SidebarWidthPreferences(defaults: try #require(UserDefaults(suiteName: suite)))
        #expect(reopened.width == 276)
        #expect(defaults.double(forKey: SidebarWidthPreferences.key) == 276)

        preferences.saveDraggedWidth(SidebarWidthPreferences.minimum)
        #expect(reopened.width == SidebarWidthPreferences.minimum)
        preferences.saveDraggedWidth(SidebarWidthPreferences.maximum)
        #expect(reopened.width == SidebarWidthPreferences.maximum)
    }

    @Test func sidebarWidthClampsStoredValuesAndRejectsInvalidDragWidths() throws {
        let isolatedDefaults = IsolatedDefaults(prefix: "halcyon.sidebar.bounds")
        defer { isolatedDefaults.remove() }
        let defaults = isolatedDefaults.defaults
        let preferences = SidebarWidthPreferences(defaults: defaults)

        defaults.set(120.0, forKey: SidebarWidthPreferences.key)
        #expect(preferences.width == SidebarWidthPreferences.minimum)
        #expect(defaults.double(forKey: SidebarWidthPreferences.key) == 120)
        defaults.set(480.0, forKey: SidebarWidthPreferences.key)
        #expect(preferences.width == SidebarWidthPreferences.maximum)
        #expect(defaults.double(forKey: SidebarWidthPreferences.key) == 480)
        defaults.set(true, forKey: SidebarWidthPreferences.key)
        #expect(preferences.width == SidebarWidthPreferences.defaultWidth)
        defaults.set("invalid", forKey: SidebarWidthPreferences.key)
        #expect(preferences.width == SidebarWidthPreferences.defaultWidth)
        #expect(SidebarWidthPreferences.normalized(.nan) == SidebarWidthPreferences.defaultWidth)
        #expect(SidebarWidthPreferences.normalized(.infinity) == SidebarWidthPreferences.defaultWidth)

        preferences.saveDraggedWidth(260)
        let invalidWidths: [CGFloat] = [0, 199, 321, .nan, .infinity, -.infinity]
        for width in invalidWidths {
            preferences.saveDraggedWidth(width)
            #expect(preferences.width == 260)
            #expect(defaults.double(forKey: SidebarWidthPreferences.key) == 260)
        }
    }

    @Test func sidebarWidthIgnoresLayoutCollapseAndWindowResizeButRecordsDragBackToStart() {
        var drag = SidebarWidthDrag(initialWidth: 220, initialSplitWidth: 900)
        let unchanged = drag.accepts(
            width: 220, splitWidth: 900, dividerIndex: 0, mouseIsDown: true,
            isCollapsed: false, isWindowResizing: false)
        let layout = drag.accepts(
            width: 250, splitWidth: 900, dividerIndex: nil, mouseIsDown: true,
            isCollapsed: false, isWindowResizing: false)
        let released = drag.accepts(
            width: 250, splitWidth: 900, dividerIndex: 0, mouseIsDown: false,
            isCollapsed: false, isWindowResizing: false)
        let collapsed = drag.accepts(
            width: 250, splitWidth: 900, dividerIndex: 0, mouseIsDown: true,
            isCollapsed: true, isWindowResizing: false)
        let liveResize = drag.accepts(
            width: 250, splitWidth: 900, dividerIndex: 0, mouseIsDown: true,
            isCollapsed: false, isWindowResizing: true)
        let squeezed = drag.accepts(
            width: 250, splitWidth: 880, dividerIndex: 0, mouseIsDown: true,
            isCollapsed: false, isWindowResizing: false)
        let outOfBounds = drag.accepts(
            width: 180, splitWidth: 900, dividerIndex: 0, mouseIsDown: true,
            isCollapsed: false, isWindowResizing: false)
        let moved = drag.accepts(
            width: 250, splitWidth: 900, dividerIndex: 0, mouseIsDown: true,
            isCollapsed: false, isWindowResizing: false)
        let returned = drag.accepts(
            width: 220, splitWidth: 900, dividerIndex: 0, mouseIsDown: true,
            isCollapsed: false, isWindowResizing: false)
        #expect(!unchanged)
        #expect(!layout)
        #expect(!released)
        #expect(!collapsed)
        #expect(!liveResize)
        #expect(!squeezed)
        #expect(!outOfBounds)
        #expect(moved)
        #expect(returned)
    }
}
