import SwiftUI

/// Press feedback shared by icon and text buttons. Reduce Motion retains only a faint opacity cue.
package struct PressScaleButtonStyle: ButtonStyle {
    package init() {}

    package func makeBody(configuration: Configuration) -> some View {
        PressScaleAppearance(label: configuration.label, pressed: configuration.isPressed)
    }
}

private struct PressScaleAppearance<Label: View>: View {
    let label: Label
    let pressed: Bool

    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.isEnabled) private var isEnabled

    var body: some View {
        let isPressed = isEnabled && pressed
        label
            .scaleEffect(
                DesignTokens.Motion.pressScale(pressed: isPressed, reduceMotion: reduceMotion)
            )
            .opacity(isEnabled ? (isPressed && reduceMotion ? 0.78 : 1) : 0.4)
            .animation(
                isEnabled
                    ? DesignTokens.Motion.animation(for: .standard, reduceMotion: reduceMotion) : nil,
                value: isPressed)
    }
}
