import AppKit
import HalcyonCore
import HalcyonPlatform
import HalcyonUI
import SwiftUI

/// The map is one keyboard stop; its tiles and the adjacent list share one pointer.
struct SweepTreemapView: View {
    let root: SweepNode
    @ObservedObject var model: SweepViewModel
    @Binding var pointer: SweepMapPointer?
    var onRevealRest: () -> Void = {}
    var snapshot: SweepMapSnapshot? = nil
    var isPreview = false
    var usesDeferredSnapshot = false
    var allowsNavigation: Bool
    var allowsSelection: Bool
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.sweepService) private var service
    @FocusState private var mapFocused: Bool
    private enum NavigationDirection { case none, entering, returning }

    @State private var shownPath: [SweepNode.ID] = []
    @State private var navigationOriginPath: [SweepNode.ID] = []
    @State private var navigationDirection: NavigationDirection = .none
    @State private var displayedSnapshotLevel: SweepNode?
    @State private var pointerLocation = SweepMapPointerLocation()
    @State private var explanation: SweepSelectionExplanation?
    @State private var explanationPointer: SweepMapPointer?
    @State private var suppressedPointer: SweepMapPointer?
    @State private var explanationGeneration = 0
    @State private var navigationSnapshots: [SweepNode.ID: SweepMapNavigationSnapshot] = [:]
    @State private var pendingKeyboardItem: SweepNode.ID?
    @State private var hasRevealedInitialMap = false

    private var node: SweepNode { model.currentNode ?? root }

    var body: some View {
        let currentLevel = node
        GeometryReader { geometry in
            let level = displayLevel(for: snapshot, in: geometry.size, current: currentLevel)
            let bounds = CGRect(origin: .zero, size: geometry.size)
            let renderedSnapshot = snapshotForRendering(in: geometry.size, level: level)
            let isPreviewSnapshot = renderedSnapshot.map(Self.isPreviewSource) ?? false
            let showsPendingFolderContents = isPreview
                && level.kind == .folder
                && level.children.isEmpty
                && level.itemCount > 1
            ZStack(alignment: .topLeading) {
                if showsPendingFolderContents {
                    mapMessage(
                        String(localized: "这个文件夹的内容会在扫描完成后展开。"),
                        label: String(localized: "这个文件夹的内容会在扫描完成后展开。"))
                } else if let renderedSnapshot, renderedSnapshot.tiles.isEmpty {
                    mapMessage(
                        String(localized: "没有可计量大小的项目；未知大小仍保留在下方列表。"),
                        label: String(localized: "当前层没有可计量大小的项目"))
                } else if let renderedSnapshot {
                    renderedLevel(
                        renderedSnapshot, level: level, bounds: bounds, isPreviewSnapshot: isPreviewSnapshot)
                } else {
                    Text(String(localized: "正在准备空间分布…"))
                        .font(DesignTokens.TypeSize.metadataFont)
                        .foregroundStyle(DesignTokens.Colors.textTertiary)
                        .frame(maxWidth: .infinity, maxHeight: .infinity)
                        .accessibilityHidden(true)
                }
            }
            .contentShape(Rectangle())
            .focusable()
            .focused($mapFocused)
            .onChange(of: mapFocused) { focused in
                guard focused, NSApp.currentEvent?.type != .leftMouseDown,
                      NSApp.currentEvent?.type != .leftMouseUp,
                      let renderedSnapshot else { return }
                if let pointer, pointer.source == .keyboard,
                   renderedSnapshot.tiles.contains(where: { $0.id == pointer.node }) {
                    suppressedPointer = nil
                    return
                }
                guard let first = SweepMapKeyboard.initialTarget(in: renderedSnapshot.tiles) else { return }
                withAnimation(DesignTokens.Motion.animation(for: .hoverIn, reduceMotion: reduceMotion)) {
                    pointer = SweepMapPointer(node: first, source: .keyboard)
                    suppressedPointer = nil
                }
            }
            .onContinuousHover(coordinateSpace: .local) { phase in
                guard let renderedSnapshot else {
                    if case .ended = phase, pointer?.source == .pointer { pointer = nil }
                    return
                }
                switch phase {
                case .active(let location):
                    pointerLocation.value = location
                    let next = SweepMapHitTest.pointer(at: location, in: renderedSnapshot)
                    if let suppressedPointer, suppressedPointer == next { self.suppressedPointer = nil }
                    if pointer != next {
                        withAnimation(DesignTokens.Motion.animation(for: .hoverIn, reduceMotion: reduceMotion)) {
                            pointer = next
                            suppressedPointer = nil
                        }
                    }
                case .ended:
                    pointerLocation.value = nil
                    if pointer?.source == .pointer {
                        withAnimation(DesignTokens.Motion.animation(for: .hoverOut, reduceMotion: reduceMotion)) {
                            pointer = nil
                        }
                    }
                }
            }
            .accessibilityElement(children: .contain)
            .accessibilityLabel(String(localized: "空间分布图"))
            .accessibilityValue(mapAccessibilityValue(level: level, pending: showsPendingFolderContents))
            .modifier(SweepMapKeyboardHandling { key in
                perform(key, snapshot: renderedSnapshot)
            })
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .onAppear {
            let path = model.path.map(\.id)
            shownPath = path
            navigationOriginPath = path
            remember(snapshot)
        }
        .onChange(of: model.path.map(\.id)) { path in
            navigationOriginPath = shownPath
            if path.count > shownPath.count {
                navigationDirection = .entering
            } else if path.count < shownPath.count {
                navigationDirection = .returning
            } else {
                navigationDirection = .none
            }
            shownPath = path
            if pointer?.source != .keyboard {
                pointer = nil
            } else {
                normalizeKeyboardPointer()
            }
        }
        .onChange(of: snapshot?.key) { _ in
            remember(snapshot)
            normalizeKeyboardPointer()
            if let snapshot, matchesCurrentSnapshot(snapshot) {
                navigationOriginPath = model.path.map(\.id)
                navigationDirection = .none
            }
        }
        .task(id: explanationGeneration) {
            guard explanationPointer != nil else { return }
            try? await Task.sleep(nanoseconds: 3_000_000_000)
            guard !Task.isCancelled else { return }
            suppressedPointer = explanationPointer
            explanation = nil
            explanationPointer = nil
        }
    }

    private func activate(_ node: SweepNode) {
        guard allowsNavigation || allowsSelection else { return }
        if node.kind == .aggregate {
            if node.children.isEmpty {
                explainFromClick(node)
            } else if allowsNavigation {
                withAnimation(SweepMapMotion.geometryAnimation(reduceMotion: reduceMotion)) {
                    onRevealRest()
                }
            }
        } else if node.isDrillable {
            guard allowsNavigation else { return }
            withAnimation(SweepMapMotion.geometryAnimation(reduceMotion: reduceMotion)) {
                if pointer?.source != .keyboard { pointer = nil }
                _ = model.drill(into: node, using: service)
            }
        } else {
            switch selectionState(for: node) {
            case .selectable where !model.isBusy, .selected where !model.isBusy:
                withAnimation(DesignTokens.Motion.animation(for: .standard, reduceMotion: reduceMotion)) {
                    model.setSelected(selectionState(for: node) == .selectable, node: node)
                }
            default:
                explainFromClick(node)
            }
        }
    }

    private func explainFromClick(_ node: SweepNode) {
        guard let reason = SweepSelectionExplanation.reason(for: node, state: selectionState(for: node)) else { return }
        pointerLocation.value = nil
        pointer = SweepMapPointer(node: node.id, source: .pointer)
        showExplanation(reason)
    }

    private func selectionState(for node: SweepNode) -> SweepViewModel.NodeSelectionState {
        allowsSelection ? model.selectionState(for: node) : .unavailable(.preview)
    }

    private func showExplanation(_ reason: SweepSelectionExplanation) {
        suppressedPointer = nil
        explanation = reason
        explanationPointer = pointer
        explanationGeneration += 1
    }

    private static func isPreviewSource(_ snapshot: SweepMapSnapshot) -> Bool {
        if case .preview = snapshot.key.source { return true }
        return false
    }

    private func perform(_ key: SweepMapKey, snapshot: SweepMapSnapshot?) {
        let isBack = key == .back
        let canGoBack = allowsNavigation && (!model.path.isEmpty || model.isExpandingDirectory)
        guard isBack ? canGoBack : (snapshot != nil && (allowsNavigation || allowsSelection)) else { return }
        suppressedPointer = nil
        explanation = nil
        explanationPointer = nil
        explanationGeneration += 1
        if let current = pointer, current.source != .keyboard {
            pointer = SweepMapPointer(node: current.node, child: current.child, source: .keyboard)
        }
        let tiles = snapshot?.tiles ?? []
        let command = SweepMapKeyboard.command(
            for: key, pointer: pointer, tiles: tiles,
            canGoBack: canGoBack,
            state: { selectionState(for: $0) })
        switch command {
        case .point(let id):
            pendingKeyboardItem = nil
            withAnimation(DesignTokens.Motion.animation(for: .hoverIn, reduceMotion: reduceMotion)) {
                pointer = SweepMapPointer(node: id, source: .keyboard)
            }
        case .drill(let target, let then):
            guard allowsNavigation else { return }
            pendingKeyboardItem = pointer?.source == .keyboard ? then : nil
            withAnimation(SweepMapMotion.geometryAnimation(reduceMotion: reduceMotion)) {
                _ = model.drill(into: target, using: service)
            }
        case .select(let target):
            guard allowsSelection, !model.isBusy else { return }
            withAnimation(DesignTokens.Motion.animation(for: .standard, reduceMotion: reduceMotion)) {
                model.setSelected(true, node: target)
            }
        case .deselect(let target):
            guard allowsSelection, !model.isBusy else { return }
            withAnimation(DesignTokens.Motion.animation(for: .standard, reduceMotion: reduceMotion)) {
                model.setSelected(false, node: target)
            }
        case .explain(let reason):
            showExplanation(reason)
        case .revealRest:
            guard allowsNavigation else { return }
            withAnimation(SweepMapMotion.geometryAnimation(reduceMotion: reduceMotion)) {
                onRevealRest()
            }
        case .back:
            guard allowsNavigation else { return }
            withAnimation(SweepMapMotion.geometryAnimation(reduceMotion: reduceMotion)) {
                if let left = model.goBack() {
                    pendingKeyboardItem = left
                    pointer = SweepMapPointer(node: left, source: .keyboard)
                } else if model.isExpandingDirectory {
                    model.cancelDirectoryExpansion()
                }
            }
        case .none:
            break
        }
    }

    private func tooltipTarget(
        for pointer: SweepMapPointer, snapshot: SweepMapSnapshot
    ) -> (node: SweepNode, frame: CGRect, color: Color, isPreview: Bool)? {
        guard let tile = snapshot.tiles.first(where: { $0.id == pointer.node }) else { return nil }
        let frame = SweepTileGeometry.visualFrame(of: tile.rect)
        let color = snapshot.hues[tile.id].map(SweepMapPalette.hue) ?? DesignTokens.Colors.textTertiary
        if let childID = pointer.child {
            if let preview = snapshot.preview(for: tile.id),
               let child = preview.tiles.first(where: { $0.id == childID }) {
                let childFrame = SweepTileGeometry.visualFrame(of: child.rect)
                    .offsetBy(dx: frame.minX + preview.rect.minX, dy: frame.minY + preview.rect.minY)
                return (
                    child.node, childFrame,
                    SweepMapPalette.isNeutral(child.node) ? DesignTokens.Colors.textTertiary : color, true)
            }
            if let child = tile.node.children.first(where: { $0.id == childID }) {
                return (child, frame, color, false)
            }
        }
        return (tile.node, frame, color, false)
    }

    private func transition(in bounds: CGRect) -> AnyTransition {
        guard !reduceMotion, bounds.width > 0, bounds.height > 0 else { return .opacity }
        switch navigationDirection {
        case .entering:
            guard let current = model.path.last else { return .opacity }
            let parent = model.path.dropLast().last ?? root
            guard let cell = navigationSnapshot(for: parent.id)?.rect(for: current.id) else { return .opacity }
            let tile = SweepTileGeometry.visualFrame(of: cell)
            let anchor = anchor(of: tile, in: bounds)
            return .asymmetric(
                insertion: levelScaleTransition(
                    x: max(0.01, min(1, tile.width / bounds.width)),
                    y: max(0.01, min(1, tile.height / bounds.height)), anchor: anchor)
                    .combined(with: .opacity),
                removal: levelScaleTransition(
                    x: bounds.width / max(tile.width, 1),
                    y: bounds.height / max(tile.height, 1), anchor: anchor)
                    .combined(with: .opacity))
        case .returning:
            let depth = model.path.count
            guard navigationOriginPath.indices.contains(depth) else { return .opacity }
            let cameFrom = navigationOriginPath[depth]
            guard let cell = navigationSnapshot(for: node.id)?.rect(for: cameFrom) else { return .opacity }
            let tile = SweepTileGeometry.visualFrame(of: cell)
            let anchor = anchor(of: tile, in: bounds)
            return .asymmetric(
                insertion: levelScaleTransition(
                    x: bounds.width / max(tile.width, 1),
                    y: bounds.height / max(tile.height, 1), anchor: anchor)
                    .combined(with: .opacity),
                removal: levelScaleTransition(
                    x: max(0.01, min(1, tile.width / bounds.width)),
                    y: max(0.01, min(1, tile.height / bounds.height)), anchor: anchor)
                    .combined(with: .opacity))
        case .none:
            return .opacity
        }
    }

    private func levelScaleTransition(x: CGFloat, y: CGFloat, anchor: UnitPoint) -> AnyTransition {
        .modifier(
            active: SweepMapScaleTransition(scaleX: x, scaleY: y, anchor: anchor),
            identity: SweepMapScaleTransition(scaleX: 1, scaleY: 1, anchor: anchor))
    }

    private func displayLevel(
        for snapshot: SweepMapSnapshot?, in size: CGSize, current: SweepNode
    ) -> SweepNode {
        guard let snapshot, !matchesCurrentSnapshot(snapshot, in: size),
              snapshot.key.rootID == root.id, snapshot.key.size == size,
              let displayedSnapshotLevel, displayedSnapshotLevel.id == snapshot.key.levelID
        else { return current }
        return displayedSnapshotLevel
    }

    private func renderedLevel(
        _ renderedSnapshot: SweepMapSnapshot, level: SweepNode, bounds: CGRect, isPreviewSnapshot: Bool
    ) -> some View {
        let initialScale: CGFloat = reduceMotion || isPreviewSnapshot || hasRevealedInitialMap ? 1 : 0.97
        return SweepTreemapLevel(
            tiles: renderedSnapshot.tiles, hues: renderedSnapshot.hues,
            previews: renderedSnapshot.previews, level: level, size: bounds.size,
            model: model, pointer: pointer, keyboardFocused: mapFocused,
            isPreview: isPreview, isPreviewSnapshot: isPreviewSnapshot,
            allowsNavigation: allowsNavigation, allowsSelection: allowsSelection, activate: activate)
            .id(level.id)
            .transition(transition(in: bounds))
            .scaleEffect(initialScale, anchor: .center)
            .opacity(hasRevealedInitialMap ? 1 : 0)
            .frame(width: bounds.width, height: bounds.height, alignment: .topLeading)
            .clipped()
            .overlay(alignment: .topLeading) {
                if let pointer, suppressedPointer != pointer,
                   let target = tooltipTarget(for: pointer, snapshot: renderedSnapshot) {
                    SweepMapFloatingTooltip(
                        location: pointerLocation, pointer: pointer, node: target.node,
                        color: target.color, targetFrame: target.frame, bounds: bounds,
                        referenceAllocated: level.allocated,
                        selectionState: selectionState(for: target.node),
                        explanation: explanationPointer == pointer ? explanation : nil,
                        isPreview: target.isPreview)
                        .id(target.node.id)
                        .transition(.opacity)
                        .allowsHitTesting(false)
                        .accessibilityHidden(true)
                }
            }
            .onAppear { revealInitialMapIfNeeded() }
    }

    private func mapAccessibilityValue(level: SweepNode, pending: Bool) -> String {
        if pending { return String(localized: "这个文件夹的内容会在扫描完成后展开。") }
        let name = level.displayName
        let count = level.children.count
        return String(localized: "\(name)，\(count) 项", locale: SweepFormat.pluralLocale())
    }

    private func matchesCurrentSnapshot(_ snapshot: SweepMapSnapshot, in size: CGSize? = nil) -> Bool {
        let expectedSource: SweepMapSnapshot.Source = isPreview
            ? .preview(model.resultTreeRevision)
            : .result(model.resultTreeRevision)
        return snapshot.key.rootID == root.id
            && snapshot.key.levelID == node.id
            && snapshot.key.path == model.path.map(\.id)
            && (size == nil || snapshot.key.size == size)
            && (snapshot.key.source == expectedSource || snapshot.key.source == .standalone)
    }
    private func mapMessage(_ text: String, label: String) -> some View {
        Text(text)
            .font(DesignTokens.TypeSize.bodyFont)
            .foregroundStyle(DesignTokens.Colors.textSecondary)
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .background(
                DesignTokens.Colors.hoverFill,
                in: RoundedRectangle(cornerRadius: DesignTokens.Corner.control, style: .continuous))
            .accessibilityLabel(label)
    }

    private func snapshotForRendering(in size: CGSize, level: SweepNode) -> SweepMapSnapshot? {
        if let snapshot, snapshot.key.levelID == level.id, snapshot.key.size == size {
            return snapshot
        }
        guard !usesDeferredSnapshot else { return nil }
        let path = model.path
        return SweepMapSnapshot.make(
            root: root, level: level, size: size, path: path, source: .standalone)
    }

    private func remember(_ snapshot: SweepMapSnapshot?) {
        guard let snapshot else { return }
        navigationSnapshots[snapshot.key.levelID] = snapshot.navigation
        if snapshot.key.levelID == node.id {
            displayedSnapshotLevel = node
        }
    }

    private func revealInitialMapIfNeeded() {
        guard !hasRevealedInitialMap else { return }
        withAnimation(DesignTokens.Motion.animation(for: .standard, reduceMotion: reduceMotion)) {
            hasRevealedInitialMap = true
        }
    }
    private func navigationSnapshot(for levelID: SweepNode.ID) -> SweepMapNavigationSnapshot? {
        guard let source = snapshot?.key.source,
              let navigation = navigationSnapshots[levelID],
              navigation.rootID == root.id,
              Self.sameSource(navigation.source, source)
        else { return nil }
        return navigation
    }

    private func normalizeKeyboardPointer() {
        guard let snapshot, snapshot.key.levelID == node.id else { return }
        switch snapshot.key.source {
        case .preview(_):
            guard isPreview else { return }
        case .result(_), .standalone:
            guard !isPreview else { return }
        }
        guard let current = pointer, current.source == .keyboard else { return }
        if snapshot.tiles.contains(where: { $0.id == current.node }) {
            pendingKeyboardItem = nil
            return
        }
        let target = pendingKeyboardItem ?? current.node
        pointer = snapshot.navigation.pointer(for: target, source: .keyboard)
            ?? SweepMapKeyboard.initialTarget(in: snapshot.tiles).map {
                SweepMapPointer(node: $0, source: .keyboard)
            }
        pendingKeyboardItem = nil
    }

    private static func sameSource(
        _ left: SweepMapSnapshot.Source, _ right: SweepMapSnapshot.Source
    ) -> Bool {
        switch (left, right) {
        case (.result(_), .result(_)), (.standalone, .standalone):
            true
        case (.preview(let left), .preview(let right)):
            left == right
        default:
            false
        }
    }

    private func anchor(of rect: CGRect, in bounds: CGRect) -> UnitPoint {
        UnitPoint(x: rect.midX / bounds.width, y: rect.midY / bounds.height)
    }
}

/// `scaleEffect` is itself animatable, so the transition interpolates without extra conformance.
private struct SweepMapScaleTransition: ViewModifier {
    let scaleX: CGFloat
    let scaleY: CGFloat
    let anchor: UnitPoint

    func body(content: Content) -> some View {
        content.scaleEffect(x: scaleX, y: scaleY, anchor: anchor)
    }
}

/// Pointer movement updates only the floating label, not every tile in the map.
@MainActor
private final class SweepMapPointerLocation: ObservableObject {
    @Published var value: CGPoint?
}

private struct SweepMapFloatingTooltip: View {
    @ObservedObject var location: SweepMapPointerLocation
    let pointer: SweepMapPointer
    let node: SweepNode
    let color: Color
    let targetFrame: CGRect
    let bounds: CGRect
    let referenceAllocated: Int64?
    let selectionState: SweepViewModel.NodeSelectionState
    let explanation: SweepSelectionExplanation?
    let isPreview: Bool
    var body: some View {
        SweepMapTooltipLayout(pointer: pointer, location: location.value, targetFrame: targetFrame) {
            SweepMapTooltip(
                node: node, color: color, referenceAllocated: referenceAllocated,
                selectionState: selectionState, explanation: explanation, isPreview: isPreview)
                .frame(width: max(0, min(280, bounds.width - 16)))
                .fixedSize(horizontal: false, vertical: true)
        }
        .frame(width: bounds.width, height: bounds.height, alignment: .topLeading)
    }
}

/// Measures before placement, so the first rendered frame already flips a full-height tooltip.
private struct SweepMapTooltipLayout: Layout {
    let pointer: SweepMapPointer
    let location: CGPoint?
    let targetFrame: CGRect

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        CGSize(width: proposal.width ?? 0, height: proposal.height ?? 0)
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        guard let tooltip = subviews.first else { return }
        let width = max(0, min(280, bounds.width - 16))
        let tooltipProposal = ProposedViewSize(width: width, height: nil)
        let size = tooltip.sizeThatFits(tooltipProposal)
        let x: CGFloat
        let y: CGFloat
        if pointer.source == .pointer, let location {
            x = location.x + 14 + size.width <= bounds.width - 8
                ? location.x + 14 : location.x - 14 - size.width
            y = location.y + 18 + size.height <= bounds.height - 8
                ? location.y + 18 : location.y - 18 - size.height
        } else {
            x = targetFrame.maxX + 8 + size.width <= bounds.width - 8
                ? targetFrame.maxX + 8 : targetFrame.minX - 8 - size.width
            let centered = targetFrame.midY - size.height / 2
            y = centered + size.height <= bounds.height - 8
                ? centered : targetFrame.minY - 8 - size.height
        }
        let origin = CGPoint(
            x: bounds.minX + min(max(8, x), max(8, bounds.width - size.width - 8)),
            y: bounds.minY + min(max(8, y), max(8, bounds.height - size.height - 8)))
        tooltip.place(at: origin, anchor: .topLeading, proposal: tooltipProposal)
    }
}

private struct SweepMapKeyboardHandling: ViewModifier {
    let perform: (SweepMapKey) -> Void

    @ViewBuilder
    func body(content: Content) -> some View {
        if #available(macOS 14.0, *) {
            content
                .focusEffectDisabled()
                .onKeyPress(phases: [.down, .repeat]) { press in
                    guard !press.modifiers.contains(.control), !press.modifiers.contains(.option) else { return .ignored }
                    let command = press.modifiers.contains(.command)
                    let key: SweepMapKey
                    switch press.key {
                    case .upArrow: key = command ? .back : .move(.up)
                    case .downArrow: key = command ? .open : .move(.down)
                    case .leftArrow where !command: key = .move(.left)
                    case .rightArrow where !command: key = .move(.right)
                    case .return where !command: key = .open
                    case .space where !command: key = .toggle
                    case .escape where !command: key = .back
                    default: return .ignored
                    }
                    perform(key)
                    return .handled
                }
        } else {
            content
                .onMoveCommand { direction in
                    let command = NSApp.currentEvent?.modifierFlags.contains(.command) == true
                    switch direction {
                    case .up: perform(command ? .back : .move(.up))
                    case .down: perform(command ? .open : .move(.down))
                    case .left where !command: perform(.move(.left))
                    case .right where !command: perform(.move(.right))
                    default: break
                    }
                }
                .onExitCommand { perform(.back) }
                .onCommand(#selector(NSResponder.insertNewline(_:))) { perform(.open) }
                .onCommand(#selector(NSResponder.moveToBeginningOfDocument(_:))) { perform(.back) }
                .onCommand(#selector(NSResponder.moveToEndOfDocument(_:))) { perform(.open) }
        }
    }
}

private struct SweepTreemapLevel: View {
    let tiles: [SweepMapTile]
    let hues: [SweepNode.ID: Int]
    let previews: [SweepNode.ID: SweepMapSnapshot.Preview]
    let level: SweepNode
    let size: CGSize
    @ObservedObject var model: SweepViewModel
    let pointer: SweepMapPointer?
    let keyboardFocused: Bool
    let isPreview: Bool
    let isPreviewSnapshot: Bool
    let allowsNavigation: Bool
    let allowsSelection: Bool
    let activate: (SweepNode) -> Void

    var body: some View {
        ZStack(alignment: .topLeading) {
            ForEach(tiles) { tile in
                SweepTreemapAnimatedTile(
                    tile: tile, hue: hues[tile.id], referenceAllocated: level.allocated,
                    preview: previews[tile.id], model: model, pointer: pointer,
                    keyboardFocused: keyboardFocused, isPreview: isPreview,
                    isPreviewSnapshot: isPreviewSnapshot,
                    allowsNavigation: allowsNavigation, allowsSelection: allowsSelection,
                    activate: activate)
            }
        }
        .frame(width: size.width, height: size.height, alignment: .topLeading)
    }
}

private struct SweepTreemapAnimatedTile: View {
    let tile: SweepMapTile
    let hue: Int?
    let referenceAllocated: Int64?
    let preview: SweepMapSnapshot.Preview?
    @ObservedObject var model: SweepViewModel
    let pointer: SweepMapPointer?
    let keyboardFocused: Bool
    let isPreview: Bool
    let isPreviewSnapshot: Bool
    let allowsNavigation: Bool
    let allowsSelection: Bool
    let activate: (SweepNode) -> Void
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        let frame = SweepTileGeometry.visualFrame(of: tile.rect)
        SweepTreemapTile(
            node: tile.node, hue: hue, referenceAllocated: referenceAllocated,
            preview: preview, model: model, pointer: pointer,
            keyboardFocused: keyboardFocused, isPreview: isPreview,
            allowsNavigation: allowsNavigation, allowsSelection: allowsSelection,
            activate: activate)
            .frame(width: frame.width, height: frame.height)
            .position(x: frame.midX, y: frame.midY)
            .animation(
                isPreviewSnapshot ? nil : SweepMapMotion.geometryAnimation(reduceMotion: reduceMotion),
                value: tile.rect)
            .transition(isPreviewSnapshot
                ? .opacity.animation(DesignTokens.Motion.animation(for: .quick, reduceMotion: reduceMotion))
                : SweepMapMotion.tileTransition(reduceMotion: reduceMotion))
    }
}

private struct SweepTreemapTile: View {
    let node: SweepNode
    let hue: Int?
    let referenceAllocated: Int64?
    let preview: SweepMapSnapshot.Preview?
    @ObservedObject var model: SweepViewModel
    let pointer: SweepMapPointer?
    let keyboardFocused: Bool
    let isPreview: Bool
    let allowsNavigation: Bool
    let allowsSelection: Bool
    let activate: (SweepNode) -> Void
    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.colorSchemeContrast) private var contrast
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    private var selectionState: SweepViewModel.NodeSelectionState {
        allowsSelection ? model.selectionState(for: node) : .unavailable(.preview)
    }
    private var sizeLabel: SweepSizeLabel { SweepFormat.size(node.usage, isComplete: node.isComplete) }
    private var isPointed: Bool { pointer?.highlights(node.id) == true }
    private var pointedChild: SweepNode.ID? { isPointed ? pointer?.child : nil }

    var body: some View {
        GeometryReader { geometry in
            let size = geometry.size
            let showsBadge = size.width >= 40 && size.height >= 28
            let selectionBadge = showsBadge && reservesBadge
            let warningBadge = showsBadge && riskReserve > 0
            let label = SweepTileLabel.layout(
                for: size, selectionMark: selectionBadge, warningMark: warningBadge,
                name: SweepTileLabel.tileName(for: node), hasOwner: node.owner != nil)
            ZStack(alignment: .topTrailing) {
                Button { activate(node) } label: {
                    tileFace(size: size, preview: preview, label: label)
                }
                .buttonStyle(.plain)
                .disabled(!allowsNavigation && !allowsSelection)
                .focusable(false)
                .modifier(SweepTileAccessibility(
                    node: node, state: selectionState, referenceAllocated: referenceAllocated,
                    isPreview: isPreview, allowsNavigation: allowsNavigation,
                    allowsSelection: allowsSelection,
                    activate: { activate(node) }, toggle: { setSelected(!isSelected) }))

                if showsBadge {
                    indicator(
                        showsStatus: label.content == .nameAndSize || label.content == .name,
                        compact: size.width < 49)
                        .padding(size.width < 49 ? 1 : 5)
                        .accessibilityHidden(true)
                }
            }
        }
    }

    private func tileFace(
        size: CGSize, preview: SweepMapSnapshot.Preview?, label: SweepTileLabel
    ) -> some View {
        let shape = RoundedRectangle(cornerRadius: SweepTileGeometry.cornerRadius(for: size), style: .continuous)
        let labelPadding: CGFloat = label.prominence == .standard ? SweepTileLabel.padding : 10
        return ZStack(alignment: .topLeading) {
            shape.fill(fillColor(framing: preview != nil))
            if node.safety == .protectedReadOnly, hue != nil {
                SweepHatch().stroke(
                    DesignTokens.Colors.surface.opacity(SweepMapTone.hatch(colorScheme, contrast: contrast)), lineWidth: 1)
            }

            if let preview, let hue {
                SweepTreemapPreview(
                    node: node, hue: SweepMapPalette.hue(hue), pointedChild: pointedChild,
                    size: preview.rect.size, tiles: preview.tiles, nested: preview.nested, model: model,
                    allowsSelection: allowsSelection, isNested: false)
                    .offset(x: preview.rect.minX, y: preview.rect.minY)
                    .allowsHitTesting(false)
                    .accessibilityHidden(true)
            }

            let showsBadge = size.width >= 40 && size.height >= 28
            let trailingReserve = label.clearance == .trailing && showsBadge
                ? (reservesBadge ? SweepTileLabel.badgeReserve : 0) + riskReserve : 0
            let besideMark = size.width - labelPadding * 2 - trailingReserve
            let labelWidth = max(0, size.width - labelPadding * 2 - trailingReserve)
            let labelHeight = max(0, (preview?.rect.minY ?? size.height) - labelPadding * 2
                - (label.clearance == .top ? SweepTileLabel.badgeHeight - 4 : 0))
            SweepTileLabels(
                node: node, sizeText: sizeLabel.text, content: label.content, prominence: label.prominence,
                strikes: isRemoved, showsOwnerIcon: besideMark >= 64,
                availableWidth: labelWidth, availableHeight: labelHeight)
                .padding(labelPadding)
                .padding(.trailing, trailingReserve)
                .padding(.top, label.clearance == .top ? SweepTileLabel.badgeHeight - 4 : 0)
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
                .transaction { $0.animation = nil }
                .contentTransition(.identity)

            if isRemoved, size.width >= 56, size.height >= 44 {
                Text(String(localized: "已移除"))
                    .font(DesignTokens.TypeSize.metadataFont)
                    .foregroundStyle(DesignTokens.Colors.textPrimary)
                    .lineLimit(1)
                    .padding(SweepTileLabel.padding)
                    .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .bottomLeading)
            }
        }
        .clipShape(shape)
.overlay {
            if isSelected {
                shape.fill(DesignTokens.Colors.accentFill.opacity(contrast == .increased ? 0.14 : 0.06))
            }
        }
        .overlay {
            if case .aggregate = node.kind {
                shape.inset(by: 1).strokeBorder(DesignTokens.Colors.hairline, lineWidth: 1)
            } else if !node.isComplete, size.width >= 40, size.height >= 28 {
                shape.inset(by: 1).strokeBorder(
                    DesignTokens.Colors.textSecondary.opacity(contrast == .increased ? 1 : 0.5),
                    style: StrokeStyle(lineWidth: 1, dash: [3, 3]))
            } else if node.isComplete, contrast == .increased {
                shape.strokeBorder(DesignTokens.Colors.hairline, lineWidth: 1)
            }
        }
        .overlay {
            if isPointed, pointer?.source == .keyboard, keyboardFocused {
                shape.strokeBorder(DesignTokens.Colors.accentFill, lineWidth: DesignTokens.Focus.ringWidth)
                    .transition(SweepMapMotion.hoverTransition(reduceMotion: reduceMotion))
            } else if isSelected {
                shape.strokeBorder(DesignTokens.Colors.accentFill, lineWidth: 2)
                    .transition(SweepMapMotion.selectionMarkTransition(reduceMotion: reduceMotion))
            } else if isPointed, pointedChild == nil || node.kind == .aggregate {
                shape.strokeBorder(strokeColor, lineWidth: 1.5)
                    .transition(SweepMapMotion.hoverTransition(reduceMotion: reduceMotion))
            }
        }
        .contentShape(shape)
    }

    private var strokeColor: Color {
        guard let hue, !isRemoved else { return DesignTokens.Colors.textTertiary }
        return SweepMapPalette.hue(hue)
    }

    private func fillColor(framing: Bool) -> Color {
        guard let hue else {
            let base = (node.kind == .aggregate ? 0.09 : 0.15) + (contrast == .increased ? 0.14 : 0)
            let fill = isPointed ? max(base, SweepMapTone.hoverFill(colorScheme, contrast: contrast)) : base
            return DesignTokens.Colors.textTertiary.opacity(fill)
        }
        let color = SweepMapPalette.hue(hue)
        if isRemoved { return color.opacity(SweepMapTone.removedFill(colorScheme, contrast: contrast)) }
        if framing {
            return color.opacity(isPointed
                ? SweepMapTone.hoverFill(colorScheme, contrast: contrast)
                : SweepMapTone.frameFill(colorScheme, contrast: contrast))
        }
        return color.opacity(isPointed
            ? SweepMapTone.hoverFill(colorScheme, contrast: contrast)
            : SweepMapTone.fill(colorScheme, contrast: contrast))
    }

    private var reservesBadge: Bool {
        switch selectionState {
        case .selectable, .selected, .coveredByAncestor, .unavailable(.protected), .unavailable(.incomplete): true
        case .removed, .limitReached, .unavailable(.aggregate), .unavailable(.preview): false
        }
    }

    private var riskReserve: CGFloat {
        node.safety == .resetsApplicationState ? SweepTileLabel.badgeReserve : 0
    }

    @ViewBuilder
    private func indicator(showsStatus: Bool, compact: Bool) -> some View {
        HStack(spacing: compact ? 1 : 3) {
            if node.safety == .resetsApplicationState {
                Image(systemName: node.safety.symbol)
                    .font(.system(size: 11, weight: .semibold))
                    .foregroundStyle(node.safety.tint)
                    .frame(width: 18, height: 18)
                    .background(DesignTokens.Colors.surface.opacity(0.9), in: Circle())
            }
            switch selectionState {
            case .selected:
                selectionButton(isSelected: true)
            case .coveredByAncestor:
                SweepSelectionMark(isSelected: true, isCovered: true)
            case .selectable where isPointed:
                selectionButton(isSelected: false)
            case .unavailable(.protected) where showsStatus, .unavailable(.incomplete) where showsStatus:
                Image(systemName: selectionState == .unavailable(.incomplete) ? "circle.dashed" : "lock.fill")
                    .font(.system(size: 9, weight: .semibold))
                    .foregroundStyle(contrast == .increased ? DesignTokens.Colors.textPrimary : DesignTokens.Colors.textTertiary)
                    .frame(width: 18, height: 18)
            default:
                EmptyView()
            }
        }
    }

    private func selectionButton(isSelected: Bool) -> some View {
        Button { setSelected(!isSelected) } label: {
            SweepSelectionMark(isSelected: isSelected)
                .background(isSelected ? Color.clear : DesignTokens.Colors.surface.opacity(0.9), in: Circle())
                .contentShape(Circle())
        }
        .buttonStyle(.plain)
        .focusable(false)
        .disabled(model.isBusy || !allowsSelection)
        .transition(SweepMapMotion.selectionMarkTransition(reduceMotion: reduceMotion))
    }

    private func setSelected(_ selected: Bool) {
        guard allowsSelection, !model.isBusy else { return }
        withAnimation(DesignTokens.Motion.animation(for: .standard, reduceMotion: reduceMotion)) {
            model.setSelected(selected, node: node)
        }
    }

    private var isSelected: Bool { selectionState == .selected }
    private var isRemoved: Bool { selectionState == .removed }
}

private struct SweepTileAccessibility: ViewModifier {
    let node: SweepNode
    let state: SweepViewModel.NodeSelectionState
    let referenceAllocated: Int64?
    let isPreview: Bool
    let allowsNavigation: Bool
    let allowsSelection: Bool
    let activate: () -> Void
    let toggle: () -> Void

    @ViewBuilder
    func body(content: Content) -> some View {
        let base = content
            .accessibilityElement(children: .ignore)
            .accessibilityLabel(node.displayName)
            .accessibilityValue(value)
            .accessibilityHint(hint)
        if allowsSelection && (state == .selectable || state == .selected) {
            navigation(base.accessibilityAction(
                named: Text(state == .selected ? String(localized: "移出清理") : String(localized: "加入清理")),
                toggle))
        } else {
            navigation(base)
        }
    }

    @ViewBuilder
    private func navigation<Content: View>(_ content: Content) -> some View {
        if allowsNavigation, node.isDrillable {
            finder(content.accessibilityAction(named: Text(String(localized: "进入")), activate))
        } else if allowsNavigation, node.kind == .aggregate, !node.children.isEmpty {
            finder(content.accessibilityAction(named: Text(String(localized: "在列表中展开")), activate))
        } else {
            finder(content)
        }
    }

    @ViewBuilder
    private func finder<Content: View>(_ content: Content) -> some View {
        if let url = node.url {
            content.accessibilityAction(named: Text(String(localized: "在访达中显示"))) {
                NSWorkspace.shared.activateFileViewerSelecting([url])
            }
        } else {
            content
        }
    }

    private var value: String {
        let size = SweepFormat.size(node.usage, isComplete: node.isComplete).accessibilityText
        let share = SweepFormat.share(node.allocated, of: referenceAllocated) ?? "—"
        var parts = [size, String(localized: "占本层 \(share)")]
        if let locationHint = node.locationHint { parts.append(locationHint) }
        if let reason = SweepSelectionExplanation.reason(for: node, state: state) {
            parts.append(reason.title)
            parts.append(reason.detail)
        } else if node.safety == .resetsApplicationState {
            parts.append(String(localized: "会重置应用状态"))
        }
        return parts.joined(separator: "，")
    }

    private var hint: String {
        if allowsNavigation, node.kind == .aggregate, !node.children.isEmpty {
            return String(localized: "在列表中展开")
        }
        if allowsNavigation, node.isDrillable { return String(localized: "按下进入文件夹") }
        if !allowsSelection && (isPreview || state == .unavailable(.preview)) {
            return String(localized: "只读预览")
        }
        switch state {
        case .selectable: return String(localized: "按下加入清理")
        case .selected: return String(localized: "按下移出清理")
        default: return ""
        }
    }
}

/// Names truncate at the end, and app packages omit .app; every number stays whole.
private struct SweepTileLabels: View {
    let node: SweepNode
    let sizeText: String
    let content: SweepTileLabel.Content
    let prominence: SweepTileLabel.Prominence
    let strikes: Bool
    /// The app icon costs 19 pt of the name line, so narrow tiles keep the name instead.
    let showsOwnerIcon: Bool
    let availableWidth: CGFloat
    let availableHeight: CGFloat

    var body: some View {
        switch content {
        case .nameAndSize:
            VStack(alignment: .leading, spacing: 2) {
                HStack(alignment: .top, spacing: 0) {
                    if showsOwnerIcon, let owner = node.owner {
                        SweepMapOwnerIcon(owner: owner, fallbackSymbol: node.kindSymbol)
                    }
                    name(size: namePointSize, displayFont: nameFont, fallbackFont: sizeFont,
                         reservesSize: true,
                         reservesIcon: showsOwnerIcon && node.owner != nil)
                }
                // A size is never truncated: the category glyph gives way first, then the line.
                ViewThatFits(in: .horizontal) {
                    HStack(spacing: 4) {
                        if node.category != .other {
                            Image(systemName: node.category.symbol)
                                .font(sizeFont)
                        }
                        Text(sizeText)
                            .font(sizeFont)
                    }
                    .fixedSize()
                    Text(sizeText)
                        .font(sizeFont)
                        .fixedSize()
                    Color.clear.frame(width: 0, height: 0)
                }
                .foregroundStyle(DesignTokens.Colors.textSecondary)
            }
            .accessibilityHidden(true)
        case .name:
            name(size: 11)
                .accessibilityHidden(true)
        case .size:
            // Too narrow for a truncated name, but a short name that fits whole still beats a bare size.
            ViewThatFits(in: [.horizontal, .vertical]) {
                VStack(alignment: .leading, spacing: 1) {
                    name(size: 11).fixedSize()
                    compactSize
                }
                name(size: 11).fixedSize()
                compactSize
                Color.clear.frame(width: 0, height: 0)
            }
            .accessibilityHidden(true)
        case .none:
            EmptyView()
        }
    }

    private var nameFont: Font { SweepTileLabel.nameFont(prominence) }
    private var sizeFont: Font { SweepTileLabel.sizeFont(prominence) }

    private var namePointSize: CGFloat {
        switch prominence {
        case .standard: 12
        case .large: 14
        case .hero: 17
        }
    }

    private var compactSize: some View {
        Text(sizeText)
            .font(SweepTileLabel.sizeFont(.standard))
            .foregroundStyle(DesignTokens.Colors.textSecondary)
            .fixedSize()
    }

    private func name(
        size: CGFloat, displayFont: Font? = nil, fallbackFont: Font? = nil,
        reservesSize: Bool = false, reservesIcon: Bool = false
    ) -> some View {
        SweepNodeName(
            node: node, fontSize: size, color: DesignTokens.Colors.textPrimary,
            displayFont: displayFont, fallbackFont: fallbackFont,
            strikes: strikes, fallbackSize: content == .name ? sizeText : nil,
            availableWidth: max(0, availableWidth - (reservesIcon ? 19 : 0)),
            availableHeight: max(0, availableHeight - (reservesSize ? SweepTileLabel.sizeLineHeight + 2 : 0)))
    }
}

@MainActor
private struct SweepMapOwnerIcon: View {
    let owner: SweepOwner
    let fallbackSymbol: String
    @State private var icon: NSImage?

    private static var iconCache: [String: NSImage?] = [:]

    private static func cachedIcon(for owner: SweepOwner) -> NSImage? {
        if let cached = iconCache[owner.identifier] { return cached }
        let icon = SweepApplications.icon(for: owner)
        iconCache[owner.identifier] = .some(icon)
        return icon
    }

    var body: some View {
        Group {
            if let icon {
                Image(nsImage: icon)
                    .resizable()
                    .aspectRatio(contentMode: .fit)
            } else {
                Image(systemName: fallbackSymbol)
                    .resizable()
                    .aspectRatio(contentMode: .fit)
                    .foregroundStyle(DesignTokens.Colors.textSecondary)
            }
        }
        .frame(width: 14, height: 14)
        .padding(.trailing, 5)
        .onAppear { icon = Self.cachedIcon(for: owner) }
        .accessibilityHidden(true)
    }
}

/// One visible preview level plus one quieter, non-interactive level inside roomy child tiles.
private struct SweepTreemapPreview: View {
    let node: SweepNode
    let hue: Color
    let pointedChild: SweepNode.ID?
    let size: CGSize
    let tiles: [SweepMapTile]
    let nested: [SweepNode.ID: SweepMapSnapshot.Preview]
    @ObservedObject var model: SweepViewModel
    let allowsSelection: Bool
    let isNested: Bool
    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.colorSchemeContrast) private var contrast
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        ZStack(alignment: .topLeading) {
            ForEach(Array(tiles.enumerated()), id: \.element.id) { entry in
                let tile = entry.element
                let tileSize = SweepTileGeometry.visualFrame(of: tile.rect).size
                let nestedRect = isNested ? nil : SweepMapSnapshot.nestedPreviewRect(in: tileSize)
                let nestedPreview = nested[tile.id]
                let shape = RoundedRectangle(
                    cornerRadius: min(isNested ? 2.5 : 4, SweepTileGeometry.cornerRadius(for: tileSize)),
                    style: .continuous)
                let state = selectionState(for: tile.node)
                let selected = state == .selected
                let covered = state == .coveredByAncestor
                ZStack(alignment: .topLeading) {
                    shape.fill(DesignTokens.Colors.surface)
                    shape.fill(fill(for: tile.node, index: entry.offset))
                    if selected {
                        shape.fill(DesignTokens.Colors.accentFill.opacity(contrast == .increased ? 0.14 : 0.06))
                    } else if covered {
                        shape.fill(DesignTokens.Colors.accentFill.opacity(contrast == .increased ? 0.18 : 0.10))
                    }
                    if tile.node.safety == .protectedReadOnly, !SweepMapPalette.isNeutral(tile.node) {
                        SweepHatch().stroke(
                            DesignTokens.Colors.surface.opacity(SweepMapTone.hatch(colorScheme, contrast: contrast)),
                            lineWidth: 1)
                    }
                    if let nestedPreview {
                        SweepTreemapPreview(
                            node: tile.node, hue: hue, pointedChild: nil,
                            size: nestedPreview.rect.size, tiles: nestedPreview.tiles, nested: [:],
                            model: model, allowsSelection: allowsSelection, isNested: true)
                            .offset(x: nestedPreview.rect.minX, y: nestedPreview.rect.minY)
                            .allowsHitTesting(false)
                            .accessibilityHidden(true)
                    } else if !isNested, tile.node.isDrillable, tile.node.children.isEmpty,
                              let nestedRect {
                        emptyContentsHint(in: nestedRect.size)
                            .frame(width: nestedRect.width, height: nestedRect.height)
                            .offset(x: nestedRect.minX, y: nestedRect.minY)
                            .allowsHitTesting(false)
                            .accessibilityHidden(true)
                    }
                    label(
                        for: tile.node, size: tileSize, reservesSelection: selected && !isNested,
                        headerHeight: nestedPreview?.rect.minY
                            ?? (tile.node.isDrillable && tile.node.children.isEmpty ? nestedRect?.minY : nil))
                    if selected, !isNested, tileSize.width >= 34, tileSize.height >= 22 {
                        Image(systemName: "checkmark.circle.fill")
                            .font(.system(size: 12, weight: .semibold))
                            .symbolRenderingMode(.palette)
                            .foregroundStyle(DesignTokens.Colors.primaryButtonForeground, DesignTokens.Colors.accentFill)
                            .padding(3)
                            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topTrailing)
                            .transition(SweepMapMotion.selectionMarkTransition(reduceMotion: reduceMotion))
                    }
                }
                .clipShape(shape)
                .overlay {
                    if case .aggregate = tile.node.kind {
                        shape.inset(by: 1).strokeBorder(DesignTokens.Colors.hairline, lineWidth: 1)
                    } else if !tile.node.isComplete, tileSize.width >= 40, tileSize.height >= 28 {
                        shape.inset(by: 1).strokeBorder(
                            DesignTokens.Colors.textSecondary.opacity(contrast == .increased ? 1 : 0.5),
                            style: StrokeStyle(lineWidth: 1, dash: [3, 3]))
                    } else if tile.node.isComplete, contrast == .increased {
                        shape.strokeBorder(DesignTokens.Colors.hairline, lineWidth: 1)
                    }
                }
                .overlay {
                    if selected {
                        shape.strokeBorder(DesignTokens.Colors.accentFill, lineWidth: 2)
                    } else if covered {
                        shape.strokeBorder(DesignTokens.Colors.accentFill.opacity(0.65), lineWidth: 1)
                    }
                }
                .frame(width: tileSize.width, height: tileSize.height)
                .position(x: tile.rect.midX, y: tile.rect.midY)
            }
        }
        .frame(width: size.width, height: size.height, alignment: .topLeading)
    }

    private func selectionState(for node: SweepNode) -> SweepViewModel.NodeSelectionState {
        allowsSelection ? model.selectionState(for: node) : .unavailable(.preview)
    }

    private func fill(for node: SweepNode, index: Int) -> Color {
        let isHovered = pointedChild == node.id
        if SweepMapPalette.isNeutral(node) {
            let base = (isNested ? 0.10 : 0.14) + (contrast == .increased ? 0.14 : 0)
            let fill = isHovered
                ? max(base, SweepMapTone.hoverFill(colorScheme, contrast: contrast))
                : base
            return DesignTokens.Colors.textTertiary.opacity(fill)
        }
        if case .removed = selectionState(for: node) {
            return hue.opacity(SweepMapTone.removedFill(colorScheme, contrast: contrast))
        }
        let base = SweepMapTone.previewFill(index, colorScheme, contrast: contrast)
            * (isNested ? 0.68 : 1)
        return hue.opacity(isHovered ? max(base, SweepMapTone.hoverFill(colorScheme, contrast: contrast)) : base)
    }

    @ViewBuilder
    private func emptyContentsHint(in size: CGSize) -> some View {
        if size.width >= 24, size.height >= 24 {
            ViewThatFits(in: .horizontal) {
                HStack(spacing: 5) {
                    contentsHintIcon
                    Text(String(localized: "点按查看内容"))
                        .font(.system(size: 11, weight: .medium))
                        .lineLimit(1)
                        .fixedSize()
                }
                .fixedSize()
                contentsHintIcon
            }
            .foregroundStyle(DesignTokens.Colors.textTertiary.opacity(0.82))
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
    }

    private var contentsHintIcon: some View {
        Image(systemName: "arrow.down.forward.and.arrow.up.backward")
            .font(.system(size: 12, weight: .medium))
    }

    @ViewBuilder
    private func label(
        for node: SweepNode, size: CGSize, reservesSelection: Bool, headerHeight: CGFloat?
    ) -> some View {
        let name = SweepTileLabel.tileName(for: node)
        let availableWidth = max(0, size.width - 10 - (reservesSelection ? 14 : 0))
        let isRemoved = selectionState(for: node) == .removed
        if let headerHeight {
            let font = NSFont.systemFont(ofSize: 11, weight: .semibold)
            if SweepTileLabel.nameDisplay(for: name, width: availableWidth, font: font) != .none {
                SweepNodeName(
                    node: node, fontSize: 11, color: DesignTokens.Colors.textPrimary, strikes: isRemoved,
                    availableWidth: availableWidth, availableHeight: max(0, headerHeight - 6))
                    .frame(maxHeight: headerHeight, alignment: .topLeading)
                    .padding(.horizontal, 5)
                    .padding(.vertical, 3)
            }
        } else {
            let style = SweepTileLabel.previewContent(
                for: size, name: name, reservesSelection: reservesSelection)
            if style != .none {
                VStack(alignment: .leading, spacing: 1) {
                    SweepNodeName(
                        node: node, fontSize: 11, color: DesignTokens.Colors.textPrimary, strikes: isRemoved,
                        fallbackSize: style == .name
                            ? (isRemoved ? String(localized: "已移除") : SweepFormat.size(node.usage, isComplete: node.isComplete).text)
                            : nil,
                        availableWidth: availableWidth,
                        availableHeight: max(0, size.height - 6
                            - (style == .nameAndSize ? SweepTileLabel.sizeLineHeight + 1 : 0)))
                    if style == .nameAndSize {
                        ViewThatFits(in: .horizontal) {
                            Text(isRemoved ? String(localized: "已移除") : SweepFormat.size(node.usage, isComplete: node.isComplete).text)
                                .font(.system(size: 10, weight: .medium).monospacedDigit())
                                .foregroundStyle(DesignTokens.Colors.textSecondary)
                                .fixedSize()
                            Color.clear.frame(width: 0, height: 0)
                        }
                    }
                }
                .padding(.horizontal, 5)
                .padding(.vertical, 3)
            }
        }
    }
}

/// Aggregates never cut their count: they drop to a bare 「其余」 instead.
struct SweepNodeName: View {
    let node: SweepNode
    let fontSize: CGFloat
    let color: Color
    var displayFont: Font? = nil
    var fallbackFont: Font? = nil
    var strikes = false
    var fallbackSize: String? = nil
    var availableWidth: CGFloat = 0
    var availableHeight: CGFloat = 0

    var body: some View {
        if case .aggregate = node.kind {
            ViewThatFits(in: .horizontal) {
                text(node.displayName).fixedSize()
                text(String(localized: "其余")).fixedSize()
                Color.clear.frame(width: 0, height: 0)
            }
        } else {
            SweepWrappedTileName(
                name: SweepTileLabel.tileName(for: node), fontSize: fontSize, color: color,
                strikes: strikes, fallbackSize: fallbackSize,
                availableWidth: availableWidth, availableHeight: availableHeight,
                displayFont: displayFont, fallbackFont: fallbackFont)
        }
    }

    private func text(_ value: String) -> Text {
        Text(value)
            .font(displayFont ?? .system(size: fontSize, weight: .semibold))
            .foregroundColor(color)
            .strikethrough(strikes)
    }
}

/// Explicit word-boundary splitting avoids the system breaking an oversized word across lines.
struct SweepWrappedTileName: View {
    let name: String
    let fontSize: CGFloat
    let color: Color
    var strikes = false
    var fallbackSize: String? = nil
    let availableWidth: CGFloat
    let availableHeight: CGFloat
    var displayFont: Font? = nil
    var fallbackFont: Font? = nil

    var body: some View {
        let font = NSFont.systemFont(ofSize: fontSize, weight: .semibold)
        let wrapped = Self.wrappedLines(
            name, width: availableWidth, height: availableHeight, font: font)
        let singleLine = Self.displayText(
            SweepTileLabel.nameDisplay(for: name, width: availableWidth, font: font))
        ViewThatFits(in: .horizontal) {
            if let wrapped {
                VStack(alignment: .leading, spacing: 0) {
                    text(wrapped.0).fixedSize()
                    text(wrapped.1).fixedSize()
                }
                .fixedSize()
            }
            if let singleLine {
                text(singleLine).lineLimit(1).fixedSize()
            }
            if let fallbackSize {
                Text(fallbackSize)
                    .font(fallbackFont ?? .system(size: fontSize, weight: .medium).monospacedDigit())
                    .foregroundColor(color)
                    .fixedSize()
            }
            Color.clear.frame(width: 0, height: 0)
        }
    }

    static func split(_ name: String, width: CGFloat, font: NSFont) -> (String, String)? {
        guard width > 0, name.contains(where: \.isWhitespace),
              (name as NSString).size(withAttributes: [.font: font]).width > width else { return nil }
        var splitAt: String.Index?
        for index in name.indices where name[index].isWhitespace {
            let first = name[..<index].trimmingCharacters(in: .whitespacesAndNewlines)
            let second = name[name.index(after: index)...].trimmingCharacters(in: .whitespacesAndNewlines)
            guard !first.isEmpty, !second.isEmpty else { continue }
            if (first as NSString).size(withAttributes: [.font: font]).width <= width {
                splitAt = index
            } else {
                splitAt = splitAt ?? index
                break
            }
        }
        guard let splitAt else { return nil }
        return (name[..<splitAt].trimmingCharacters(in: .whitespacesAndNewlines),
                name[name.index(after: splitAt)...].trimmingCharacters(in: .whitespacesAndNewlines))
    }

    private static func wrappedLines(
        _ name: String, width: CGFloat, height: CGFloat, font: NSFont
    ) -> (String, String)? {
        let lineHeight = ceil(font.ascender - font.descender + font.leading)
        guard height >= lineHeight * 2,
              let lines = split(name, width: width, font: font),
              case .complete(let first) = SweepTileLabel.nameDisplay(for: lines.0, width: width, font: font),
              let second = displayText(SweepTileLabel.nameDisplay(for: lines.1, width: width, font: font))
        else { return nil }
        return (first, second)
    }

    private static func displayText(_ presentation: SweepTileLabel.NameDisplay) -> String? {
        switch presentation {
        case let .complete(value), let .truncated(value):
            value
        case .none:
            nil
        }
    }

    private func text(_ value: String) -> Text {
        Text(value)
            .font(displayFont ?? .system(size: fontSize, weight: .semibold))
            .foregroundColor(color)
            .strikethrough(strikes)
    }
}
