import HalcyonCore
import HalcyonUI
import SwiftUI

struct AutomationRuleStatusView: View {
    let text: String
    let color: Color
    let symbol: String
    let blockedReason: String?
    let failure: String?

    var body: some View {
        HStack(alignment: .top, spacing: 10) {
            Image(systemName: symbol)
                .font(.system(size: 14, weight: .semibold))
                .foregroundStyle(color)
                .frame(width: 18)
                .padding(.top, 1)
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 4) {
                Text(text)
                    .font(DesignTokens.TypeSize.bodyFont)
                    .foregroundStyle(color)
                    .fixedSize(horizontal: false, vertical: true)
                if let blockedReason {
                    Text(blockedReason)
                        .font(DesignTokens.TypeSize.metadataFont)
                        .foregroundStyle(DesignTokens.Colors.textSecondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
                if let failure {
                    Label(failure, systemImage: "exclamationmark.triangle.fill")
                        .font(DesignTokens.TypeSize.metadataFont)
                        .foregroundStyle(DesignTokens.Colors.statusCritical)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
            Spacer(minLength: 0)
        }
    }
}
