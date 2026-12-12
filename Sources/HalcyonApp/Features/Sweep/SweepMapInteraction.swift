import CoreGraphics
import Foundation
import HalcyonCore
import HalcyonPlatform

/// The item the map and the list point at together. It drives the tile and row highlight, the
/// tooltip and the readout line; only a keyboard pointer draws a focus ring.
struct SweepMapPointer: Equatable {
    enum Source: Equatable {
        case pointer
        case keyboard
        case list
    }

    /// A tile on the current level.
    let node: SweepNode.ID
    /// An item drawn inside that folder tile's preview, when the pointer is over it.
    var child: SweepNode.ID?
    var source: Source

    init(node: SweepNode.ID, child: SweepNode.ID? = nil, source: Source) {
        self.node = node
        self.child = child
        self.source = source
    }

    /// Whether a current-level tile or list row stands for what is pointed at.
    func highlights(_ id: SweepNode.ID) -> Bool { node == id }
}

enum SweepMapDirection: Equatable, CaseIterable {
    case up, down, left, right
}

/// Keys the map understands while it holds keyboard focus.
enum SweepMapKey: Equatable {
    case move(SweepMapDirection)
    /// Return or ⌘↓.
    case open
    /// Space.
    case toggle
    /// Esc or ⌘↑.
    case back
}

enum SweepMapCommand: Equatable {
    /// Move the keyboard pointer to this tile.
    case point(SweepNode.ID)
    /// Open a folder, then point at `then` when given, else at the new level's first target.
    case drill(SweepNode, then: SweepNode.ID?)
    case select(SweepNode)
    case deselect(SweepNode)
    /// The pointed item cannot take the action; say why next to it.
    case explain(SweepSelectionExplanation)
    /// Show the items folded into the 「其余」 tile in the list.
    case revealRest
    case back
    case none
}

enum SweepMapActivation {
    /// What a click on a map tile acts on: the preview item the pointer (and tooltip) names, else the tile.
    static func command(
        tile: SweepNode, pointer: SweepMapPointer?, level: SweepNode,
        allowsNavigation: Bool, allowsSelection: Bool, isBusy: Bool,
        state: (SweepNode) -> SweepViewModel.NodeSelectionState
    ) -> SweepMapCommand {
        if tile.kind == .aggregate {
            guard !tile.children.isEmpty else {
                let current = state(tile)
                return SweepSelectionExplanation.reason(for: tile, state: current)
                    .map(SweepMapCommand.explain) ?? .none
            }
            return allowsNavigation ? .revealRest : .none
        }

        guard let live = SweepMapLiveTarget.node(for: tile.id, in: level) else { return .none }
        if live.isDrillable {
            guard allowsNavigation else { return .none }
            let child: SweepNode.ID?
            if pointer?.source == .pointer, pointer?.node == tile.id, let pointedChild = pointer?.child {
                child = pointedChild
            } else {
                child = nil
            }
            return .drill(live, then: child)
        }

        let current = state(live)
        switch current {
        case .selectable:
            return allowsSelection && !isBusy ? .select(live) : .none
        case .selected:
            return allowsSelection && !isBusy ? .deselect(live) : .none
        default:
            return SweepSelectionExplanation.reason(for: live, state: current)
                .map(SweepMapCommand.explain) ?? .none
        }
    }
}

enum SweepMapLiveTarget {
    /// The current-level node behind a drawn tile; nil when the tile came from an older snapshot.
    static func node(for id: SweepNode.ID, in level: SweepNode) -> SweepNode? {
        level.children.first { $0.id == id }
    }
}

enum SweepMapKeyboard {
    /// What a key does on the current level. `tiles` is the level as drawn (see
    /// `SweepMapCompaction`), so the folded 「其余」 tile is a target like any other.
    static func command(
        for key: SweepMapKey,
        pointer: SweepMapPointer?,
        tiles: [SweepMapTile],
        canGoBack: Bool,
        state: (SweepNode) -> SweepViewModel.NodeSelectionState,
        level: SweepNode? = nil
    ) -> SweepMapCommand {
        if key == .back { return canGoBack ? .back : .none }
        guard let pointer, let tile = tiles.first(where: { $0.id == pointer.node }) else {
            return initialTarget(in: tiles).map(SweepMapCommand.point) ?? .none
        }
        switch key {
        case .move(let direction):
            return SweepMapNavigation.neighbor(
                of: tile.id, toward: direction, in: tiles.map { (id: $0.id, rect: $0.rect) }
            ).map(SweepMapCommand.point) ?? .none
        case .open:
            guard let target = liveTarget(for: tile, level: level) else { return .none }
            if target.isDrillable { return .drill(target, then: pointer.child) }
            if target.kind == .aggregate, !target.children.isEmpty { return .revealRest }
            return .none
        case .toggle:
            guard let target = liveTarget(for: tile, level: level) else { return .none }
            return toggle(pointer: pointer, tile: target, state: state)
        case .back:
            return .none
        }
    }

    private static func liveTarget(for tile: SweepMapTile, level: SweepNode?) -> SweepNode? {
        guard let level, tile.node.kind != .aggregate else { return tile.node }
        return SweepMapLiveTarget.node(for: tile.id, in: level)
    }

    /// Where a fresh keyboard pointer lands: the largest item that can be acted on.
    static func initialTarget(in tiles: [SweepMapTile]) -> SweepNode.ID? {
        (tiles.first { $0.node.kind != .aggregate } ?? tiles.first)?.id
    }

    /// Space acts on what the tooltip describes: the preview item under the pointer, else the tile.
    private static func toggle(
        pointer: SweepMapPointer, tile: SweepNode,
        state: (SweepNode) -> SweepViewModel.NodeSelectionState
    ) -> SweepMapCommand {
        var target = tile
        if let childID = pointer.child {
            guard let child = tile.children.first(where: { $0.id == childID }) else {
                // Only a preview's own 「其余」 block has no node of its own.
                return .explain(SweepSelectionExplanation(kind: .foldedRest))
            }
            target = child
        }
        let current = state(target)
        switch current {
        case .selectable: return .select(target)
        case .selected: return .deselect(target)
        default:
            return SweepSelectionExplanation.reason(for: target, state: current).map(SweepMapCommand.explain) ?? .none
        }
    }
}

enum SweepMapNavigation {
    /// The tile an arrow key moves to: the nearest one past the origin's edge in that direction,
    /// preferring the one across from the origin's centre. Nil at the map's edge.
    static func neighbor<ID: Equatable>(
        of id: ID, toward direction: SweepMapDirection, in rects: [(id: ID, rect: CGRect)]
    ) -> ID? {
        guard let origin = rects.first(where: { $0.id == id })?.rect else { return nil }
        var best: (id: ID, score: CGFloat)?
        for candidate in rects where candidate.id != id {
            guard let score = score(from: origin, to: candidate.rect, toward: direction) else { continue }
            if best.map({ score < $0.score }) ?? true { best = (candidate.id, score) }
        }
        return best?.id
    }

    /// Lower is closer. Distance along the direction weighs four times the miss across it, so an
    /// adjacent tile on another line still beats a distant one on the same line.
    private static func score(from origin: CGRect, to rect: CGRect, toward direction: SweepMapDirection) -> CGFloat? {
        let tolerance: CGFloat = 1
        let gap: CGFloat
        let span: ClosedRange<CGFloat>
        let centre: CGFloat
        switch direction {
        case .right:
            guard rect.minX >= origin.maxX - tolerance else { return nil }
            gap = rect.minX - origin.maxX
            span = rect.minY...rect.maxY
            centre = origin.midY
        case .left:
            guard rect.maxX <= origin.minX + tolerance else { return nil }
            gap = origin.minX - rect.maxX
            span = rect.minY...rect.maxY
            centre = origin.midY
        case .down:
            guard rect.minY >= origin.maxY - tolerance else { return nil }
            gap = rect.minY - origin.maxY
            span = rect.minX...rect.maxX
            centre = origin.midX
        case .up:
            guard rect.maxY <= origin.minY + tolerance else { return nil }
            gap = origin.minY - rect.maxY
            span = rect.minX...rect.maxX
            centre = origin.midX
        }
        let miss = centre < span.lowerBound ? span.lowerBound - centre : max(0, centre - span.upperBound)
        return max(0, gap) * 4 + miss
    }
}

enum SweepMapHitTest {
    /// Uses the same prepared preview geometry as the renderer, so pointer movement does no layout work.
    static func pointer(at location: CGPoint, in snapshot: SweepMapSnapshot) -> SweepMapPointer? {
        guard let tile = snapshot.tiles.first(where: { $0.rect.contains(location) }) else { return nil }
        var child: SweepNode.ID?
        let frame = SweepTileGeometry.visualFrame(of: tile.rect)
        if let preview = snapshot.preview(for: tile.id) {
            let local = CGPoint(
                x: location.x - frame.minX - preview.rect.minX,
                y: location.y - frame.minY - preview.rect.minY)
            child = preview.tiles.first { $0.rect.contains(local) }?.id
        }
        return SweepMapPointer(node: tile.id, child: child, source: .pointer)
    }

    /// Compatibility path for standalone callers without a prepared snapshot.
    static func pointer(at location: CGPoint, in tiles: [SweepMapTile]) -> SweepMapPointer? {
        guard let tile = tiles.first(where: { $0.rect.contains(location) }) else { return nil }
        var child: SweepNode.ID?
        let frame = SweepTileGeometry.visualFrame(of: tile.rect)
        if tile.node.isDrillable, let preview = SweepTileGeometry.previewRect(in: frame.size) {
            let local = CGPoint(
                x: location.x - frame.minX - preview.minX,
                y: location.y - frame.minY - preview.minY)
            child = SweepTileGeometry.previewTiles(for: tile.node, in: preview.size)
                .first { $0.rect.contains(local) }?.id
        }
        return SweepMapPointer(node: tile.id, child: child, source: .pointer)
    }
}
/// Pure placement for the floating description: keep the pointed tile's title and mark clear,
/// then prefer positions that cover less of the neighboring tile titles.
enum SweepMapTooltipPlacement {
    private enum Direction: CaseIterable {
        case down, up, right, left
    }

    static func frame(
        tooltipSize: CGSize,
        mapBounds: CGRect,
        targetFrame: CGRect,
        location: CGPoint?,
        titleBand: CGRect? = nil,
        selectionMark: CGRect? = nil,
        neighborTitleBands: [CGRect] = []
    ) -> CGRect {
        let margin: CGFloat = 8
        let gap: CGFloat = 8
        let safeBounds = CGRect(
            x: mapBounds.minX + min(margin, mapBounds.width / 2),
            y: mapBounds.minY + min(margin, mapBounds.height / 2),
            width: max(0, mapBounds.width - margin * 2),
            height: max(0, mapBounds.height - margin * 2))
        let size = CGSize(
            width: min(max(0, tooltipSize.width), safeBounds.width),
            height: min(max(0, tooltipSize.height), safeBounds.height))
        let priorityBlockers = [titleBand, selectionMark].compactMap { frame -> CGRect? in
            guard let frame, !frame.isNull, !frame.isEmpty else { return nil }
            return frame
        }
        let neighborTitleBands = neighborTitleBands.filter { !$0.isNull && !$0.isEmpty }
        let centeredX = targetFrame.midX - size.width / 2
        let down: CGRect
        let up: CGRect
        let right: CGRect
        let left: CGRect
        if let location {
            down = CGRect(x: location.x + 14, y: location.y + 18, width: size.width, height: size.height)
            up = CGRect(x: location.x + 14, y: location.y - size.height - 14, width: size.width, height: size.height)
            right = CGRect(x: location.x + 18, y: location.y - size.height / 2, width: size.width, height: size.height)
            left = CGRect(x: location.x - size.width - 18, y: location.y - size.height / 2, width: size.width, height: size.height)
        } else {
            down = CGRect(
                x: centeredX, y: (titleBand?.maxY ?? targetFrame.minY) + gap,
                width: size.width, height: size.height)
            up = CGRect(
                x: centeredX, y: targetFrame.minY - size.height - gap,
                width: size.width, height: size.height)
            right = CGRect(
                x: targetFrame.maxX + gap, y: targetFrame.midY - size.height / 2,
                width: size.width, height: size.height)
            left = CGRect(
                x: targetFrame.minX - size.width - gap, y: targetFrame.midY - size.height / 2,
                width: size.width, height: size.height)
        }
        let candidates = [down, up, right, left]
        let exact = candidates.filter { safeBounds.contains($0) }
        let targetClear = exact.filter { overlapArea($0, priorityBlockers) == 0 }
        if let best = leastObscuring(targetClear, titleBands: neighborTitleBands) {
            return best
        }

        let boundedCandidates = candidates.map { clamp($0, to: safeBounds) }
        var fallback = boundedCandidates
        let allBlockers = priorityBlockers
        for candidate in boundedCandidates {
            for blocker in allBlockers where candidate.intersects(blocker) {
                for direction in Direction.allCases {
                    fallback.append(clamp(
                        shifting(candidate, around: blocker, toward: direction, gap: gap),
                        to: safeBounds))
                }
            }
        }
        return leastObscuring(
            fallback, titleBands: neighborTitleBands, priorityBlockers: priorityBlockers)
            ?? clamp(down, to: safeBounds)
    }

    private static func leastObscuring(
        _ candidates: [CGRect],
        titleBands: [CGRect],
        priorityBlockers: [CGRect] = []
    ) -> CGRect? {
        var best: CGRect?
        var bestPriorityOverlap = CGFloat.infinity
        var bestTitleOverlap = CGFloat.infinity
        for candidate in candidates {
            let priorityOverlap = overlapArea(candidate, priorityBlockers)
            let titleOverlap = overlapArea(candidate, titleBands)
            if priorityOverlap < bestPriorityOverlap
                || (priorityOverlap == bestPriorityOverlap && titleOverlap < bestTitleOverlap) {
                best = candidate
                bestPriorityOverlap = priorityOverlap
                bestTitleOverlap = titleOverlap
            }
        }
        return best
    }

    private static func overlapArea(_ frame: CGRect, _ blockers: [CGRect]) -> CGFloat {
        blockers.reduce(0) { total, blocker in
            let intersection = frame.intersection(blocker)
            return total + (intersection.isNull ? 0 : intersection.width * intersection.height)
        }
    }

    private static func clamp(_ frame: CGRect, to bounds: CGRect) -> CGRect {
        let size = CGSize(
            width: min(max(0, frame.width), bounds.width),
            height: min(max(0, frame.height), bounds.height))
        return CGRect(
            x: min(max(bounds.minX, frame.minX), bounds.maxX - size.width),
            y: min(max(bounds.minY, frame.minY), bounds.maxY - size.height),
            width: size.width, height: size.height)
    }

    private static func shifting(
        _ frame: CGRect, around blocker: CGRect, toward direction: Direction, gap: CGFloat
    ) -> CGRect {
        switch direction {
        case .down:
            frame.offsetBy(dx: 0, dy: blocker.maxY + gap - frame.minY)
        case .up:
            frame.offsetBy(dx: 0, dy: blocker.minY - gap - frame.maxY)
        case .right:
            frame.offsetBy(dx: blocker.maxX + gap - frame.minX, dy: 0)
        case .left:
            frame.offsetBy(dx: blocker.minX - gap - frame.maxX, dy: 0)
        }
    }
}





extension SweepTileGeometry {
    /// Where a tile is drawn inside its layout cell: inset by half the gap on every side.
    static func visualFrame(of cell: CGRect) -> CGRect {
        CGRect(
            x: cell.minX + gap / 2, y: cell.minY + gap / 2,
            width: max(0.5, cell.width - gap), height: max(0.5, cell.height - gap))
    }

    /// The next level inside a folder tile, compacted like a level of its own so drawing and
    /// hit-testing agree.
    static func previewTiles(for node: SweepNode, in size: CGSize) -> [SweepMapTile] {
        layout(ordered: SweepMapCompaction.layout(for: node, in: size).mapItems, in: CGRect(origin: .zero, size: size))
    }

    /// The current level as drawn in a map of this size.
    static func levelTiles(for node: SweepNode, in size: CGSize) -> [SweepMapTile] {
        layout(ordered: SweepMapCompaction.layout(for: node, in: size).mapItems, in: CGRect(origin: .zero, size: size))
    }
}

/// A level as the map draws it and the list shows it.
struct SweepLevelLayout: Equatable, Sendable {
    /// Drawn on the map, largest first: real items and at most one 「其余」 node.
    let mapItems: [SweepNode]
    /// Real items folded into the 「其余」 node, largest first.
    let folded: [SweepNode]
    /// Items with no readable or no positive size: listed after everything else, never drawn.
    let undrawn: [SweepNode]
    /// Stable row identity/order, computed with the background layout for animated list diffs.
    let rowMotionKey: [SweepNode.ID]

    init(mapItems: [SweepNode], folded: [SweepNode], undrawn: [SweepNode]) {
        self.mapItems = mapItems
        self.folded = folded
        self.undrawn = undrawn
        var rowIDs: [SweepNode.ID] = []
        rowIDs.reserveCapacity(mapItems.count + undrawn.count)
        rowIDs.append(contentsOf: mapItems.lazy.map(\.id))
        rowIDs.append(contentsOf: undrawn.lazy.map(\.id))
        rowMotionKey = rowIDs
    }

    /// The 「其余」 tile, when the map draws one. It holds the folded items and the scanner's own
    /// aggregate as children, has no path and is never selectable.
    var rest: SweepNode? { mapItems.first { $0.kind == .aggregate } }
}

enum SweepMapCompaction {
    /// A tile smaller than 24 × 24 pt can show neither a name nor a mark, and is a poor pointer
    /// target; the map folds such items instead of drawing slivers.
    static let minimumTileArea: CGFloat = 576

    /// Folds the tail of items too small for a tile of their own into one neutral 「其余」 node,
    /// together with the scanner's aggregate. A single small item stays as it is unless an
    /// aggregate is there to take it, so folding never just swaps one small tile for another.
    static func layout(for level: SweepNode, in size: CGSize) -> SweepLevelLayout {
        var measured: [SweepNode] = []
        var aggregates: [SweepNode] = []
        var undrawn: [SweepNode] = []
        for child in level.children {
            if child.kind == .aggregate, (child.allocated ?? 0) > 0 {
                aggregates.append(child)
            } else if child.kind != .aggregate, child.usage != nil {
                measured.append(child)
            } else {
                undrawn.append(child)
            }
        }
        measured.sort(by: isLarger)

        let area = Double(max(0, size.width) * max(0, size.height))
        let total = Double(sum(measured + aggregates).allocated)
        var foldStart = measured.count
        if area > 0, total > 0 {
            foldStart = measured.firstIndex {
                area * Double($0.allocated ?? 0) / total < Double(minimumTileArea)
            } ?? measured.count
        }
        let tail = measured[foldStart...]
        let folds = level.url != nil && (tail.count >= 2 || (!tail.isEmpty && !aggregates.isEmpty))

        guard folds, let parent = level.url else {
            undrawn.append(contentsOf: measured.filter { ($0.allocated ?? 0) <= 0 })
            let drawn = measured.filter { ($0.allocated ?? 0) > 0 } + aggregates
            return SweepLevelLayout(mapItems: drawn.sorted(by: isLarger), folded: [], undrawn: undrawn)
        }
        let folded = Array(tail)
        let members = folded + aggregates
        let usage = sum(members)
        var directItemCount: Int? = folded.count
        for aggregate in aggregates {
            guard let aggregateCount = aggregate.directItemCount,
                  let accumulatedCount = directItemCount else {
                directItemCount = nil
                break
            }
            let (count, overflow) = accumulatedCount.addingReportingOverflow(max(0, aggregateCount))
            directItemCount = overflow ? .max : count
        }
        let rest = SweepNode(
            id: .aggregate(parent: parent), name: "", kind: .aggregate,
            usage: SweepUsage(allocated: usage.allocated, logical: usage.logical),
            isComplete: members.allSatisfy(\.isComplete),
            // Keep recursive item counts separate from the number of direct entries.
            itemCount: members.reduce(0) { total, node in
                let sum = total.addingReportingOverflow(max(0, node.itemCount))
                return sum.overflow ? .max : sum.partialValue
            },
            directItemCount: directItemCount,
            children: members, category: .other, safety: .safe)
        let drawn = Array(measured[..<foldStart]) + [rest]
        return SweepLevelLayout(mapItems: drawn.sorted(by: isLarger), folded: folded, undrawn: undrawn)
    }

    /// Largest first; equal sizes by name so the order never shuffles between renders.
    private static func isLarger(_ left: SweepNode, _ right: SweepNode) -> Bool {
        let a = left.allocated ?? 0
        let b = right.allocated ?? 0
        return a == b ? left.name.localizedStandardCompare(right.name) == .orderedAscending : a > b
    }

    private static func sum(_ nodes: [SweepNode]) -> (allocated: Int64, logical: Int64) {
        nodes.reduce((allocated: Int64(0), logical: Int64(0))) { total, node in
            let allocated = total.allocated.addingReportingOverflow(max(0, node.usage?.allocated ?? 0))
            let logical = total.logical.addingReportingOverflow(max(0, node.usage?.logical ?? 0))
            return (allocated.overflow ? .max : allocated.partialValue, logical.overflow ? .max : logical.partialValue)
        }
    }
}
