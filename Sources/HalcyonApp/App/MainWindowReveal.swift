import AppKit
import QuartzCore

/// The main window fades in and rises a few points whenever it comes back from off screen at the
/// user's request: a manual launch (Finder, Dock, Spotlight), a running Dock icon or menu command
/// after it was closed to the menu bar, or the app being unhidden. Native minimise and full
/// screen, an already visible window, a window carrying a sheet and a login-item launch keep
/// AppKit's own behaviour. Nothing here activates the app or draws anything in the Dock.
struct MainWindowRevealPolicy {
    enum Style: Equatable { case none, fade, fadeAndRise }

    /// Why the window is being ordered in.
    enum Source: Equatable {
        /// The user asked for it: manual launch, Dock reopen, menu bar, menu command, hotkey.
        case request
        /// The hidden app is coming back (Dock, ⌘-Tab, or a request while hidden).
        case unhide
        /// The system opened the app at login. It never plays, so login stays quiet.
        case loginLaunch
    }

    struct Context: Equatable {
        var source: Source
        /// Already on screen (ordered in and the app not hidden): playing would flash it.
        var isVisible: Bool
        var isMiniaturized: Bool
        var isFullScreen: Bool
        /// A sheet keeps its own opacity and would hang at full alpha over a fading parent.
        var hasAttachedSheet: Bool
        var reduceMotion: Bool
    }

    static let rise: CGFloat = 8
    static let duration: TimeInterval = 0.2
    static let reducedDuration: TimeInterval = 0.16

    static func style(for context: Context) -> Style {
        guard context.source != .loginLaunch,
              !context.isVisible,
              !context.isMiniaturized,
              !context.isFullScreen,
              !context.hasAttachedSheet else {
            return .none
        }
        return context.reduceMotion ? .fade : .fadeAndRise
    }
}

extension MainWindowRevealPolicy.Context {
    /// Reads the window's own state. Callers add what only they know, such as a full-screen
    /// transition that has not changed the style mask yet.
    @MainActor
    init(window: NSWindow, source: MainWindowRevealPolicy.Source, reduceMotion: Bool) {
        self.init(
            source: source,
            isVisible: window.isVisible,
            isMiniaturized: window.isMiniaturized,
            isFullScreen: window.styleMask.contains(.fullScreen),
            hasAttachedSheet: window.attachedSheet != nil,
            reduceMotion: reduceMotion
        )
    }
}

@MainActor
final class MainWindowReveal {
    typealias Driver = @MainActor (
        _ duration: TimeInterval, _ changes: @escaping @MainActor () -> Void,
        _ completion: @escaping @MainActor () -> Void
    ) -> Void

    static let appKitDriver: Driver = { duration, changes, completion in
        NSAnimationContext.runAnimationGroup({ context in
            context.duration = duration
            context.timingFunction = CAMediaTimingFunction(name: .easeOut)
            context.allowsImplicitAnimation = false
            changes()
        }, completionHandler: {
            MainActor.assumeIsolated { completion() }
        })
    }

    private enum Phase { case idle, prepared, running }

    private let driver: Driver
    private var generation = 0
    private var phase = Phase.idle
    private var originalAnimationBehavior: NSWindow.AnimationBehavior?
    private var animatesFrame = false

    private(set) var targetFrame: NSRect?

    /// Prepared or running. Frame changes made meanwhile belong to the reveal, not the user.
    var isActive: Bool { phase != .idle }

    init(driver: @escaping Driver = MainWindowReveal.appKitDriver) {
        self.driver = driver
    }

    /// Puts the window in its start state before it is ordered in. `.none` leaves the window and
    /// any reveal already under way alone, so a repeated request cannot flash a visible window.
    func prepare(_ window: NSWindow, style: MainWindowRevealPolicy.Style) {
        guard style != .none else { return }
        generation &+= 1
        if isActive {
            finish(window)
        }

        let target = window.frame
        targetFrame = target
        originalAnimationBehavior = window.animationBehavior
        animatesFrame = style == .fadeAndRise
        phase = .prepared

        window.animationBehavior = .none
        window.alphaValue = 0
        if animatesFrame {
            var startFrame = target
            startFrame.origin.y -= MainWindowRevealPolicy.rise
            window.setFrame(startFrame, display: false)
        }
    }

    /// Runs a prepared reveal once the window is ordered in. Does nothing otherwise, so every
    /// path that may order the window in can call it.
    func start(_ window: NSWindow) {
        guard phase == .prepared, let targetFrame else { return }
        phase = .running
        let completionGeneration = generation
        let shouldAnimateFrame = animatesFrame
        let duration = shouldAnimateFrame
            ? MainWindowRevealPolicy.duration
            : MainWindowRevealPolicy.reducedDuration

        driver(duration, {
            let animator = window.animator()
            animator.alphaValue = 1
            if shouldAnimateFrame {
                animator.setFrame(targetFrame, display: true)
            }
        }, { [weak self] in
            guard let self, generation == completionGeneration, isActive else { return }
            settle(window, restoringFrame: true)
        })
    }

    /// Ends the reveal at once. By default the window snaps to its target; when the user has
    /// taken hold of it (drag, live resize), `keepingCurrentFrame` leaves it where it is.
    func finish(_ window: NSWindow, keepingCurrentFrame: Bool = false) {
        generation &+= 1
        guard isActive, let targetFrame else { return }

        // A zero-length animation replaces the running one, so it cannot pull the window back.
        let endFrame = keepingCurrentFrame ? window.frame : targetFrame
        let movesFrame = animatesFrame && phase == .running
        driver(0, {
            let animator = window.animator()
            animator.alphaValue = 1
            if movesFrame { animator.setFrame(endFrame, display: true) }
        }, {})
        settle(window, restoringFrame: !keepingCurrentFrame)
    }

    /// The end state. A fade never touched the geometry, so it leaves wherever the user put it.
    private func settle(_ window: NSWindow, restoringFrame: Bool) {
        window.alphaValue = 1
        if restoringFrame, animatesFrame, let targetFrame, window.frame != targetFrame {
            window.setFrame(targetFrame, display: true)
        }
        if let originalAnimationBehavior {
            window.animationBehavior = originalAnimationBehavior
        }
        phase = .idle
        targetFrame = nil
        originalAnimationBehavior = nil
        animatesFrame = false
    }
}
