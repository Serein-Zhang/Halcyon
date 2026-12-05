import AppKit
import Foundation
import SwiftUI
import Testing

@testable import HalcyonApp
@testable import HalcyonPlatform
@testable import HalcyonUI

@Suite struct SweepTileNameTests {
    @Test @MainActor func wideTilesKeepTheCompleteName() {
        let font = NSFont.systemFont(ofSize: 12, weight: .semibold)
        let name = "Autodesk Fusion"
        let width = (name as NSString).size(withAttributes: [.font: font]).width + 1

        #expect(SweepTileLabel.nameDisplay(for: name, width: width, font: font) == .complete(name))
    }

    @Test @MainActor func narrowAppPackageTilesKeepAnEightCharacterPrefixWithoutTheExtension() {
        let font = NSFont.systemFont(ofSize: 12, weight: .semibold)
        let node = SweepNode(
            id: .item(URL(fileURLWithPath: "/Applications/Autodesk Fusion.app")),
            name: "Autodesk Fusion.app", kind: .package,
            usage: SweepUsage(allocated: 1, logical: 1), children: [], safety: .safe)
        let name = SweepTileLabel.tileName(for: node)
        let prefix = "Autodesk…"
        let width = (prefix as NSString).size(withAttributes: [.font: font]).width + 0.1

        #expect(name == "Autodesk Fusion")
        #expect(SweepTileLabel.nameDisplay(for: name, width: width, font: font) == .truncated(prefix))
    }

    @Test @MainActor func namesStayHiddenWhenTheEightCharacterPrefixDoesNotFit() {
        let font = NSFont.systemFont(ofSize: 12, weight: .semibold)
        let name = "Autodesk Fusion"
        let tooNarrow = ("Autodesk…" as NSString).size(withAttributes: [.font: font]).width - 0.1

        #expect(SweepTileLabel.nameDisplay(for: name, width: tooNarrow, font: font) == .none)
    }

    @Test @MainActor func shortNamesRemainCompleteWhenTheyFit() {
        let font = NSFont.systemFont(ofSize: 12, weight: .semibold)
        let name = "opt"
        let width = (name as NSString).size(withAttributes: [.font: font]).width + 1

        #expect(SweepTileLabel.nameDisplay(for: name, width: width, font: font) == .complete(name))
    }
}
