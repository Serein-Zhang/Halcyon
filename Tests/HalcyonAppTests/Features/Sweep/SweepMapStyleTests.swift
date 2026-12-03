import AppKit
import Foundation
import Testing

@testable import HalcyonApp
@testable import HalcyonPlatform

@Suite struct SweepMapStyleTests {
    private func node(_ name: String, _ bytes: Int64?, kind: SweepNode.Kind = .folder, children: [SweepNode] = []) -> SweepNode {
        SweepNode(
            id: .item(URL(fileURLWithPath: "/tmp/\(name)")), name: name, kind: kind,
            usage: bytes.map { SweepUsage(allocated: $0, logical: $0) }, children: children, safety: .safe)
    }

    @Test func tilesTooSmallForANameShowOnlyTheSizeOrNothing() {
        #expect(SweepTileLabel.layout(for: CGSize(width: 140, height: 80), reservesBadge: true)
            == SweepTileLabel(content: .nameAndSize, clearance: .trailing))
        #expect(SweepTileLabel.layout(for: CGSize(width: 140, height: 28), reservesBadge: false).content == .name)
        #expect(SweepTileLabel.layout(for: CGSize(width: 50, height: 28), reservesBadge: false).content == .size)
        #expect(SweepTileLabel.layout(for: CGSize(width: 40, height: 28), reservesBadge: false).content == .none)
        #expect(SweepTileLabel.layout(for: CGSize(width: 200, height: 12), reservesBadge: false).content == .none)
    }

    /// A narrow, tall tile keeps its name by moving it below the corner mark instead of losing it.
    @Test func narrowTallTilesPlaceTheLabelBelowTheCornerMark() {
        let label = SweepTileLabel.layout(for: CGSize(width: 66, height: 120), reservesBadge: true)
        #expect(label == SweepTileLabel(content: .nameAndSize, clearance: .top))
        let short = SweepTileLabel.layout(for: CGSize(width: 50, height: 30), reservesBadge: true)
        #expect(short.content == .none || short.clearance != .none)
    }

    @Test func huesFollowStableNameOrderAndSkipItemsWithoutASize() {
        let small = node("a-small", 10)
        let unknown = node("unknown", nil)
        let large = node("z-large", 1_000)
        let aggregate = SweepNode(
            id: .aggregate(parent: URL(fileURLWithPath: "/tmp")), name: "", kind: .aggregate,
            usage: SweepUsage(allocated: 500, logical: 500), isComplete: false)
        let hues = SweepMapPalette.hueIndices(for: [large, unknown, small, aggregate], startingAt: 3)
        #expect(hues[small.id] == 3)
        #expect(hues[large.id] == 4)
        #expect(hues[unknown.id] == nil)
        #expect(hues[aggregate.id] == nil)
    }

    @Test func changingSizesDoesNotChangeNodeHues() {
        let first = node("alpha", 10)
        let second = node("beta", 1_000)
        let initial = SweepMapPalette.hueIndices(for: [first, second], startingAt: 2)
        let rescanned = SweepMapPalette.hueIndices(
            for: [node("beta", 5), node("alpha", 2_000)], startingAt: 2)
        #expect(rescanned == initial)
    }

    /// Drilling into a tile keeps its colour on the largest item inside, so the zoom reads as one place.
    @Test func drilledLevelStartsAtTheHueItsFolderWore() throws {
        let inner = node("inner", 50)
        let second = node("a-second", 400, children: [inner])
        let first = node("z-first", 900)
        let root = node("root", 1_300, children: [first, second])
        let rootHues = SweepMapPalette.hueIndices(for: root.children, startingAt: 0)
        let secondHue = try #require(rootHues[second.id])
        #expect(SweepMapPalette.offset(root: root, path: [second]) == secondHue)
        #expect(SweepMapPalette.hueIndices(for: second.children, startingAt: secondHue)[inner.id] == secondHue)
    }

    @Test func previewsAndResultsUseTheSameStartingHue() {
        let folder = node("z-folder", 100, children: [node("inner", 50)])
        let sibling = node("a-sibling", 200)
        let root = node("root", 300, children: [folder, sibling])
        let size = CGSize(width: 300, height: 200)
        let preview = SweepMapSnapshot.make(
            root: root, level: folder, size: size, path: [folder], source: .preview(1))
        let result = SweepMapSnapshot.make(
            root: root, level: folder, size: size, path: [folder], source: .result(1))
        #expect(preview.hues == result.hues)
    }

    @Test func folderNamesTruncateAtTheEndAndFileNamesInTheMiddle() {
        #expect(node("Group Containers", 1).nameTruncation == .tail)
        #expect(node("Installer.dmg", 1, kind: .file).nameTruncation == .middle)
        #expect(node("Final Cut Backups.fcpbundle", 1, kind: .package).nameTruncation == .middle)
    }

    @Test @MainActor func tileNamesBreakOnlyBetweenWords() throws {
        let font = NSFont.systemFont(ofSize: 12, weight: .semibold)
        let applicationWidth = ceil(("Application" as NSString).size(withAttributes: [.font: font]).width) + 1
        let lines = try #require(SweepWrappedTileName.split("Application Support", width: applicationWidth, font: font))
        #expect(lines.0 == "Application")
        #expect(lines.1 == "Support")

        let longWord = "Downloads"
        let narrow = ("Down" as NSString).size(withAttributes: [.font: font]).width
        #expect(SweepWrappedTileName.split(longWord, width: narrow, font: font).map { _ in true } == nil)
        let withLongWord = try #require(SweepWrappedTileName.split("Downloads Archive.dmg", width: narrow, font: font))
        #expect(withLongWord.0 == "Downloads")
        #expect(withLongWord.1 == "Archive.dmg")
    }
}
