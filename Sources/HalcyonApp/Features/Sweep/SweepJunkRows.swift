import AppKit
import HalcyonPlatform
import HalcyonUI
import SwiftUI

struct SweepJunkCategoryRow: View {
    let category: SweepJunkCategory
    @ObservedObject var junk: SweepJunkModel
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var isHovered = false

    private var isExpanded: Bool {
        junk.expandedCategories.contains(category)
    }

    var body: some View {
        let plan = junk.plan
        let groups = plan?.groups(in: category) ?? []
        let items = plan?.items(in: category) ?? []
        let mark = plan?.mark(for: category) ?? .none
        let totals = plan?.totals(for: category)
        let summary = groups.count == 1
            ? (groups.first?.explanation ?? "")
            : String(localized: "\(items.count) 项")

        VStack(alignment: .leading, spacing: 0) {
            HStack(alignment: .center, spacing: DesignTokens.Spacing.x1) {
                SweepJunkCheckbox(
                    mark: mark,
                    label: String(localized: "\(category.title) 全部选择"),
                    isDisabled: junk.isBusy || !items.contains(where: \.isSelectable)
                ) { selected in
                    junk.setSelected(selected, category: category)
                }

                Button(action: toggleExpanded) {
                    HStack(alignment: .center, spacing: DesignTokens.Spacing.x2) {
                        Image(systemName: category.symbolName)
                            .font(.system(size: 16, weight: .medium))
                            .foregroundStyle(DesignTokens.Colors.textSecondary)
                            .frame(width: 20, height: 20)
                            .accessibilityHidden(true)

                        VStack(alignment: .leading, spacing: DesignTokens.Spacing.x1) {
                            Text(category.title)
                                .font(DesignTokens.TypeSize.cardTitleFont)
                                .foregroundStyle(DesignTokens.Colors.textPrimary)
                                .fixedSize(horizontal: false, vertical: true)
                            Text(summary)
                                .font(DesignTokens.TypeSize.metadataFont)
                                .foregroundStyle(DesignTokens.Colors.textSecondary)
                                .lineLimit(2)
                                .fixedSize(horizontal: false, vertical: true)
                        }
                        .frame(maxWidth: .infinity, alignment: .leading)

                        if let totals {
                            Text(SweepJunkFormat.bytes(totals.allocated, lowerBound: totals.isLowerBound))
                                .font(SweepRowMetrics.sizeFont)
                                .foregroundStyle(DesignTokens.Colors.textPrimary)
                                .fixedSize(horizontal: true, vertical: false)
                                .frame(minWidth: SweepRowMetrics.sizeColumnWidth, alignment: .trailing)
                                .accessibilityLabel(String(localized: "类别占用大小"))
                                .accessibilityValue(
                                    SweepJunkFormat.bytes(totals.allocated, lowerBound: totals.isLowerBound))
                        }

                        Image(systemName: isExpanded ? "chevron.down" : "chevron.right")
                            .font(DesignTokens.TypeSize.metadataFont)
                            .foregroundStyle(DesignTokens.Colors.textTertiary)
                            .frame(width: SweepRowMetrics.chevronWidth)
                            .accessibilityHidden(true)
                    }
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel(category.title)
                .accessibilityValue(
                    isExpanded ? String(localized: "已展开") : String(localized: "已收起"))
                .accessibilityHint(String(localized: "展开查看分组和项目"))
            }

            if isExpanded, let plan {
                LazyVStack(alignment: .leading, spacing: DesignTokens.Spacing.x3) {
                    ForEach(groups, id: \.self) { group in
                        SweepJunkGroupSection(
                            group: group,
                            items: plan.items(in: group),
                            hasSingleGroup: groups.count == 1,
                            junk: junk)
                    }
                }
                .padding(.leading, DesignTokens.Spacing.x4)
                .padding(.top, DesignTokens.Spacing.x2)
                .transition(.opacity)
            }
        }
        .padding(.vertical, DesignTokens.Spacing.x3)
        .padding(.horizontal, DesignTokens.Spacing.x2)
        .background {
            RoundedRectangle(cornerRadius: DesignTokens.Corner.control)
                .fill(isHovered ? DesignTokens.Colors.hoverFill : Color.clear)
        }
        .onHover { isHovered = $0 }
        .animation(
            DesignTokens.Motion.animation(
                for: isHovered ? .hoverIn : .hoverOut, reduceMotion: reduceMotion),
            value: isHovered)
        .animation(
            DesignTokens.Motion.animation(for: .standard, reduceMotion: reduceMotion),
            value: isExpanded)
    }

    private func toggleExpanded() {
        withAnimation(DesignTokens.Motion.animation(for: .standard, reduceMotion: reduceMotion)) {
            var expanded = junk.expandedCategories
            if expanded.contains(category) {
                expanded.remove(category)
            } else {
                expanded.insert(category)
            }
            junk.expandedCategories = expanded
        }
    }
}

private struct SweepJunkGroupSection: View {
    let group: SweepJunkGroup
    let hasSingleGroup: Bool
    @ObservedObject var junk: SweepJunkModel
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var sortedItems: [SweepJunkItem]
    @State private var highestRisk: SweepJunkRisk?
    @State private var showsAllItems = false

    private var mark: SweepJunkPlan.Mark {
        junk.plan?.mark(for: group) ?? .none
    }

    private var hasSelectableItems: Bool {
        sortedItems.contains(where: \.isSelectable)
    }

    init(group: SweepJunkGroup, items: [SweepJunkItem], hasSingleGroup: Bool, junk: SweepJunkModel) {
        self.group = group
        self.hasSingleGroup = hasSingleGroup
        self.junk = junk
        _sortedItems = State(initialValue: Self.itemsSortedBySize(items))
        _highestRisk = State(initialValue: items.map(\.risk).max())
    }

    var body: some View {
        VStack(alignment: .leading, spacing: DesignTokens.Spacing.x2) {
            VStack(alignment: .leading, spacing: DesignTokens.Spacing.x1) {
                HStack(alignment: .center, spacing: DesignTokens.Spacing.x2) {
                    Text(group.title)
                        .font(DesignTokens.TypeSize.cardTitleFont)
                        .foregroundStyle(DesignTokens.Colors.textPrimary)
                        .fixedSize(horizontal: false, vertical: true)

                    if let highestRisk {
                        Text(highestRisk.label)
                            .font(DesignTokens.TypeSize.metadataFont)
                            .foregroundStyle(highestRisk.tint)
                            .padding(.horizontal, DesignTokens.Spacing.x2)
                            .padding(.vertical, DesignTokens.Spacing.x1)
                            .background(highestRisk.tint.opacity(0.12), in: Capsule())
                    }

                    Spacer(minLength: DesignTokens.Spacing.x1)

                    if !hasSingleGroup {
                        SweepJunkCheckbox(
                            mark: mark,
                            label: String(localized: "\(group.title) 全部选择"),
                            isDisabled: junk.isBusy || !hasSelectableItems
                        ) { selected in
                            junk.setSelected(selected, group: group)
                        }
                    }
                }

                Text(group.locationText)
                    .font(DesignTokens.TypeSize.metadataFont)
                    .foregroundStyle(DesignTokens.Colors.textTertiary)
                    .lineLimit(1)
                    .truncationMode(.middle)

                Text(group.explanation)
                    .font(DesignTokens.TypeSize.bodyFont)
                    .foregroundStyle(DesignTokens.Colors.textSecondary)
                    .fixedSize(horizontal: false, vertical: true)
            }

            LazyVStack(alignment: .leading, spacing: DesignTokens.Spacing.x1) {
                ForEach(sortedItems.prefix(showsAllItems ? sortedItems.count : Self.collapsedItemLimit)) { item in
                    SweepJunkItemRow(item: item, isSelected: junk.plan?.isSelected(item.url) ?? false) { selected in
                        junk.setSelected(selected, url: item.url)
                    }
                }
            }

            if sortedItems.count > Self.collapsedItemLimit {
                Button {
                    withAnimation(DesignTokens.Motion.animation(for: .standard, reduceMotion: reduceMotion)) {
                        showsAllItems.toggle()
                    }
                } label: {
                    Text(
                        showsAllItems
                            ? String(localized: "收起")
                            : String(localized: "显示全部 \(sortedItems.count) 项"))
                        .font(DesignTokens.TypeSize.metadataFont)
                        .foregroundStyle(DesignTokens.Colors.accentText)
                }
                .buttonStyle(.plain)
                .padding(.leading, 28)
                .accessibilityHint(String(localized: "展开或收起此分组的项目"))
            }
        }
        .onChange(of: itemsForGroup) { items in
            sortedItems = Self.itemsSortedBySize(items)
            highestRisk = items.map(\.risk).max()
        }
    }

    private var itemsForGroup: [SweepJunkItem] {
        junk.plan?.items(in: group) ?? []
    }

    private static let collapsedItemLimit = 8

    private static func itemsSortedBySize(_ items: [SweepJunkItem]) -> [SweepJunkItem] {
        items.sorted { lhs, rhs in
            switch (lhs.usage?.allocated, rhs.usage?.allocated) {
            case let (left?, right?) where left != right:
                return left > right
            case (_?, nil):
                return true
            case (nil, _?):
                return false
            default:
                return lhs.name.localizedStandardCompare(rhs.name) == .orderedAscending
            }
        }
    }
}

struct SweepJunkItemRow: View {
    let item: SweepJunkItem
    let isSelected: Bool
    let onToggle: (Bool) -> Void
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var isHovered = false
    @State private var icon: NSImage?
    @State private var metadataText: String

    private var iconURL: URL {
        item.owner?.applicationURL ?? item.url
    }

    private var isTrashItem: Bool {
        item.group == .trash
    }

    private var revealLabel: String {
        isTrashItem ? String(localized: "打开废纸篓") : String(localized: "在访达中显示")
    }

    private var showsRevealButton: Bool {
        isTrashItem || item.disposition == .revealOnly || isHovered
    }

    init(item: SweepJunkItem, isSelected: Bool, onToggle: @escaping (Bool) -> Void) {
        self.item = item
        self.isSelected = isSelected
        self.onToggle = onToggle
        _metadataText = State(initialValue: Self.makeMetadata(for: item))
    }

    var body: some View {
        HStack(alignment: .center, spacing: DesignTokens.Spacing.x2) {
            SweepJunkCheckbox(
                mark: isSelected ? .all : .none,
                label: String(localized: "\(item.displayName) 清理选择"),
                isDisabled: !item.isSelectable,
                action: onToggle)

            itemIcon

            VStack(alignment: .leading, spacing: DesignTokens.Spacing.x1) {
                Text(item.displayName)
                    .font(DesignTokens.TypeSize.bodyFont)
                    .foregroundStyle(DesignTokens.Colors.textPrimary)
                    .lineLimit(1)
                    .truncationMode(.middle)

                Text(metadataText)
                    .font(DesignTokens.TypeSize.metadataFont)
                    .foregroundStyle(DesignTokens.Colors.textSecondary)
                    .lineLimit(1)
                    .truncationMode(.middle)
                    .textSelection(.enabled)

                if let availabilityMessage = item.availabilityMessage {
                    Text(availabilityMessage)
                        .font(DesignTokens.TypeSize.metadataFont)
                        .foregroundStyle(DesignTokens.Colors.statusAttention)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)

            Text(SweepJunkFormat.bytes(item.usage?.allocated))
                .font(SweepRowMetrics.sizeFont)
                .foregroundStyle(
                    item.usage == nil ? DesignTokens.Colors.textTertiary : DesignTokens.Colors.textSecondary)
                .fixedSize(horizontal: true, vertical: false)
                .frame(minWidth: SweepRowMetrics.sizeColumnWidth, alignment: .trailing)
                .accessibilityLabel(String(localized: "项目大小"))
                .accessibilityValue(SweepJunkFormat.bytes(item.usage?.allocated))

            Button(action: revealItem) {
                Label(revealLabel, systemImage: isTrashItem ? "trash" : "folder")
                    .font(DesignTokens.TypeSize.metadataFont)
                    .foregroundStyle(DesignTokens.Colors.textSecondary)
                    .lineLimit(1)
                    .fixedSize()
                    .frame(maxWidth: .infinity, alignment: .trailing)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .frame(width: 100, alignment: .trailing)
            .opacity(showsRevealButton ? 1 : 0)
            .allowsHitTesting(showsRevealButton)
            .accessibilityHidden(!showsRevealButton)
            .accessibilityLabel(revealLabel)
            .help(revealLabel)
        }
        .padding(.vertical, DesignTokens.Spacing.x1)
        .onHover { isHovered = $0 }
        .onAppear(perform: loadIcon)
        .onChange(of: iconURL) { _ in loadIcon() }
        .onChange(of: item) { updatedItem in
            metadataText = Self.makeMetadata(for: updatedItem)
        }
        .animation(
            DesignTokens.Motion.animation(
                for: isHovered ? .hoverIn : .hoverOut, reduceMotion: reduceMotion),
            value: isHovered)
    }

    @ViewBuilder
    private var itemIcon: some View {
        Group {
            if let icon {
                Image(nsImage: icon)
                    .resizable()
                    .aspectRatio(contentMode: .fit)
            } else {
                Image(systemName: "doc")
                    .font(.system(size: 14, weight: .medium))
                    .foregroundStyle(DesignTokens.Colors.textTertiary)
            }
        }
        .frame(width: 18, height: 18)
        .accessibilityHidden(true)
    }

    private func loadIcon() {
        icon = SweepJunkFileIconCache.icon(for: iconURL)
    }

    private func revealItem() {
        if isTrashItem {
            let trashURL = FileManager.default.homeDirectoryForCurrentUser
                .appendingPathComponent(".Trash", isDirectory: true)
            NSWorkspace.shared.open(trashURL)
        } else {
            NSWorkspace.shared.activateFileViewerSelecting([item.url])
        }
    }

    private static func makeMetadata(for item: SweepJunkItem) -> String {
        var parts = [SweepFormat.displayPath(item.url)]
        if let detail = item.detail, !detail.isEmpty {
            parts.append(detail)
        }
        if let modified = SweepJunkFormat.relativeDate(item.modified) {
            parts.append(modified)
        }
        return parts.joined(separator: " · ")
    }
}

private struct SweepJunkCheckbox: View {
    let mark: SweepJunkPlan.Mark
    let label: String
    let isDisabled: Bool
    let action: (Bool) -> Void
    @Environment(\.colorSchemeContrast) private var contrast
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    private var stateLabel: String {
        switch mark {
        case .none: String(localized: "未选中")
        case .some: String(localized: "部分选中")
        case .all: String(localized: "已选中")
        }
    }

    private var fill: Color {
        switch mark {
        case .none: Color.clear
        case .some: DesignTokens.Colors.accentSurface
        case .all: DesignTokens.Colors.accentFill
        }
    }

    private var foreground: Color {
        switch mark {
        case .none: DesignTokens.Colors.textTertiary
        case .some: DesignTokens.Colors.accentText
        case .all: DesignTokens.Colors.primaryButtonForeground
        }
    }

    var body: some View {
        Button {
            action(mark != .all)
        } label: {
            ZStack {
                Circle()
                    .fill(fill)
                    .overlay {
                        Circle().strokeBorder(
                            mark == .none ? DesignTokens.Colors.textTertiary : Color.clear,
                            lineWidth: contrast == .increased ? 2 : 1)
                    }
                if mark != .none {
                    Image(systemName: mark == .some ? "minus" : "checkmark")
                        .font(.system(size: 10, weight: .bold))
                        .foregroundStyle(foreground)
                        .accessibilityHidden(true)
                }
            }
            .frame(width: 18, height: 18)
            .frame(width: 28, height: 28)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .disabled(isDisabled)
        .accessibilityLabel(label)
        .accessibilityValue(stateLabel)
        .animation(
            DesignTokens.Motion.animation(for: .standard, reduceMotion: reduceMotion),
            value: mark)
    }
}

@MainActor
private enum SweepJunkFileIconCache {
    private static let icons = NSCache<NSString, NSImage>()

    static func icon(for url: URL) -> NSImage {
        let path = url.standardizedFileURL.path
        let key = path as NSString
        if let cached = icons.object(forKey: key) {
            return cached
        }
        let icon = NSWorkspace.shared.icon(forFile: path)
        icons.setObject(icon, forKey: key)
        return icon
    }
}
