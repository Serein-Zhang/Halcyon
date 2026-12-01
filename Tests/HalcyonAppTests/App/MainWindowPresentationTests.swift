import AppKit
import Testing

@testable import HalcyonApp

@Suite
struct MainWindowPresentationTests {
    @Test func closingAndReopeningChangesDockPolicyWithoutQuitting() {
        var window = MainWindowPresentation()
        #expect(window.activationPolicy == .accessory)
        #expect(window.show() == .present)
        #expect(window.activationPolicy == .regular)
        #expect(window.hide() == .close)
        #expect(window.hide() == nil)
        window.windowClosed()
        #expect(window.activationPolicy == .accessory)
        #expect(window.show() == .present)
        #expect(window.activationPolicy == .regular)
    }

    @Test func hidingDuringFullScreenEntryWaitsForBothNativeTransitions() {
        var window = MainWindowPresentation()
        #expect(window.show() == .present)
        window.willEnterFullScreen()
        #expect(window.hide() == nil)
        #expect(window.finishedFullScreenTransition(isFullScreen: true) == .leaveFullScreen)
        #expect(window.hide() == nil)
        #expect(window.finishedFullScreenTransition(isFullScreen: false) == .close)
        #expect(window.isWindowed)
    }

    @Test func reopeningWhileLeavingFullScreenSupersedesThePendingClose() {
        var window = MainWindowPresentation()
        #expect(window.show() == .present)
        window.willEnterFullScreen()
        #expect(window.finishedFullScreenTransition(isFullScreen: true) == nil)
        #expect(window.hide() == .leaveFullScreen)
        window.willLeaveFullScreen()
        #expect(window.show() == nil)
        #expect(window.show() == nil)
        #expect(window.finishedFullScreenTransition(isFullScreen: false) == .present)
        #expect(window.isWindowed)
        #expect(window.activationPolicy == .regular)
    }

    @Test func unsuccessfulFullScreenEntryStillCompletesThePendingClose() {
        var window = MainWindowPresentation()
        #expect(window.show() == .present)
        window.willEnterFullScreen()
        #expect(window.hide() == nil)
        #expect(window.finishedFullScreenTransition(isFullScreen: false) == .close)
    }

    @Test func unsuccessfulFullScreenExitDoesNotLoopOnToggle() {
        var window = MainWindowPresentation()
        #expect(window.show() == .present)
        window.willEnterFullScreen()
        #expect(window.finishedFullScreenTransition(isFullScreen: true) == nil)
        #expect(window.hide() == .leaveFullScreen)
        window.willLeaveFullScreen()
        #expect(window.finishedFullScreenTransition(isFullScreen: true) == .close)
        window.windowClosed()
        #expect(window.isWindowed)
        #expect(window.activationPolicy == .accessory)
    }
}
