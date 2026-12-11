import HalcyonTestSupport
import AppKit
import Testing

@testable import HalcyonApp

@Suite @MainActor
struct AppQuitRoutingTests {
    @Test func aSecondNativeQuitAndTheMenuBarQuitReachTheSamePendingRestoration() async throws {
        let isolatedDefaults = IsolatedDefaults(prefix: "halcyon.tests.quit")
        defer { isolatedDefaults.remove() }
        let defaults = isolatedDefaults.defaults
        let app = NSApplication.shared
        let delegate = AppDelegate(defaults: defaults)
        let nativeDelegate: any NSApplicationDelegate = delegate

        // Model a restoration already in flight. The pending branch tests the actual delegate
        // callback without replying to NSApplication or terminating the test process.
        let restoration = try #require(delegate.state.restoreForQuit())
        #expect(nativeDelegate.applicationShouldTerminate?(app) == .terminateLater)
        var panelQuitRequests = 0
        let actions = delegate.makeAppActions {
            panelQuitRequests += 1
            #expect(nativeDelegate.applicationShouldTerminate?(app) == .terminateLater)
        }
        actions.quit()
        #expect(panelQuitRequests == 1)
        #expect(await restoration.value == nil)
    }
}
