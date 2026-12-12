import AppKit
import HalcyonCore
import HalcyonPlatform
import HalcyonUI
import QuickLook
import SwiftUI

struct SweepTreemapTooltipCacheKey: Equatable {
    let snapshotKey: SweepMapSnapshot.Key
    let pointerNode: SweepNode.ID
    let pointerChild: SweepNode.ID?
}

struct SweepTreemapTooltipTarget {
    let node: SweepNode
    let frame: CGRect
    let color: Color
    let isPreview: Bool
    let titleBand: CGRect?
    let selectionMark: CGRect?
}

@MainActor
final class SweepTreemapTooltipCache {
    private(set) var key: SweepTreemapTooltipCacheKey?
    private var target: SweepTreemapTooltipTarget?
    private var hasCachedTarget = false
    private var neighborTitleBands: [CGRect]?

    func tooltipTarget(
        for key: SweepTreemapTooltipCacheKey,
        make: () -> SweepTreemapTooltipTarget?
    ) -> SweepTreemapTooltipTarget? {
        prepare(for: key)
        if hasCachedTarget { return target }
        target = make()
        hasCachedTarget = true
        return target
    }

    func neighborTitleBands(
        for key: SweepTreemapTooltipCacheKey,
        make: () -> [CGRect]
    ) -> [CGRect] {
        prepare(for: key)
        if let neighborTitleBands { return neighborTitleBands }
        let bands = make()
        neighborTitleBands = bands
        return bands
    }

    private func prepare(for newKey: SweepTreemapTooltipCacheKey) {
        guard key != newKey else { return }
        key = newKey
        target = nil
        hasCachedTarget = false
        neighborTitleBands = nil
    }
}

enum SweepTreemapViewLogic {
    static func snapshotAllowsInteraction(
        _ snapshot: SweepMapSnapshot,
        rootID: SweepNode.ID,
        levelID: SweepNode.ID,
        path: [SweepNode.ID],
        size: CGSize,
        expectedSource: SweepMapSnapshot.Source
    ) -> Bool {
        let key = snapshot.key
        return key.rootID == rootID
            && key.levelID == levelID
            && key.path == path
            && key.size == size
            && (key.source == expectedSource || key.source == .standalone)
    }

    static func pointer(
        for child: SweepNode.ID,
        using navigation: SweepMapNavigationSnapshot
    ) -> SweepMapPointer? {
        navigation.pointer(for: child, source: .pointer)
    }

    static func prunedNavigationSnapshots(
        _ snapshots: [SweepNode.ID: SweepMapNavigationSnapshot],
        rootID: SweepNode.ID,
        path: [SweepNode.ID],
        sourcePath: [SweepNode.ID]
    ) -> [SweepNode.ID: SweepMapNavigationSnapshot] {
        let retainedIDs = Set([rootID] + path + sourcePath)
        var retained: [SweepNode.ID: SweepMapNavigationSnapshot] = [:]
        retained.reserveCapacity(min(snapshots.count, retainedIDs.count))
        for (id, snapshot) in snapshots where retainedIDs.contains(id) {
            retained[id] = snapshot
        }
        return retained
    }
}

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
    private enum CommandOrigin {
        case click(SweepNode)
        case keyboard
    }

    @State private var shownPath: [SweepNode.ID] = []
    private struct PendingPointer {
        let levelID: SweepNode.ID
        let childID: SweepNode.ID
    }

    @State private var navigationOriginPath: [SweepNode.ID] = []
    @State private var navigationDirection: NavigationDirection = .none
    @State private var displayedSnapshotLevel: SweepNode?
    @State private var pointerLocation = SweepMapPointerLocation()
    @State private var tooltipCache = SweepTreemapTooltipCache()
    @State private var explanation: SweepSelectionExplanation?
    @State private var explanationPointer: SweepMapPointer?
    @State private var suppressedPointer: SweepMapPointer?
    @State private var explanationGeneration = 0
    @State private var navigationSnapshots: [SweepNode.ID: SweepMapNavigationSnapshot] = [:]
    @State private var pendingKeyboardItem: SweepNode.ID?
    @State private var pendingPointerItem: PendingPointer?
    @State private var quickLookURL: URL?
    @State private var hasRevealedInitialMap = false

    private var node: SweepNode { model.currentNode ?? root }

    var body: some View {
        let currentLevel = node
        GeometryReader { geometry in
            let level = displayLevel(for: snapshot, in: geometry.size, current: currentLevel)
            let bounds = CGRect(origin: .zero, size: geometry.size)
            let renderedSnapshot = snapshotForRendering(in: geometry.size, level: level)
            let isCurrent = renderedSnapshot.map { matchesCurrentSnapshot($0, in: geometry.size) } ?? false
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
                renderedSnapshot, level: level, bounds: bounds,
                isPreviewSnapshot: isPreviewSnapshot, isCurrent: isCurrent)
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
                guard focused, isCurrent,
                      NSApp.currentEvent?.type != .leftMouseDown,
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
                guard isCurrent, let renderedSnapshot else { return }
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
                perform(key, snapshot: renderedSnapshot, isCurrent: isCurrent)
            })
            .modifier(SweepQuickLookPreviewModifier(
                activeURL: $quickLookURL,
                targetURL: isCurrent ? quickLookTarget(in: renderedSnapshot) : nil))
            .onChange(of: renderedSnapshot?.key) { _ in
                guard isCurrent, let renderedSnapshot else { return }
                normalizeKeyboardPointer(in: renderedSnapshot)
                normalizePendingPointer(in: renderedSnapshot)
            }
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
            }
            navigationSnapshots = SweepTreemapViewLogic.prunedNavigationSnapshots(
                navigationSnapshots, rootID: root.id, path: path, sourcePath: navigationOriginPath)
        }
        .onChange(of: snapshot?.key) { _ in
            remember(snapshot)
            if let snapshot, matchesCurrentSnapshot(snapshot) {
                navigationOriginPath = model.path.map(\.id)
                navigationDirection = .none
                navigationSnapshots = SweepTreemapViewLogic.prunedNavigationSnapshots(
                    navigationSnapshots, rootID: root.id,
                    path: model.path.map(\.id), sourcePath: navigationOriginPath)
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
        let currentLevel = model.currentNode ?? root
        let command = SweepMapActivation.command(
            tile: node, pointer: pointer, level: currentLevel,
            allowsNavigation: allowsNavigation, allowsSelection: allowsSelection,
            isBusy: model.isBusy, state: selectionState(for:))
        let liveNode = SweepMapLiveTarget.node(for: node.id, in: currentLevel) ?? node
        execute(command, from: .click(liveNode))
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

    private func perform(_ key: SweepMapKey, snapshot: SweepMapSnapshot?, isCurrent: Bool) {
        let isBack = key == .back
        let canGoBack = allowsNavigation && (!model.path.isEmpty || model.isExpandingDirectory)
        guard isBack
            ? canGoBack
            : (isCurrent && snapshot != nil && (allowsNavigation || allowsSelection))
        else { return }

        suppressedPointer = nil
        explanation = nil
        explanationPointer = nil
        explanationGeneration += 1
        if let current = pointer, current.source != .keyboard {
            pointer = SweepMapPointer(node: current.node, child: current.child, source: .keyboard)
        }
        let command = SweepMapKeyboard.command(
            for: key, pointer: pointer, tiles: isCurrent ? snapshot?.tiles ?? [] : [],
            canGoBack: canGoBack,
            state: { selectionState(for: $0) },
            level: model.currentNode ?? root)
        execute(command, from: .keyboard)
    }

    private func execute(_ command: SweepMapCommand, from origin: CommandOrigin) {
        switch command {
        case .point(let id):
            pendingKeyboardItem = nil
            pendingPointerItem = nil
            withAnimation(DesignTokens.Motion.animation(for: .hoverIn, reduceMotion: reduceMotion)) {
                pointer = SweepMapPointer(node: id, source: .keyboard)
            }
        case .drill(let target, let then):
            guard allowsNavigation else { return }
            switch origin {
            case .click:
                pendingPointerItem = then.map { PendingPointer(levelID: target.id, childID: $0) }
                pendingKeyboardItem = nil
            case .keyboard:
                pendingKeyboardItem = then
                pendingPointerItem = nil
            }
            withAnimation(SweepMapMotion.drillAnimation(reduceMotion: reduceMotion)) {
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
            switch origin {
            case .click(let node):
                explainFromClick(node)
            case .keyboard:
                showExplanation(reason)
            }
        case .revealRest:
            guard allowsNavigation else { return }
            withAnimation(SweepMapMotion.geometryAnimation(reduceMotion: reduceMotion)) {
                onRevealRest()
            }
        case .back:
            guard allowsNavigation else { return }
            withAnimation(SweepMapMotion.drillAnimation(reduceMotion: reduceMotion)) {
                if let left = model.goBack() {
                    pendingKeyboardItem = left
                    pendingPointerItem = nil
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
    ) -> SweepTreemapTooltipTarget? {
        tooltipCache.tooltipTarget(for: tooltipCacheKey(for: pointer, snapshot: snapshot)) {
            makeTooltipTarget(for: pointer, snapshot: snapshot)
        }
    }

    private func makeTooltipTarget(
        for pointer: SweepMapPointer, snapshot: SweepMapSnapshot
    ) -> SweepTreemapTooltipTarget? {
        guard let tile = snapshot.tiles.first(where: { $0.id == pointer.node }) else { return nil }
        let frame = SweepTileGeometry.visualFrame(of: tile.rect)
        let color = snapshot.hues[tile.id].map(SweepMapPalette.hue) ?? DesignTokens.Colors.textTertiary
        let preview = snapshot.preview(for: tile.id)
        if let childID = pointer.child {
            if let preview, let child = preview.tiles.first(where: { $0.id == childID }) {
                let childFrame = SweepTileGeometry.visualFrame(of: child.rect)
                    .offsetBy(dx: frame.minX + preview.rect.minX, dy: frame.minY + preview.rect.minY)
                return SweepTreemapTooltipTarget(
                    node: child.node, frame: childFrame,
                    color: SweepMapPalette.isNeutral(child.node)
                        ? DesignTokens.Colors.textTertiary : color,
                    isPreview: true,
                    titleBand: tooltipTitleBand(in: childFrame, height: preview.nested[child.id]?.rect.minY),
                    selectionMark: tooltipSelectionMark(
                        in: childFrame, minimumSize: CGSize(width: 34, height: 22)))
            }
            if let child = tile.node.children.first(where: { $0.id == childID }) {
                return SweepTreemapTooltipTarget(
                    node: child, frame: frame, color: color, isPreview: false,
                    titleBand: tooltipTitleBand(in: frame, height: preview?.rect.minY),
                    selectionMark: tooltipSelectionMark(
                        in: frame, minimumSize: CGSize(width: 40, height: 28)))
            }
        }
        return SweepTreemapTooltipTarget(
            node: tile.node, frame: frame, color: color, isPreview: false,
            titleBand: tooltipTitleBand(in: frame, height: preview?.rect.minY),
            selectionMark: tooltipSelectionMark(
                in: frame, minimumSize: CGSize(width: 40, height: 28)))
    }

    private func tooltipCacheKey(
        for pointer: SweepMapPointer, snapshot: SweepMapSnapshot
    ) -> SweepTreemapTooltipCacheKey {
        SweepTreemapTooltipCacheKey(
            snapshotKey: snapshot.key, pointerNode: pointer.node, pointerChild: pointer.child)
    }

    private func tooltipTitleBand(in frame: CGRect, height: CGFloat?) -> CGRect? {
        let titleHeight: CGFloat
        if let height, height > 0 {
            titleHeight = min(frame.height, height)
        } else {
            let prominence = SweepTileLabel.prominence(for: frame.size)
            let fontSize: CGFloat
            switch prominence {
            case .standard: fontSize = 12
            case .large: fontSize = 14
            case .hero: fontSize = 17
            }
            let font = NSFont.systemFont(ofSize: fontSize, weight: .semibold)
            let lineHeight = ceil(font.ascender - font.descender + font.leading)
            let padding: CGFloat = prominence == .standard ? SweepTileLabel.padding : 10
            titleHeight = min(frame.height, padding * 2 + lineHeight * 2)
        }
        guard titleHeight > 0 else { return nil }
        return CGRect(x: frame.minX, y: frame.minY, width: frame.width, height: titleHeight)
    }

    private func tooltipSelectionMark(in frame: CGRect, minimumSize: CGSize) -> CGRect? {
        guard frame.width >= minimumSize.width, frame.height >= minimumSize.height else { return nil }
        let width = min(frame.width, SweepTileLabel.badgeReserve + 6)
        let height = min(frame.height, SweepTileLabel.badgeHeight + 5)
        return CGRect(x: frame.maxX - width, y: frame.minY, width: width, height: height)
    }


    private func tooltipNeighborTitleBands(
        for pointer: SweepMapPointer, in snapshot: SweepMapSnapshot
    ) -> [CGRect] {
        tooltipCache.neighborTitleBands(for: tooltipCacheKey(for: pointer, snapshot: snapshot)) {
            makeTooltipNeighborTitleBands(for: pointer, in: snapshot)
        }
    }

    private func makeTooltipNeighborTitleBands(
        for pointer: SweepMapPointer, in snapshot: SweepMapSnapshot
    ) -> [CGRect] {
        var titleBands: [CGRect] = []
        let excludedIDs = Set([pointer.node, pointer.child].compactMap { $0 })
        appendTooltipTitleBands(
            in: snapshot.tiles, previews: snapshot.previews, origin: .zero,
            excluding: excludedIDs, into: &titleBands)
        return titleBands
    }

    private func appendTooltipTitleBands(
        in tiles: [SweepMapTile],
        previews: [SweepNode.ID: SweepMapSnapshot.Preview],
        origin: CGPoint,
        excluding excludedIDs: Set<SweepNode.ID>,
        into titleBands: inout [CGRect]
    ) {
        for tile in tiles {
            let frame = SweepTileGeometry.visualFrame(of: tile.rect)
                .offsetBy(dx: origin.x, dy: origin.y)
            if !excludedIDs.contains(tile.id),
               let titleBand = tooltipNeighborTitleBand(for: tile.node, in: frame) {
                titleBands.append(titleBand)
            }
            guard let preview = previews[tile.id] else { continue }
            appendTooltipTitleBands(
                in: preview.tiles, previews: preview.nested,
                origin: CGPoint(
                    x: frame.minX + preview.rect.minX,
                    y: frame.minY + preview.rect.minY),
                excluding: excludedIDs, into: &titleBands)
        }
    }

    private func tooltipNeighborTitleBand(for node: SweepNode, in frame: CGRect) -> CGRect? {
        let showsBadge = frame.width >= 40 && frame.height >= 28
        let reservesBadge: Bool
        switch selectionState(for: node) {
        case .selectable, .selected, .coveredByAncestor, .unavailable(.protected), .unavailable(.incomplete):
            reservesBadge = true
        case .removed, .limitReached, .unavailable(.aggregate), .unavailable(.preview):
            reservesBadge = false
        }
        let label = SweepTileLabel.layout(
            for: frame.size,
            selectionMark: showsBadge && reservesBadge,
            warningMark: showsBadge && node.safety == .resetsApplicationState,
            name: SweepTileLabel.tileName(for: node), hasOwner: node.owner != nil)
        guard label.content != .none else { return nil }

        let prominence = SweepTileLabel.prominence(for: frame.size)
        let fontSize: CGFloat
        if label.content == .nameAndSize {
            switch prominence {
            case .standard: fontSize = 12
            case .large: fontSize = 14
            case .hero: fontSize = 17
            }
        } else {
            fontSize = 11
        }
        let font = NSFont.systemFont(ofSize: fontSize, weight: .semibold)
        let lineHeight = ceil(font.ascender - font.descender + font.leading)
        let padding: CGFloat = prominence == .standard ? SweepTileLabel.padding : 10
        let badgeOffset: CGFloat = label.clearance == .top ? SweepTileLabel.badgeHeight - 4 : 0
        let minY = frame.minY + padding + badgeOffset
        let height = min(max(0, frame.maxY - minY), lineHeight * 2)
        guard height > 0 else { return nil }
        return CGRect(x: frame.minX, y: minY, width: frame.width, height: height)
    }


    private func quickLookTarget(in snapshot: SweepMapSnapshot?) -> URL? {
        guard let pointer,
              pointer.source != .list,
              pointer.source != .keyboard || mapFocused,
              let snapshot,
              let target = tooltipTarget(for: pointer, snapshot: snapshot),
              target.node.kind != .aggregate
        else { return nil }
        return target.node.url
    }

    private func transition(in bounds: CGRect) -> AnyTransition {
        guard bounds.width > 0, bounds.height > 0 else { return .opacity }
        if reduceMotion {
            return SweepMapMotion.tileTransition(reduceMotion: true)
        }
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
        _ renderedSnapshot: SweepMapSnapshot, level: SweepNode, bounds: CGRect,
        isPreviewSnapshot: Bool, isCurrent: Bool
    ) -> some View {
        let initialScale: CGFloat = reduceMotion || isPreviewSnapshot || hasRevealedInitialMap ? 1 : 0.97
        return SweepTreemapLevel(
            tiles: renderedSnapshot.tiles, hues: renderedSnapshot.hues,
            previews: renderedSnapshot.previews, level: level, size: bounds.size,
            model: model, pointer: pointer, keyboardFocused: mapFocused,
            isPreview: isPreview, isPreviewSnapshot: isPreviewSnapshot,
            allowsNavigation: allowsNavigation, allowsSelection: allowsSelection,
            activate: activate, quickLook: { url in quickLookURL = url })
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
                        color: target.color, targetFrame: target.frame,
                        titleBandFrame: target.titleBand, selectionMarkFrame: target.selectionMark,
                        neighborTitleBands: tooltipNeighborTitleBands(for: pointer, in: renderedSnapshot),
                        bounds: bounds, referenceAllocated: level.allocated,
                        selectionState: selectionState(for: target.node),
                        explanation: explanationPointer == pointer ? explanation : nil,
                        isPreview: target.isPreview)
                        .transaction { $0.animation = nil }
                        .transition(
                            .asymmetric(
                                insertion: reduceMotion
                                    ? .identity
                                    : AnyTransition.opacity.animation(.easeOut(duration: 0.08)),
                                removal: .identity))
                        .allowsHitTesting(false)
                        .accessibilityHidden(true)
                }
            }
            .onAppear { revealInitialMapIfNeeded() }
            .allowsHitTesting(isCurrent)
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
        return SweepTreemapViewLogic.snapshotAllowsInteraction(
            snapshot,
            rootID: root.id,
            levelID: node.id,
            path: model.path.map(\.id),
            size: size ?? snapshot.key.size,
            expectedSource: expectedSource)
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
        navigationSnapshots = SweepTreemapViewLogic.prunedNavigationSnapshots(
            navigationSnapshots, rootID: root.id,
            path: model.path.map(\.id), sourcePath: navigationOriginPath)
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

    private func normalizeKeyboardPointer(in snapshot: SweepMapSnapshot) {
        guard matchesCurrentSnapshot(snapshot, in: snapshot.key.size),
              let current = pointer, current.source == .keyboard else { return }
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

    private func normalizePendingPointer(in snapshot: SweepMapSnapshot) {
        guard matchesCurrentSnapshot(snapshot, in: snapshot.key.size),
              let pendingPointerItem else { return }
        guard pendingPointerItem.levelID == snapshot.key.levelID else {
            self.pendingPointerItem = nil
            return
        }
        pointer = SweepTreemapViewLogic.pointer(
            for: pendingPointerItem.childID, using: snapshot.navigation)
        self.pendingPointerItem = nil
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


