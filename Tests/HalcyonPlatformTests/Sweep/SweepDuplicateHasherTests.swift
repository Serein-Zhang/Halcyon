import Darwin
import Foundation
import Testing
@testable import HalcyonPlatform

@Suite struct SweepDuplicateHasherTests {
    @Test func differentMiddleOrTailBytesDoNotFormDuplicateGroups() throws {
        let root = try temporaryRoot()
        defer { try? FileManager.default.removeItem(at: root) }

        let original = (0..<128).map { UInt8($0 % 251) }
        var middleDifference = original
        middleDifference[64] ^= 0xff
        var tailDifference = original
        tailDifference[127] ^= 0xff
        let files = try [
            makeFile("original", bytes: original, in: root),
            makeFile("middle", bytes: middleDifference, in: root),
            makeFile("tail", bytes: tailDifference, in: root),
        ]

        let result = hash(files, sampleSize: 16)
        #expect(result?.unreadableCount == 0)
        #expect(result?.sets.isEmpty == true)
    }

    @Test func groupsThreeFilesWithIdenticalContents() throws {
        let root = try temporaryRoot()
        defer { try? FileManager.default.removeItem(at: root) }

        let contents = (0..<160).map { UInt8(($0 * 17) % 251) }
        let files = try [
            makeFile("c.bin", bytes: contents, in: root),
            makeFile("a.bin", bytes: contents, in: root),
            makeFile("b.bin", bytes: contents, in: root),
        ]

        let result = hash(files, sampleSize: 16)
        #expect(result?.unreadableCount == 0)
        #expect(result?.sets.count == 1)
        guard let group = result?.sets.first else { return }
        #expect(group.files.count == 3)
        #expect(group.files.map { $0.url.lastPathComponent } == ["a.bin", "b.bin", "c.bin"])
        #expect(group.digest.count == 64)
        #expect(group.digest == group.digest.lowercased())
    }

    @Test func differentSizesWithTheSamePrefixAreNotGrouped() throws {
        let root = try temporaryRoot()
        defer { try? FileManager.default.removeItem(at: root) }

        let prefix = [UInt8](repeating: 0x41, count: 80)
        let longer = prefix + [UInt8](repeating: 0x42, count: 24)
        let files = try [
            makeFile("short.bin", bytes: prefix, in: root),
            makeFile("long.bin", bytes: longer, in: root),
        ]

        let result = hash(files, sampleSize: 16)
        #expect(result?.unreadableCount == 0)
        #expect(result?.sets.isEmpty == true)
    }

    @Test func hashesSmallFilesAsWholeContents() throws {
        let root = try temporaryRoot()
        defer { try? FileManager.default.removeItem(at: root) }

        let contents = [UInt8](repeating: 0x5a, count: 23)
        let files = try [
            makeFile("small-a", bytes: contents, in: root),
            makeFile("small-b", bytes: contents, in: root),
        ]

        let result = hash(files, sampleSize: 16)
        #expect(result?.unreadableCount == 0)
        #expect(result?.sets.count == 1)
        #expect(result?.sets.first?.files.count == 2)
    }

    @Test func duplicateRecordsForTheSameInodeDoNotInflateAGroup() throws {
        let root = try temporaryRoot()
        defer { try? FileManager.default.removeItem(at: root) }

        let contents = (0..<96).map { UInt8(($0 * 7) % 251) }
        let first = try makeFile("source.bin", bytes: contents, in: root)
        let linkURL = root.appendingPathComponent("source-link.bin")
        let linkStatus = first.url.path.withCString { sourcePath in
            linkURL.path.withCString { destinationPath in Darwin.link(sourcePath, destinationPath) }
        }
        #expect(linkStatus == 0)
        guard linkStatus == 0 else { return }
        let hardLinkRecord = try makeRecord(at: linkURL)
        let independentCopy = try makeFile("independent.bin", bytes: contents, in: root)

        let result = hash([first, hardLinkRecord, independentCopy], sampleSize: 16)
        #expect(result?.unreadableCount == 0)
        #expect(result?.sets.count == 1)
        guard let group = result?.sets.first else { return }
        #expect(group.files.count == 2)
        #expect(group.files[0].device != group.files[1].device || group.files[0].inode != group.files[1].inode)
    }

    @Test func deletedFilesAreCountedWithoutAffectingOtherGroups() throws {
        let root = try temporaryRoot()
        defer { try? FileManager.default.removeItem(at: root) }

        let duplicateContents = [UInt8](repeating: 0x31, count: 128)
        let orphanContents = [UInt8](repeating: 0x72, count: 128)
        let first = try makeFile("duplicate-a", bytes: duplicateContents, in: root)
        let second = try makeFile("duplicate-b", bytes: duplicateContents, in: root)
        let removed = try makeFile("removed", bytes: orphanContents, in: root)
        let orphanPeer = try makeFile("orphan-peer", bytes: orphanContents, in: root)
        try FileManager.default.removeItem(at: removed.url)

        let result = hash([first, second, removed, orphanPeer], sampleSize: 16)
        #expect(result?.unreadableCount == 1)
        #expect(result?.sets.count == 1)
        #expect(result?.sets.first?.files.count == 2)
    }

    @Test func returnsNilWhenCancelled() throws {
        let root = try temporaryRoot()
        defer { try? FileManager.default.removeItem(at: root) }

        let file = try makeFile("file", bytes: [UInt8](repeating: 0x11, count: 64), in: root)
        let result = SweepDuplicateHasher.duplicateSets(
            among: [file, file], options: options(sampleSize: 16), progress: { _, _, _ in },
            isCancelled: { true }
        )
        #expect(result == nil)
    }
}

private func hash(_ files: [SweepDuplicateFile], sampleSize: Int) -> SweepDuplicateHashing? {
    SweepDuplicateHasher.duplicateSets(
        among: files, options: options(sampleSize: sampleSize), progress: { _, _, _ in },
        isCancelled: { false }
    )
}

private func options(sampleSize: Int) -> SweepDuplicateOptions {
    SweepDuplicateOptions(
        minimumSize: 1, maximumCandidates: 100, maximumConcurrentReads: 2,
        sampleSize: sampleSize, readBufferSize: 4_096
    )
}

private func temporaryRoot() throws -> URL {
    let root = FileManager.default.temporaryDirectory
        .appendingPathComponent("SweepDuplicateHasherTests-\(UUID().uuidString)", isDirectory: true)
    try FileManager.default.createDirectory(at: root, withIntermediateDirectories: false)
    return root
}

private func makeFile(_ name: String, bytes: [UInt8], in root: URL) throws -> SweepDuplicateFile {
    let url = root.appendingPathComponent(name)
    try Data(bytes).write(to: url)
    return try makeRecord(at: url)
}

private func makeRecord(at url: URL) throws -> SweepDuplicateFile {
    var info = stat()
    let status = url.path.withCString { Darwin.lstat($0, &info) }
    guard status == 0 else { throw POSIXError(POSIXErrorCode(rawValue: errno) ?? .EIO) }
    return SweepDuplicateFile(
        url: url, size: Int64(info.st_size), allocated: Int64(info.st_blocks) * 512,
        device: Int64(info.st_dev), inode: Int64(info.st_ino),
        modified: Date(timeIntervalSince1970: TimeInterval(info.st_mtimespec.tv_sec))
    )
}
