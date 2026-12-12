import AppKit
import HalcyonCore
import HalcyonPlatform
import HalcyonUI
import SwiftUI

/// The same compacted level as the map, including the scanner's own aggregate inside the rest row.
struct SweepLevelList: View {
    let level: SweepNode
    let layout: SweepLevelLayout
    @ObservedObject var model: SweepViewModel
    let hues: [SweepNode.ID: Int]
    let largestShare: Double?
    let snapshotKey: SweepMapSnapshot.Key
    @Binding var pointer: SweepMapPointer?
    let revealRestRequest: Int
    let isCompact: Bool
    var isPreview = false
    var allowsNavigation: Bool
    var allowsSelection: Bool
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var expandedRestLevel: SweepNode.ID?
    @Namespace private var listViewport
    @State private var contentFrame = CGRect.zero
    @State private var pageScrollTarget: RowID?
    @State private var pageScrollRequest = 0
    @State private var visibleRowCount = SweepLevelRows.pageSize
    @State private var visibleRestChildCount = SweepLevelRows.pageSize
    @State private var rowCache = SweepLevelRows.Cache()

    private var restExpanded: Bool { expandedRestLevel == level.id }
    private var levelRows: SweepLevelRows {
        rowCache.rows(
            layout: layout, snapshotKey: snapshotKey, revealRestRequest: revealRestRequest,
            restExpanded: restExpanded,
            page: .init(itemLimit: visibleRowCount, restChildLimit: visibleRestChildCount))
    }

    private static let rowsPerPage = 100

    private enum RowID: Hashable {
        case item(SweepNode.ID)
        case folded(SweepNode.ID)
    }

    var body: some View {
        ScrollViewReader { proxy in
            Group {
                if isCompact {
                    compactList
                } else {
                    rows
                }
            }
            .onChange(of: pointer) { target in
                guard let target, target.source == .keyboard else { return }
                if let rest = layout.rest, target.node == rest.id,
                   let child = target.child, rest.children.contains(where: { $0.id == child }) {
                    if restExpanded {
                        scroll(to: .folded(child), proxy: proxy)
                    } else {
                        expandedRestLevel = level.id
                        scroll(to: .item(rest.id), proxy: proxy)
                    }
                } else if isCompact {
                    scroll(to: .item(target.node), proxy: proxy)
                }
            }
            .onChange(of: revealRestRequest) { _ in
                guard let rest = layout.rest else { return }
                expandedRestLevel = level.id
                scroll(to: .item(rest.id), proxy: proxy)
            }
            .onChange(of: snapshotKey) { _ in
                visibleRowCount = Self.rowsPerPage
                visibleRestChildCount = Self.rowsPerPage
            }

            .onChange(of: restExpanded) { expanded in
                guard expanded, let target = pointer, target.source == .keyboard,
                      let rest = layout.rest, target.node == rest.id,
                      let child = target.child, rest.children.contains(where: { $0.id == child })
                else { return }
                scroll(to: .folded(child), proxy: proxy)
            }
        }
    }

    private var compactList: some View {
        GeometryReader { viewport in
            ScrollView(.vertical) {
                rows
                .background {
                    GeometryReader { content in
                        Color.clear.preference(
                            key: SweepLevelContentFrameKey.self,
                            value: content.frame(in: .named(listViewport)))
                    }
                }
            }
            .coordinateSpace(name: listViewport)
            .onPreferenceChange(SweepLevelContentFrameKey.self) { contentFrame = $0 }
            .overlay(alignment: .bottom) {
                if contentFrame.maxY > viewport.size.height + 1 {
                    LinearGradient(
                        colors: [DesignTokens.Colors.surface.opacity(0), DesignTokens.Colors.surface],
                        startPoint: .top, endPoint: .bottom)
                        .frame(height: 16)
                        .allowsHitTesting(false)
                        .accessibilityHidden(true)
                }
            }
        }
    }

    private var rows: some View {
        LazyVStack(alignment: .leading, spacing: DesignTokens.Spacing.x1) {
            rowContents
        }
        .animation(
            isPreview ? nil : SweepMapMotion.geometryAnimation(reduceMotion: reduceMotion),
            value: layout.rowMotionKey.count)
        .animation(
            isPreview ? nil : SweepMapMotion.geometryAnimation(reduceMotion: reduceMotion),
            value: restExpanded)
    }


    @ViewBuilder
    private var rowContents: some View {
        let rows = levelRows

        if rows.itemCount > 0 {
            columnHeader
        }

        if rows.itemCount == 0 {
            Text(String(localized: "当前层没有项目"))
                .font(DesignTokens.TypeSize.bodyFont)
                .foregroundStyle(DesignTokens.Colors.textSecondary)
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(DesignTokens.Spacing.x2)
        }

        ForEach(rows) { entry in
            rowContent(for: entry)
        }
    }

    @ViewBuilder
    private func rowContent(for entry: SweepLevelRows.Element) -> some View {
        switch entry {
        case .item(let node):
            row(node, largestShare: largestShare)
                .transition(rowTransition)
                .id(RowID.item(node.id))
                .background { pageAnchor(for: .item(node.id)) }
        case .folded(let child, let parent, let startsGroup):
            row(child, foldedInto: parent, largestShare: largestShare)
                .transition(rowTransition)
                .padding(.leading, DesignTokens.Spacing.x3)
                .padding(.top, startsGroup ? DesignTokens.Spacing.x1 : 0)
                .id(RowID.folded(child.id))
                .background { pageAnchor(for: .folded(child.id)) }
        case .moreRestChildren:
            moreRestChildrenButton
                .padding(.leading, DesignTokens.Spacing.x3)
                .transition(rowTransition)
        case .moreItems:
            moreItemsButton
                .transition(rowTransition)
        }
    }

    private var moreRestChildrenButton: some View {
        Button {
            visibleRestChildCount = min(
                levelRows.restChildCount, visibleRestChildCount + SweepLevelRows.pageSize)
        } label: {
            Text(String(localized: "显示更多"))
                .foregroundStyle(DesignTokens.Colors.textTertiary)
        }
        .buttonStyle(QuietButtonStyle())
        .controlSize(.small)
        .padding(.top, DesignTokens.Spacing.x1)
    }

    private var moreItemsButton: some View {
        Button {
            visibleRowCount = min(
                levelRows.itemCount, visibleRowCount + SweepLevelRows.pageSize)
        } label: {
            Text(String(localized: "显示更多"))
                .foregroundStyle(DesignTokens.Colors.textTertiary)
        }
        .buttonStyle(QuietButtonStyle())
        .controlSize(.small)
        .padding(.top, DesignTokens.Spacing.x1)
    }

    private var columnHeader: some View {
        HStack(alignment: .center, spacing: DesignTokens.Spacing.x1) {
            Color.clear.frame(width: 18)
            Color.clear.frame(width: 18)
            Text(String(localized: "名称"))
                .frame(maxWidth: .infinity, alignment: .leading)
            Color.clear.frame(
                width: isCompact ? SweepNodeRow.compactSafetyColumnWidth : SweepNodeRow.safetyColumnWidth)
            Text(String(localized: "大小"))
                .frame(width: SweepRowMetrics.sizeColumnWidth, alignment: .trailing)
            Text(String(localized: "占比"))
                .frame(width: SweepRowMetrics.shareColumnWidth, alignment: .trailing)
            Color.clear.frame(width: SweepRowMetrics.chevronWidth)
        }
        .font(DesignTokens.TypeSize.metadataFont)
        .foregroundStyle(DesignTokens.Colors.textTertiary)
        .padding(.horizontal, DesignTokens.Spacing.x1)
        .frame(height: 18)
    }

    private var rowTransition: AnyTransition {
        isPreview
            ? .opacity.animation(DesignTokens.Motion.animation(for: .standard, reduceMotion: reduceMotion))
            : SweepMapMotion.tileTransition(reduceMotion: reduceMotion)
    }


    @ViewBuilder
    private func pageAnchor(for id: RowID) -> some View {
        if !isCompact && pageScrollTarget == id {
            SweepPageScrollAnchor(request: pageScrollRequest)
                .allowsHitTesting(false)
                .accessibilityHidden(true)
        }
    }

    private func scroll(to id: RowID, proxy: ScrollViewProxy) {
        let performScroll = {
            if isCompact {
                proxy.scrollTo(id)
            } else {
                pageScrollTarget = id
                pageScrollRequest += 1
            }
        }
        guard reduceMotion else {
            performScroll()
            return
        }
        var transaction = Transaction()
        transaction.disablesAnimations = true
        withTransaction(transaction, performScroll)
    }

    private func row(
        _ node: SweepNode,
        foldedInto parent: SweepNode.ID? = nil,
        largestShare: Double?
    ) -> some View {
        let expandable = parent == nil && node.kind == .aggregate && !node.children.isEmpty
        let target = SweepMapPointer(node: parent ?? node.id, child: parent == nil ? nil : node.id, source: .list)
        let highlighted = parent == nil
            ? pointer?.highlights(node.id) == true
            : (pointer?.node == target.node && pointer?.child == target.child)
        let tint: Color = parent == nil && node.kind != .aggregate
            ? hues[node.id].map(SweepMapPalette.hue) ?? DesignTokens.Colors.textTertiary
            : DesignTokens.Colors.textTertiary
        let reveal: (() -> Void)? = expandable ? { toggleRest() } : nil
        return SweepNodeRow(
            node: node, model: model, referenceAllocated: level.allocated, tint: tint,
            largestShare: largestShare, isHighlighted: highlighted, isCompact: isCompact,
            isRestExpanded: expandable ? restExpanded : nil, onRevealRest: reveal,
            onHoverChange: { hovering in
                withAnimation(DesignTokens.Motion.animation(
                    for: hovering ? .hoverIn : .hoverOut, reduceMotion: reduceMotion)) {
                    if hovering {
                        pointer = target
                    } else if pointer?.source == .list, pointer?.node == target.node,
                              pointer?.child == target.child {
                        pointer = nil
                    }
                }
            },
            isPreview: isPreview, allowsNavigation: allowsNavigation, allowsSelection: allowsSelection)
    }

    private func toggleRest() {
        expandedRestLevel = restExpanded ? nil : level.id
    }
}

struct SweepLevelRows: RandomAccessCollection {
    typealias Index = Int

    enum ID: Hashable {
        case item(SweepNode.ID)
        case folded(SweepNode.ID)
        case moreRestChildren(SweepNode.ID)
        case moreItems
    }

    enum Element: Identifiable {
        case item(SweepNode)
        case folded(SweepNode, parent: SweepNode.ID, startsGroup: Bool)
        case moreRestChildren(parent: SweepNode.ID)
        case moreItems

        var id: ID {
            switch self {
            case .item(let node): .item(node.id)
            case .folded(let node, _, _): .folded(node.id)
            case .moreRestChildren(let parent): .moreRestChildren(parent)
            case .moreItems: .moreItems
            }
        }
    }

    struct Page: Equatable {
        let itemLimit: Int
        let restChildLimit: Int
    }

    static let pageSize = 100

    let elements: [Element]
    let itemCount: Int
    let restChildCount: Int

    var startIndex: Index { elements.startIndex }
    var endIndex: Index { elements.endIndex }

    subscript(position: Index) -> Element {
        elements[position]
    }

    private init(elements: [Element], itemCount: Int, restChildCount: Int) {
        self.elements = elements
        self.itemCount = itemCount
        self.restChildCount = restChildCount
    }

    /// Combines drawn and undrawn items, then pages the list and the expanded rest children.
    static func make(layout: SweepLevelLayout, restExpanded: Bool, page: Page) -> Self {
        var items = layout.mapItems + layout.undrawn
        items.sort(by: rowPrecedes)

        let itemLimit = Swift.max(0, page.itemLimit)
        let restChildLimit = Swift.max(0, page.restChildLimit)
        let itemCount = items.count
        let rest = layout.rest
        let restChildren = restExpanded ? rest?.children.sorted(by: rowPrecedes) ?? [] : []
        let restChildCount = rest?.children.count ?? 0

        var elements: [Element] = []
        let visibleRestCount = Swift.min(restChildren.count, restChildLimit)
        elements.reserveCapacity(
            Swift.min(itemCount, itemLimit) + visibleRestCount
                + (restChildren.count > restChildLimit ? 1 : 0)
                + (itemCount > itemLimit ? 1 : 0))

        for node in items.prefix(itemLimit) {
            elements.append(.item(node))
            guard restExpanded, let rest, node.id == rest.id, !restChildren.isEmpty else { continue }
            for (index, child) in restChildren.prefix(restChildLimit).enumerated() {
                elements.append(.folded(child, parent: rest.id, startsGroup: index == 0))
            }
            if restChildren.count > restChildLimit {
                elements.append(.moreRestChildren(parent: rest.id))
            }
        }
        if itemCount > itemLimit {
            elements.append(.moreItems)
        }
        return Self(elements: elements, itemCount: itemCount, restChildCount: restChildCount)
    }

    private static func rowPrecedes(_ left: SweepNode, _ right: SweepNode) -> Bool {
        switch (left.allocated, right.allocated) {
        case let (leftSize?, rightSize?):
            if leftSize != rightSize { return leftSize > rightSize }
            return left.name.localizedStandardCompare(right.name) == .orderedAscending
        case (.some, .none):
            return true
        case (.none, .some):
            return false
        case (.none, .none):
            return left.name.localizedStandardCompare(right.name) == .orderedAscending
        }
    }

    final class Cache {
        private struct Key: Equatable {
            let snapshotKey: SweepMapSnapshot.Key
            let revealRestRequest: Int
            let restExpanded: Bool
            let page: Page
        }

        private var key: Key?
        private var value: SweepLevelRows?

        func rows(
            layout: SweepLevelLayout, snapshotKey: SweepMapSnapshot.Key,
            revealRestRequest: Int, restExpanded: Bool, page: Page
        ) -> SweepLevelRows {
            let requestedKey = Key(
                snapshotKey: snapshotKey, revealRestRequest: revealRestRequest,
                restExpanded: restExpanded, page: page)
            if key == requestedKey, let value { return value }

            let rows = SweepLevelRows.make(layout: layout, restExpanded: restExpanded, page: page)
            key = requestedKey
            value = rows
            return rows
        }
    }
}

private struct SweepLevelContentFrameKey: PreferenceKey {
    static let defaultValue = CGRect.zero

    static func reduce(value: inout CGRect, nextValue: () -> CGRect) {
        value = nextValue()
    }
}

/// Reaches the enclosing page scroll view without adding another scroll view in the stacked layout.
private struct SweepPageScrollAnchor: NSViewRepresentable {
    let request: Int

    func makeCoordinator() -> Coordinator { Coordinator() }
    func makeNSView(context: Context) -> NSView { NSView() }

    func updateNSView(_ view: NSView, context: Context) {
        guard context.coordinator.lastRequest != request else { return }
        context.coordinator.lastRequest = request
        DispatchQueue.main.async { [weak view] in
            guard let view else { return }
            _ = view.scrollToVisible(view.bounds)
        }
    }

    @MainActor
    final class Coordinator {
        var lastRequest: Int?
    }
}
