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
        let batch = selection.removalBatch(limit: .max, isRemoved: { _ in false })

        #expect(selection.keeper(in: "digest") == keeper.url)
        #expect(!selection.isMarkedForRemoval(keeper.url, in: "digest"))
        #expect(selection.isMarkedForRemoval(second.url, in: "digest"))
        #expect(selection.isMarkedForRemoval(third.url, in: "digest"))
        #expect(batch.groups.map { $0.files } == [[second, third]])
        #expect(batch.fileCount == 2)
        #expect(batch.allocatedBytes == 60)
        #expect(batch.remainingCount == 0)
        #expect(batch.unavailableCount == 0)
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
        #expect(selection.removalBatch(limit: .max, isRemoved: { _ in false }).groups.first?.files == [first, third])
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

    @Test func unavailableGroupsAreDistinctFromFilesLeftForTheNextBatch() {
        let firstKeeper = selectionFile("first-keeper.bin", allocated: 10)
        let firstA = selectionFile("first-a.bin", allocated: 21)
        let firstB = selectionFile("first-b.bin", allocated: 22)
        let secondKeeper = selectionFile("second-keeper.bin", allocated: 11)
        let second = selectionFile("second.bin", allocated: 23)
        let unavailableKeeper = selectionFile("unavailable-keeper.bin", allocated: 12)
        let unavailableA = selectionFile("unavailable-a.bin", allocated: 24)
        let unavailableB = selectionFile("unavailable-b.bin", allocated: 25)
        let report = selectionReport(groups: [
            SweepDuplicateGroup(id: "first", size: 100, files: [firstKeeper, firstA, firstB]),
            SweepDuplicateGroup(id: "second", size: 100, files: [secondKeeper, second]),
            SweepDuplicateGroup(id: "unavailable", size: 100, files: [
                unavailableKeeper, unavailableA, unavailableB,
            ]),
        ])
        let batch = SweepDuplicateSelection(report: report).removalBatch(limit: 2) {
            $0 == unavailableKeeper.url
        }

        #expect(batch.groups.map { $0.groupID } == ["first"])
        #expect(batch.groups.map { $0.files } == [[firstA, firstB]])
        #expect(batch.fileCount == 2)
        #expect(batch.allocatedBytes == 43)
        #expect(batch.remainingCount == 1)
        #expect(batch.unavailableCount == 2)
    }

    @Test func removedKeeperMakesTheWholeGroupUnavailableUntilAnotherCopyIsUnmarked() {
        let keeper = selectionFile("keeper.bin", allocated: 10)
        let second = selectionFile("second.bin", allocated: 20)
        let third = selectionFile("third.bin", allocated: 30)
        let report = selectionReport(files: [keeper, second, third])
        var selection = SweepDuplicateSelection(report: report)
        let alreadyRemoved: (URL) -> Bool = { $0 == keeper.url }

        let unavailable = selection.removalBatch(limit: .max, isRemoved: alreadyRemoved)
        #expect(unavailable.fileCount == 0)
        #expect(unavailable.allocatedBytes == 0)
        #expect(unavailable.unavailableCount == 2)

        selection.setMarkedForRemoval(false, url: second.url, in: "digest")
        let batch = selection.removalBatch(limit: .max, isRemoved: alreadyRemoved)
        #expect(batch.groups.first?.files == [third])
        #expect(batch.fileCount == 1)
        #expect(batch.allocatedBytes == 30)
        #expect(batch.unavailableCount == 0)
    }

    @Test func repositoryCopiesAreNotAutomaticallySelectedButCanBeSelectedManually() {
        let keeper = selectionFile("keeper.bin", allocated: 11)
        let repositoryCopy = selectionFile("repo/copy.bin", allocated: 23, isInGitWorkTree: true)
        let outsideCopy = selectionFile("outside/copy.bin", allocated: 37)
        let report = selectionReport(files: [keeper, repositoryCopy, outsideCopy])
        var selection = SweepDuplicateSelection(report: report)

        #expect(!selection.isMarkedForRemoval(repositoryCopy.url, in: "digest"))
        #expect(selection.isMarkedForRemoval(outsideCopy.url, in: "digest"))
        #expect(selection.removalBatch(limit: .max, isRemoved: { _ in false }).groups.first?.files == [outsideCopy])

        selection.setMarkedForRemoval(true, url: repositoryCopy.url, in: "digest")
        #expect(selection.isMarkedForRemoval(repositoryCopy.url, in: "digest"))
        #expect(selection.removalBatch(limit: .max, isRemoved: { _ in false }).groups.first?.files == [
            repositoryCopy, outsideCopy,
        ])
    }

    @Test func replacingARepositoryKeeperDoesNotAutomaticallyMarkItForRemoval() {
        let repositoryKeeper = selectionFile("repo/keeper.bin", allocated: 11, isInGitWorkTree: true)
        let replacementKeeper = selectionFile("outside/replacement.bin", allocated: 23)
        let duplicate = selectionFile("outside/duplicate.bin", allocated: 37)
        let report = selectionReport(files: [repositoryKeeper, replacementKeeper, duplicate])
        var selection = SweepDuplicateSelection(report: report)

        selection.setKeeper(replacementKeeper.url, in: "digest")

        #expect(selection.keeper(in: "digest") == replacementKeeper.url)
        #expect(!selection.isMarkedForRemoval(repositoryKeeper.url, in: "digest"))
        #expect(!selection.isMarkedForRemoval(replacementKeeper.url, in: "digest"))
        #expect(selection.isMarkedForRemoval(duplicate.url, in: "digest"))
        #expect(selection.removalBatch(limit: .max, isRemoved: { _ in false }).groups.first?.files == [duplicate])
    }

    @Test func removalBatchSaturatesAllocatedByteOverflow() {
        let keeper = selectionFile("keeper.bin", allocated: 1)
        let second = selectionFile("second.bin", allocated: .max)
        let third = selectionFile("third.bin", allocated: 1)
        let report = selectionReport(files: [keeper, second, third])
        let selection = SweepDuplicateSelection(report: report)

        #expect(selection.removalBatch(limit: .max, isRemoved: { _ in false }).allocatedBytes == .max)
    }
}

private func selectionFile(_ name: String, allocated: Int64, isInGitWorkTree: Bool = false) -> SweepDuplicateFile {
    SweepDuplicateFile(
        url: URL(fileURLWithPath: "/tmp/sweep-duplicate-selection/\(name)"),
        size: 100, allocated: allocated, device: 1, inode: Int64(allocated), modified: .distantPast,
        isInGitWorkTree: isInGitWorkTree)
}

private func selectionReport(files: [SweepDuplicateFile]) -> SweepDuplicateReport {
    selectionReport(groups: [SweepDuplicateGroup(id: "digest", size: 100, files: files)])
}

private func selectionReport(groups: [SweepDuplicateGroup]) -> SweepDuplicateReport {
    let files = groups.flatMap(\.files)
    return SweepDuplicateReport(
        root: URL(fileURLWithPath: "/tmp/sweep-duplicate-selection", isDirectory: true),
        options: SweepDuplicateOptions(),
        groups: groups,
        filesExamined: files.count, candidateFiles: files.count, unreadableCount: 0,
        isTruncated: false, duration: .seconds(0))
}
