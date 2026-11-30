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
