import AppKit
import HalcyonUI
import SwiftUI

/// Guidance only: changing Full Disk Access remains entirely under the user's control.
struct SweepPermissionGuide: View {
    var isCompact = false

    @Environment(\.colorSchemeContrast) private var contrast

    private var detailColor: Color {
        contrast == .increased ? DesignTokens.Colors.textPrimary : DesignTokens.Colors.textSecondary
    }

    var body: some View {
        VStack(alignment: .leading, spacing: DesignTokens.Spacing.x2) {
            Label(String(localized: "扩大可读范围"), systemImage: "hand.raised")
                .font(DesignTokens.TypeSize.cardTitleFont)
                .foregroundStyle(DesignTokens.Colors.textPrimary)

            Text(String(localized: "完全磁盘访问只扩大可读范围，不会改变清理时的安全规则。"))
                .font(DesignTokens.TypeSize.bodyFont)
                .foregroundStyle(detailColor)
                .fixedSize(horizontal: false, vertical: true)

            if isCompact {
                Text(String(localized: "在「系统设置 › 隐私与安全性 › 完全磁盘访问权限」中打开「清晏」，然后回来重新扫描。"))
                    .font(DesignTokens.TypeSize.metadataFont)
                    .foregroundStyle(detailColor)
                    .fixedSize(horizontal: false, vertical: true)
            } else {
                VStack(alignment: .leading, spacing: DesignTokens.Spacing.x2) {
                    step("1", text: String(localized: "打开「系统设置 › 隐私与安全性 › 完全磁盘访问权限」。"))
                    step("2", text: String(localized: "打开「清晏」的权限。"))
                    step("3", text: String(localized: "回到这里重新扫描。"))
                }
            }

            Button {
                guard let url = URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_AllFiles")
                else { return }
                NSWorkspace.shared.open(url)
            } label: {
                Label(String(localized: "打开隐私设置"), systemImage: "arrow.up.forward.square")
            }
            .buttonStyle(QuietButtonStyle(isLink: true))
        }
    }

    private func step(_ number: String, text: String) -> some View {
        HStack(alignment: .top, spacing: DesignTokens.Spacing.x2) {
            Text(number)
                .font(DesignTokens.TypeSize.metadataFont.monospacedDigit())
                .foregroundStyle(DesignTokens.Colors.textSecondary)
                .frame(width: 16, alignment: .leading)
            Text(text)
                .font(DesignTokens.TypeSize.bodyFont)
                .foregroundStyle(detailColor)
                .fixedSize(horizontal: false, vertical: true)
        }
    }
}
