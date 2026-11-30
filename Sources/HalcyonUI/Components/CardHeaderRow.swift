import SwiftUI

/// A compact card-header row that keeps the symbol, title and optional trailing control aligned.
package struct CardHeaderRow<Trailing: View>: View {
    let title: String
    let symbol: String?
    let tint: Color
    let trailing: Trailing

    package init(
        _ title: String, symbol: String? = nil, tint: Color = DesignTokens.Colors.textSecondary,
        @ViewBuilder trailing: () -> Trailing
    ) {
        self.title = title
        self.symbol = symbol
        self.tint = tint
        self.trailing = trailing()
    }

    package var body: some View {
        HStack(spacing: DesignTokens.Spacing.x2) {
            if let symbol {
                Image(systemName: symbol)
                    .font(.system(size: 13, weight: .medium))
                    .foregroundStyle(tint)
                    .accessibilityHidden(true)
            }
            Text(title)
                .font(DesignTokens.TypeSize.cardTitleFont)
                .foregroundStyle(DesignTokens.Colors.textSecondary)
                .lineLimit(2)
                .fixedSize(horizontal: false, vertical: true)
            Spacer(minLength: DesignTokens.Spacing.x2)
            trailing
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}

extension CardHeaderRow where Trailing == EmptyView {
    package init(
        _ title: String, symbol: String? = nil, tint: Color = DesignTokens.Colors.textSecondary
    ) {
        self.init(title, symbol: symbol, tint: tint) { EmptyView() }
    }
}

