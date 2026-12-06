import Darwin
import Foundation
import Testing
@testable import HalcyonPlatform

@Suite struct SweepDuplicateVerifierTests {
    @Test func acceptsUnchangedFilesInInputOrder() throws {
        let root = try temporaryRoot()
        defer { try? FileManager.default.removeItem(at: root) }

        let contents = [UInt8](repeating: 0x31, count: 128)
        let keeper = try makeFile("keeper", bytes: contents, in: root)
        let first = try makeFile("first", bytes: contents, in: root)
        let second = try makeFile("second", bytes: contents, in: root)
        let groupID = try duplicateID([keeper, first, second])

        let result = SweepDuplicateVerifier.verify(
            [(groupID: groupID, keeper: keeper, files: [second, first])],
            options: options(), isCancelled: { false })

        #expect(result == [second, first])
    }

    @Test func rejectsSameSizeInPlaceModifiedRemovalAndAcceptsUnchangedPeer() throws {
        let root = try temporaryRoot()
        defer { try? FileManager.default.removeItem(at: root) }

        let contents = [UInt8](repeating: 0x42, count: 128)
        let keeper = try makeFile("keeper", bytes: contents, in: root)
        let changed = try makeFile("changed", bytes: contents, in: root)
        let unchanged = try makeFile("unchanged", bytes: contents, in: root)
        let groupID = try duplicateID([keeper, changed, unchanged])
        var replacement = contents
        replacement[contents.count / 2] ^= 0xff
        try overwriteInPlace(changed.url, with: replacement)

        let result = SweepDuplicateVerifier.verify(
            [(groupID: groupID, keeper: keeper, files: [changed, unchanged])],
            options: options(), isCancelled: { false })

        #expect(result == [unchanged])
    }

    @Test func rejectsWholeGroupWhenKeeperWasDeleted() throws {
        let root = try temporaryRoot()
        defer { try? FileManager.default.removeItem(at: root) }

        let contents = [UInt8](repeating: 0x53, count: 128)
        let keeper = try makeFile("keeper", bytes: contents, in: root)
        let candidate = try makeFile("candidate", bytes: contents, in: root)
        let groupID = try duplicateID([keeper, candidate])
        try FileManager.default.removeItem(at: keeper.url)

        let result = SweepDuplicateVerifier.verify(
            [(groupID: groupID, keeper: keeper, files: [candidate])],
            options: options(), isCancelled: { false })

        #expect(result?.isEmpty == true)
    }

    @Test func rejectsWholeGroupWhenKeeperWasReplacedWithFIFO() throws {
        let root = try temporaryRoot()
        defer { try? FileManager.default.removeItem(at: root) }

        let contents = [UInt8](repeating: 0x58, count: 128)
        let keeper = try makeFile("keeper", bytes: contents, in: root)
        let candidate = try makeFile("candidate", bytes: contents, in: root)
        let groupID = try duplicateID([keeper, candidate])
        try FileManager.default.removeItem(at: keeper.url)
        let status = keeper.url.path.withCString { Darwin.mkfifo($0, 0o600) }
        guard status == 0 else { throw POSIXError(POSIXErrorCode(rawValue: errno) ?? .EIO) }

        let plan = [(groupID: groupID, keeper: keeper, files: [candidate])]
        let keeperResult = SweepDuplicateVerifier.verifyKeepers(
            plan, options: options(), isCancelled: { false })
        #expect(keeperResult?.isEmpty == true)

        let result = SweepDuplicateVerifier.verify(
            plan, options: options(), isCancelled: { false })
        #expect(result?.isEmpty == true)
    }

    @Test func rejectsWholeGroupWhenKeeperWasSameSizeModifiedInPlace() throws {
        let root = try temporaryRoot()
        defer { try? FileManager.default.removeItem(at: root) }

        let contents = [UInt8](repeating: 0x64, count: 128)
        let keeper = try makeFile("keeper", bytes: contents, in: root)
        let candidate = try makeFile("candidate", bytes: contents, in: root)
        let groupID = try duplicateID([keeper, candidate])
        var replacement = contents
        replacement[contents.count / 2] ^= 0xff
        try overwriteInPlace(keeper.url, with: replacement)

        let result = SweepDuplicateVerifier.verify(
            [(groupID: groupID, keeper: keeper, files: [candidate])],
            options: options(), isCancelled: { false })

        #expect(result?.isEmpty == true)
    }

    @Test func returnsNilWhenCancelled() throws {
        let root = try temporaryRoot()
        defer { try? FileManager.default.removeItem(at: root) }

        let contents = [UInt8](repeating: 0x75, count: 128)
        let keeper = try makeFile("keeper", bytes: contents, in: root)
        let candidate = try makeFile("candidate", bytes: contents, in: root)
        let groupID = try duplicateID([keeper, candidate])

        let result = SweepDuplicateVerifier.verify(
            [(groupID: groupID, keeper: keeper, files: [candidate])],
            options: options(), isCancelled: { true })

        #expect(result == nil)
    }
}

private func duplicateID(_ files: [SweepDuplicateFile]) throws -> String {
    guard let groupID = SweepDuplicateHasher.duplicateSets(
        among: files, options: options(), progress: { _, _, _ in }, isCancelled: { false }
    )?.sets.first?.digest else {
        throw DuplicateVerifierTestError.expectedDuplicateSet
    }
    return groupID
}

private func options() -> SweepDuplicateOptions {
    SweepDuplicateOptions(
        minimumSize: 1, maximumCandidates: 100, maximumConcurrentReads: 2,
        sampleSize: 16, readBufferSize: 4_096)
}

private func temporaryRoot() throws -> URL {
    let root = FileManager.default.temporaryDirectory
        .appendingPathComponent("SweepDuplicateVerifierTests-\(UUID().uuidString)", isDirectory: true)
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
        modified: Date(timeIntervalSince1970: TimeInterval(info.st_mtimespec.tv_sec)))
}

private func overwriteInPlace(_ url: URL, with bytes: [UInt8]) throws {
    let handle = try FileHandle(forWritingTo: url)
    defer { try? handle.close() }
    try handle.seek(toOffset: 0)
    try handle.write(contentsOf: Data(bytes))
    try handle.synchronize()
}

private enum DuplicateVerifierTestError: Error {
    case expectedDuplicateSet
}
