import Combine
import CoreGraphics
import Foundation
import Testing

@testable import HalcyonCore
@testable import HalcyonPlatform
@testable import HalcyonApp

@Suite struct SweepMapInteractionTests {
    private let parentURL = URL(fileURLWithPath: "/sweep-map-fixture", isDirectory: true)
    private let mapSize = CGSize(width: 640, height: 200)
    private let compactSize = CGSize(width: 256, height: 192)

    private func folder(
        at url: URL, usage: Int64, count: Int = 1, complete: Bool = true, children: [SweepNode]
    ) -> SweepNode {
        SweepNode(id: .item(url), name: url.lastPathComponent, kind: .folder,
                  usage: SweepUsage(allocated: usage, logical: usage * 2), isComplete: complete, itemCount: count,
                  children: children, safety: .safe)
    }

    private func file(_ name: String, usage: Int64?, in parent: URL? = nil) -> SweepNode {
        SweepNode(id: .item((parent ?? parentURL).appendingPathComponent(name)), name: name,
                  usage: usage.map { SweepUsage(allocated: $0, logical: $0 * 2) }, safety: .safe)
    }

    private func scannerAggregate(
        usage: Int64, count: Int, directItemCount: Int? = nil, complete: Bool = false
    ) -> SweepNode {
        SweepNode(id: .aggregate(parent: parentURL), name: "", kind: .aggregate,
                  usage: SweepUsage(allocated: usage, logical: usage * 3), isComplete: complete,
                  itemCount: count, directItemCount: directItemCount)
    }

    @Test func neighborMovesInFourDirectionsAndStopsAtEdges() {
        let grid: [(id: String, rect: CGRect)] = [
            ("center", CGRect(x: 20, y: 20, width: 20, height: 20)),
            ("up", CGRect(x: 20, y: 0, width: 20, height: 20)),
            ("down", CGRect(x: 20, y: 40, width: 20, height: 20)),
            ("left", CGRect(x: 0, y: 20, width: 20, height: 20)),
            ("right", CGRect(x: 40, y: 20, width: 20, height: 20)),
        ]
        let steps: [(direction: SweepMapDirection, edge: String)] = [
            (.up, "up"), (.down, "down"), (.left, "left"), (.right, "right"),
        ]
        for (direction, edge) in steps {
            #expect(SweepMapNavigation.neighbor(of: "center", toward: direction, in: grid) == edge)
            #expect(SweepMapNavigation.neighbor(of: edge, toward: direction, in: grid) == nil)
        }
    }

    @Test func neighborPrefersCenterlineButNotOverAnAdjacentTile() {
        let origin = (id: "origin", rect: CGRect(x: 0, y: 20, width: 20, height: 20))
        let offset = (id: "offset", rect: CGRect(x: 20, y: 32, width: 20, height: 20))
        let aligned = (id: "aligned", rect: CGRect(x: 20, y: 10, width: 20, height: 21))
        let distant = (id: "distant", rect: CGRect(x: 50, y: 20, width: 20, height: 20))

        #expect(SweepMapNavigation.neighbor(of: origin.id, toward: .right, in: [origin, offset, aligned]) == aligned.id)
        #expect(SweepMapNavigation.neighbor(of: origin.id, toward: .right, in: [origin, distant, offset]) == offset.id)
    }

    @Test func keyboardStartsOnLargestRealTileAndMovesToNeighbor() {
        let smaller = file("smaller", usage: 100)
        let larger = file("larger", usage: 200)
        let aggregate = scannerAggregate(usage: 400, count: 12)
        let withAggregate = folder(at: parentURL, usage: 700, children: [smaller, aggregate, larger])
        let startingTiles = SweepTileGeometry.levelTiles(for: withAggregate, in: mapSize)
        #expect(SweepMapKeyboard.command(for: .move(.right), pointer: nil, tiles: startingTiles,
                                         canGoBack: false, state: { _ in .selectable }) == .point(larger.id))

        let level = folder(at: parentURL, usage: 300, children: [smaller, larger])
        let tiles = SweepTileGeometry.levelTiles(for: level, in: mapSize)
        let pointer = SweepMapPointer(node: larger.id, source: .keyboard)
        #expect(SweepMapKeyboard.command(for: .move(.right), pointer: pointer, tiles: tiles,
                                         canGoBack: false, state: { _ in .selectable }) == .point(smaller.id))
    }

    @Test func keyboardOpenDrillsIntoFoldersOrRevealsFoldedItems() throws {
        let subdirectory = parentURL.appendingPathComponent("folder", isDirectory: true)
        let child = file("child", usage: 6_000, in: subdirectory)
        let directory = folder(at: subdirectory, usage: 6_000, children: [child])
        let document = file("document", usage: 4_000)
        let level = folder(at: parentURL, usage: 10_002, children: [
            directory, document, file("small-a", usage: 1), file("small-b", usage: 1),
        ])
        let tiles = SweepTileGeometry.levelTiles(for: level, in: compactSize)
        let rest = try #require(tiles.first { $0.node.kind == .aggregate })
        let folderPointer = SweepMapPointer(node: directory.id, child: child.id, source: .pointer)
        let filePointer = SweepMapPointer(node: document.id, source: .keyboard)
        let restPointer = SweepMapPointer(node: rest.id, source: .keyboard)

        #expect(SweepMapKeyboard.command(for: .open, pointer: folderPointer, tiles: tiles,
                                         canGoBack: false, state: { _ in .selectable }) == .drill(directory, then: child.id))
        #expect(SweepMapKeyboard.command(for: .open, pointer: filePointer, tiles: tiles,
                                         canGoBack: false, state: { _ in .selectable }) == .none)
        #expect(SweepMapKeyboard.command(for: .open, pointer: restPointer, tiles: tiles,
                                         canGoBack: false, state: { _ in .unavailable(.aggregate) }) == .revealRest)
    }

    @Test @MainActor func keyboardSpaceSelectsDeselectsOrExplainsWhyNot() async {
        let document = file("document", usage: 300)
        let system = SweepNode(id: .item(URL(fileURLWithPath: "/System/Library")), name: "Library", kind: .folder,
                               usage: SweepUsage(allocated: 400, logical: 500), safety: .protectedReadOnly)
        let aggregate = scannerAggregate(usage: 300, count: 50)
        let level = folder(at: parentURL, usage: 1_000, children: [document, system, aggregate])
        let tiles = SweepTileGeometry.levelTiles(for: level, in: mapSize)
        let model = SweepViewModel()
        let service = FakeSweepService()
        service.scanEvents = [.finished(SweepFixtures.result())]
        await model.start(.startupVolume, service: service).value
        let filePointer = SweepMapPointer(node: document.id, source: .keyboard)
        let systemPointer = SweepMapPointer(node: system.id, source: .keyboard)
        let aggregatePointer = SweepMapPointer(node: aggregate.id, source: .keyboard)

        #expect(SweepMapKeyboard.command(for: .toggle, pointer: filePointer, tiles: tiles,
                                         canGoBack: false, state: model.selectionState(for:)) == .select(document))
        model.setSelected(true, node: document)
        #expect(SweepMapKeyboard.command(for: .toggle, pointer: filePointer, tiles: tiles,
                                         canGoBack: false, state: model.selectionState(for:)) == .deselect(document))
        #expect(SweepMapKeyboard.command(for: .toggle, pointer: systemPointer, tiles: tiles,
                                         canGoBack: false, state: model.selectionState(for:)) ==
                .explain(SweepSelectionExplanation(kind: .systemLocation)))
        #expect(SweepMapKeyboard.command(for: .toggle, pointer: aggregatePointer, tiles: tiles,
                                         canGoBack: false, state: model.selectionState(for:)) ==
                .explain(SweepSelectionExplanation(kind: .scannerAggregate)))
    }


    @Test @MainActor func keyboardSpaceExplainsScanPreviewInsteadOfSelecting() async {
        let document = file("preview-document", usage: 300)
        let level = folder(at: parentURL, usage: 300, children: [document])
        let tiles = SweepTileGeometry.levelTiles(for: level, in: mapSize)
        let model = SweepViewModel()
        let (rootEvents, rootSignal) = AsyncStream<Void>.makeStream()
        var rootCalls = rootEvents.makeAsyncIterator()
        let observation = model.$scanRoot.sink { root in
            if root != nil { _ = rootSignal.yield(()) }
        }
        defer { observation.cancel() }
        let service = FakeSweepService()
        service.scanEvents = [
            .progress(SweepScanProgress(
                usage: SweepUsage(allocated: 300, logical: 600), items: 1, partialRoot: level)),
        ]
        service.holdsScanOpen = true
        let scan = model.start(.startupVolume, service: service)
        _ = await rootCalls.next()

        #expect(model.scanRoot == level)
        #expect(model.selectionState(for: document) == .unavailable(.preview))
        let pointer = SweepMapPointer(node: document.id, source: .keyboard)
        #expect(SweepMapKeyboard.command(for: .toggle, pointer: pointer, tiles: tiles,
                                         canGoBack: false, state: model.selectionState(for:)) ==
                .explain(SweepSelectionExplanation(kind: .scanPreview)))

        model.cancelScan()
        service.finishScan()
        await scan.value
    }
    @Test func keyboardSpaceExplainsPreviewRestInsteadOfSelectingItsFolder() throws {
        let subdirectory = parentURL.appendingPathComponent("folder", isDirectory: true)
        let directory = folder(at: subdirectory, usage: 10_002, children: [
            file("large", usage: 10_000, in: subdirectory),
            file("small-a", usage: 1, in: subdirectory),
            file("small-b", usage: 1, in: subdirectory),
        ])
        let level = folder(at: parentURL, usage: 10_002, children: [directory])
        let tiles = SweepTileGeometry.levelTiles(for: level, in: compactSize)
        let tile = try #require(tiles.first)
        let frame = SweepTileGeometry.visualFrame(of: tile.rect)
        let preview = try #require(SweepTileGeometry.previewRect(in: frame.size))
        let rest = try #require(SweepTileGeometry.previewTiles(for: directory, in: preview.size)
            .first { $0.node.kind == .aggregate })
        let pointer = SweepMapPointer(node: directory.id, child: rest.id, source: .pointer)
        #expect(SweepMapKeyboard.command(for: .toggle, pointer: pointer, tiles: tiles,
                                         canGoBack: false, state: { _ in .selectable }) ==
                .explain(SweepSelectionExplanation(kind: .foldedRest)))
    }

    @Test func keyboardEscapeOnlyGoesBackBelowRoot() {
        let document = file("document", usage: 100)
        let level = folder(at: parentURL, usage: 100, children: [document])
        let tiles = SweepTileGeometry.levelTiles(for: level, in: mapSize)
        #expect(SweepMapKeyboard.command(for: .back, pointer: nil, tiles: tiles,
                                         canGoBack: false, state: { _ in .selectable }) == .none)
        #expect(SweepMapKeyboard.command(for: .back, pointer: nil, tiles: tiles,
                                         canGoBack: true, state: { _ in .selectable }) == .back)
    }

    @Test func hitTestDistinguishesFilePreviewChildAndOutsideMap() throws {
        let subdirectory = parentURL.appendingPathComponent("folder", isDirectory: true)
        let child = file("child", usage: 200, in: subdirectory)
        let directory = folder(at: subdirectory, usage: 200, children: [child])
        let document = file("document", usage: 100)
        let level = folder(at: parentURL, usage: 300, children: [document, directory])
        let tiles = SweepTileGeometry.levelTiles(for: level, in: mapSize)
        let fileTile = try #require(tiles.first { $0.id == document.id })
        let folderTile = try #require(tiles.first { $0.id == directory.id })
        let filePoint = CGPoint(x: fileTile.rect.midX, y: fileTile.rect.midY)
        let frame = SweepTileGeometry.visualFrame(of: folderTile.rect)
        let preview = try #require(SweepTileGeometry.previewRect(in: frame.size))
        let childPoint = CGPoint(x: frame.minX + preview.midX, y: frame.minY + preview.midY)
        let outside = CGPoint(x: mapSize.width + 1, y: mapSize.height / 2)

        #expect(SweepMapHitTest.pointer(at: filePoint, in: tiles) == SweepMapPointer(node: document.id, source: .pointer))
        #expect(SweepMapHitTest.pointer(at: childPoint, in: tiles) ==
                SweepMapPointer(node: directory.id, child: child.id, source: .pointer))
        #expect(SweepMapHitTest.pointer(at: outside, in: tiles) == nil)
    }

    @Test(arguments: [true, false], [true, false])
    func compactionFoldsSmallTailAndScannerAggregate(folderComplete: Bool, scannerComplete: Bool) throws {
        let largest = file("largest", usage: 100_000)
        let second = file("second", usage: 20_000)
        let subdirectory = parentURL.appendingPathComponent("small-folder", isDirectory: true)
        let tinyFolder = folder(at: subdirectory, usage: 10, count: 3, complete: folderComplete, children: [
            file("a", usage: 5, in: subdirectory), file("b", usage: 5, in: subdirectory),
        ])
        let tinyFiles = (1...6).reversed().map { file("tiny-\($0)", usage: Int64($0)) }
        let scanner = scannerAggregate(usage: 100, count: 17, complete: scannerComplete)
        let level = folder(at: parentURL, usage: 120_131,
                           children: [second, scanner] + Array(tinyFiles.reversed()) + [largest, tinyFolder])
        let layout = SweepMapCompaction.layout(for: level, in: compactSize)
        let rest = try #require(layout.rest)

        #expect(layout.mapItems.map(\.id) == [largest.id, second.id, .aggregate(parent: parentURL)])
        #expect(layout.folded == [tinyFolder] + tinyFiles)
        #expect(rest.kind == .aggregate)
        #expect(rest.children == [tinyFolder] + tinyFiles + [scanner])
        #expect(rest.itemCount == 26)
        #expect(rest.directItemCount == nil)
        #expect(rest.usage == SweepUsage(allocated: 131, logical: 362))
        #expect(rest.isComplete == (folderComplete && scannerComplete))
        #expect(SweepMapCompaction.layout(for: level, in: compactSize) == layout)
    }

    @Test func compactionRestCountUsesDirectEntriesAndKeepsRecursiveTotal() throws {
        let foldedFolderCount = 4
        let smallFolders = (0..<foldedFolderCount).map { index in
            let url = parentURL.appendingPathComponent("small-\(index)", isDirectory: true)
            return folder(at: url, usage: 1, count: 2_000, children: [])
        }
        let largest = file("largest", usage: 100_000)
        let scanner = scannerAggregate(usage: 100, count: 43_500, directItemCount: 15)
        let level = folder(at: parentURL, usage: 100_104,
                           children: [largest] + smallFolders + [scanner])
        let layout = SweepMapCompaction.layout(for: level, in: compactSize)
        let rest = try #require(layout.rest)
        let expectedDirectCount = foldedFolderCount + 15

        #expect(rest.directItemCount == expectedDirectCount)
        #expect(rest.itemCount == foldedFolderCount * 2_000 + 43_500)
        #expect(rest.displayName.contains(SweepFormat.count(expectedDirectCount)))
        #expect(!rest.displayName.contains(SweepFormat.count(43_500)))
    }

    @Test @MainActor func foldedAggregateIsUnavailableWithoutBeingMarkedProtected() async throws {
        let level = folder(at: parentURL, usage: 100_002, children: [
            file("large", usage: 100_000), file("small-a", usage: 1), file("small-b", usage: 1),
        ])
        let layout = SweepMapCompaction.layout(for: level, in: compactSize)
        let rest = try #require(layout.rest)
        let model = SweepViewModel()
        let service = FakeSweepService()
        service.scanEvents = [.finished(SweepFixtures.result())]
        await model.start(.startupVolume, service: service).value

        #expect(rest.safety == .safe)
        #expect(model.selectionState(for: rest) == .unavailable(.aggregate))
        let tile = SweepMapTile(node: rest, rect: CGRect(x: 0, y: 0, width: 100, height: 100))
        let command = SweepMapKeyboard.command(
            for: .toggle, pointer: SweepMapPointer(node: rest.id, source: .keyboard),
            tiles: [tile], canGoBack: false, state: model.selectionState(for:))
        #expect(command == .explain(SweepSelectionExplanation(kind: .foldedRest)))
    }

    @Test func aggregateWithoutKnownDirectCountUsesGenericDisplayName() {
        let aggregate = scannerAggregate(usage: 100, count: 43_500)

        #expect(aggregate.displayName == String(localized: "其余项目"))
    }

    @Test func compactionKeepsSingleSmallMeasurableTileWithoutAggregate() {
        let large = file("large", usage: 10_000)
        let tiny = file("tiny", usage: 1)
        let level = folder(at: parentURL, usage: 10_001, children: [tiny, large])
        let layout = SweepMapCompaction.layout(for: level, in: compactSize)
        #expect(layout.mapItems == [large, tiny])
        #expect(layout.folded.isEmpty)
        #expect(layout.rest == nil)
    }

    @Test func compactionLeavesZeroAndUnknownSizesUndrawnWithoutFolding() {
        let large = file("large", usage: 10_000)
        let zero = file("zero", usage: 0)
        let unknown = file("unknown", usage: nil)
        let level = folder(at: parentURL, usage: 10_000, children: [zero, large, unknown])
        let layout = SweepMapCompaction.layout(for: level, in: compactSize)
        #expect(layout.mapItems == [large])
        #expect(Set(layout.undrawn.map(\.id)) == [zero.id, unknown.id])
    }

    @Test func pointerHighlightsRepresentedTileNotItsPreviewChild() {
        let folderID = SweepNode.ID.item(parentURL)
        let childID = file("child", usage: 100).id
        let otherID = file("other", usage: 100).id
        let preview = SweepMapPointer(node: folderID, child: childID, source: .pointer)
        #expect(preview.highlights(folderID))
        #expect(!preview.highlights(childID))
        #expect(!preview.highlights(otherID))
        #expect(SweepMapPointer(node: childID, source: .keyboard).highlights(childID))
        #expect(SweepMapPointer(node: childID, source: .list).highlights(childID))
    }
    @Test func tooltipPlacementPrefersSpaceBelowTheFocusedTileHeader() {
        let bounds = CGRect(x: 0, y: 0, width: 640, height: 400)
        let target = CGRect(x: 200, y: 100, width: 240, height: 240)
        let titleBand = CGRect(x: 200, y: 100, width: 240, height: 48)
        let selectionMark = CGRect(x: 414, y: 100, width: 26, height: 27)

        let frame = SweepMapTooltipPlacement.frame(
            tooltipSize: CGSize(width: 180, height: 90),
            mapBounds: bounds, targetFrame: target, location: nil,
            titleBand: titleBand, selectionMark: selectionMark)

        #expect(frame == CGRect(x: 230, y: 156, width: 180, height: 90))
        #expect(bounds.insetBy(dx: 8, dy: 8).contains(frame))
        #expect(!frame.intersects(titleBand))
        #expect(!frame.intersects(selectionMark))
    }

    @Test func tooltipPlacementFlipsUpWhenDownWouldLeaveTheMap() {
        let bounds = CGRect(x: 0, y: 0, width: 400, height: 220)
        let target = CGRect(x: 180, y: 30, width: 180, height: 170)
        let titleBand = CGRect(x: 180, y: 30, width: 180, height: 20)
        let selectionMark = CGRect(x: 334, y: 30, width: 26, height: 27)

        let frame = SweepMapTooltipPlacement.frame(
            tooltipSize: CGSize(width: 160, height: 90),
            mapBounds: bounds, targetFrame: target, location: CGPoint(x: 210, y: 170),
            titleBand: titleBand, selectionMark: selectionMark)

        #expect(frame == CGRect(x: 224, y: 66, width: 160, height: 90))
        #expect(bounds.insetBy(dx: 8, dy: 8).contains(frame))
        #expect(!frame.intersects(titleBand))
        #expect(!frame.intersects(selectionMark))
    }

    @Test func tooltipPlacementTriesRightThenLeftAfterVerticalOptionsFail() {
        let bounds = CGRect(x: 0, y: 0, width: 500, height: 200)
        let target = CGRect(x: 160, y: 70, width: 80, height: 60)
        let size = CGSize(width: 160, height: 150)

        let right = SweepMapTooltipPlacement.frame(
            tooltipSize: size, mapBounds: bounds, targetFrame: target, location: CGPoint(x: 200, y: 100))
        let left = SweepMapTooltipPlacement.frame(
            tooltipSize: size, mapBounds: bounds, targetFrame: target, location: CGPoint(x: 450, y: 100))

        #expect(right == CGRect(x: 218, y: 25, width: 160, height: 150))
        #expect(left == CGRect(x: 272, y: 25, width: 160, height: 150))
        #expect(bounds.insetBy(dx: 8, dy: 8).contains(right))
        #expect(bounds.insetBy(dx: 8, dy: 8).contains(left))
    }


    @Test func tooltipPlacementPrefersClearNeighborTitleOverDefaultBelowPosition() {
        let bounds = CGRect(x: 0, y: 0, width: 640, height: 400)
        let target = CGRect(x: 200, y: 100, width: 240, height: 240)
        let titleBand = CGRect(x: 200, y: 100, width: 240, height: 48)
        let selectionMark = CGRect(x: 414, y: 100, width: 26, height: 27)
        let neighborTitle = CGRect(x: 230, y: 156, width: 180, height: 24)

        let frame = SweepMapTooltipPlacement.frame(
            tooltipSize: CGSize(width: 180, height: 90),
            mapBounds: bounds, targetFrame: target, location: nil,
            titleBand: titleBand, selectionMark: selectionMark,
            neighborTitleBands: [neighborTitle])

        #expect(frame == CGRect(x: 448, y: 175, width: 180, height: 90))
        #expect(bounds.insetBy(dx: 8, dy: 8).contains(frame))
        #expect(!frame.intersects(titleBand))
        #expect(!frame.intersects(selectionMark))
        #expect(!frame.intersects(neighborTitle))
    }

    @Test func tooltipPlacementAllowsSmallControlledOverlapWhenNoClearSpaceExists() {
        let bounds = CGRect(x: 0, y: 0, width: 180, height: 160)
        let target = CGRect(x: 50, y: 50, width: 80, height: 60)
        let targetTitle = CGRect(x: 80, y: 50, width: 10, height: 10)
        let neighborTitle = CGRect(x: 8, y: 138, width: 150, height: 10)

        let frame = SweepMapTooltipPlacement.frame(
            tooltipSize: CGSize(width: 150, height: 130),
            mapBounds: bounds, targetFrame: target, location: nil,
            titleBand: targetTitle, neighborTitleBands: [neighborTitle])

        #expect(bounds.insetBy(dx: 8, dy: 8).contains(frame))
        #expect(frame.intersects(targetTitle))
        #expect(!frame.intersects(neighborTitle))
    }

    @Test func mapActivationIgnoresTileMissingFromCurrentLevel() throws {
        let staleNode = file("stale", usage: 100)
        let snapshotRoot = folder(at: parentURL, usage: 100, children: [staleNode])
        let staleTile = try #require(SweepTileGeometry.levelTiles(for: snapshotRoot, in: mapSize).first)
        let currentRoot = folder(at: parentURL, usage: 0, children: [])
        let state: (SweepNode) -> SweepViewModel.NodeSelectionState = { _ in .selectable }
        let pointer = SweepMapPointer(node: staleTile.id, source: .keyboard)

        #expect(SweepMapActivation.command(
            tile: staleTile.node, pointer: nil, level: currentRoot,
            allowsNavigation: true, allowsSelection: true, isBusy: false, state: state
        ) == .none)
        #expect(SweepMapKeyboard.command(
            for: .open, pointer: pointer, tiles: [staleTile], canGoBack: false,
            state: state, level: currentRoot
        ) == .none)
        #expect(SweepMapKeyboard.command(
            for: .toggle, pointer: pointer, tiles: [staleTile], canGoBack: false,
            state: state, level: currentRoot
        ) == .none)
    }

    @Test func mapActivationOfPreviewChildDrillsToThatChild() throws {
        let folderURL = parentURL.appendingPathComponent("folder", isDirectory: true)
        let child = file("child", usage: 300, in: folderURL)
        let directory = folder(at: folderURL, usage: 300, children: [child])
        let root = folder(at: parentURL, usage: 300, children: [directory])
        let tile = try #require(SweepTileGeometry.levelTiles(for: root, in: mapSize).first)
        let pointer = SweepMapPointer(node: directory.id, child: child.id, source: .pointer)

        #expect(SweepMapActivation.command(
            tile: tile.node, pointer: pointer, level: root,
            allowsNavigation: true, allowsSelection: true, isBusy: false, state: { _ in .selectable }
        ) == .drill(directory, then: child.id))
    }

    @Test func mapActivationIgnoresPreviewChildFromKeyboardPointer() throws {
        let folderURL = parentURL.appendingPathComponent("folder", isDirectory: true)
        let child = file("child", usage: 300, in: folderURL)
        let directory = folder(at: folderURL, usage: 300, children: [child])
        let root = folder(at: parentURL, usage: 300, children: [directory])
        let tile = try #require(SweepTileGeometry.levelTiles(for: root, in: mapSize).first)
        let pointer = SweepMapPointer(node: directory.id, child: child.id, source: .keyboard)

        #expect(SweepMapActivation.command(
            tile: tile.node, pointer: pointer, level: root,
            allowsNavigation: true, allowsSelection: true, isBusy: false, state: { _ in .selectable }
        ) == .drill(directory, then: nil))
    }

    @Test func mapActivationExplainsProtectedFileInsteadOfSelecting() throws {
        let system = SweepNode(
            id: .item(URL(fileURLWithPath: "/System/Library/fixture")),
            name: "fixture", kind: .file, usage: SweepUsage(allocated: 100, logical: 100),
            safety: .protectedReadOnly)
        let root = folder(at: parentURL, usage: 100, children: [system])
        let tile = try #require(SweepTileGeometry.levelTiles(for: root, in: mapSize).first)

        #expect(SweepMapActivation.command(
            tile: tile.node, pointer: nil, level: root,
            allowsNavigation: true, allowsSelection: true, isBusy: false,
            state: { _ in .unavailable(.protected) }
        ) == .explain(SweepSelectionExplanation(kind: .systemLocation)))
    }

    @Test func mapActivationDoesNotSelectWhileBusyOrSelectionIsDisabled() throws {
        let document = file("document", usage: 100)
        let root = folder(at: parentURL, usage: 100, children: [document])
        let tile = try #require(SweepTileGeometry.levelTiles(for: root, in: mapSize).first)
        let state: (SweepNode) -> SweepViewModel.NodeSelectionState = { _ in .selectable }

        #expect(SweepMapActivation.command(
            tile: tile.node, pointer: nil, level: root,
            allowsNavigation: true, allowsSelection: true, isBusy: true, state: state
        ) == .none)
        #expect(SweepMapActivation.command(
            tile: tile.node, pointer: nil, level: root,
            allowsNavigation: true, allowsSelection: false, isBusy: false, state: state
        ) == .none)
    }

    @Test func mapActivationExplainsEmptyRestAndDoesNotRevealNonemptyRestWithoutNavigation() throws {
        let emptyRest = scannerAggregate(usage: 100, count: 0)
        let rootWithEmptyRest = folder(at: parentURL, usage: 100, children: [emptyRest])
        let emptyTile = try #require(SweepTileGeometry.levelTiles(for: rootWithEmptyRest, in: mapSize).first)

        #expect(SweepMapActivation.command(
            tile: emptyTile.node, pointer: nil, level: rootWithEmptyRest,
            allowsNavigation: true, allowsSelection: true, isBusy: false,
            state: { _ in .unavailable(.aggregate) }
        ) == .explain(SweepSelectionExplanation(kind: .scannerAggregate)))

        let foldedChild = file("folded", usage: 100)
        let nonemptyRest = SweepNode(
            id: .aggregate(parent: parentURL), name: "", kind: .aggregate,
            usage: SweepUsage(allocated: 100, logical: 100), isComplete: false,
            itemCount: 1, children: [foldedChild], category: .other, safety: .safe)
        let rootWithNonemptyRest = folder(at: parentURL, usage: 100, children: [nonemptyRest])
        let nonemptyTile = try #require(
            SweepTileGeometry.levelTiles(for: rootWithNonemptyRest, in: mapSize)
                .first { $0.id == nonemptyRest.id })

        #expect(SweepMapActivation.command(
            tile: nonemptyTile.node, pointer: nil, level: rootWithNonemptyRest,
            allowsNavigation: false, allowsSelection: true, isBusy: false,
            state: { _ in .unavailable(.aggregate) }
        ) == .none)
    }

    @Test func mapActivationUsesCurrentNodeForSelectionState() throws {
        let url = parentURL.appendingPathComponent("changed")
        let snapshotNode = SweepNode(
            id: .item(url), name: "snapshot", usage: SweepUsage(allocated: 100, logical: 100), safety: .safe)
        let liveNode = SweepNode(
            id: .item(url), name: "live", usage: SweepUsage(allocated: 100, logical: 100), safety: .safe)
        let snapshotRoot = folder(at: parentURL, usage: 100, children: [snapshotNode])
        let liveRoot = folder(at: parentURL, usage: 100, children: [liveNode])
        let tile = try #require(SweepTileGeometry.levelTiles(for: snapshotRoot, in: mapSize).first)

        #expect(SweepMapActivation.command(
            tile: tile.node, pointer: nil, level: liveRoot,
            allowsNavigation: true, allowsSelection: true, isBusy: false,
            state: { $0.name == "live" ? .removed : .selectable }
        ) == .explain(SweepSelectionExplanation(kind: .removed)))
    }

    @Test func keyboardUsesCurrentNodeAndItsChildrenWhenLevelIsProvided() throws {
        let folderURL = parentURL.appendingPathComponent("folder", isDirectory: true)
        let staleChild = file("stale-child", usage: 150, in: folderURL)
        let liveChild = file("live-child", usage: 150, in: folderURL)
        let snapshotFolder = folder(at: folderURL, usage: 150, children: [staleChild])
        let liveFolder = folder(at: folderURL, usage: 150, children: [liveChild])
        let snapshotRoot = folder(at: parentURL, usage: 150, children: [snapshotFolder])
        let liveRoot = folder(at: parentURL, usage: 150, children: [liveFolder])
        let tile = try #require(SweepTileGeometry.levelTiles(for: snapshotRoot, in: mapSize).first)
        let pointer = SweepMapPointer(node: liveFolder.id, child: liveChild.id, source: .keyboard)
        let state: (SweepNode) -> SweepViewModel.NodeSelectionState = { _ in .selectable }

        #expect(SweepMapKeyboard.command(
            for: .open, pointer: pointer, tiles: [tile], canGoBack: false,
            state: state, level: liveRoot
        ) == .drill(liveFolder, then: liveChild.id))
        #expect(SweepMapKeyboard.command(
            for: .toggle, pointer: pointer, tiles: [tile], canGoBack: false,
            state: state, level: liveRoot
        ) == .select(liveChild))
    }
}
