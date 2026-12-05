import Foundation
import Testing
@testable import HalcyonPlatform

@Suite struct SweepDuplicateKeeperTests {
    private let home = URL(fileURLWithPath: "/Users/test", isDirectory: true)

    @Test func prefersDocumentsOverDownloadsAcrossStartupVolumePaths() {
        let download = duplicateFile("/System/Volumes/Data/Users/test/Downloads/photo.jpg")
        let document = duplicateFile("/Users/test/Documents/photo.jpg")

        let ranked = SweepDuplicateKeeper.ranked([download, document], home: home)

        #expect(ranked.first?.url == document.url)
    }

    @Test func prefersOriginalNameOverCopyAndNumberedSuffix() {
        let copy = duplicateFile("/Users/test/Archive/a copy.jpg")
        let numberedCopy = duplicateFile("/Users/test/Archive/a (1).jpg")
        let original = duplicateFile("/Users/test/Archive/Nested/LongFolder/Original/a.jpg")

        let ranked = SweepDuplicateKeeper.ranked([copy, numberedCopy, original], home: home)

        #expect(ranked.first?.url == original.url)
    }

    @Test func prefersEarlierFileInTheSameLocation() {
        let laterLexicalPath = duplicateFile("/Users/test/Archive/z.jpg", modified: 200)
        let earlierLexicalPath = duplicateFile("/Users/test/Archive/a.jpg", modified: 100)

        let ranked = SweepDuplicateKeeper.ranked([laterLexicalPath, earlierLexicalPath], home: home)

        #expect(ranked.first?.url == earlierLexicalPath.url)
    }

    @Test func resolvesOtherwiseTiedFilesByStablePathOrder() {
        let laterPath = duplicateFile("/Users/test/Archive/Zebra/x.jpg", modified: 100)
        let earlierPath = duplicateFile("/Users/test/Archive/Alpha/y.jpg", modified: 100)

        let forward = SweepDuplicateKeeper.ranked([laterPath, earlierPath], home: home)
        let reverse = SweepDuplicateKeeper.ranked([earlierPath, laterPath], home: home)

        #expect(forward.map(\.url) == [earlierPath.url, laterPath.url])
        #expect(reverse.map(\.url) == [earlierPath.url, laterPath.url])
    }

    @Test func scansDuplicateGroupsAndIgnoresHardLinksAsSeparateCopies() throws {
        let fileManager = FileManager.default
        let base = fileManager.temporaryDirectory.resolvingSymlinksInPath()
            .appendingPathComponent("SweepDuplicateKeeperTests-\(UUID().uuidString)", isDirectory: true)
        let root = base.appendingPathComponent("scan", isDirectory: true)
        defer { try? fileManager.removeItem(at: base) }

        let documents = root.appendingPathComponent("Documents", isDirectory: true)
        let downloads = root.appendingPathComponent("Downloads", isDirectory: true)
        let other = root.appendingPathComponent("Other", isDirectory: true)
        let hardLinks = other.appendingPathComponent("HardLinks", isDirectory: true)
        for directory in [documents, downloads, other, hardLinks] {
            try fileManager.createDirectory(at: directory, withIntermediateDirectories: true)
        }

        let smallContent = deterministicData(count: 8_192, seed: 17)
        let largeContent = deterministicData(count: 1_048_576, seed: 29)
        let linkedContent = deterministicData(count: 32_768, seed: 43)
        let documentCopy = documents.appendingPathComponent("small.bin")
        let downloadCopy = downloads.appendingPathComponent("small copy.bin")
        let largeFirst = other.appendingPathComponent("large-1.bin")
        let largeSecond = other.appendingPathComponent("large-2.bin")
        let linkedOriginal = hardLinks.appendingPathComponent("linked-original.bin")
        let linkedAlias = hardLinks.appendingPathComponent("linked-alias.bin")
        try smallContent.write(to: documentCopy, options: .atomic)
        try smallContent.write(to: downloadCopy, options: .atomic)
        try largeContent.write(to: largeFirst, options: .atomic)
        try largeContent.write(to: largeSecond, options: .atomic)
        try linkedContent.write(to: linkedOriginal, options: .atomic)
        try fileManager.linkItem(at: linkedOriginal, to: linkedAlias)

        let report = SweepDuplicateScanner.scan(
            root: root,
            home: root,
            options: SweepDuplicateOptions(minimumSize: 1, sampleSize: 1_024),
            progress: { _ in },
            isCancelled: { false }
        )
        #expect(report != nil)
        guard let report else { return }

        #expect(report.groups.count == 2)
        guard report.groups.count == 2 else { return }
        #expect(report.groups[0].reclaimableBytes >= report.groups[1].reclaimableBytes)
        #expect(report.groups[0].size == Int64(largeContent.count))

        let smallGroup = report.groups.first { $0.size == Int64(smallContent.count) }
        #expect(smallGroup?.files.first?.url == documentCopy.standardizedFileURL)
        #expect(smallGroup?.files.first?.url == smallGroup?.recommendedKeeper.url)
        #expect(report.groups.allSatisfy { group in
            group.files.allSatisfy { $0.url != linkedOriginal && $0.url != linkedAlias }
        })
    }
}

private func duplicateFile(_ path: String, modified: TimeInterval = 100) -> SweepDuplicateFile {
    SweepDuplicateFile(
        url: URL(fileURLWithPath: path),
        size: 1_024,
        allocated: 1_024,
        device: 1,
        inode: 1,
        modified: Date(timeIntervalSince1970: modified)
    )
}

private func deterministicData(count: Int, seed: UInt32) -> Data {
    var state = seed
    var bytes: [UInt8] = []
    bytes.reserveCapacity(count)
    for _ in 0..<count {
        state = state &* 1_664_525 &+ 1_013_904_223
        bytes.append(UInt8(truncatingIfNeeded: state >> 24))
    }
    return Data(bytes)
}
