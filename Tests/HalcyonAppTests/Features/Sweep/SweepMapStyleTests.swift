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

    @Test func huesFollowSizeRankAndSkipItemsWithoutASize() {
        let small = node("small", 10)
        let unknown = node("unknown", nil)
        let large = node("large", 1_000)
        let aggregate = SweepNode(
            id: .aggregate(parent: URL(fileURLWithPath: "/tmp")), name: "", kind: .aggregate,
            usage: SweepUsage(allocated: 500, logical: 500), isComplete: false)
        let hues = SweepMapPalette.hueIndices(for: [small, unknown, large, aggregate], startingAt: 3)
        #expect(hues[large.id] == 3)
        #expect(hues[small.id] == 4)
        #expect(hues[unknown.id] == nil)
        #expect(hues[aggregate.id] == nil)
    }

    /// Drilling into a tile keeps its colour on the largest item inside, so the zoom reads as one place.
    @Test func drilledLevelStartsAtTheHueItsFolderWore() {
        let inner = node("inner", 50)
        let second = node("second", 400, children: [inner])
        let first = node("first", 900)
        let root = node("root", 1_300, children: [first, second])
        let rootHues = SweepMapPalette.hueIndices(for: root.children, startingAt: 0)
        #expect(SweepMapPalette.offset(root: root, path: [second]) == rootHues[second.id])
        #expect(SweepMapPalette.hueIndices(for: second.children, startingAt: 1)[inner.id] == 1)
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
