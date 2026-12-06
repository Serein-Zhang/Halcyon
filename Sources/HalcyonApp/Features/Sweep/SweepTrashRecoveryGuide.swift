import AppKit
import HalcyonUI
import SwiftUI

struct SweepTrashRecoveryGuide: View {
    let locations: [URL]

    @Environment(\.colorSchemeContrast) private var contrast

    private var detailColor: Color {
        contrast == .increased ? DesignTokens.Colors.textPrimary : DesignTokens.Colors.textSecondary
    }

    var body: some View {
        if !locations.isEmpty {
            VStack(alignment: .leading, spacing: DesignTokens.Spacing.x2) {
                Text(String(localized: "macOS 阻止清晏直接恢复这些项目。它们仍在废纸篓中。请在访达选中项目，再选择“放回原处”；如果未自动选中，请从程序坞打开废纸篓并按文件名查找。"))
                    .font(DesignTokens.TypeSize.bodyFont)
                    .foregroundStyle(detailColor)
                    .fixedSize(horizontal: false, vertical: true)

                VStack(alignment: .leading, spacing: DesignTokens.Spacing.x1) {
                    Button {
                        NSWorkspace.shared.activateFileViewerSelecting(locations)
                    } label: {
                        Label(String(localized: "在访达中放回"), systemImage: "arrow.uturn.backward")
                    }
                    .buttonStyle(QuietButtonStyle(isLink: true))

                    Button {
                        SystemPermission.fullDiskAccess.openSettings()
                    } label: {
                        Label(String(localized: "打开完全磁盘访问设置"), systemImage: "arrow.up.forward.square")
                    }
                    .buttonStyle(QuietButtonStyle(isLink: true))
                }
            }
        }
    }
}
