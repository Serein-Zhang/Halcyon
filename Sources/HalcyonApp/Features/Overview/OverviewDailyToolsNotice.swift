import HalcyonCore
import HalcyonUI
import SwiftUI

/// The anchor keeps the subscription mounted while an absent notice adds no layout item.
struct OverviewDailyToolsNotice<Anchor: View>: View {
    @Environment(\.appActions) private var actions

    let isModuleEnabled: Bool
    var initialStates: [DailyTool: DailyToolState]?
    @ViewBuilder let anchor: () -> Anchor

    var body: some View {
        DailyToolsCompactObserver(
            isModuleEnabled: isModuleEnabled, onlyActive: true, initialStates: initialStates
        ) { entry in
            VStack(alignment: .leading, spacing: DesignTokens.Spacing.cardGap) {
                anchor()
                if let action = entry.status.action, case .stop = action {
                    DesignCard(hoverable: false) {
                        VStack(alignment: .leading, spacing: DesignTokens.Spacing.x2) {
                            HStack(spacing: DesignTokens.Spacing.x3) {
                                DailyToolsCompactReadout(status: entry.status, pending: entry.pending)
                                Spacer(minLength: 0)
                                DailyToolsCompactActionButton(action: action, entry: entry)
                                Button {
                                    actions.showMainWindow(.dailyTools)
                                } label: {
                                    Label("日常工具", systemImage: "arrow.right")
                                        .font(DesignTokens.TypeSize.metadataFont)
                                }
                                .buttonStyle(QuietButtonStyle(isLink: true))
                                .accessibilityLabel("打开日常工具")
                            }
                            if let issue = entry.requestError {
                                Label(String(localized: "操作失败：\(issue)"), systemImage: "exclamationmark.circle")
                                    .font(DesignTokens.TypeSize.metadataFont)
                                    .foregroundStyle(DesignTokens.Colors.statusAttention)
                                    .fixedSize(horizontal: false, vertical: true)
                            }
                        }
                        .controlSize(.small)
                    }
                }
            }
        }
    }
}
