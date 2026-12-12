import Combine
import SwiftUI
import Testing

@testable import HalcyonUI

@Test func pointerGlowIsLocalAndReduceMotionKeepsItCenteredAtHalfStrength() {
    let size = CGSize(width: 320, height: 180)
    let pointer = CGPoint(x: 21, y: 63)
    #expect(PointerGlowGeometry.radius == 160)
    #expect(PointerGlowGeometry.center(pointer: pointer, size: size, reduceMotion: false) == pointer)
    for location in [pointer, CGPoint(x: 319, y: 179)] {
        #expect(PointerGlowGeometry.center(pointer: location, size: size, reduceMotion: true)
                == CGPoint(x: 160, y: 90))
    }
    #expect(PointerGlowGeometry.center(pointer: nil, size: size, reduceMotion: false) == CGPoint(x: 160, y: 90))
    #expect(PointerGlowGeometry.opacity(scheme: .light, reduceMotion: false) == 0.07)
    #expect(PointerGlowGeometry.opacity(scheme: .dark, reduceMotion: false) == 0.14)
    #expect(PointerGlowGeometry.opacity(scheme: .light, reduceMotion: true) == 0.035)
    #expect(PointerGlowGeometry.opacity(scheme: .dark, reduceMotion: true) == 0.07)
}

@Test func pointerGlowMovementRequiresOneMinimumStepUnlessAtFirstPoint() {
    let origin = CGPoint(x: 10, y: 20)

    #expect(PointerGlowGeometry.shouldMove(from: nil, to: origin, reduceMotion: false))
    #expect(!PointerGlowGeometry.shouldMove(
        from: origin, to: CGPoint(x: 11.99, y: 20), reduceMotion: false))
    #expect(PointerGlowGeometry.shouldMove(
        from: origin, to: CGPoint(x: 12, y: 20), reduceMotion: false))
    #expect(!PointerGlowGeometry.shouldMove(from: nil, to: origin, reduceMotion: true))
    #expect(!PointerGlowGeometry.shouldMove(
        from: origin, to: CGPoint(x: 20, y: 20), reduceMotion: true))
}

@Test @MainActor func pointerTrackerDoesNotPublishForRepeatedActiveLocation() {
    let tracker = CardPointerTracker()
    let location = CGPoint(x: 24, y: 36)
    tracker.hover(.active(location), tracksPointer: true, reduceMotion: false)

    var notificationCount = 0
    let subscription = tracker.objectWillChange.sink { _ in notificationCount += 1 }
    defer { subscription.cancel() }

    tracker.hover(.active(location), tracksPointer: true, reduceMotion: false)
    #expect(notificationCount == 0)
}

@Test @MainActor func pointerTrackerCanHoverWithoutTrackingPointer() {
    let tracker = CardPointerTracker()

    tracker.hover(.active(CGPoint(x: 10, y: 15)), tracksPointer: false, reduceMotion: false)
    tracker.hover(.active(CGPoint(x: 40, y: 60)), tracksPointer: false, reduceMotion: false)

    #expect(tracker.isHovering)
    #expect(tracker.pointer == nil)
}

@Test @MainActor func pointerTrackerEndedAndResetClearHoverState() {
    let tracker = CardPointerTracker()
    tracker.hover(.active(CGPoint(x: 10, y: 15)), tracksPointer: true, reduceMotion: false)

    tracker.hover(.ended, tracksPointer: true, reduceMotion: false)
    #expect(!tracker.isHovering)
    #expect(tracker.pointer == nil)

    tracker.hover(.active(CGPoint(x: 20, y: 25)), tracksPointer: true, reduceMotion: false)
    tracker.reset()
    #expect(!tracker.isHovering)
    #expect(tracker.pointer == nil)

    var notificationCount = 0
    let subscription = tracker.objectWillChange.sink { _ in notificationCount += 1 }
    defer { subscription.cancel() }

    tracker.reset()
    #expect(notificationCount == 0)
}

@Test func cardFocusRingHidesWhileHovering() {
    #expect(!CardFocusRing.isVisible(hasAction: true, isFocused: true, isHovering: true))
}

@Test func cardFocusRingRequiresAnAction() {
    #expect(!CardFocusRing.isVisible(hasAction: false, isFocused: true, isHovering: false))
    #expect(CardFocusRing.isVisible(hasAction: true, isFocused: true, isHovering: false))
}
