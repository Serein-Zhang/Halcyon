import AppKit
import Testing

@testable import HalcyonApp

@MainActor
@Suite(.serialized)
struct MainWindowRevealTests {
    @Test func policySelectsStyleFromSourceWindowStateAndMotionPreference() {
        var context = MainWindowRevealPolicy.Context(
            source: .request,
            isVisible: false,
            isMiniaturized: false,
            isFullScreen: false,
            hasAttachedSheet: false,
            reduceMotion: false
        )
        #expect(MainWindowRevealPolicy.style(for: context) == .fadeAndRise)

        context.source = .unhide
        #expect(MainWindowRevealPolicy.style(for: context) == .fadeAndRise)
        context.source = .loginLaunch
        #expect(MainWindowRevealPolicy.style(for: context) == .none)
        context.source = .request

        context.isVisible = true
        #expect(MainWindowRevealPolicy.style(for: context) == .none)
        context.isVisible = false
        context.isMiniaturized = true
        #expect(MainWindowRevealPolicy.style(for: context) == .none)
        context.isMiniaturized = false
        context.isFullScreen = true
        #expect(MainWindowRevealPolicy.style(for: context) == .none)
        context.isFullScreen = false
        context.hasAttachedSheet = true
        #expect(MainWindowRevealPolicy.style(for: context) == .none)
        context.hasAttachedSheet = false

        context.reduceMotion = true
        #expect(MainWindowRevealPolicy.style(for: context) == .fade)
        context.source = .unhide
        #expect(MainWindowRevealPolicy.style(for: context) == .fade)
    }

    @Test func windowContextReadsRealStateForAWindowThatHasNotBeenOrderedIn() {
        let window = makeWindow()
        defer { window.close() }

        let requestContext = MainWindowRevealPolicy.Context(
            window: window,
            source: .request,
            reduceMotion: false
        )
        #expect(!requestContext.isVisible)
        #expect(!requestContext.isMiniaturized)
        #expect(!requestContext.isFullScreen)
        #expect(!requestContext.hasAttachedSheet)
        #expect(MainWindowRevealPolicy.style(for: requestContext) == .fadeAndRise)

        let loginContext = MainWindowRevealPolicy.Context(
            window: window,
            source: .loginLaunch,
            reduceMotion: false
        )
        #expect(MainWindowRevealPolicy.style(for: loginContext) == .none)
    }

    @Test func prepareFadeAndRiseSetsAnOffsetStartFrameAndSavesTheTarget() {
        let window = makeWindow()
        defer { window.close() }
        window.animationBehavior = .documentWindow
        let originalFrame = window.frame
        let reveal = MainWindowReveal(driver: FakeRevealDriver().driver)

        reveal.prepare(window, style: .fadeAndRise)

        #expect(window.alphaValue == 0)
        #expect(window.frame.origin.x == originalFrame.origin.x)
        #expect(window.frame.origin.y == originalFrame.origin.y - MainWindowRevealPolicy.rise)
        #expect(window.frame.size == originalFrame.size)
        #expect(window.animationBehavior == .none)
        #expect(reveal.targetFrame == originalFrame)
        #expect(reveal.isActive)
    }

    @Test func startCompletionRestoresTheWindowAndUsesTheFullDuration() {
        let window = makeWindow()
        defer { window.close() }
        window.animationBehavior = .utilityWindow
        let originalFrame = window.frame
        let originalBehavior = window.animationBehavior
        let fakeDriver = FakeRevealDriver()
        let reveal = MainWindowReveal(driver: fakeDriver.driver)

        reveal.prepare(window, style: .fadeAndRise)
        reveal.start(window)
        // The animation never ran: the completion alone must reach the end state.
        fakeDriver.complete(at: 0)

        #expect(window.alphaValue == 1)
        #expect(window.frame == originalFrame)
        #expect(window.animationBehavior == originalBehavior)
        #expect(!reveal.isActive)
        #expect(reveal.targetFrame == nil)
        #expect(fakeDriver.durations == [MainWindowRevealPolicy.duration])
    }

    @Test func startAnimatesTowardTheTargetAndStaysActiveUntilCompletion() {
        let window = makeWindow()
        defer { window.close() }
        let originalFrame = window.frame
        let fakeDriver = FakeRevealDriver()
        let reveal = MainWindowReveal(driver: fakeDriver.driver)

        reveal.prepare(window, style: .fadeAndRise)
        reveal.start(window)
        #expect(window.alphaValue == 0)
        fakeDriver.applyChanges(at: 0)

        #expect(window.alphaValue == 1)
        #expect(window.frame == originalFrame)
        #expect(reveal.isActive)
        #expect(window.animationBehavior == .none)
    }

    @Test func fadeNeverMovesTheWindowAndUsesTheReducedDuration() {
        let window = makeWindow()
        defer { window.close() }
        let originalFrame = window.frame
        let fakeDriver = FakeRevealDriver()
        let reveal = MainWindowReveal(driver: fakeDriver.driver)

        reveal.prepare(window, style: .fade)
        #expect(window.frame == originalFrame)
        reveal.start(window)
        #expect(window.frame == originalFrame)
        fakeDriver.complete(at: 0)

        #expect(window.frame == originalFrame)
        #expect(fakeDriver.durations == [MainWindowRevealPolicy.reducedDuration])
    }

    @Test func fadeKeepsAWindowTheUserMovedWhileItFadedIn() {
        let window = makeWindow()
        defer { window.close() }
        let fakeDriver = FakeRevealDriver()
        let reveal = MainWindowReveal(driver: fakeDriver.driver)

        reveal.prepare(window, style: .fade)
        reveal.start(window)
        var moved = window.frame
        moved.origin.x += 40
        window.setFrame(moved, display: false)
        reveal.finish(window)

        #expect(window.frame == moved)
        #expect(window.alphaValue == 1)
        #expect(!reveal.isActive)
    }

    @Test func noneDoesNotChangeTheWindowOrBecomeActive() {
        let window = makeWindow()
        defer { window.close() }
        window.alphaValue = 0.63
        window.animationBehavior = .utilityWindow
        let originalFrame = window.frame
        let originalBehavior = window.animationBehavior
        let fakeDriver = FakeRevealDriver()
        let reveal = MainWindowReveal(driver: fakeDriver.driver)

        reveal.prepare(window, style: .none)

        #expect(window.alphaValue == 0.63)
        #expect(window.frame == originalFrame)
        #expect(window.animationBehavior == originalBehavior)
        #expect(!reveal.isActive)
        #expect(reveal.targetFrame == nil)
        #expect(fakeDriver.durations.isEmpty)
    }

    @Test func preparingNoneDoesNotInterruptAnActiveReveal() {
        let window = makeWindow()
        defer { window.close() }
        let originalFrame = window.frame
        let fakeDriver = FakeRevealDriver()
        let reveal = MainWindowReveal(driver: fakeDriver.driver)

        reveal.prepare(window, style: .fadeAndRise)
        reveal.start(window)
        reveal.prepare(window, style: .none)

        #expect(reveal.isActive)
        #expect(window.alphaValue == 0)
        #expect(fakeDriver.durations == [MainWindowRevealPolicy.duration])

        fakeDriver.complete(at: 0)

        #expect(window.alphaValue == 1)
        #expect(window.frame == originalFrame)
        #expect(!reveal.isActive)
    }

    @Test func startRequiresPreparationAndRunsOnlyOncePerPreparation() {
        let window = makeWindow()
        defer { window.close() }
        let fakeDriver = FakeRevealDriver()
        let reveal = MainWindowReveal(driver: fakeDriver.driver)

        reveal.start(window)
        #expect(fakeDriver.durations.isEmpty)

        reveal.prepare(window, style: .fadeAndRise)
        reveal.start(window)
        reveal.start(window)

        #expect(fakeDriver.durations == [MainWindowRevealPolicy.duration])

        fakeDriver.complete(at: 0)
        #expect(!reveal.isActive)
    }

    @Test func finishAfterUserMovesWindowKeepsItsPositionAndInvalidatesCompletion() {
        let window = makeWindow()
        defer { window.close() }
        window.animationBehavior = .utilityWindow
        let originalBehavior = window.animationBehavior
        let fakeDriver = FakeRevealDriver()
        let reveal = MainWindowReveal(driver: fakeDriver.driver)

        reveal.prepare(window, style: .fadeAndRise)
        reveal.start(window)
        var userFrame = window.frame
        userFrame.origin.x += 40
        window.setFrame(userFrame, display: false)
        reveal.finish(window, keepingCurrentFrame: true)

        #expect(window.frame == userFrame)
        #expect(window.alphaValue == 1)
        #expect(window.animationBehavior == originalBehavior)
        #expect(!reveal.isActive)
        #expect(reveal.targetFrame == nil)

        fakeDriver.complete(at: 0)
        #expect(window.frame == userFrame)
        #expect(window.alphaValue == 1)
        #expect(window.animationBehavior == originalBehavior)
        #expect(!reveal.isActive)
    }

    @Test func finishBeforeStartRestoresTheOriginalFrameAndAlpha() {
        let window = makeWindow()
        defer { window.close() }
        let originalFrame = window.frame
        let fakeDriver = FakeRevealDriver()
        let reveal = MainWindowReveal(driver: fakeDriver.driver)

        reveal.prepare(window, style: .fadeAndRise)
        reveal.finish(window)

        #expect(window.frame == originalFrame)
        #expect(window.alphaValue == 1)
        #expect(!reveal.isActive)
        #expect(reveal.targetFrame == nil)
    }

    @Test func finishSnapsToTheEndAndMakesTheOldCompletionInert() {
        let window = makeWindow()
        defer { window.close() }
        window.animationBehavior = .documentWindow
        let originalFrame = window.frame
        let originalBehavior = window.animationBehavior
        let fakeDriver = FakeRevealDriver()
        let reveal = MainWindowReveal(driver: fakeDriver.driver)

        reveal.prepare(window, style: .fadeAndRise)
        reveal.start(window)
        #expect(window.alphaValue == 0)
        reveal.finish(window)

        #expect(window.alphaValue == 1)
        #expect(window.frame == originalFrame)
        #expect(window.animationBehavior == originalBehavior)
        #expect(!reveal.isActive)
        #expect(reveal.targetFrame == nil)
        let alphaAfterFinish = window.alphaValue
        let frameAfterFinish = window.frame
        let behaviorAfterFinish = window.animationBehavior
        fakeDriver.complete(at: 0)
        #expect(window.alphaValue == alphaAfterFinish)
        #expect(window.frame == frameAfterFinish)
        #expect(window.animationBehavior == behaviorAfterFinish)
        #expect(!reveal.isActive)
        #expect(reveal.targetFrame == nil)
    }

    @Test func preparingAgainUsesTheOriginalFrameAndInvalidatesTheOldCompletion() {
        let window = makeWindow()
        defer { window.close() }
        let originalFrame = window.frame
        let fakeDriver = FakeRevealDriver()
        let reveal = MainWindowReveal(driver: fakeDriver.driver)

        reveal.prepare(window, style: .fadeAndRise)
        reveal.start(window)
        reveal.prepare(window, style: .fadeAndRise)

        #expect(reveal.targetFrame == originalFrame)
        #expect(window.frame.origin.y == originalFrame.origin.y - MainWindowRevealPolicy.rise)
        #expect(window.alphaValue == 0)
        #expect(reveal.isActive)
        fakeDriver.complete(at: 0)
        #expect(reveal.isActive)
        #expect(window.alphaValue == 0)

        reveal.start(window)
        fakeDriver.complete(at: 2)
        #expect(window.frame == originalFrame)
        #expect(window.alphaValue == 1)
        #expect(!reveal.isActive)
    }

    @Test func finishIsANoOpWhenThereIsNoActiveReveal() {
        let window = makeWindow()
        defer { window.close() }
        window.alphaValue = 0.47
        var changedFrame = window.frame
        changedFrame.origin.y += 23
        window.setFrame(changedFrame, display: false)
        let alpha = window.alphaValue
        let frame = window.frame
        let reveal = MainWindowReveal(driver: FakeRevealDriver().driver)

        reveal.finish(window)

        #expect(window.alphaValue == alpha)
        #expect(window.frame == frame)
    }

    @Test(.enabled(if: ProcessInfo.processInfo.environment["HALCYON_LIVE_WINDOW_ANIMATION"] == "1"))
    func appKitDriverAnimatesManualAndUnhiddenWindowsWithoutFlashingVisibleWindows() async {
        let window = NSWindow(
            contentRect: NSRect(x: 120, y: 140, width: 600, height: 400),
            styleMask: [.titled, .closable, .miniaturizable, .resizable],
            backing: .buffered,
            defer: false
        )
        window.isReleasedWhenClosed = false
        defer {
            window.orderOut(nil)
            window.close()
        }

        let liveDriver = LiveRevealDriver()
        let reveal = MainWindowReveal(driver: liveDriver.driver)
        let originalBehavior = window.animationBehavior
        let requestContext = MainWindowRevealPolicy.Context(
            window: window,
            source: .request,
            reduceMotion: false
        )
        let requestStyle = MainWindowRevealPolicy.style(for: requestContext)
        let targetFrame = window.frame
        #expect(!requestContext.isVisible)
        #expect(requestStyle == .fadeAndRise)

        reveal.prepare(window, style: requestStyle)
        window.orderFrontRegardless()
        reveal.start(window)

        #expect(await liveDriver.waitForCompletion(at: 0))
        #expect(!reveal.isActive)
        #expect(window.alphaValue == 1)
        #expect(window.frame == targetFrame)
        #expect(window.animationBehavior == originalBehavior)

        let visibleContext = MainWindowRevealPolicy.Context(
            window: window,
            source: .request,
            reduceMotion: false
        )
        #expect(visibleContext.isVisible)
        #expect(MainWindowRevealPolicy.style(for: visibleContext) == .none)
        reveal.prepare(window, style: .none)
        #expect(window.alphaValue == 1)

        window.orderOut(nil)
        let unhideContext = MainWindowRevealPolicy.Context(
            window: window,
            source: .unhide,
            reduceMotion: false
        )
        let unhideStyle = MainWindowRevealPolicy.style(for: unhideContext)
        #expect(!unhideContext.isVisible)
        #expect(unhideStyle == .fadeAndRise)
        reveal.prepare(window, style: unhideStyle)
        window.orderFrontRegardless()
        reveal.start(window)

        #expect(await liveDriver.waitForCompletion(at: 1))
        #expect(!reveal.isActive)
        #expect(window.alphaValue == 1)
        #expect(window.frame == targetFrame)
        #expect(window.animationBehavior == originalBehavior)
    }

    @Test(.enabled(if: ProcessInfo.processInfo.environment["HALCYON_LIVE_WINDOW_ANIMATION"] == "1"))
    func appKitDriverCompletesAndFinishPreventsAnOldAnimationFromRestoringTheOffset() async throws {
        let window = NSWindow(
            contentRect: NSRect(x: 120, y: 140, width: 600, height: 400),
            styleMask: [.titled, .closable, .miniaturizable, .resizable],
            backing: .buffered,
            defer: false
        )
        window.isReleasedWhenClosed = false
        defer {
            window.orderOut(nil)
            window.close()
        }
        let liveDriver = LiveRevealDriver()
        let reveal = MainWindowReveal(driver: liveDriver.driver)
        let originalBehavior = window.animationBehavior
        let targetFrame = window.frame
        reveal.prepare(window, style: .fadeAndRise)
        #expect(reveal.targetFrame == targetFrame)
        window.orderFrontRegardless()
        reveal.start(window)

        #expect(await liveDriver.waitForCompletion(at: 0))
        #expect(!reveal.isActive)
        #expect(window.alphaValue == 1)
        #expect(window.frame == targetFrame)
        #expect(window.animationBehavior == originalBehavior)

        reveal.prepare(window, style: .fadeAndRise)
        window.orderFrontRegardless()
        reveal.start(window)
        let clock = ContinuousClock()
        try await clock.sleep(for: .milliseconds(50))
        reveal.finish(window)
        // Keep observing past the original animation's duration even if cancellation completes it early.
        let observationEnd = clock.now.advanced(by: .milliseconds(400))
        #expect(await liveDriver.waitForCompletion(at: 1))
        #expect(await liveDriver.waitForCompletion(at: 2))
        try await clock.sleep(until: observationEnd)

        #expect(!reveal.isActive)
        #expect(window.alphaValue == 1)
        #expect(window.frame == targetFrame)
        #expect(window.animationBehavior == originalBehavior)
    }

    private func makeWindow() -> NSWindow {
        let window = NSWindow(
            contentRect: NSRect(x: 120, y: 140, width: 600, height: 400),
            styleMask: [.titled, .closable, .miniaturizable, .resizable],
            backing: .buffered,
            defer: true
        )
        window.isReleasedWhenClosed = false
        return window
    }
}

/// Observes the real AppKit driver's completions without blocking the main actor.
@MainActor
private final class LiveRevealDriver {
    private var completions: [AsyncStream<Void>] = []

    var driver: MainWindowReveal.Driver {
        { duration, changes, completion in
            let (stream, continuation) = AsyncStream<Void>.makeStream()
            self.completions.append(stream)
            MainWindowReveal.appKitDriver(duration, changes) {
                completion()
                continuation.yield(())
                continuation.finish()
            }
        }
    }

    func waitForCompletion(at index: Int) async -> Bool {
        guard completions.indices.contains(index) else { return false }
        let stream = completions[index]
        return await withTaskGroup(of: Bool.self) { group in
            group.addTask {
                var iterator = stream.makeAsyncIterator()
                return await iterator.next() != nil
            }
            group.addTask {
                try? await Task.sleep(for: .seconds(2))
                return false
            }
            let completed = await group.next() ?? false
            group.cancelAll()
            return completed
        }
    }
}

/// Records each animation without running it, so a test sees the window in its start state until
/// it applies the changes or fires the completion itself.
@MainActor
private final class FakeRevealDriver {
    private(set) var durations: [TimeInterval] = []
    private var changes: [@MainActor () -> Void] = []
    private var completions: [@MainActor () -> Void] = []

    var driver: MainWindowReveal.Driver {
        // The reveal retains this closure; the fake does not retain the reveal, so this is not a cycle.
        { duration, changes, completion in
            self.durations.append(duration)
            self.changes.append(changes)
            self.completions.append(completion)
        }
    }

    /// Applies the recorded changes as an instant animation, the way they land when it ends.
    func applyChanges(at index: Int) {
        NSAnimationContext.runAnimationGroup { context in
            context.duration = 0
            context.allowsImplicitAnimation = false
            changes[index]()
        }
    }

    func complete(at index: Int) {
        completions[index]()
    }
}
