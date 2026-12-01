import SwiftUI

/// A compact label that pairs a status word with its semantic color.
package struct StatusCapsule: View {
    let title: String
    let color: Color

    package init(title: String, color: Color) {
        self.title = title
        self.color = color
    }

    package var body: some View {
        HStack(spacing: DesignTokens.Spacing.x2) {
            Circle()
                .fill(color)
                .frame(width: 6, height: 6)
                .accessibilityHidden(true)
            Text(title)
                .font(DesignTokens.TypeSize.metadataFont)
                .foregroundStyle(DesignTokens.Colors.textPrimary)
        }
        .padding(.horizontal, DesignTokens.Spacing.x3)
        .padding(.vertical, DesignTokens.Spacing.x1)
        .background(
            color.opacity(0.12),
            in: RoundedRectangle(cornerRadius: DesignTokens.Corner.capsule, style: .continuous))
    }
}

