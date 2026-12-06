import Foundation
import Testing
@testable import HalcyonPlatform

@Suite struct SweepDuplicateScannerTests {
    @Test func marksDuplicatesUnderGitDirectoryWithoutChangingKeeper() throws {
        let fixture = try SweepDuplicateFixture()
        defer { fixture.removeTemporaryDirectory() }
        try fixture.addGitDirectory()

        try expectDuplicateFiles(in: fixture, areInGitWorkTree: true)
    }

    @Test func marksDuplicatesUnderWorktreeGitFileWithoutChangingKeeper() throws {
        let fixture = try SweepDuplicateFixture()
        defer { fixture.removeTemporaryDirectory() }
        try fixture.addWorktreeGitFile()

        try expectDuplicateFiles(in: fixture, areInGitWorkTree: true)
    }

    @Test func findsGitMarkerAboveSelectedScanRoot() throws {
        let fixture = try SweepDuplicateFixture(scanningSubdirectory: true)
        defer { fixture.removeTemporaryDirectory() }
        try fixture.addGitDirectory()

        try expectDuplicateFiles(in: fixture, areInGitWorkTree: true)
    }

    @Test func leavesDuplicatesOutsideGitWorkTreesUnmarked() throws {
        let fixture = try SweepDuplicateFixture()
        defer { fixture.removeTemporaryDirectory() }

        try expectDuplicateFiles(in: fixture, areInGitWorkTree: false)
    }
    @Test func reportsIneligibleRootAsIncompleteCoverage() {
        let root = URL(fileURLWithPath: "/opt/homebrew/halcyon-nonexistent-\(UUID().uuidString)")
        let report = SweepDuplicateScanner.scan(
            root: root,
            home: root,
            options: SweepDuplicateOptions(minimumSize: 1),
            progress: { _ in },
            isCancelled: { false }
        )

        #expect(report?.groups.isEmpty == true)
        #expect(report?.rootIssue == .excludedLocation)
        #expect(report?.isCoverageComplete == false)
    }
}

private struct SweepDuplicateFixture {
    let temporaryDirectory: URL
    let repositoryRoot: URL
    let scanRoot: URL
    let documentsCopy: URL
    fileprivate let downloadsCopy: URL

    init(scanningSubdirectory: Bool = false) throws {
        let fileManager = FileManager.default
        let temporaryDirectory = fileManager.temporaryDirectory.resolvingSymlinksInPath()
            .standardizedFileURL
            .appendingPathComponent("SweepDuplicateScannerTests-\(UUID().uuidString)", isDirectory: true)
        let repositoryRoot = temporaryDirectory.appendingPathComponent("repository", isDirectory: true)
        let scanRoot = scanningSubdirectory
            ? repositoryRoot.appendingPathComponent("selected", isDirectory: true)
            : repositoryRoot
        let documents = scanRoot.appendingPathComponent("Documents", isDirectory: true)
        let downloads = scanRoot.appendingPathComponent("Downloads", isDirectory: true)
        let documentsCopy = documents.appendingPathComponent("original.bin")
        let downloadsCopy = downloads.appendingPathComponent("copy.bin")

        try fileManager.createDirectory(at: documents, withIntermediateDirectories: true)
        try fileManager.createDirectory(at: downloads, withIntermediateDirectories: true)
        let content = Data(repeating: 0x5A, count: 32_768)
        try content.write(to: documentsCopy, options: .atomic)
        try content.write(to: downloadsCopy, options: .atomic)

        self.temporaryDirectory = temporaryDirectory
        self.repositoryRoot = repositoryRoot
        self.scanRoot = scanRoot
        self.documentsCopy = documentsCopy
        self.downloadsCopy = downloadsCopy
    }

    func addGitDirectory() throws {
        try FileManager.default.createDirectory(
            at: repositoryRoot.appendingPathComponent(".git", isDirectory: true),
            withIntermediateDirectories: false)
    }

    func addWorktreeGitFile() throws {
        let gitFile = repositoryRoot.appendingPathComponent(".git")
        try Data("gitdir: ../.git/worktrees/fixture\n".utf8).write(to: gitFile)
    }

    func scan() -> SweepDuplicateReport? {
        SweepDuplicateScanner.scan(
            root: scanRoot,
            home: scanRoot,
            options: SweepDuplicateOptions(minimumSize: 1, sampleSize: 1_024),
            progress: { _ in },
            isCancelled: { false }
        )
    }

    func removeTemporaryDirectory() {
        try? FileManager.default.removeItem(at: temporaryDirectory)
    }
}

private func expectDuplicateFiles(
    in fixture: SweepDuplicateFixture, areInGitWorkTree expectedMarker: Bool
) throws {
    #expect(try Data(contentsOf: fixture.documentsCopy) == Data(contentsOf: fixture.downloadsCopy))

    let report = fixture.scan()
    #expect(report?.groups.count == 1)
    guard let group = report?.groups.first else { return }

    #expect(group.files.count == 2)
    #expect(Set(group.files.map(\.inode)).count == 2)
    #expect(group.files.allSatisfy { $0.isInGitWorkTree == expectedMarker })
    #expect(group.recommendedKeeper.url == URL(
        fileURLWithPath: sweepDuplicateStableRootPath(for: fixture.scanRoot)
            + "/Documents/original.bin"))
}
