import SwiftUI

/// Dark cards use a top edge highlight and hairline; light cards use a soft shadow and add the
/// hairline in increased contrast. Supplying an action turns the entire card into a keyboard button.
package struct DesignCard<Header: View, Content: View, Footer: View>: View {
    let header: Header
    let content: Content
    let footer: Footer
    let action: (() -> Void)?
    let selected: Bool
    let hoverable: Bool
    let tint: Color

    @State private var isHovering = false
    @FocusState private var isFocused: Bool
    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.colorSchemeContrast) private var colorSchemeContrast
    @Environment(\.displayScale) private var displayScale
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    package init(
        selected: Bool = false, hoverable: Bool? = nil,
        tint: Color = DesignTokens.Colors.accent, action: (() -> Void)? = nil,
        @ViewBuilder header: () -> Header,
        @ViewBuilder content: () -> Content,
        @ViewBuilder footer: () -> Footer
    ) {
        self.selected = selected
        self.hoverable = hoverable ?? (action != nil)
        self.tint = tint
        self.action = action
        self.header = header()
        self.content = content()
        self.footer = footer()
    }

    @ViewBuilder
    package var body: some View {
        if let action {
            let button = Button(action: action) { surface }
                .buttonStyle(PressScaleButtonStyle())
                .focusable()
            if #available(macOS 14.0, *) {
                button
                    .focused($isFocused)
                    .focusEffectDisabled()
            } else {
                button
            }
        } else {
            surface
        }
    }

    private var surface: some View {
        let shape = RoundedRectangle(cornerRadius: DesignTokens.Corner.card, style: .continuous)
        return VStack(alignment: .leading, spacing: DesignTokens.Spacing.x3) {
            header
            content
            footer
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(DesignTokens.Spacing.cardPadding)
        .clipShape(shape)
        .background {
            shape.fill(DesignTokens.Colors.surface)
                .shadow(
                    color: colorScheme == .light ? DesignTokens.Colors.lightShadow : .clear,
                    radius: 10, x: 0, y: 2
                )
                .overlay {
                    shape.fill(DesignTokens.Colors.hoverFill)
                        .opacity(isHovering && hoverable ? 1 : 0)
                }
                .overlay {
                    if action != nil && hoverable {
                        PointerGlow(tint: tint, cornerRadius: DesignTokens.Corner.card)
                    }
                }
        }
        .overlay(alignment: .top) {
            if colorScheme == .dark {
                Rectangle()
                    .fill(DesignTokens.Colors.edgeHighlight)
                    .frame(height: 1 / max(displayScale, 1))
                    .padding(.horizontal, DesignTokens.Corner.card)
            }
        }
        .overlay {
            if selected {
                shape.strokeBorder(tint, lineWidth: 1.5)
            } else if colorScheme == .dark || colorSchemeContrast == .increased {
                shape.strokeBorder(
                    DesignTokens.Colors.hairline, lineWidth: 1 / max(displayScale, 1))
            }
        }
        .overlay {
            if #available(macOS 14.0, *), action != nil, isFocused, !isHovering {
                shape.strokeBorder(DesignTokens.Focus.ring, lineWidth: DesignTokens.Focus.ringWidth)
                    .allowsHitTesting(false)
                    .accessibilityHidden(true)
            }
        }
        .contentShape(shape)
        .onHover { hovering in
            guard hoverable || action != nil else { return }
            isHovering = hovering
        }
        .animation(
            DesignTokens.Motion.animation(
                for: isHovering ? .hoverIn : .hoverOut, reduceMotion: reduceMotion),
            value: isHovering)
    }
}
extension DesignCard where Footer == EmptyView {
    package init(
        selected: Bool = false, hoverable: Bool? = nil,
        tint: Color = DesignTokens.Colors.accent, action: (() -> Void)? = nil,
        @ViewBuilder header: () -> Header,
        @ViewBuilder content: () -> Content
    ) {
        self.init(
            selected: selected, hoverable: hoverable, tint: tint, action: action,
            header: header, content: content, footer: { EmptyView() })
    }
}

extension DesignCard where Header == EmptyView, Footer == EmptyView {
    package init(
        selected: Bool = false, hoverable: Bool? = nil,
        tint: Color = DesignTokens.Colors.accent, action: (() -> Void)? = nil,
        @ViewBuilder content: () -> Content
    ) {
        self.init(
            selected: selected, hoverable: hoverable, tint: tint, action: action,
            header: { EmptyView() }, content: content, footer: { EmptyView() })
    }
}

