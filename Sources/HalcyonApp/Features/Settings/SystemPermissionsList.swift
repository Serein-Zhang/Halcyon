import AppKit
import HalcyonUI
import SwiftUI

/// Every optional permission with what it is for, what is missing without it and its current
/// state. Shared by the onboarding step and Settings › Permissions.
///
/// States are read only while this list is on screen — when it appears and whenever Halcyon comes
/// back to the front — with calls that never prompt. System Settings opens only from a button.
struct SystemPermissionsList: View {
    @Environment(\.systemPermissionReader) private var reader
    @StateObject private var states = SystemPermissionStates()

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            ForEach(Array(SystemPermission.allCases.enumerated()), id: \.element) { index, permission in
                if index > 0 { SettingsDivider(inset: SystemPermissionRow.textInset) }
                SystemPermissionRow(permission: permission, status: states.status(of: permission)) {
                    permission.openSettings(reader: reader)
                }
            }
        }
        .onAppear { states.refresh(using: reader) }
        .onReceive(
            NotificationCenter.default.publisher(for: NSApplication.didBecomeActiveNotification)
        ) { _ in states.refresh(using: reader) }
    }
}

private struct SystemPermissionRow: View {
    static let textInset: CGFloat = 28

    let permission: SystemPermission
    let status: SystemPermissionStatus
    let open: () -> Void

    var body: some View {
        HStack(alignment: .center, spacing: 16) {
            HStack(alignment: .firstTextBaseline, spacing: 12) {
                Image(systemName: permission.symbol)
                    .font(.system(size: 13, weight: .medium))
                    .foregroundStyle(DesignTokens.Colors.textSecondary)
                    .frame(width: 16)
                    .accessibilityHidden(true)
                VStack(alignment: .leading, spacing: 4) {
                    HStack(spacing: DesignTokens.Spacing.x2) {
                        Text(permission.title)
                            .font(DesignTokens.TypeSize.bodyFont.weight(.medium))
                            .foregroundStyle(DesignTokens.Colors.textPrimary)
                            .accessibilityAddTraits(.isHeader)
                        StatusCapsule(title: status.title, color: status.color)
                    }
                    Text(permission.purpose)
                        .font(DesignTokens.TypeSize.metadataFont)
                        .foregroundStyle(DesignTokens.Colors.textSecondary)
                    Text(permission.withoutIt)
                        .font(DesignTokens.TypeSize.metadataFont)
                        .foregroundStyle(DesignTokens.Colors.textSecondary)
                    if let caption = permission.caption {
                        DisclosureGroup {
                            Text(caption)
                                .font(DesignTokens.TypeSize.metadataFont)
                                .foregroundStyle(DesignTokens.Colors.textSecondary)
                                .fixedSize(horizontal: false, vertical: true)
                        } label: {
                            Text(String(localized: "更多说明"))
                                .font(DesignTokens.TypeSize.metadataFont)
                                .foregroundStyle(DesignTokens.Colors.textSecondary)
                        }
                        .tint(DesignTokens.Colors.accentFill)
                    }
                }
                .fixedSize(horizontal: false, vertical: true)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            Button(String(localized: "打开系统设置"), action: open)
                .buttonStyle(SoftButtonStyle())
                .controlSize(.small)
                .fixedSize()
                .accessibilityLabel(
                    Text(String(localized: "打开系统设置：\(permission.title)")))
                .accessibilityHint(
                    status == .granted
                        ? String(localized: "打开系统设置，不会自动请求权限。")
                        : String(localized: "打开系统设置，并在访达中选中清晏，不会自动请求权限。"))
        }
        .padding(.vertical, 12)
        .accessibilityElement(children: .contain)
    }
}
