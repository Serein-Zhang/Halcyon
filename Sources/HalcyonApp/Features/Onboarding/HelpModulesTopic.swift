import HalcyonCore
import HalcyonUI
import SwiftUI

/// Settings actions offered only when the user can finish the task there.
enum HelpSettingsLink {
    case modules
    case hotkeys

    @MainActor
    static func forModule(_ page: SidebarPage, model: AppModel) -> Self? {
        model.isVisible(page) ? nil : .modules
    }

    static func forShortcut(_ row: HelpShortcut, hotkeys: HotkeysConfiguration?) -> Self? {
        guard let action = row.hotkey, let hotkeys, hotkeys[action] == nil else { return nil }
        return .hotkeys
    }

    @MainActor
    func open(in model: AppModel) {
        switch self {
        case .modules: model.openSettings(.modules)
        case .hotkeys: model.openSettings(.hotkeys)
        }
    }
}

/// Module destinations in a single-column list, with settings links for disabled modules.
struct HelpModuleList: View {
    let guides: [HelpModuleGuide]

    var body: some View {
        VStack(spacing: 0) {
            ForEach(guides) { guide in
                HelpModuleRow(guide: guide)
                if guide.id != guides.last?.id {
                    HairlineDivider()
                }
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}

private struct HelpModuleRow: View {
    let guide: HelpModuleGuide

    @EnvironmentObject private var model: AppModel

    var body: some View {
        let page = guide.page
        if let settingsLink = HelpSettingsLink.forModule(page, model: model) {
            closedRow(page: page, settingsLink: settingsLink)
        } else {
            openRow(page: page)
        }
    }

    private func openRow(page: SidebarPage) -> some View {
        Button {
            model.selection = page
        } label: {
            HStack(alignment: .top, spacing: DesignTokens.Spacing.x3) {
                moduleIcon(page, color: DesignTokens.Colors.textSecondary)
                VStack(alignment: .leading, spacing: DesignTokens.Spacing.x1) {
                    Text(page.title)
                        .font(DesignTokens.TypeSize.cardTitleFont)
                        .foregroundStyle(DesignTokens.Colors.textPrimary)
                    Text(guide.summary)
                        .helpProseLabel()
                }
                Spacer(minLength: DesignTokens.Spacing.x2)
                Image(systemName: "arrow.right")
                    .font(.system(size: 11, weight: .semibold))
                    .foregroundStyle(DesignTokens.Colors.textTertiary)
                    .padding(.top, DesignTokens.Spacing.x1)
                    .accessibilityHidden(true)
            }
            .padding(.vertical, DesignTokens.Spacing.x2)
        }
        .buttonStyle(SidebarRowButtonStyle())
        .padding(.horizontal, -DesignTokens.Spacing.x3)
        .accessibilityLabel(Text("打开\(page.title)"))
        .accessibilityHint(Text(guide.summary))
    }

    private func closedRow(page: SidebarPage, settingsLink: HelpSettingsLink) -> some View {
        HStack(alignment: .top, spacing: DesignTokens.Spacing.x3) {
            moduleIcon(page, color: DesignTokens.Colors.textTertiary)
            VStack(alignment: .leading, spacing: DesignTokens.Spacing.x1) {
                HStack(alignment: .firstTextBaseline, spacing: DesignTokens.Spacing.x2) {
                    Text(page.title)
                        .font(DesignTokens.TypeSize.cardTitleFont)
                        .foregroundStyle(DesignTokens.Colors.textSecondary)
                    Spacer(minLength: DesignTokens.Spacing.x2)
                    Text("已关闭")
                        .font(DesignTokens.TypeSize.metadataFont)
                        .foregroundStyle(DesignTokens.Colors.textTertiary)
                }
                Text(guide.summary)
                    .helpProse()
                Button("可在「设置 › 模块」中打开。") {
                    settingsLink.open(in: model)
                }
                .buttonStyle(QuietButtonStyle(isLink: true))
                .font(DesignTokens.TypeSize.metadataFont)
                .multilineTextAlignment(.leading)
                .fixedSize(horizontal: false, vertical: true)
                .accessibilityLabel(Text("打开模块设置：\(page.title)"))
            }
        }
        .padding(.vertical, DesignTokens.Spacing.x2)
        .accessibilityElement(children: .contain)
    }

    private func moduleIcon(_ page: SidebarPage, color: Color) -> some View {
        Image(systemName: page.symbol)
            .font(.system(size: 18, weight: .medium))
            .foregroundStyle(color)
            .frame(width: 24)
            .padding(.top, DesignTokens.Spacing.x1)
            .accessibilityHidden(true)
    }
}
