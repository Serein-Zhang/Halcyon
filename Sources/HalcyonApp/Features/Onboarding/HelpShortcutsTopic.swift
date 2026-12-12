import HalcyonCore
import HalcyonUI
import SwiftUI

/// Shortcut groups in adaptive columns. Page shortcuts of modules that are off are already left
/// out; global shortcuts show what the user recorded in Settings.
struct HelpShortcutTable: View {
    let shortcuts: [HelpShortcut]
    var hotkeysStore = HotkeysStore()

    var body: some View {
        let groups = HelpShortcut.Group.allCases.filter { group in
            shortcuts.contains { $0.group == group }
        }
        // Not lazy: the outline scrolls to group headings that may still be below the fold.
        HelpHotkeysReader(store: hotkeysStore) { hotkeys in
            ViewThatFits(in: .horizontal) {
                columns(groups, count: 2, hotkeys: hotkeys)
                columns(groups, count: 1, hotkeys: hotkeys)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        }
    }

    private func columns(
        _ groups: [HelpShortcut.Group], count: Int, hotkeys: HotkeysConfiguration?
    ) -> some View {
        Grid(alignment: .topLeading, horizontalSpacing: 24, verticalSpacing: 24) {
            ForEach(Array(stride(from: 0, to: groups.count, by: count)), id: \.self) { start in
                GridRow(alignment: .top) {
                    ForEach(groups[start..<min(start + count, groups.count)], id: \.self) { group in
                        HelpShortcutGroup(
                            group: group, rows: shortcuts.filter { $0.group == group },
                            hotkeys: hotkeys
                        )
                        .frame(minWidth: 280, maxWidth: .infinity, alignment: .topLeading)
                    }
                }
            }
        }
    }
}

struct HelpHotkeysReader<Content: View>: View {
    var store = HotkeysStore()
    @ViewBuilder let content: (HotkeysConfiguration?) -> Content

    @State private var hotkeys: HotkeysConfiguration?

    init(
        store: HotkeysStore = HotkeysStore(),
        @ViewBuilder content: @escaping (HotkeysConfiguration?) -> Content
    ) {
        self.store = store
        self.content = content
    }

    var body: some View {
        content(hotkeys)
            .onAppear(perform: loadHotkeys)
            .onReceive(NotificationCenter.default.publisher(for: .hotkeysConfigurationDidChange)) { _ in
                loadHotkeys()
            }
    }

    private func loadHotkeys() {
        hotkeys = try? store.load()
    }
}

private struct HelpShortcutGroup: View {
    let group: HelpShortcut.Group
    let rows: [HelpShortcut]
    let hotkeys: HotkeysConfiguration?

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            HelpGroupHeading(group.title)
                .padding(.bottom, DesignTokens.Spacing.x1)
                .id(HelpAnchor.shortcuts(group))
            HelpShortcutRows(rows: rows, hotkeys: hotkeys)
            if let note = group.note {
                Text(note)
                    .font(.system(size: 11))
                    .foregroundStyle(DesignTokens.Colors.textTertiary)
                    .lineSpacing(2)
                    .fixedSize(horizontal: false, vertical: true)
                    .padding(.top, DesignTokens.Spacing.x2)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}

struct HelpShortcutRows: View {
    let rows: [HelpShortcut]
    let hotkeys: HotkeysConfiguration?
    @EnvironmentObject private var model: AppModel

    var body: some View {
        VStack(spacing: 0) {
            ForEach(rows) { row in
                if let settingsLink = HelpSettingsLink.forShortcut(row, hotkeys: hotkeys) {
                    shortcutRow(row) {
                        HStack(spacing: DesignTokens.Spacing.x2) {
                            Text("未设置")
                                .foregroundStyle(DesignTokens.Colors.textTertiary)
                            Button("去设置") { settingsLink.open(in: model) }
                                .buttonStyle(QuietButtonStyle(isLink: true))
                                .accessibilityLabel("打开快捷键设置：\(row.title)")
                        }
                        .font(DesignTokens.TypeSize.metadataFont)
                        .fixedSize()
                    }
                } else {
                    shortcutRow(row) { keys(for: row) }
                        .accessibilityElement(children: .ignore)
                        .accessibilityLabel(Text(row.title))
                        .accessibilityValue(Text(spokenKeys(for: row)))
                }
                if row.id != rows.last?.id {
                    HairlineDivider()
                }
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private func shortcutRow<Trailing: View>(
        _ row: HelpShortcut, @ViewBuilder trailing: () -> Trailing
    ) -> some View {
        HStack(spacing: DesignTokens.Spacing.x3) {
            Text(row.title)
                .font(DesignTokens.TypeSize.bodyFont)
                .foregroundStyle(DesignTokens.Colors.textPrimary)
                .fixedSize(horizontal: false, vertical: true)
            Spacer(minLength: DesignTokens.Spacing.x2)
            trailing()
        }
        .frame(maxWidth: .infinity, minHeight: 34, alignment: .leading)
    }

    @ViewBuilder private func keys(for row: HelpShortcut) -> some View {
        if let action = row.hotkey {
            if let shortcut = hotkeys?[action] {
                HelpKeyCombinations(combinations: [Self.caps(shortcut.displayName)])
            } else {
                Text(verbatim: DisplayFormat.unavailable)
                    .font(DesignTokens.TypeSize.metadataFont)
                    .foregroundStyle(DesignTokens.Colors.textTertiary)
            }
        } else {
            HelpKeyCombinations(combinations: row.combinations)
        }
    }

    private func spokenKeys(for row: HelpShortcut) -> String {
        guard let action = row.hotkey else {
            let names = row.combinations.map(HelpKeys.spoken)
            guard names.count == 2 else { return names.first ?? "" }
            return String(localized: "\(names[0]) 或 \(names[1])")
        }
        guard let hotkeys else { return String(localized: "无法读取") }
        return hotkeys[action]?.accessibilityDescription ?? String(localized: "未设置")
    }

    /// "⌃⌥K" becomes one cap per modifier, then the key, which may be a word such as F12.
    private static func caps(_ display: String) -> [String] {
        let modifiers = display.prefix { "⌃⌥⇧⌘".contains($0) }
        let key = display.dropFirst(modifiers.count)
        return modifiers.map(String.init) + (key.isEmpty ? [] : [String(key)])
    }
}

/// Key caps for each combination, in the order the menus show the modifiers.
private struct HelpKeyCombinations: View {
    let combinations: [[String]]

    var body: some View {
        HStack(spacing: DesignTokens.Spacing.x2) {
            ForEach(Array(combinations.enumerated()), id: \.offset) { index, keys in
                if index > 0 {
                    Text("或")
                        .font(DesignTokens.TypeSize.metadataFont)
                        .foregroundStyle(DesignTokens.Colors.textTertiary)
                }
                HStack(spacing: 3) {
                    ForEach(Array(keys.enumerated()), id: \.offset) { _, key in
                        cap(key)
                    }
                }
            }
        }
        .fixedSize()
    }

    private func cap(_ key: String) -> some View {
        let shape = RoundedRectangle(cornerRadius: DesignTokens.Corner.capsule, style: .continuous)
        return Text(verbatim: key)
            .font(.system(size: 11, weight: .medium))
            .foregroundStyle(DesignTokens.Colors.textSecondary)
            .frame(minWidth: 12)
            .padding(.horizontal, 5)
            .frame(height: 20)
            .background(DesignTokens.Colors.hoverFill, in: shape)
            .overlay { shape.strokeBorder(DesignTokens.Colors.hairline, lineWidth: 1) }
    }
}
