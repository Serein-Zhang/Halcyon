import HalcyonUI
import SwiftUI

struct SweepResultFreshness: View {
    let scannedAt: Date
    let isFromIndex: Bool

    @Environment(\.colorSchemeContrast) private var contrast

    var body: some View {
        HStack(spacing: DesignTokens.Spacing.x2) {
            Text(scanTime)
                .font(DesignTokens.TypeSize.metadataFont.monospacedDigit())
                .foregroundStyle(contrast == .increased
                    ? DesignTokens.Colors.textSecondary : DesignTokens.Colors.textTertiary)
            if isFromIndex {
                StatusCapsule(title: String(localized: "上次结果"), color: DesignTokens.Colors.textSecondary)
            }
        }
        .fixedSize(horizontal: false, vertical: true)
    }

    private var scanTime: String {
        let value = scannedAt.formatted(
            date: Calendar.current.isDateInToday(scannedAt) ? .omitted : .abbreviated,
            time: .shortened)
        return String(localized: "扫描于 \(value)")
    }
}
