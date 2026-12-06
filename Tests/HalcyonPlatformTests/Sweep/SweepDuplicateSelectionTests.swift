import Foundation
import Testing
@testable import HalcyonPlatform

@Suite struct SweepDuplicateSelectionTests {
    @Test func recommendsFirstFileAndMarksTheRestForRemoval() {
        let keeper = selectionFile("keeper.bin", allocated: 11)
        let second = selectionFile("keeper copy.bin", allocated: 23)
        let third = selectionFile("keeper copy 2.bin", allocated: 37)
        let report = selectionReport(files: [keeper, second, third])
        let selection = SweepDuplicateSelection(report: report)
        let batch = selection.removalBatch(limit: .max, isRemoved: { _ in false })

        #expect(selection.keeper(in: "digest") == keeper.url)
        #expect(selection.recommendationReason(in: "digest") == .copyName)
        #expect(!selection.isMarkedForRemoval(keeper.url, in: "digest"))
        #expect(selection.isMarkedForRemoval(second.url, in: "digest"))
        #expect(selection.isMarkedForRemoval(third.url, in: "digest"))
        #expect(batch.groups.map { $0.files } == [[second, third]])
        #expect(batch.fileCount == 2)
        #expect(batch.allocatedBytes == 60)
        #expect(batch.remainingCount == 0)
        #expect(batch.unavailableCount == 0)
    }

    @Test func ambiguousNamesAreNotPreselectedForRemoval() {
        let project = selectionFile("Project 2024.pdf", allocated: 11)
        let reportFile = selectionFile("Report.pdf", allocated: 23)
        let selection = SweepDuplicateSelection(report: selectionReport(files: [project, reportFile]))

        #expect(selection.recommendationReason(in: "digest") == .uncertain)
        #expect(selection.keeper(in: "digest") == nil)
        #expect(!selection.isMarkedForRemoval(project.url, in: "digest"))
        #expect(!selection.isMarkedForRemoval(reportFile.url, in: "digest"))
        #expect(selection.removalBatch(limit: .max, isRemoved: { _ in false }).fileCount == 0)
    }

    @Test func uncertainGroupShowsSelectedBytesUsingAnUnmarkedKeeper() {
        let first = selectionFile("Project (2024).pdf", allocated: 11)
        let keeper = selectionFile("Report.pdf", allocated: 23)
        let third = selectionFile("Other.pdf", allocated: 37)
        var selection = SweepDuplicateSelection(report: selectionReport(files: [first, keeper, third]))
        #expect(selection.recommendationReason(in: "digest") == .uncertain)
        #expect(selection.keeper(in: "digest") == nil)
        #expect(!selection.isMarkedForRemoval(first.url, in: "digest"))

        selection.setMarkedForRemoval(true, url: first.url, in: "digest")
        selection.setMarkedForRemoval(true, url: third.url, in: "digest")
        let batch = selection.removalBatch(limit: 1, isRemoved: { _ in false })
        #expect(batch.groups.first?.keeper == keeper)
        #expect(batch.groups.first?.files == [first])
        #expect(batch.allocatedBytes == 11)
        #expect(batch.remainingCount == 1)
        #expect(selection.markedReclaimableBytes(in: "digest", isRemoved: { _ in false }) == 48)
        #expect(selection.markedReclaimableBytes(in: "digest", isRemoved: { $0 == third.url }) == 11)
        #expect(selection.markedReclaimableBytes(in: "digest", isRemoved: { $0 == keeper.url }) == 0)
    }

    @Test func markingEveryFileInAnUncertainGroupNeverRemovesTheLastCopy() {
        let files = [
            selectionFile("Project (2024).pdf", allocated: 11),
            selectionFile("Report.pdf", allocated: 23),
            selectionFile("Other.pdf", allocated: 37),
        ]
        var selection = SweepDuplicateSelection(report: selectionReport(files: files))
        for file in files {
            selection.setMarkedForRemoval(true, url: file.url, in: "digest")
        }

        let batch = selection.removalBatch(limit: .max, isRemoved: { _ in false })
        #expect(batch.groups.isEmpty)
        #expect(batch.fileCount == 0)
        #expect(batch.unavailableCount == files.count)
        #expect(selection.markedReclaimableBytes(in: "digest", isRemoved: { _ in false }) == 0)
    }

    @Test func changingKeeperMarksOldKeeperAndUnmarksNewKeeper() {
        let first = selectionFile("first.bin", allocated: 10)
        let second = selectionFile("first copy.bin", allocated: 20)
        let third = selectionFile("first copy 2.bin", allocated: 30)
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
        let firstKeeper = selectionFile("first.bin", allocated: 10)
        let firstA = selectionFile("first copy.bin", allocated: 21)
        let firstB = selectionFile("first copy 2.bin", allocated: 22)
        let secondKeeper = selectionFile("second.bin", allocated: 11)
        let second = selectionFile("second copy.bin", allocated: 23)
        let unavailableKeeper = selectionFile("unavailable.bin", allocated: 12)
        let unavailableA = selectionFile("unavailable copy.bin", allocated: 24)
        let unavailableB = selectionFile("unavailable copy 2.bin", allocated: 25)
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
        let keeper = selectionFile("a.bin", allocated: 10)
        let second = selectionFile("a copy.bin", allocated: 20)
        let third = selectionFile("a copy 2.bin", allocated: 30)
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
        let keeper = selectionFile("a.bin", allocated: 11)
        let repositoryCopy = selectionFile("a copy.bin", allocated: 23, isInGitWorkTree: true)
        let outsideCopy = selectionFile("a copy 2.bin", allocated: 37)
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
        let repositoryKeeper = selectionFile("repo/a.bin", allocated: 11, isInGitWorkTree: true)
        let replacementKeeper = selectionFile("outside/a copy.bin", allocated: 23)
        let duplicate = selectionFile("outside/a copy 2.bin", allocated: 37)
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
        let second = selectionFile("keeper copy.bin", allocated: .max)
        let third = selectionFile("keeper copy 2.bin", allocated: 1)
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
