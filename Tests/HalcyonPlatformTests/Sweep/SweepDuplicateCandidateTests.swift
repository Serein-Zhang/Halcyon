import Darwin
import Foundation
import Testing

@testable import HalcyonPlatform

@Suite struct SweepDuplicateCandidateTests {
    @Test func duplicateCandidateCapturesTheCurrentRegularFileAndIsTrashOnly() throws {
        let fixture = try DuplicateCandidateFixture()
        defer { fixture.remove() }
        let url = fixture.root.appendingPathComponent("candidate.bin")
        try Data("candidate contents".utf8).write(to: url)
        let file = try duplicateCandidateFile(at: url)

        let candidate = try SweepCandidate.duplicate(file, scanRoot: fixture.root)

        #expect(candidate.url == URL(
            fileURLWithPath: sweepDuplicateStableRootPath(for: fixture.root) + "/candidate.bin"))
        #expect(candidate.identity.isRegular)
        #expect(candidate.identity.device == file.device)
        #expect(candidate.identity.inode == file.inode)
        #expect(candidate.identity.size == file.size)
        #expect(candidate.usage.logical == file.size)
        #expect(candidate.isTrashOnly)
        #expect(candidate.digest == nil)
        let enumeration = try #require(SweepDuplicateEnumerator.enumerate(
            root: fixture.root, options: SweepDuplicateOptions(minimumSize: 1),
            progress: { _, _ in }, isCancelled: { false }))
        let enumerated = try #require(enumeration.files.first)
        let enumeratedCandidate = try SweepCandidate.duplicate(enumerated, scanRoot: fixture.root)
        #expect(enumeratedCandidate.url == enumerated.url)
        if case .legacy = candidate.digestVersion {
        } else {
            Issue.record("普通文件候选应使用 legacy 摘要版本")
        }
    }

    @Test func duplicateCandidateRejectsFilesChangedSinceTheDuplicateScan() throws {
        let fixture = try DuplicateCandidateFixture()
        defer { fixture.remove() }
        let url = fixture.root.appendingPathComponent("candidate.bin")
        try Data("before".utf8).write(to: url)
        let original = try duplicateCandidateFile(at: url)

        try Data("a different size".utf8).write(to: url)
        #expect(throws: SweepFailure.changedSinceScan) {
            try SweepCandidate.duplicate(original, scanRoot: fixture.root)
        }

        let replacedURL = fixture.root.appendingPathComponent("replaced.bin")
        try FileManager.default.moveItem(at: url, to: replacedURL)
        try Data("before".utf8).write(to: url)
        let replacement = try duplicateCandidateFile(at: url)
        #expect(replacement.inode != original.inode)
        #expect(throws: SweepFailure.changedSinceScan) {
            try SweepCandidate.duplicate(original, scanRoot: fixture.root)
        }
    }

    @Test func duplicateCandidateRejectsFilesWithChangedModificationTimes() throws {
        let fixture = try DuplicateCandidateFixture()
        defer { fixture.remove() }
        let url = fixture.root.appendingPathComponent("candidate.bin")
        try Data("same size".utf8).write(to: url)
        let original = try duplicateCandidateFile(at: url)

        try FileManager.default.setAttributes(
            [.modificationDate: Date(timeIntervalSince1970: original.modified.timeIntervalSince1970 + 2)],
            ofItemAtPath: url.path)
        #expect(throws: SweepFailure.changedSinceScan) {
            try SweepCandidate.duplicate(original, scanRoot: fixture.root)
        }
    }

    @Test func duplicateCandidateAppliesSubmicrosecondModificationTolerance() throws {
        let fixture = try DuplicateCandidateFixture()
        defer { fixture.remove() }
        let url = fixture.root.appendingPathComponent("candidate.bin")
        try Data("candidate".utf8).write(to: url)
        let original = try duplicateCandidateFile(at: url)
        let nearby = SweepDuplicateFile(
            url: original.url, size: original.size, allocated: original.allocated,
            device: original.device, inode: original.inode,
            modified: original.modified.addingTimeInterval(0.000_000_5))
        let later = SweepDuplicateFile(
            url: original.url, size: original.size, allocated: original.allocated,
            device: original.device, inode: original.inode,
            modified: original.modified.addingTimeInterval(0.000_002))

        #expect(try SweepCandidate.duplicate(nearby, scanRoot: fixture.root).url == URL(
            fileURLWithPath: sweepDuplicateStableRootPath(for: fixture.root) + "/candidate.bin"))
        #expect(throws: SweepFailure.changedSinceScan) {
            try SweepCandidate.duplicate(later, scanRoot: fixture.root)
        }
    }

    @Test func duplicateCandidateRejectsOtherDevicesAndDirectorySymlinks() throws {
        let fixture = try DuplicateCandidateFixture()
        defer { fixture.remove() }
        let directory = fixture.root.appendingPathComponent("directory", isDirectory: true)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: false)
        let url = directory.appendingPathComponent("candidate.bin")
        try Data("candidate".utf8).write(to: url)
        let original = try duplicateCandidateFile(at: url)
        let otherDevice = SweepDuplicateFile(
            url: original.url, size: original.size, allocated: original.allocated,
            device: original.device == Int64.max ? original.device - 1 : original.device + 1,
            inode: original.inode, modified: original.modified)
        #expect(throws: SweepFailure.protectedLocation) {
            try SweepCandidate.duplicate(otherDevice, scanRoot: fixture.root)
        }

        let alias = fixture.root.appendingPathComponent("alias", isDirectory: true)
        try FileManager.default.createSymbolicLink(at: alias, withDestinationURL: directory)
        let aliasFile = try duplicateCandidateFile(at: alias.appendingPathComponent("candidate.bin"))
        #expect(throws: SweepFailure.protectedLocation) {
            try SweepCandidate.duplicate(aliasFile, scanRoot: fixture.root)
        }

        let aliasRoot = fixture.container.appendingPathComponent("alias-root", isDirectory: true)
        try FileManager.default.createSymbolicLink(at: aliasRoot, withDestinationURL: fixture.root)
        let rootAliasFile = try duplicateCandidateFile(
            at: aliasRoot.appendingPathComponent("directory/candidate.bin"))
        #expect(throws: SweepFailure.protectedLocation) {
            try SweepCandidate.duplicate(rootAliasFile, scanRoot: aliasRoot)
        }
    }

    @Test func duplicateCandidateRejectsFilesWithNonemptyResourceForks() throws {
        let fixture = try DuplicateCandidateFixture()
        defer { fixture.remove() }
        let url = fixture.root.appendingPathComponent("candidate.bin")
        try Data("candidate".utf8).write(to: url)
        let resourceFork = Data(repeating: 0x52, count: 24)
        let setStatus = resourceFork.withUnsafeBytes { bytes in
            url.path.withCString {
                setxattr($0, "com.apple.ResourceFork", bytes.baseAddress, bytes.count, 0, 0)
            }
        }
        try #require(setStatus == 0)
        let original = try duplicateCandidateFile(at: url)

        #expect(throws: SweepFailure.changedSinceScan) {
            try SweepCandidate.duplicate(original, scanRoot: fixture.root)
        }
    }

    @Test func duplicateCandidateRejectsLibraryPackageAndOutsideLocations() throws {
        let fixture = try DuplicateCandidateFixture()
        defer { fixture.remove() }

        let library = fixture.root.appendingPathComponent("Library", isDirectory: true)
        try FileManager.default.createDirectory(at: library, withIntermediateDirectories: false)
        let libraryFile = library.appendingPathComponent("cache.bin")
        try Data("library".utf8).write(to: libraryFile)
        #expect(throws: SweepFailure.protectedLocation) {
            try SweepCandidate.duplicate(
                duplicateCandidateFile(at: libraryFile), scanRoot: fixture.root)
        }

        let package = fixture.root.appendingPathComponent("Sample.app", isDirectory: true)
        try FileManager.default.createDirectory(at: package, withIntermediateDirectories: false)
        let packageFile = package.appendingPathComponent("Contents")
            .appendingPathComponent("payload.bin")
        try FileManager.default.createDirectory(at: packageFile.deletingLastPathComponent(), withIntermediateDirectories: false)
        try Data("package".utf8).write(to: packageFile)
        #expect(throws: SweepFailure.protectedLocation) {
            try SweepCandidate.duplicate(
                duplicateCandidateFile(at: packageFile), scanRoot: fixture.root)
        }

        let outsideDirectory = fixture.container.appendingPathComponent("outside", isDirectory: true)
        try FileManager.default.createDirectory(at: outsideDirectory, withIntermediateDirectories: false)
        let outsideFile = outsideDirectory.appendingPathComponent("outside.bin")
        try Data("outside".utf8).write(to: outsideFile)
        #expect(throws: SweepFailure.protectedLocation) {
            try SweepCandidate.duplicate(
                duplicateCandidateFile(at: outsideFile), scanRoot: fixture.root)
        }
    }
}

private struct DuplicateCandidateFixture {
    let container: URL
    let root: URL

    init() throws {
        container = FileManager.default.temporaryDirectory
            .appendingPathComponent("halcyon-duplicate-candidate-\(UUID().uuidString)", isDirectory: true)
        root = container.appendingPathComponent("scope", isDirectory: true)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
    }

    func remove() {
        try? FileManager.default.removeItem(at: container)
    }
}

private func duplicateCandidateFile(at url: URL) throws -> SweepDuplicateFile {
    var info = stat()
    guard lstat(url.path, &info) == 0 else { throw SweepFailure.changedSinceScan }
    let identity = SweepIdentity(info)
    return SweepDuplicateFile(
        url: url,
        size: identity.size,
        allocated: identity.usage.allocated,
        device: identity.device,
        inode: identity.inode,
        modified: Date(
            timeIntervalSince1970: TimeInterval(identity.modificationSeconds)
                + TimeInterval(identity.modificationNanos) / 1_000_000_000))
}
