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
struct SweepGroupPresentation {
    let group: SweepGroup
    let isProtectedReadOnly: Bool
}


/// Group tiles and rows share a pointer; a single native responder provides keyboard access on 13+.
struct SweepGroupMap: View {
    let groups: [SweepGroupPresentation]
    @ObservedObject var model: SweepViewModel
    @Binding var expanded: Set<SweepGroup.Key>
    @Binding var pointer: SweepGroupPointer?
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    static let tileLimit = 12

    private var entries: [Entry] {
        let measured = groups.enumerated().filter { $0.element.group.allocated > 0 }
        guard measured.count > Self.tileLimit else { return measured.map { .group($0.element, rank: $0.offset) } }
        let shown = measured.prefix(Self.tileLimit - 1)
        let rest = measured.dropFirst(Self.tileLimit - 1).map(\.element)
        let total = rest.reduce(Int64(0)) { sum, group in
            let (next, overflow) = sum.addingReportingOverflow(group.group.allocated)
            return overflow ? .max : next
        }
        let tiles = shown.map { Entry.group($0.element, rank: $0.offset) } + [.rest(groups: rest, allocated: total)]
        return tiles.sorted { $0.allocated > $1.allocated }
    }

    var body: some View {
        GeometryReader { geometry in
            let items = entries
            let rectangles = SweepTreemapLayout.squarify(
                items.map { Double($0.allocated) }, in: CGRect(origin: .zero, size: geometry.size))
            let frames = zip(items, rectangles).map { (id: $0.id, rect: $1) }
            ZStack(alignment: .topLeading) {
                ForEach(Array(items.enumerated()), id: \.element.id) { entry in
                    let rect = rectangles[entry.offset]
                    tile(entry.element)
                        .frame(
                            width: max(0.5, rect.width - SweepTileGeometry.gap),
                            height: max(0.5, rect.height - SweepTileGeometry.gap))
                        .position(x: rect.midX, y: rect.midY)
                }
            }
            .frame(width: geometry.size.width, height: geometry.size.height, alignment: .topLeading)
            .background {
                SweepGroupKeyFocus(
                    onFocus: { focused in focusChanged(focused, entries: items) },
                    onKey: { event in handleKey(event, entries: items, frames: frames) })
            }
            .accessibilityElement(children: .contain)
            .accessibilityLabel(String(localized: "分组空间分布图"))
        }
    }

    @ViewBuilder
    private func tile(_ entry: Entry) -> some View {
        let highlighted = pointer.map { entry.contains($0.target) } ?? false
        let keyboardFocused = pointer?.source == .keyboard && pointer?.target == entry.id
        switch entry {
        case .group(let presentation, let rank):
            let group = presentation.group
            SweepGroupTile(
                group: group, tint: Self.tint(for: group, rank: rank),
                isProtectedReadOnly: presentation.isProtectedReadOnly,
                isExpanded: expanded.contains(group.id), isHighlighted: highlighted,
                isKeyboardFocused: keyboardFocused
            ) {
                pointer = SweepGroupPointer(target: entry.id, source: .pointer)
                toggleExpanded(entry)
            } onHover: { hovering in
                updatePointer(entry.id, hovering: hovering)
            }
        case .rest(let members, let allocated):
            SweepGroupRestTile(
                count: members.count, allocated: allocated, isLowerBound: members.contains { $0.group.isLowerBound },
                byOwner: groups.first?.group.owner != nil,
                isExpanded: members.allSatisfy { expanded.contains($0.group.id) },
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
        withAnimation(DesignTokens.Motion.animation(
            for: hovering ? .hoverIn : .hoverOut, reduceMotion: reduceMotion)) {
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
        let ids = entry.members.map(\.group.id)
        withAnimation(DesignTokens.Motion.animation(for: .standard, reduceMotion: reduceMotion)) {
            if ids.allSatisfy({ expanded.contains($0) }) {
                expanded.subtract(ids)
            } else {
                expanded.formUnion(ids)
            }
        }
    }

    private func toggleSelection(_ entry: Entry) {
        guard !model.isBusy else { return }
        let nodes = entry.members.flatMap(\.group.nodes).filter {
            switch model.selectionState(for: $0) {
            case .selectable, .selected: true
            default: false
            }
        }
        guard !nodes.isEmpty else { return }
        let allSelected = nodes.allSatisfy { model.selectionState(for: $0) == .selected }
        model.setSelected(!allSelected, nodes: nodes)
    }

    static func tint(for group: SweepGroup, rank: Int) -> Color {
        if let category = group.category { return category.color }
        return SweepMapPalette.hue(rank)
    }

    static func rowTint(in groups: [SweepGroup], at rank: Int) -> Color {
        let group = groups[rank]
        let measured = groups.lazy.filter { $0.allocated > 0 }.count
        guard group.allocated > 0, measured <= tileLimit || rank < tileLimit - 1 else {
            return DesignTokens.Colors.textTertiary
        }
        return tint(for: group, rank: rank)
    }

    static func foldedIDs(in groups: [SweepGroup]) -> Set<SweepGroup.Key> {
        let measured = groups.filter { $0.allocated > 0 }
        guard measured.count > tileLimit else { return [] }
        return Set(measured.dropFirst(tileLimit - 1).map(\.id))
    }

    private enum Entry: Identifiable {
        case group(SweepGroupPresentation, rank: Int)
        case rest(groups: [SweepGroupPresentation], allocated: Int64)

        var id: SweepGroupTarget {
            switch self {
            case .group(let presentation, _): .group(presentation.group.id)
            case .rest: .rest
            }
        }
        var members: [SweepGroupPresentation] {
            switch self {
            case .group(let presentation, _): [presentation]
            case .rest(let groups, _): groups
            }
        }
        var allocated: Int64 {
            switch self {
            case .group(let presentation, _): presentation.group.allocated
            case .rest(_, let allocated): allocated
            }
        }
        func contains(_ target: SweepGroupTarget) -> Bool {
            switch (self, target) {
            case (.group(let presentation, _), .group(let id)): return presentation.group.id == id
            case (.rest(let groups, _), .group(let id)): return groups.contains { $0.group.id == id }
            case (.rest, .rest): return true
            default: return false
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
            let label = SweepTileLabel.layout(for: size, reservesBadge: showsLock)
            let trailingReserve = label.clearance == .trailing && showsLock ? SweepTileLabel.badgeReserve : 0
            Button(action: onActivate) {
                ZStack(alignment: .topLeading) {
                    shape.fill(tint.opacity(
                        isHighlighted
                            ? SweepMapTone.hoverFill(colorScheme, contrast: contrast)
                            : SweepMapTone.fill(colorScheme, contrast: contrast)))
                    if isProtectedReadOnly {
                        SweepHatch().stroke(
                            DesignTokens.Colors.surface.opacity(contrast == .increased ? 0.48 : 0.28), lineWidth: 1)
                    }
                    labels(
                        label.content,
                        showsIcon: size.width - SweepTileLabel.padding * 2 - trailingReserve >= 64,
                        availableWidth: max(0, size.width - SweepTileLabel.padding * 2 - trailingReserve),
                        availableHeight: max(0, size.height - SweepTileLabel.padding * 2
                            - (label.clearance == .top ? SweepTileLabel.badgeHeight - 4 : 0)))
                        .padding(SweepTileLabel.padding)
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
                .overlay {
                    if isKeyboardFocused {
                        shape.strokeBorder(DesignTokens.Colors.accentFill, lineWidth: DesignTokens.Focus.ringWidth)
                    } else if isExpanded || isHighlighted {
                        shape.strokeBorder(tint, lineWidth: isExpanded || contrast == .increased ? 2 : 1.5)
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
        _ content: SweepTileLabel.Content, showsIcon: Bool, availableWidth: CGFloat, availableHeight: CGFloat
    ) -> some View {
        switch content {
        case .nameAndSize:
            VStack(alignment: .leading, spacing: 2) {
                HStack(alignment: .top, spacing: 0) {
                    if showsIcon, let owner = group.owner {
                        SweepOwnerIcon(
                            owner: owner, size: 14, trailingGap: 5,
                            fallbackSymbol: group.nodes.first?.kindSymbol ?? "folder.fill")
                    } else if showsIcon, let category = group.category {
                        Image(systemName: category.symbol)
                            .font(.system(size: 10, weight: .semibold))
                            .foregroundStyle(DesignTokens.Colors.textSecondary)
                            .frame(width: 14)
                            .padding(.trailing, 5)
                    }
                    title(size: 12, width: max(0, availableWidth - (showsIcon ? 19 : 0)),
                          height: max(0, availableHeight - SweepTileLabel.sizeLineHeight - 2))
                }
                ViewThatFits(in: .horizontal) {
                    Text(sizeText)
                        .font(DesignTokens.TypeSize.metadataFont.monospacedDigit())
                        .foregroundStyle(DesignTokens.Colors.textPrimary)
                        .fixedSize()
                    Color.clear.frame(width: 0, height: 0)
                }
            }
        case .name:
            title(size: 11, width: availableWidth, height: availableHeight)
        case .size:
            ViewThatFits(in: .horizontal) {
                Text(sizeText)
                    .font(.system(size: 10, weight: .medium).monospacedDigit())
                    .foregroundStyle(DesignTokens.Colors.textPrimary)
                    .fixedSize()
                Color.clear.frame(width: 0, height: 0)
            }
        case .none:
            EmptyView()
        }
    }

    private func title(size: CGFloat, width: CGFloat, height: CGFloat) -> some View {
        SweepWrappedTileName(
            name: group.title, fontSize: size, color: DesignTokens.Colors.textPrimary,
            availableWidth: width, availableHeight: height)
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
    @Environment(\.colorSchemeContrast) private var contrast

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
            Button(action: onActivate) {
                ZStack(alignment: .topLeading) {
                    shape.fill(
                        DesignTokens.Colors.textTertiary.opacity(
                            isHighlighted ? 0.20 : (contrast == .increased ? 0.16 : 0.09)))
                    if SweepTileLabel.layout(for: size, reservesBadge: false).content == .nameAndSize {
                        VStack(alignment: .leading, spacing: 2) {
                            ViewThatFits(in: .horizontal) {
                                Text(title).fixedSize()
                                Text(String(localized: "其余")).fixedSize()
                            }
                            .font(.system(size: 12, weight: .semibold))
                            .foregroundStyle(DesignTokens.Colors.textSecondary)
                            ViewThatFits(in: .horizontal) {
                                Text(sizeText).fixedSize()
                                Color.clear.frame(width: 0, height: 0)
                            }
                            .font(DesignTokens.TypeSize.metadataFont.monospacedDigit())
                            .foregroundStyle(DesignTokens.Colors.textTertiary)
                        }
                        .padding(SweepTileLabel.padding)
                    }
                }
                .clipShape(shape)
                .overlay {
                    if isKeyboardFocused {
                        shape.strokeBorder(DesignTokens.Colors.accentFill, lineWidth: DesignTokens.Focus.ringWidth)
                    } else if isHighlighted || isExpanded {
                        shape.strokeBorder(DesignTokens.Colors.textSecondary, lineWidth: contrast == .increased ? 2 : 1)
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
    let groups: [SweepGroup]
    let pointer: SweepGroupPointer?
    let total: Int64?
    let byOwner: Bool

    private var pointedGroup: SweepGroup.Key? {
        guard let pointer, case .group(let key) = pointer.target else { return nil }
        return key
    }

    var body: some View {
        HStack(spacing: DesignTokens.Spacing.x2) {
            if let pointedGroup, let rank = groups.firstIndex(where: { $0.id == pointedGroup }) {
                let group = groups[rank]
                RoundedRectangle(cornerRadius: 2, style: .continuous)
                    .fill(SweepGroupMap.rowTint(in: groups, at: rank))
                    .frame(width: 8, height: 8)
                Text(group.title)
                    .foregroundStyle(DesignTokens.Colors.textPrimary)
                    .lineLimit(1)
                Spacer(minLength: DesignTokens.Spacing.x2)
                Text(String(localized: "\(group.nodes.count) 处位置", locale: SweepFormat.pluralLocale()))
                    .foregroundStyle(DesignTokens.Colors.textTertiary)
                    .fixedSize()
                Text(group.allocated == 0 && group.unknownCount > 0
                    ? "—" : (group.isLowerBound ? "≥ \(SweepFormat.bytes(group.allocated))" : SweepFormat.bytes(group.allocated)))
                    .monospacedDigit()
                    .foregroundStyle(group.allocated == 0 && group.unknownCount > 0
                        ? DesignTokens.Colors.textTertiary : DesignTokens.Colors.textPrimary)
                    .fixedSize()
                if let share = SweepFormat.share(group.allocated, of: total) {
                    Text(String(localized: "占扫描 \(share)"))
                        .monospacedDigit()
                        .foregroundStyle(DesignTokens.Colors.textTertiary)
                        .fixedSize()
                }
            } else if pointer?.target == .rest {
                let rest = groups.filter { $0.allocated > 0 }.dropFirst(SweepGroupMap.tileLimit - 1)
                let amount = rest.reduce(Int64(0)) { total, group in
                    let (sum, overflow) = total.addingReportingOverflow(group.allocated)
                    return overflow ? .max : sum
                }
                let size = SweepFormat.bytes(amount)
                ViewThatFits(in: .horizontal) {
                    Text(byOwner
                        ? String(localized: "其余 \(rest.count) 个应用", locale: SweepFormat.pluralLocale())
                        : String(localized: "其余 \(rest.count) 类", locale: SweepFormat.pluralLocale()))
                        .fixedSize()
                    Text(String(localized: "其余")).fixedSize()
                }
                .foregroundStyle(DesignTokens.Colors.textPrimary)
                Spacer(minLength: DesignTokens.Spacing.x2)
                Text(rest.contains(where: \.isLowerBound) ? "≥ \(size)" : size)
                    .monospacedDigit()
                    .foregroundStyle(DesignTokens.Colors.textPrimary)
                    .fixedSize()
            } else {
                Text(byOwner
                    ? String(localized: "指向应用查看占用；方向键移动，回车展开，空格选择。")
                    : String(localized: "指向类别查看占用；方向键移动，回车展开，空格选择。"))
                    .foregroundStyle(DesignTokens.Colors.textTertiary)
                    .lineLimit(1)
                Spacer(minLength: 0)
            }
        }
        .font(DesignTokens.TypeSize.metadataFont)
        .frame(height: 18)
        .accessibilityHidden(true)
    }
}
