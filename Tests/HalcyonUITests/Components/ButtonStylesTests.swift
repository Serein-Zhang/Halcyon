import Testing

@testable import HalcyonUI

@Test func hoverAndPressNeedAnEnabledControl() {
    let disabled = InteractionState(isHovered: true, isPressed: true, isEnabled: false)
    #expect(!disabled.hovered)
    #expect(!disabled.pressed)
    #expect(disabled.scale(pressed: 0.97) == 1)
}

@Test func pressSinksAndHoverResponds() {
    let hovered = InteractionState(isHovered: true)
    #expect(hovered.hovered)
    #expect(hovered.scale(pressed: 0.97) == 1)

    let pressed = InteractionState(isHovered: true, isPressed: true)
    #expect(pressed.scale(pressed: 0.97) == 0.97)
}


@Test func cardAndSidebarPressRespectReduceMotion() {
    #expect(DesignTokens.Motion.pressScale(pressed: true, reduceMotion: false) == 0.985)
    #expect(DesignTokens.Motion.pressScale(pressed: false, reduceMotion: false) == 1)
    #expect(DesignTokens.Motion.pressScale(pressed: true, reduceMotion: true) == 1)
    let reduced = InteractionState(isHovered: true, isPressed: true, allowsMotion: false)
    #expect(reduced.scale(pressed: 0.985) == 1)
    #expect(reduced.hovered && reduced.pressed)
}
@Test func reduceMotionKeepsFeedbackStill() {
    let state = InteractionState(isHovered: true, isPressed: true, allowsMotion: false)
    // Colors still answer the pointer; nothing scales or moves.
    #expect(state.hovered)
    #expect(state.pressed)
    #expect(state.scale(pressed: 0.97) == 1)
}

