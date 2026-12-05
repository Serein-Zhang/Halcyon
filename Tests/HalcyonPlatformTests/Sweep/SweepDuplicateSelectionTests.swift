import Foundation
import Testing
@testable import HalcyonPlatform

@Suite struct SweepDuplicateSelectionTests {
    @Test func recommendsFirstFileAndMarksTheRestForRemoval() {
        let keeper = selectionFile("keeper.bin", allocated: 11)
        let second = selectionFile("second.bin", allocated: 23)
        let third = selectionFile("third.bin", allocated: 37)
        let report = selectionReport(files: [keeper, second, third])
        let selection = SweepDuplicateSelection(report: report)

        #expect(selection.keeper(in: "digest") == keeper.url)
        #expect(!selection.isMarkedForRemoval(keeper.url, in: "digest"))
        #expect(selection.isMarkedForRemoval(second.url, in: "digest"))
        #expect(selection.isMarkedForRemoval(third.url, in: "digest"))
        #expect(selection.filesToRemove(in: report, isRemoved: { _ in false }) == [second, third])
        #expect(selection.reclaimableBytes(in: report, isRemoved: { _ in false }) == 60)
    }

    @Test func changingKeeperMarksOldKeeperAndUnmarksNewKeeper() {
        let first = selectionFile("first.bin", allocated: 10)
        let second = selectionFile("second.bin", allocated: 20)
        let third = selectionFile("third.bin", allocated: 30)
        let report = selectionReport(files: [first, second, third])
        var selection = SweepDuplicateSelection(report: report)

        selection.setKeeper(second.url, in: "digest")

        #expect(selection.keeper(in: "digest") == second.url)
        #expect(selection.isMarkedForRemoval(first.url, in: "digest"))
        #expect(!selection.isMarkedForRemoval(second.url, in: "digest"))
        #expect(selection.isMarkedForRemoval(third.url, in: "digest"))
        #expect(selection.filesToRemove(in: report, isRemoved: { _ in false }) == [first, third])
    }

    @Test func unknownGroupAndFileMutationsHaveNoEffect() {
        let keeper = selectionFile("keeper.bin", allocated: 10)
        let duplicate = selectionFile("duplicate.bin", allocated: 20)
        let unknown = selectionFile("unknown.bin", allocated: 30)
        let report = selectionReport(files: [keeper, duplicate])
        var selection = SweepDuplicateSelection(report: report)
        let original = selection

        selection.setKeeper(duplicate.url, in: "missing-group")
        selection.setKeeper(unknown.url, in: "digest")
        selection.setMarkedForRemoval(false, url: unknown.url, in: "digest")
        selection.setMarkedForRemoval(true, url: duplicate.url, in: "missing-group")

        #expect(selection == original)
        #expect(selection.keeper(in: "missing-group") == nil)
        #expect(!selection.isMarkedForRemoval(unknown.url, in: "digest"))
    }

    @Test func skipsWholeGroupWhenNoUnremovedUnmarkedFileRemains() {
        let keeper = selectionFile("keeper.bin", allocated: 10)
        let second = selectionFile("second.bin", allocated: 20)
        let third = selectionFile("third.bin", allocated: 30)
        let report = selectionReport(files: [keeper, second, third])
        var selection = SweepDuplicateSelection(report: report)
        let alreadyRemoved: (URL) -> Bool = { $0 == keeper.url }

        #expect(selection.filesToRemove(in: report, isRemoved: alreadyRemoved).isEmpty)
        #expect(selection.reclaimableBytes(in: report, isRemoved: alreadyRemoved) == 0)

        selection.setMarkedForRemoval(false, url: second.url, in: "digest")
        #expect(selection.filesToRemove(in: report, isRemoved: alreadyRemoved) == [third])
        #expect(selection.reclaimableBytes(in: report, isRemoved: alreadyRemoved) == 30)
    }

    @Test func reclaimableBytesTracksSelectionAndAlreadyRemovedFiles() {
        let keeper = selectionFile("keeper.bin", allocated: 10)
        let second = selectionFile("second.bin", allocated: 20)
        let third = selectionFile("third.bin", allocated: 30)
        let report = selectionReport(files: [keeper, second, third])
        var selection = SweepDuplicateSelection(report: report)

        #expect(selection.reclaimableBytes(in: report, isRemoved: { _ in false }) == 50)
        selection.setMarkedForRemoval(false, url: second.url, in: "digest")
        #expect(selection.reclaimableBytes(in: report, isRemoved: { _ in false }) == 30)
        #expect(selection.reclaimableBytes(in: report, isRemoved: { $0 == third.url }) == 0)
    }

    @Test func reclaimableBytesSaturatesOnOverflow() {
        let keeper = selectionFile("keeper.bin", allocated: 1)
        let second = selectionFile("second.bin", allocated: .max)
        let third = selectionFile("third.bin", allocated: 1)
        let report = selectionReport(files: [keeper, second, third])
        let selection = SweepDuplicateSelection(report: report)

        #expect(selection.reclaimableBytes(in: report, isRemoved: { _ in false }) == .max)
    }
}

private func selectionFile(_ name: String, allocated: Int64) -> SweepDuplicateFile {
    SweepDuplicateFile(
        url: URL(fileURLWithPath: "/tmp/sweep-duplicate-selection/\(name)"),
        size: 100, allocated: allocated, device: 1, inode: Int64(allocated), modified: .distantPast)
}

private func selectionReport(files: [SweepDuplicateFile]) -> SweepDuplicateReport {
    SweepDuplicateReport(
        root: URL(fileURLWithPath: "/tmp/sweep-duplicate-selection", isDirectory: true),
        options: SweepDuplicateOptions(),
        groups: [SweepDuplicateGroup(id: "digest", size: 100, files: files)],
        filesExamined: files.count, candidateFiles: files.count, unreadableCount: 0,
        isTruncated: false, duration: .seconds(0))
}
