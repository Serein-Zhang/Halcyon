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
    @State private var visibleRowCount = 100
    @State private var visibleRestChildCount = 100

    private var restExpanded: Bool { expandedRestLevel == level.id }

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
                guard let target, target.source != .list else { return }
                if target.source == .keyboard, let rest = layout.rest, target.node == rest.id,
                   let child = target.child, rest.children.contains(where: { $0.id == child }) {
                    if restExpanded {
                        scroll(to: .folded(child), proxy: proxy)
                    } else {
                        expandedRestLevel = level.id
                        scroll(to: .item(rest.id), proxy: proxy)
                    }
                } else if isCompact {
                    proxy.scrollTo(RowID.item(target.node))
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
        LazyVStack(alignment: .leading, spacing: 2) {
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
        let rows = SweepLevelRows(layout: layout)

        if !layout.mapItems.isEmpty || !layout.undrawn.isEmpty {
            columnHeader
        }

        if layout.mapItems.isEmpty && layout.undrawn.isEmpty {
            Text(String(localized: "当前层没有项目"))
                .font(DesignTokens.TypeSize.bodyFont)
                .foregroundStyle(DesignTokens.Colors.textSecondary)
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(DesignTokens.Spacing.x2)
        }
        ForEach(rows.prefix(visibleRowCount), id: \.id) { node in
            row(node, largestShare: largestShare)
                .transition(rowTransition)
                .id(RowID.item(node.id))
                .background { pageAnchor(for: .item(node.id)) }
            if node.id == layout.rest?.id && restExpanded {
                ForEach(node.children.prefix(visibleRestChildCount)) { child in
                    row(child, foldedInto: node.id, largestShare: largestShare)
                        .transition(rowTransition)
                        .padding(.leading, DesignTokens.Spacing.x3)
                        .id(RowID.folded(child.id))
                        .background { pageAnchor(for: .folded(child.id)) }
                }
                if node.children.count > visibleRestChildCount {
                    Button(String(localized: "显示更多")) {
                        visibleRestChildCount = min(
                            node.children.count, visibleRestChildCount + Self.rowsPerPage)
                    }
                    .buttonStyle(QuietButtonStyle())
                    .controlSize(.small)
                }
            }
        }
        if rows.count > visibleRowCount {
            Button(String(localized: "显示更多")) {
                visibleRowCount = min(rows.count, visibleRowCount + Self.rowsPerPage)
            }
            .buttonStyle(QuietButtonStyle())
            .controlSize(.small)
        }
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
        if isCompact {
            proxy.scrollTo(id)
        } else {
            pageScrollTarget = id
            pageScrollRequest += 1
        }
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

private struct SweepLevelRows: RandomAccessCollection {
    typealias Index = Int

    let layout: SweepLevelLayout

    var startIndex: Index { 0 }
    var endIndex: Index { layout.mapItems.count + layout.undrawn.count }

    subscript(position: Index) -> SweepNode {
        if position < layout.mapItems.count {
            return layout.mapItems[position]
        }
        return layout.undrawn[position - layout.mapItems.count]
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
