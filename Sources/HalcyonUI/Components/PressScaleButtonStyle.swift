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

    var body: some View {
        label
            .scaleEffect(
                DesignTokens.Motion.pressScale(pressed: pressed, reduceMotion: reduceMotion)
            )
            .opacity(pressed && reduceMotion ? 0.78 : 1)
            .animation(
                DesignTokens.Motion.animation(for: .standard, reduceMotion: reduceMotion),
                value: pressed)
    }
}
