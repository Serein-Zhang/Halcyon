import HalcyonUI
import SwiftUI

/// Settings › Permissions: the same list as the onboarding step.
struct PermissionsSection: View {
    var body: some View {
        SettingsCard(
            String(localized: "系统权限"), symbol: "lock.shield",
            note: String(localized: "都是可选的。清晏不会自行请求；点「打开系统设置」后，由你在系统设置里决定是否允许。")
        ) {
            VStack(alignment: .leading, spacing: 0) {
                SystemPermissionsList()
                SettingsDivider()
                    .padding(.top, 4)
                DisclosureGroup {
                    Text(
                        String(
                            localized: "如果系统设置的列表里没有清晏，点「+」选择清晏，或把访达中已选中的清晏拖进列表。通知权限只在你打开提醒时请求，见「设置 › 通知」。"
                        )
                    )
                    .font(DesignTokens.TypeSize.metadataFont)
                    .foregroundStyle(DesignTokens.Colors.textSecondary)
                    .lineSpacing(3)
                    .fixedSize(horizontal: false, vertical: true)
                } label: {
                    Text(String(localized: "系统设置帮助"))
                        .font(DesignTokens.TypeSize.metadataFont)
                        .foregroundStyle(DesignTokens.Colors.textSecondary)
                }
                .tint(DesignTokens.Colors.accentFill)
                .padding(.horizontal, 12)
                .padding(.top, 8)
                .padding(.bottom, 10)
            }
        }
    }
}
