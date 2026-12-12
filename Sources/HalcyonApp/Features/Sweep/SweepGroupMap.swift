import AppKit
import HalcyonCore
import HalcyonUI
import SwiftUI

enum SweepGroupTarget: Hashable {
    case group(SweepGroup.Key)
    case rest
}

struct SweepGroupPointer: Equatable {
    let target: SweepGroupTarget
    let source: SweepMapPointer.Source
}


/// Group tiles and rows share a pointer; a single native responder provides keyboard access on 13+.
struct SweepGroupMap: View {
    let result: SweepGroupingResult
    let cacheKey: SweepGroupingCache.Key
    @ObservedObject var model: SweepViewModel
    @ObservedObject private var groupingCache: SweepGroupingCache
    @Binding var expanded: Set<SweepGroup.Key>
    @Binding var pointer: SweepGroupPointer?
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    init(
        result: SweepGroupingResult, cacheKey: SweepGroupingCache.Key, model: SweepViewModel,
        expanded: Binding<Set<SweepGroup.Key>>, pointer: Binding<SweepGroupPointer?>
    ) {
        self.result = result
        self.cacheKey = cacheKey
        self.model = model
        _groupingCache = ObservedObject(wrappedValue: model.groupingCache)
        _expanded = expanded
        _pointer = pointer
    }

    static let tileLimit = SweepGrouping.tileLimit

    private var entries: [Entry] {
        result.map.items.compactMap { item -> Entry? in
            switch item {
            case .group(let index):
                return .group(index: index, group: result.groups[index], rank: index)
            case .rest:
                guard let range = result.map.foldedRange else { return nil }
                return .rest(
                    range: range, allocated: result.map.restAllocated,
                    isLowerBound: result.map.restIsLowerBound, foldedIDs: result.map.foldedIDs)
            }
        }
    }

    private func requestLayout(size: CGSize) {
        groupingCache.requestMapLayout(weights: result.map.layoutWeights, for: cacheKey, size: size)
    }

    var body: some View {
        GeometryReader { geometry in
            let items = entries
            let rectangles = groupingCache.mapLayout(for: cacheKey, size: geometry.size)
            let frames = rectangles.map { rects in
                zip(items, rects).map { (id: $0.id, rect: $1) }
            } ?? []
            ZStack(alignment: .topLeading) {
                if let rectangles {
                    ForEach(Array(items.enumerated()), id: \.element.id) { entry in
                        let rect = rectangles[entry.offset]
                        tile(entry.element)
                            .frame(
                                width: max(0.5, rect.width - SweepTileGeometry.gap),
                                height: max(0.5, rect.height - SweepTileGeometry.gap))
                            .position(x: rect.midX, y: rect.midY)
                            .transition(SweepMapMotion.tileTransition(reduceMotion: reduceMotion))
                    }
                } else {
                    BusyIndicator(size: 14)
                        .frame(maxWidth: .infinity, maxHeight: .infinity)
                }
            }
            .frame(width: geometry.size.width, height: geometry.size.height, alignment: .topLeading)
            .animation(SweepMapMotion.geometryAnimation(reduceMotion: reduceMotion), value: rectangles)
            .background {
                SweepGroupKeyFocus(
                    onFocus: { focused in focusChanged(focused, entries: items) },
                    onKey: { event in handleKey(event, entries: items, frames: frames) })
            }
            .accessibilityElement(children: .contain)
            .accessibilityLabel(String(localized: "分组空间分布图"))
            .onAppear { requestLayout(size: geometry.size) }
            .onChange(of: geometry.size) { _ in requestLayout(size: geometry.size) }
        }
    }

    @ViewBuilder
    private func tile(_ entry: Entry) -> some View {
        let highlighted = pointer.map { entry.contains($0.target) } ?? false
        let keyboardFocused = pointer?.source == .keyboard && pointer?.target == entry.id
        switch entry {
        case .group(_, let group, let rank):
            SweepGroupTile(
                group: group, tint: Self.tint(for: group, rank: rank),
                isProtectedReadOnly: Self.isProtectedReadOnlyGroup(nodes: group.nodes),
                isExpanded: entry.isExpanded(in: expanded), isHighlighted: highlighted,
                isKeyboardFocused: keyboardFocused
            ) {
                pointer = SweepGroupPointer(target: entry.id, source: .pointer)
                toggleExpanded(entry)
            } onHover: { hovering in
                updatePointer(entry.id, hovering: hovering)
            }
        case .rest(let range, let allocated, let isLowerBound, _):
            SweepGroupRestTile(
                count: range.count, allocated: allocated, isLowerBound: isLowerBound,
                byOwner: result.groups.first?.owner != nil,
                isExpanded: entry.isExpanded(in: expanded),
                isHighlighted: highlighted, isKeyboardFocused: keyboardFocused
            ) {
                pointer = SweepGroupPointer(target: entry.id, source: .pointer)
                toggleExpanded(entry)
            } onHover: { hovering in
                updatePointer(entry.id, hovering: hovering)
            }
        }
    }

    private func updatePointer(_ target: SweepGroupTarget, hovering: Bool) {
        let animation = reduceMotion
            ? nil
            : DesignTokens.Motion.animation(
                for: hovering ? .hoverIn : .hoverOut, reduceMotion: false)
        withAnimation(animation) {
            if hovering {
                pointer = SweepGroupPointer(target: target, source: .pointer)
            } else if pointer?.source == .pointer && pointer?.target == target {
                pointer = nil
            }
        }
    }

    private func focusChanged(_ focused: Bool, entries: [Entry]) {
        if focused {
            let current = pointer.flatMap { target in
                target.source == .keyboard ? entries.first(where: { $0.contains(target.target) }) : nil
            }
            if let entry = current ?? entries.first {
                pointer = SweepGroupPointer(target: entry.id, source: .keyboard)
            }
        } else if pointer?.source == .keyboard {
            pointer = nil
        }
    }

    private func handleKey(
        _ event: NSEvent, entries: [Entry], frames: [(id: SweepGroupTarget, rect: CGRect)]
    ) -> Bool {
        guard event.modifierFlags.intersection([.command, .control, .option, .shift]).isEmpty,
              let entry = entries.first(where: { entry in pointer.map { entry.contains($0.target) } ?? false }) ?? entries.first
        else { return false }
        let direction: SweepMapDirection?
        switch event.keyCode {
        case 123: direction = .left
        case 124: direction = .right
        case 125: direction = .down
        case 126: direction = .up
        default: direction = nil
        }
        if let direction {
            let target = SweepMapNavigation.neighbor(of: entry.id, toward: direction, in: frames) ?? entry.id
            pointer = SweepGroupPointer(target: target, source: .keyboard)
            return true
        }
        guard event.keyCode == 36 || event.keyCode == 76 || event.keyCode == 49 else { return false }
        if event.isARepeat { return true }
        pointer = SweepGroupPointer(target: entry.id, source: .keyboard)
        if event.keyCode == 49 {
            toggleSelection(entry)
        } else {
            toggleExpanded(entry)
        }
        return true
    }

    private func toggleExpanded(_ entry: Entry) {
        let ids = entry.groupIDs
        withAnimation(SweepMapMotion.geometryAnimation(reduceMotion: reduceMotion)) {
            if ids.allSatisfy({ expanded.contains($0) }) {
                expanded.subtract(ids)
            } else {
                expanded.formUnion(ids)
            }
        }
    }

    private func toggleSelection(_ entry: Entry) {
        guard !model.isBusy else { return }
        let candidates = entry.groupIndices.flatMap { result.groups[$0].nodes }
        let batch = Self.selectionBatch(
            nodes: candidates,
            selectionState: { model.selectionState(for: $0) },
            isBusy: model.isBusy)
        guard !batch.nodes.isEmpty else { return }
        model.setSelected(!batch.allSelected, nodes: batch.nodes)
    }

    static func tint(for group: SweepGroup, rank: Int) -> Color {
        if let category = group.category { return category.color }
        return SweepMapPalette.hue(rank)
    }

    static func rowTint(in result: SweepGroupingResult, at rank: Int) -> Color {
        let group = result.groups[rank]
        guard group.allocated > 0,
              result.map.measuredCount <= tileLimit || rank < tileLimit - 1
        else { return DesignTokens.Colors.textTertiary }
        return tint(for: group, rank: rank)
    }
    static func selectionBatch(
        nodes: [SweepNode],
        selectionState: (SweepNode) -> SweepViewModel.NodeSelectionState,
        isBusy: Bool
    ) -> (nodes: [SweepNode], allSelected: Bool) {
        guard !isBusy else { return ([], true) }
        var selectedNodes: [SweepNode] = []
        var allSelected = true
        for node in nodes {
            switch selectionState(node) {
            case .selectable:
                selectedNodes.append(node)
                allSelected = false
            case .selected:
                selectedNodes.append(node)
            case .coveredByAncestor, .removed, .limitReached, .unavailable:
                break
            }
        }
        return (selectedNodes, allSelected)
    }

    static func isProtectedReadOnlyGroup(nodes: [SweepNode]) -> Bool {
        !nodes.isEmpty && nodes.allSatisfy { $0.safety == .protectedReadOnly }
    }

    private enum Entry: Identifiable {
        case group(index: Int, group: SweepGroup, rank: Int)
        case rest(range: Range<Int>, allocated: Int64, isLowerBound: Bool, foldedIDs: Set<SweepGroup.Key>)

        var id: SweepGroupTarget {
            switch self {
            case .group(_, let group, _): .group(group.id)
            case .rest: .rest
            }
        }

        var groupIndices: Range<Int> {
            switch self {
            case .group(let index, _, _): index..<(index + 1)
            case .rest(let range, _, _, _): range
            }
        }
        var allocated: Int64 {
            switch self {
            case .group(_, let group, _): group.allocated
            case .rest(_, let allocated, _, _): allocated
            }
        }

        var groupIDs: Set<SweepGroup.Key> {
            switch self {
            case .group(_, let group, _): [group.id]
            case .rest(_, _, _, let foldedIDs): foldedIDs
            }
        }

        func isExpanded(in expanded: Set<SweepGroup.Key>) -> Bool {
            switch self {
            case .group(_, let group, _): expanded.contains(group.id)
            case .rest(_, _, _, let foldedIDs):
                foldedIDs.count <= expanded.count && foldedIDs.isSubset(of: expanded)
            }
        }

        func contains(_ target: SweepGroupTarget) -> Bool {
            switch (self, target) {
            case (.group(_, let group, _), .group(let id)): group.id == id
            case (.rest(_, _, _, let foldedIDs), .group(let id)): foldedIDs.contains(id)
            case (.rest, .rest): true
            default: false
            }
        }
    }
}

private struct SweepGroupKeyFocus: NSViewRepresentable {
    let onFocus: (Bool) -> Void
    let onKey: (NSEvent) -> Bool

    func makeNSView(context: Context) -> SweepGroupKeyView {
        let view = SweepGroupKeyView()
        view.focusRingType = .none
        view.setAccessibilityElement(true)
        view.setAccessibilityRole(.group)
        view.setAccessibilityLabel(String(localized: "分组空间分布图"))
        view.setAccessibilityHelp(String(localized: "方向键移动，回车展开或收起，空格选择或取消选择。"))
        return view
    }

    func updateNSView(_ view: SweepGroupKeyView, context: Context) {
        view.onFocus = onFocus
        view.onKey = onKey
    }

    static func dismantleNSView(_ view: SweepGroupKeyView, coordinator: ()) {
        view.onFocus = nil
        view.onKey = nil
    }
}

@MainActor
private final class SweepGroupKeyView: NSView {
    var onFocus: ((Bool) -> Void)?
    var onKey: ((NSEvent) -> Bool)?

    override var acceptsFirstResponder: Bool { true }
    override func hitTest(_ point: NSPoint) -> NSView? { nil }

    override func becomeFirstResponder() -> Bool {
        guard super.becomeFirstResponder() else { return false }
        onFocus?(true)
        return true
    }

    override func resignFirstResponder() -> Bool {
        guard super.resignFirstResponder() else { return false }
        onFocus?(false)
        return true
    }

    override func keyDown(with event: NSEvent) {
        if onKey?(event) != true { super.keyDown(with: event) }
    }
}

private struct SweepGroupTile: View {
    let group: SweepGroup
    let tint: Color
    let isProtectedReadOnly: Bool
    let isExpanded: Bool
    let isHighlighted: Bool
    let isKeyboardFocused: Bool
    let onActivate: () -> Void
    let onHover: (Bool) -> Void
    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.colorSchemeContrast) private var contrast
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    private var sizeText: String {
        let value = SweepFormat.bytes(group.allocated)
        return group.isLowerBound ? "≥ \(value)" : value
    }

    var body: some View {

        GeometryReader { geometry in
            let size = geometry.size
            let shape = RoundedRectangle(
                cornerRadius: SweepTileGeometry.cornerRadius(for: size), style: .continuous)
            let showsLock = isProtectedReadOnly && size.width >= 40 && size.height >= 28
            let label = SweepTileLabel.layout(for: size, reservesBadge: showsLock).scaled(to: size)
            let padding: CGFloat = label.prominence >= .large ? 10 : SweepTileLabel.padding
            let trailingReserve = label.clearance == .trailing && showsLock ? SweepTileLabel.badgeReserve : 0
            Button(action: onActivate) {
                ZStack(alignment: .topLeading) {
                    shape.fill(tint.opacity(
                        isHighlighted
                            ? SweepMapTone.hoverFill(colorScheme, contrast: contrast)
                            : SweepMapTone.fill(colorScheme, contrast: contrast)))
                    if isProtectedReadOnly {
                        SweepHatch().stroke(
                            DesignTokens.Colors.surface.opacity(SweepMapTone.hatch(colorScheme, contrast: contrast)), lineWidth: 1)
                    }
                    labels(
                        label.content,
                        prominence: label.prominence,
                        showsIcon: size.width - padding * 2 - trailingReserve >= 64,
                        availableWidth: max(0, size.width - padding * 2 - trailingReserve),
                        availableHeight: max(0, size.height - padding * 2
                            - (label.clearance == .top ? SweepTileLabel.badgeHeight - 4 : 0)))
                        .padding(padding)
                        .padding(.trailing, trailingReserve)
                        .padding(.top, label.clearance == .top ? SweepTileLabel.badgeHeight - 4 : 0)
                        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
                    if showsLock {
                        Image(systemName: "lock.fill")
                            .font(.system(size: 9, weight: .semibold))
                            .foregroundStyle(
                                contrast == .increased
                                    ? DesignTokens.Colors.textPrimary : DesignTokens.Colors.textTertiary)
                            .frame(width: 18, height: 18)
                            .padding(size.width < 49 ? 1 : 5)
                            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topTrailing)
                    }
                }
                .clipShape(shape)
                .overlay(alignment: .top) {
                    let opacity = SweepMapTone.topEdge(colorScheme, contrast: contrast)
                    if opacity > 0 {
                        Rectangle()
                            .fill(DesignTokens.Colors.edgeHighlight.opacity(opacity))
                            .frame(height: 1)
                            .clipShape(shape)
                            .accessibilityHidden(true)
                    }
                }
                .overlay {
                    if isKeyboardFocused {
                        shape.strokeBorder(DesignTokens.Colors.accentFill, lineWidth: DesignTokens.Focus.ringWidth)
                    } else if isExpanded {
                        shape.strokeBorder(
                            DesignTokens.Colors.textPrimary.opacity(contrast == .increased ? 0.90 : 0.62),
                            lineWidth: 2)
                    } else if isHighlighted {
                        shape.strokeBorder(
                            DesignTokens.Colors.textPrimary.opacity(contrast == .increased ? 0.90 : 0.62),
                            lineWidth: 1.5)
                            .transition(SweepMapMotion.hoverTransition(reduceMotion: reduceMotion))
                    }
                }
                .contentShape(shape)
            }
            .buttonStyle(.plain)
            .focusable(false)
            .onHover(perform: onHover)
            .help(String(localized: "\(group.title) · \(sizeText) · \(group.nodes.count) 处位置", locale: SweepFormat.pluralLocale()))
            .accessibilityElement(children: .ignore)
            .accessibilityLabel(String(localized: "\(group.title)，\(group.nodes.count) 处位置", locale: SweepFormat.pluralLocale()))
            .accessibilityValue(sizeText)
            .accessibilityHint(isExpanded ? String(localized: "收起位置") : String(localized: "展开位置"))
        }
    }

    @ViewBuilder
    private func labels(
        _ content: SweepTileLabel.Content, prominence: SweepTileLabel.Prominence,
        showsIcon: Bool, availableWidth: CGFloat, availableHeight: CGFloat
    ) -> some View {
        let iconSize: CGFloat = prominence == .hero ? 20 : 14
        let iconReserve = showsIcon ? iconSize + 5 : 0
        switch content {
        case .nameAndSize:
            VStack(alignment: .leading, spacing: 2) {
                HStack(alignment: .top, spacing: 0) {
                    if showsIcon, let owner = group.owner {
                        SweepOwnerIcon(
                            owner: owner, size: iconSize, trailingGap: 5,
                            fallbackSymbol: group.nodes.first?.kindSymbol ?? "folder.fill")
                    } else if showsIcon, let category = group.category {
                        Image(systemName: category.symbol)
                            .font(.system(size: 10, weight: .semibold))
                            .foregroundStyle(DesignTokens.Colors.textSecondary)
                            .frame(width: 14)
                            .padding(.trailing, 5)
                    }
                    title(prominence: prominence,
                          width: max(0, availableWidth - (showsIcon ? iconReserve : 0)),
                          height: max(0, availableHeight - SweepTileLabel.sizeLineHeight - 2))
                }
                ViewThatFits(in: .horizontal) {
                    Text(sizeText)
                        .transaction { $0.animation = nil }
                        .contentTransition(.identity)
                        .font(SweepTileLabel.sizeFont(prominence))
                        .foregroundStyle(DesignTokens.Colors.textSecondary)
                        .fixedSize()
                    Color.clear.frame(width: 0, height: 0)
                }
            }
        case .name:
            title(prominence: .standard, width: availableWidth, height: availableHeight)
        case .size:
            ViewThatFits(in: .horizontal) {
                Text(sizeText)
                    .transaction { $0.animation = nil }
                    .contentTransition(.identity)
                    .font(SweepTileLabel.sizeFont(.standard))
                    .foregroundStyle(DesignTokens.Colors.textSecondary)
                    .fixedSize()
                Color.clear.frame(width: 0, height: 0)
            }
        case .none:
            EmptyView()
        }
    }

    private func title(
        prominence: SweepTileLabel.Prominence, width: CGFloat, height: CGFloat
    ) -> some View {
        let fontSize: CGFloat
        switch prominence {
        case .standard: fontSize = 12
        case .large: fontSize = 14
        case .hero: fontSize = 17
        }
        return SweepWrappedTileName(
            name: group.title, fontSize: fontSize, color: DesignTokens.Colors.textPrimary,
            availableWidth: width, availableHeight: height)
            .font(SweepTileLabel.nameFont(prominence))
            .transaction { $0.animation = nil }
            .contentTransition(.identity)
    }
}

private struct SweepGroupRestTile: View {
    let count: Int
    let allocated: Int64
    let isLowerBound: Bool
    let byOwner: Bool
    let isExpanded: Bool
    let isHighlighted: Bool
    let isKeyboardFocused: Bool
    let onActivate: () -> Void
    let onHover: (Bool) -> Void
    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.colorSchemeContrast) private var contrast
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    private var title: String {
        byOwner
            ? String(localized: "其余 \(count) 个应用", locale: SweepFormat.pluralLocale())
            : String(localized: "其余 \(count) 类", locale: SweepFormat.pluralLocale())
    }

    private var sizeText: String {
        let value = SweepFormat.bytes(allocated)
        return isLowerBound ? "≥ \(value)" : value
    }

    var body: some View {
        GeometryReader { geometry in
            let size = geometry.size
            let shape = RoundedRectangle(
                cornerRadius: SweepTileGeometry.cornerRadius(for: size), style: .continuous)
            let label = SweepTileLabel.layout(for: size, reservesBadge: false).scaled(to: size)
            let padding: CGFloat = label.prominence >= .large ? 10 : SweepTileLabel.padding
            Button(action: onActivate) {
                ZStack(alignment: .topLeading) {
                    shape.fill(
                        DesignTokens.Colors.textTertiary.opacity(
                            isHighlighted
                                ? SweepMapTone.hoverFill(colorScheme, contrast: contrast)
                                : SweepMapTone.fill(colorScheme, contrast: contrast)))
                    if label.content == .nameAndSize {
                        VStack(alignment: .leading, spacing: 2) {
                            ViewThatFits(in: .horizontal) {
                                Text(title).fixedSize()
                                    .transaction { $0.animation = nil }
                                    .contentTransition(.identity)
                                Text(String(localized: "其余")).fixedSize()
                            }
                            .font(SweepTileLabel.nameFont(label.prominence))
                            .foregroundStyle(DesignTokens.Colors.textPrimary)
                            ViewThatFits(in: .horizontal) {
                                Text(sizeText)
                                    .transaction { $0.animation = nil }
                                    .contentTransition(.identity)
                                Color.clear.frame(width: 0, height: 0)
                            }
                            .font(SweepTileLabel.sizeFont(label.prominence))
                            .foregroundStyle(DesignTokens.Colors.textSecondary)
                        }
                        .padding(padding)
                    }
                }
                .clipShape(shape)
                .overlay(alignment: .top) {
                    let opacity = SweepMapTone.topEdge(colorScheme, contrast: contrast)
                    if opacity > 0 {
                        Rectangle()
                            .fill(DesignTokens.Colors.edgeHighlight.opacity(opacity))
                            .frame(height: 1)
                            .clipShape(shape)
                            .accessibilityHidden(true)
                    }
                }
                .overlay {
                    shape.inset(by: 1).strokeBorder(DesignTokens.Colors.hairline, lineWidth: 1)
                }
                .overlay {
                    if isKeyboardFocused {
                        shape.strokeBorder(DesignTokens.Colors.accentFill, lineWidth: DesignTokens.Focus.ringWidth)
                    } else if isExpanded {
                        shape.strokeBorder(
                            DesignTokens.Colors.textPrimary.opacity(contrast == .increased ? 0.90 : 0.62),
                            lineWidth: 2)
                    } else if isHighlighted {
                        shape.strokeBorder(
                            DesignTokens.Colors.textPrimary.opacity(contrast == .increased ? 0.90 : 0.62),
                            lineWidth: 1.5)
                            .transition(SweepMapMotion.hoverTransition(reduceMotion: reduceMotion))
                    }
                }
                .contentShape(shape)
            }
            .buttonStyle(.plain)
            .focusable(false)
            .onHover(perform: onHover)
            .help(String(localized: "\(title) · \(sizeText)；见下方列表"))
            .accessibilityElement(children: .ignore)
            .accessibilityLabel(title)
            .accessibilityValue(isLowerBound ? String(localized: "至少 \(SweepFormat.bytes(allocated))") : sizeText)
            .accessibilityHint(isExpanded ? String(localized: "收起位置") : String(localized: "展开位置"))
        }
    }
}

/// The fixed line under the group map, naming the tile under the pointer.
struct SweepGroupReadout: View {
    let result: SweepGroupingResult
    let pointer: SweepGroupPointer?
    let total: Int64?
    let byOwner: Bool

    private var pointedGroup: SweepGroup.Key? {
        guard let pointer, case .group(let key) = pointer.target else { return nil }
        return key
    }

    var body: some View {
        HStack(spacing: DesignTokens.Spacing.x2) {
            if let pointedGroup, let rank = result.map.groupIndexByID[pointedGroup] {
                let group = result.groups[rank]
                let isUnknownSize = group.allocated == 0 && group.unknownCount > 0
                Circle()
                    .fill(SweepGroupMap.rowTint(in: result, at: rank))
                    .frame(width: 8, height: 8)
                Text(group.title)
                    .font(.system(size: 13, weight: .semibold))
                    .foregroundStyle(DesignTokens.Colors.textPrimary)
                    .lineLimit(1)
                Spacer(minLength: DesignTokens.Spacing.x2)
                HStack(spacing: DesignTokens.Spacing.x2) {
                    Text(String(localized: "\(group.nodes.count) 处位置", locale: SweepFormat.pluralLocale()))
                        .font(.system(size: 11))
                        .foregroundStyle(DesignTokens.Colors.textTertiary)
                        .fixedSize()
                    Text("·")
                        .font(.system(size: 11))
                        .foregroundStyle(DesignTokens.Colors.textTertiary)
                    Text(isUnknownSize
                        ? "—" : (group.isLowerBound ? "≥ \(SweepFormat.bytes(group.allocated))" : SweepFormat.bytes(group.allocated)))
                        .font(.system(size: 13, weight: .medium).monospacedDigit())
                        .foregroundStyle(isUnknownSize
                            ? DesignTokens.Colors.textTertiary : DesignTokens.Colors.textSecondary)
                        .fixedSize()
                    if !isUnknownSize, let share = SweepFormat.share(group.allocated, of: total) {
                        Text("·")
                            .font(.system(size: 11))
                            .foregroundStyle(DesignTokens.Colors.textTertiary)
                        Text(String(localized: "占扫描 \(share)"))
                            .font(.system(size: 11).monospacedDigit())
                            .foregroundStyle(DesignTokens.Colors.textTertiary)
                            .fixedSize()
                    }
                }
            } else if pointer?.target == .rest, let range = result.map.foldedRange {
                let size = SweepFormat.bytes(result.map.restAllocated)
                ViewThatFits(in: .horizontal) {
                    Text(byOwner
                        ? String(localized: "其余 \(range.count) 个应用", locale: SweepFormat.pluralLocale())
                        : String(localized: "其余 \(range.count) 类", locale: SweepFormat.pluralLocale()))
                        .fixedSize()
                    Text(String(localized: "其余")).fixedSize()
                }
                .font(.system(size: 13, weight: .semibold))
                .foregroundStyle(DesignTokens.Colors.textPrimary)
                Spacer(minLength: DesignTokens.Spacing.x2)
                Text(result.map.restIsLowerBound ? "≥ \(size)" : size)
                    .font(.system(size: 13, weight: .medium).monospacedDigit())
                    .foregroundStyle(DesignTokens.Colors.textSecondary)
                    .fixedSize()
            } else {
                Text(byOwner
                    ? String(localized: "指向应用查看占用；方向键移动，回车展开，空格选择。")
                    : String(localized: "指向类别查看占用；方向键移动，回车展开，空格选择。"))
                    .font(DesignTokens.TypeSize.metadataFont)
                    .foregroundStyle(DesignTokens.Colors.textTertiary)
                    .lineLimit(1)
                Spacer(minLength: 0)
            }
        }
        .frame(height: 22)
        .accessibilityHidden(true)
    }
}

