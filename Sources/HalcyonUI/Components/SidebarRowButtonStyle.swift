import SwiftUI

/// Focus-visible sidebar row behavior. Selected rows use a restrained 12% accent ground.
package struct SidebarRowButtonStyle: ButtonStyle {
    let selected: Bool

    package init(selected: Bool = false) { self.selected = selected }

    package func makeBody(configuration: Configuration) -> some View {
        SidebarRowButtonAppearance(
            label: configuration.label, selected: selected, pressed: configuration.isPressed)
    }
}

private struct SidebarRowButtonAppearance<Label: View>: View {
    let label: Label
    let selected: Bool
    let pressed: Bool

    @State private var hovering = false
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.isFocused) private var focused
    @Environment(\.isEnabled) private var isEnabled

    var body: some View {
        let state = InteractionState(
            isHovered: hovering, isPressed: pressed, isEnabled: isEnabled,
            allowsMotion: !reduceMotion)
        let shape = RoundedRectangle(cornerRadius: DesignTokens.Corner.control, style: .continuous)
        return
            label
            .foregroundStyle(
                selected && !state.pressed
                    ? DesignTokens.Colors.accentText
                    : state.hovered || state.pressed
                        ? DesignTokens.Colors.textPrimary : DesignTokens.Colors.textSecondary
            )
            .padding(.horizontal, DesignTokens.Spacing.x3)
            .padding(.vertical, DesignTokens.Spacing.x2)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background {
                ZStack {
                    shape.fill(DesignTokens.Colors.accentSurface)
                        .opacity(selected ? 1 : 0)
                    shape.fill(DesignTokens.Colors.hoverFill)
                        .opacity(!selected && state.hovered && !state.pressed ? 1 : 0)
                    shape.fill(DesignTokens.Colors.pressFill)
                        .opacity(state.pressed ? 1 : 0)
                }
            }
            .overlay {
                RoundedRectangle(cornerRadius: DesignTokens.Corner.control, style: .continuous)
                    .strokeBorder(
                        DesignTokens.Colors.accentFill.opacity(focused ? 1 : 0), lineWidth: 2)
            }
            .contentShape(RoundedRectangle(cornerRadius: DesignTokens.Corner.control))
            .onHover { hovering = $0 }
            .scaleEffect(state.scale(pressed: 0.985))
            .opacity(isEnabled ? 1 : 0.4)
            .animation(
                DesignTokens.Motion.animation(
                    for: hovering ? .hoverIn : .hoverOut, reduceMotion: reduceMotion),
                value: hovering
            )
            .animation(
                DesignTokens.Motion.animation(for: .standard, reduceMotion: reduceMotion),
                value: pressed
            )
            .animation(
                DesignTokens.Motion.animation(for: .standard, reduceMotion: reduceMotion),
                value: selected)
    }
}

