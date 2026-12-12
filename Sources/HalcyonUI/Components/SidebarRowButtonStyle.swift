import SwiftUI

/// Whether a sidebar row draws the focus ring: any focused row, except a selected one where
/// selection follows focus (its selected ground already marks the focus).
enum SidebarRowFocusRing {
    static func isVisible(
        isFocused: Bool, isSelected: Bool, selectionFollowsFocus: Bool
    ) -> Bool {
        isFocused && (!isSelected || !selectionFollowsFocus)
    }
}

/// List-row behavior. Selected rows use a restrained 12% accent ground. Keyboard focus draws one
/// restrained ring. Where selection follows focus (the main sidebar: clicks and arrow keys move
/// both), the selected ground already marks the focus, so the ring is limited to unselected rows.
package struct SidebarRowButtonStyle: ButtonStyle {
    let selected: Bool
    let selectionFollowsFocus: Bool

    package init(selected: Bool = false, selectionFollowsFocus: Bool = false) {
        self.selected = selected
        self.selectionFollowsFocus = selectionFollowsFocus
    }

    package func makeBody(configuration: Configuration) -> some View {
        SidebarRowButtonAppearance(
            label: configuration.label, selected: selected,
            selectionFollowsFocus: selectionFollowsFocus, pressed: configuration.isPressed)
    }
}

private struct SidebarRowButtonAppearance<Label: View>: View {
    let label: Label
    let selected: Bool
    let selectionFollowsFocus: Bool
    let pressed: Bool

    @State private var hovering = false
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.isFocused) private var focused
    @Environment(\.isEnabled) private var isEnabled
    @Environment(\.surfaceIsActive) private var surfaceIsActive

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
                shape.strokeBorder(DesignTokens.Focus.ring, lineWidth: DesignTokens.Focus.ringWidth)
                    .opacity(SidebarRowFocusRing.isVisible(
                        isFocused: focused, isSelected: selected,
                        selectionFollowsFocus: selectionFollowsFocus) ? 1 : 0)
            }
            .contentShape(shape)
            .contentShape(.focusEffect, shape)
            .onHover { hovering = $0 }
            // A hidden window may never deliver hover exit; drop the stale highlight.
            .onChange(of: surfaceIsActive) { active in
                if !active { hovering = false }
            }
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

