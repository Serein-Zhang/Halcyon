import AppKit
import HalcyonPlatform
import HalcyonUI
import SwiftUI

struct SweepJunkItemList: View {
    @ObservedObject var junk: SweepJunkModel
    let relativeDateLocale: Locale
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var flatItemLimit = 60

    private var browse: SweepJunkBrowse {
        junk.browse
    }

    private var matchingCategories: [SweepJunkBrowse.CategoryEntry] {
        browse.categories.filter { $0.matchCount > 0 }
    }

    private var shouldShowResetFilters: Bool {
        junk.query.isNarrowing || junk.query.category != nil
    }

    var body: some View {
        Group {
            if browse.visibleCount == 0 {
                emptyState
            } else if browse.isGrouped {
                if junk.query.category == nil && !junk.query.isNarrowing {
                    collapsedCategoryList
                } else {
                    groupedSections
                }
            } else {
                flatItems
            }
        }
        .onChange(of: junk.query) { _ in
            flatItemLimit = 60
        }
    }

    private var emptyState: some View {
        VStack(spacing: DesignTokens.Spacing.x3) {
            EmptyStateView(
                symbol: "line.3.horizontal.decrease.circle",
                title: String(localized: "没有符合条件的项目"),
                message: emptyMessage)
            if shouldShowResetFilters {
                Button {
                    junk.resetFilters()
                } label: {
                    Text(String(localized: "清除筛选"))
                }
                .buttonStyle(SoftButtonStyle())
            }
        }
        .padding(.vertical, DesignTokens.Spacing.x3)
    }

    private var emptyMessage: String {
        if !junk.query.searchTerms.isEmpty {
            let searchText = junk.query.searchText.trimmingCharacters(in: .whitespacesAndNewlines)
            return String(localized: "没有找到包含「\(searchText)」的项目")
        }
        if junk.query.category != nil {
            return String(localized: "这个类别里没有符合条件的项目")
        }
        return String(localized: "当前范围里没有项目")
    }

    private var collapsedCategoryList: some View {
        LazyVStack(alignment: .leading, spacing: 0) {
            ForEach(browse.categories) { entry in
                VStack(spacing: 0) {
                    SweepJunkCategoryRow(entry: entry, junk: junk, relativeDateLocale: relativeDateLocale)
                    if entry.id != browse.categories.last?.id {
                        HairlineDivider()
                    }
                }
            }
        }
    }

    private var groupedSections: some View {
        LazyVStack(alignment: .leading, spacing: DesignTokens.Spacing.x3) {
            if junk.query.category == nil {
                ForEach(matchingCategories) { entry in
                    VStack(alignment: .leading, spacing: DesignTokens.Spacing.x2) {
                        categoryHeading(entry)
                        sectionList(for: browse.sections(in: entry.category))
                    }
                }
            } else {
                sectionList(for: browse.sections)
            }
        }
    }

    private var flatItems: some View {
        VStack(alignment: .leading, spacing: DesignTokens.Spacing.x2) {
            if let section = browse.sections.first {
                LazyVStack(alignment: .leading, spacing: DesignTokens.Spacing.x1) {
                    ForEach(section.items.prefix(flatItemLimit)) { item in
                        SweepJunkItemRow(
                            item: item,
                            isSelected: junk.plan?.isSelected(item.url) ?? false,
                            relativeDateLocale: relativeDateLocale,
                            showsContext: true
                        ) { selected in
                            junk.setSelected(selected, url: item.url)
                        }
                    }
                }

                if section.items.count > flatItemLimit {
                    Button {
                        withAnimation(
                            DesignTokens.Motion.animation(for: .standard, reduceMotion: reduceMotion))
                        {
                            flatItemLimit = min(flatItemLimit + 60, section.items.count)
                        }
                    } label: {
                        Text(String(localized: "再显示 60 项（共 \(section.items.count) 项）"))
                    }
                    .buttonStyle(SoftButtonStyle())
                    .accessibilityLabel(String(localized: "再显示 60 项"))
                    .accessibilityValue(String(localized: "共 \(section.items.count) 项"))
                }
            }
        }
    }

    @ViewBuilder
    private func sectionList(for sections: [SweepJunkBrowse.Section]) -> some View {
        LazyVStack(alignment: .leading, spacing: DesignTokens.Spacing.x3) {
            ForEach(sections) { section in
                SweepJunkGroupSection(
                    section: section, hasSingleGroup: false, junk: junk, relativeDateLocale: relativeDateLocale)
            }
        }
    }

    private func categoryHeading(_ entry: SweepJunkBrowse.CategoryEntry) -> some View {
        HStack(alignment: .center, spacing: DesignTokens.Spacing.x2) {
            Image(systemName: entry.category.symbolName)
                .font(.system(size: 13, weight: .medium))
                .foregroundStyle(DesignTokens.Colors.textSecondary)
                .accessibilityHidden(true)
            Text(entry.category.title)
                .font(DesignTokens.TypeSize.metadataFont.weight(.semibold))
                .foregroundStyle(DesignTokens.Colors.textPrimary)
            Text(String(localized: "匹配 \(entry.matchCount) 项"))
                .font(DesignTokens.TypeSize.metadataFont)
                .foregroundStyle(DesignTokens.Colors.textSecondary)
                .monospacedDigit()
        }
        .padding(.horizontal, DesignTokens.Spacing.x2)
        .padding(.top, DesignTokens.Spacing.x2)
    }
}

private struct SweepJunkCategoryRow: View {
    let entry: SweepJunkBrowse.CategoryEntry
    @ObservedObject var junk: SweepJunkModel
    let relativeDateLocale: Locale
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var isHovered = false

    private var category: SweepJunkCategory {
        entry.category
    }

    private var isExpanded: Bool {
        junk.expandedCategories.contains(category)
    }

    private var items: [SweepJunkItem] {
        junk.browse.visibleItems(in: category)
    }

    private var sections: [SweepJunkBrowse.Section] {
        junk.browse.sections(in: category)
    }

    private var mark: SweepJunkPlan.Mark {
        junk.mark(for: items)
    }

    private var summary: String {
        if sections.count == 1, let group = sections.first?.group {
            return group.explanation
        }
        return String(localized: "\(entry.matchCount) 项")
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack(alignment: .center, spacing: DesignTokens.Spacing.x1) {
                SweepJunkCheckbox(
                    mark: mark,
                    label: String(localized: "\(category.title) 全部选择"),
                    isDisabled: junk.isBusy
                        || (junk.bulkSelectableCount(in: items) == 0 && mark == .none)
                ) { selected in
                    junk.setSelected(selected, items: items)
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

                        Text(SweepJunkFormat.totals(entry.totals))
                            .font(SweepRowMetrics.sizeFont)
                            .foregroundStyle(DesignTokens.Colors.textPrimary)
                            .fixedSize(horizontal: true, vertical: false)
                            .frame(minWidth: SweepRowMetrics.sizeColumnWidth, alignment: .trailing)
                            .accessibilityLabel(String(localized: "类别占用大小"))
                            .accessibilityValue(SweepJunkFormat.totals(entry.totals))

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

            if isExpanded {
                LazyVStack(alignment: .leading, spacing: DesignTokens.Spacing.x3) {
                    ForEach(sections) { section in
                        SweepJunkGroupSection(
                            section: section,
                            hasSingleGroup: sections.count == 1,
                            junk: junk,
                            relativeDateLocale: relativeDateLocale)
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
    let section: SweepJunkBrowse.Section
    let hasSingleGroup: Bool
    @ObservedObject var junk: SweepJunkModel
    let relativeDateLocale: Locale
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var showsAllItems = false

    private var mark: SweepJunkPlan.Mark {
        junk.mark(for: section.items)
    }

    var body: some View {
        if let group = section.group {
            VStack(alignment: .leading, spacing: DesignTokens.Spacing.x2) {
                VStack(alignment: .leading, spacing: DesignTokens.Spacing.x1) {
                    HStack(alignment: .center, spacing: DesignTokens.Spacing.x2) {
                        Text(group.title)
                            .font(DesignTokens.TypeSize.cardTitleFont)
                            .foregroundStyle(DesignTokens.Colors.textPrimary)
                            .fixedSize(horizontal: false, vertical: true)

                        if let highestRisk = section.highestRisk {
                            riskBadge(highestRisk)
                        }

                        Spacer(minLength: DesignTokens.Spacing.x1)

                        if !hasSingleGroup {
                            SweepJunkCheckbox(
                                mark: mark,
                                label: String(localized: "\(group.title) 全部选择"),
                                isDisabled: junk.isBusy
                                    || (junk.bulkSelectableCount(in: section.items) == 0 && mark == .none)
                            ) { selected in
                                junk.setSelected(selected, items: section.items)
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
                    ForEach(section.items.prefix(showsAllItems ? section.items.count : Self.collapsedItemLimit)) { item in
                        SweepJunkItemRow(
                            item: item,
                            isSelected: junk.plan?.isSelected(item.url) ?? false,
                            relativeDateLocale: relativeDateLocale
                        ) { selected in
                            junk.setSelected(selected, url: item.url)
                        }
                    }
                }

                if section.items.count > Self.collapsedItemLimit {
                    Button {
                        withAnimation(
                            DesignTokens.Motion.animation(for: .standard, reduceMotion: reduceMotion))
                        {
                            showsAllItems.toggle()
                        }
                    } label: {
                        Text(
                            showsAllItems
                                ? String(localized: "收起")
                                : String(localized: "显示全部 \(section.items.count) 项"))
                            .font(DesignTokens.TypeSize.metadataFont)
                            .foregroundStyle(DesignTokens.Colors.accentText)
                    }
                    .buttonStyle(.plain)
                    .padding(.leading, 28)
                    .accessibilityHint(String(localized: "展开或收起此分组的项目"))
                }
            }
        }
    }

    @ViewBuilder
    private func riskBadge(_ risk: SweepJunkRisk) -> some View {
        let shape = Capsule()
        Text(risk.shortLabel)
            .font(DesignTokens.TypeSize.metadataFont)
            .foregroundStyle(risk.tint)
            .padding(.horizontal, DesignTokens.Spacing.x2)
            .padding(.vertical, DesignTokens.Spacing.x1)
            .background {
                shape
                    .fill(reduceTransparency ? DesignTokens.Colors.surfaceRaised : risk.tint.opacity(0.12))
                    .overlay {
                        if reduceTransparency || contrast == .increased {
                            shape.strokeBorder(risk.tint, lineWidth: 1)
                        }
                    }
            }
    }

    @Environment(\.accessibilityReduceTransparency) private var reduceTransparency
    @Environment(\.colorSchemeContrast) private var contrast

    private static let collapsedItemLimit = 8
}

struct SweepJunkItemRow: View {
    let item: SweepJunkItem
    let isSelected: Bool
    let relativeDateLocale: Locale
    let showsContext: Bool
    let onToggle: (Bool) -> Void
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.accessibilityReduceTransparency) private var reduceTransparency
    @Environment(\.colorSchemeContrast) private var contrast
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

    init(
        item: SweepJunkItem,
        isSelected: Bool,
        relativeDateLocale: Locale,
        showsContext: Bool = false,
        onToggle: @escaping (Bool) -> Void
    ) {
        self.item = item
        self.isSelected = isSelected
        self.relativeDateLocale = relativeDateLocale
        self.showsContext = showsContext
        self.onToggle = onToggle
        _metadataText = State(initialValue: SweepJunkFormat.itemMetadata(for: item, locale: relativeDateLocale))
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
                HStack(alignment: .center, spacing: DesignTokens.Spacing.x2) {
                    Text(item.displayName)
                        .font(DesignTokens.TypeSize.bodyFont)
                        .foregroundStyle(DesignTokens.Colors.textPrimary)
                        .lineLimit(1)
                        .truncationMode(.middle)

                    if item.risk != .safe {
                        itemRiskBadge
                    }
                }

                Text(
                    showsContext
                        ? String(localized: "\(item.group.title) · \(metadataText)")
                        : metadataText)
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

            Text(SweepJunkFormat.bytes(
                item.usage?.allocated, lowerBound: item.availability == .incomplete))
                .font(SweepRowMetrics.sizeFont)
                .foregroundStyle(
                    item.usage == nil ? DesignTokens.Colors.textTertiary : DesignTokens.Colors.textSecondary)
                .fixedSize(horizontal: true, vertical: false)
                .frame(minWidth: SweepRowMetrics.sizeColumnWidth, alignment: .trailing)
                .accessibilityLabel(String(localized: "项目大小"))
                .accessibilityValue(SweepJunkFormat.bytes(
                    item.usage?.allocated, lowerBound: item.availability == .incomplete))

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
        .padding(.horizontal, DesignTokens.Spacing.x2)
        .background {
            let shape = RoundedRectangle(cornerRadius: DesignTokens.Corner.control)
            shape
                .fill(
                    isSelected
                        ? (reduceTransparency ? DesignTokens.Colors.surfaceRaised : DesignTokens.Colors.accentSurface)
                        : (isHovered ? DesignTokens.Colors.hoverFill : Color.clear)
                )
                .overlay {
                    if isSelected && (reduceTransparency || contrast == .increased) {
                        shape.strokeBorder(DesignTokens.Colors.accentText, lineWidth: contrast == .increased ? 1.5 : 1)
                    }
                }
        }
        .onHover { isHovered = $0 }
        .onAppear(perform: loadIcon)
        .onChange(of: iconURL) { _ in loadIcon() }
        .onChange(of: item) { updatedItem in
            metadataText = SweepJunkFormat.itemMetadata(for: updatedItem, locale: relativeDateLocale)
        }
        .onChange(of: relativeDateLocale) { locale in
            metadataText = SweepJunkFormat.itemMetadata(for: item, locale: locale)
        }
        .animation(
            DesignTokens.Motion.animation(
                for: isHovered ? .hoverIn : .hoverOut, reduceMotion: reduceMotion),
            value: isHovered)
    }

    @ViewBuilder
    private var itemRiskBadge: some View {
        let shape = Capsule()
        Text(item.risk.shortLabel)
            .font(DesignTokens.TypeSize.metadataFont)
            .foregroundStyle(item.risk.tint)
            .padding(.horizontal, DesignTokens.Spacing.x2)
            .padding(.vertical, DesignTokens.Spacing.x1)
            .background {
                shape
                    .fill(reduceTransparency ? DesignTokens.Colors.surfaceRaised : item.risk.tint.opacity(0.12))
                    .overlay {
                        if reduceTransparency || contrast == .increased {
                            shape.strokeBorder(item.risk.tint, lineWidth: 1)
                        }
                    }
            }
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

}

struct SweepJunkCheckbox: View {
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
