import AppKit

/// AppKit owns the full-screen Space. Finish leaving it before closing the retained window.
struct MainWindowPresentation {
    enum Action: Equatable {
        case present, close, leaveFullScreen
    }

    private enum FullScreenPhase {
        case windowed, entering, fullScreen, leaving
    }

    private(set) var wantsWindow = false
    private var fullScreenPhase = FullScreenPhase.windowed
    private var presentAfterTransition = false

    var activationPolicy: NSApplication.ActivationPolicy { wantsWindow ? .regular : .accessory }
    var isWindowed: Bool { fullScreenPhase == .windowed }
    var isTransitioning: Bool { fullScreenPhase == .entering || fullScreenPhase == .leaving }

    mutating func show() -> Action? {
        wantsWindow = true
        if isTransitioning {
            presentAfterTransition = true
            return nil
        }
        return .present
    }

    mutating func hide() -> Action? {
        guard wantsWindow else { return nil }
        wantsWindow = false
        presentAfterTransition = false
        switch fullScreenPhase {
        case .windowed: return .close
        case .fullScreen: return leaveFullScreen()
        case .entering, .leaving: return nil
        }
    }

    mutating func windowClosed() {
        wantsWindow = false
        fullScreenPhase = .windowed
        presentAfterTransition = false
    }

    mutating func willEnterFullScreen() { fullScreenPhase = .entering }
    mutating func willLeaveFullScreen() { fullScreenPhase = .leaving }

    mutating func finishedFullScreenTransition(isFullScreen: Bool) -> Action? {
        let wasEntering = fullScreenPhase == .entering
        fullScreenPhase = isFullScreen ? .fullScreen : .windowed
        if !wantsWindow {
            // A native transition can fail. If leaving failed, let AppKit close the window.
            return wasEntering && isFullScreen ? leaveFullScreen() : .close
        }
        guard presentAfterTransition else { return nil }
        presentAfterTransition = false
        return .present
    }

    private mutating func leaveFullScreen() -> Action {
        fullScreenPhase = .leaving
        return .leaveFullScreen
    }
}
