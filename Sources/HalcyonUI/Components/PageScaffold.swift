import SwiftUI

/// Consistent page title, explanatory line, trailing actions and a centered content
/// column. It deliberately does not own scrolling so pages can choose their own scroll behavior.
package struct PageScaffold<Actions: View, Content: View>: View {
    let title: String
    let subtitle: String?
    let actions: Actions
    let content: Content

    package init(
        title: String, subtitle: String? = nil,
        @ViewBuilder actions: () -> Actions,
        @ViewBuilder content: () -> Content
    ) {
        self.title = title
        self.subtitle = subtitle
        self.actions = actions()
        self.content = content()
    }

    package var body: some View {
        VStack(alignment: .leading, spacing: DesignTokens.Spacing.x4) {
            ViewThatFits(in: .horizontal) {
                HStack(alignment: .top, spacing: DesignTokens.Spacing.x4) {
                    heading
                        .fixedSize(horizontal: true, vertical: false)
                    Spacer(minLength: DesignTokens.Spacing.x3)
                    actions
                }
                VStack(alignment: .leading, spacing: DesignTokens.Spacing.x3) {
                    heading
                    actions
                        .frame(maxWidth: .infinity, alignment: .leading)
                }
            }
            content
        }
        .frame(maxWidth: DesignTokens.Layout.pageMaxWidth, alignment: .leading)
        .padding(DesignTokens.Spacing.pagePadding)
        .frame(maxWidth: .infinity, alignment: .center)
    }

    private var heading: some View {
        VStack(alignment: .leading, spacing: DesignTokens.Spacing.x1) {
            Text(title)
                .font(DesignTokens.TypeSize.pageTitleFont)
                .foregroundStyle(DesignTokens.Colors.textPrimary)
                .accessibilityAddTraits(.isHeader)
            if let subtitle {
                Text(subtitle)
                    .font(DesignTokens.TypeSize.bodyFont)
                    .foregroundStyle(DesignTokens.Colors.textSecondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
    }
}

extension PageScaffold where Actions == EmptyView {
    package init(
        title: String, subtitle: String? = nil,
        @ViewBuilder content: () -> Content
    ) {
        self.init(title: title, subtitle: subtitle, actions: { EmptyView() }, content: content)
    }
}

