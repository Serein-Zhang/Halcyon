import Darwin
import Darwin.sys.clonefile
import Foundation
import Testing

@testable import HalcyonPlatform

@Suite struct SweepDuplicateEnumeratorTests {
    @Test func filtersSmallAndProtectedFilesAndKeepsOnlyFirstHardLink() throws {
        let root = try makeTemporaryRoot()
        defer { try? FileManager.default.removeItem(at: root) }

        let source = root.appendingPathComponent("z-original.bin")
        try writeFile(source, size: 16)
        let firstLink = root.appendingPathComponent("a-link.bin")
        let linkStatus = source.path.withCString { sourcePath in
            firstLink.path.withCString { linkPath in Darwin.link(sourcePath, linkPath) }
        }
        try #require(linkStatus == 0)

        try writeFile(root.appendingPathComponent("middle.bin"), size: 16)
        try writeFile(root.appendingPathComponent("zero.bin"), size: 0)
        try writeFile(root.appendingPathComponent("small.bin"), size: 7)
        try writeFile(root.appendingPathComponent(".hidden-file.bin"), size: 16)

        try makeDirectory(root.appendingPathComponent("Example.app/Contents"))
        try writeFile(root.appendingPathComponent("Example.app/Contents/in-app.bin"), size: 16)
        try makeDirectory(root.appendingPathComponent("Library/Caches"))
        try writeFile(root.appendingPathComponent("Library/Caches/in-library.bin"), size: 16)
        try makeDirectory(root.appendingPathComponent(".hidden-directory"))
        try writeFile(root.appendingPathComponent(".hidden-directory/hidden.bin"), size: 16)
        try makeDirectory(root.appendingPathComponent("node_modules/package"))
        try writeFile(root.appendingPathComponent("node_modules/package/module.bin"), size: 16)

        let symlink = root.appendingPathComponent("middle-symlink.bin")
        try FileManager.default.createSymbolicLink(at: symlink, withDestinationURL: root.appendingPathComponent("middle.bin"))
        try makeDirectory(root.appendingPathComponent("real-directory"))
        try writeFile(root.appendingPathComponent("real-directory/nested.bin"), size: 16)
        try FileManager.default.createSymbolicLink(
            at: root.appendingPathComponent("directory-symlink"),
            withDestinationURL: root.appendingPathComponent("real-directory"))

        let result = try #require(SweepDuplicateEnumerator.enumerate(
            root: root, options: SweepDuplicateOptions(minimumSize: 8),
            progress: { _, _ in }, isCancelled: { false }))
        // 真实子目录里的文件照常收集；指向它的目录符号链接不跟随，所以 nested.bin 只出现一次。
        #expect(result.files.map { $0.url.lastPathComponent } == ["a-link.bin", "middle.bin", "nested.bin"])
        #expect(result.files.allSatisfy {
            $0.url.path.hasPrefix(sweepDuplicateStableRootPath(for: root) + "/")
        })
        #expect(!result.isTruncated)
    }

    @Test func eligibilityUsesTheScanRootAndRejectsProtectedLocations() {
        let root = "/System/Volumes/Data/Users/x"
        #expect(SweepDuplicateEligibility.isEligibleFile(
            path: "/System/Volumes/Data/Users/x/Documents/a.bin", within: root))
        #expect(!SweepDuplicateEligibility.isEligibleFile(
            path: "/System/Volumes/Data/Users/x/Library/Caches/a.bin", within: root))
        #expect(!SweepDuplicateEligibility.isEligibleFile(
            path: "/System/Volumes/Data/Users/x/Applications/Test.app/Contents/a.bin", within: root))
        #expect(!SweepDuplicateEligibility.isEligibleFile(
            path: "/System/Volumes/Data/Users/other/Documents/a.bin", within: root))

        let dataRoot = "/System/Volumes/Data"
        #expect(!SweepDuplicateEligibility.isEligibleFile(
            path: "/opt/homebrew/a.bin", within: "/opt/homebrew"))
        #expect(!SweepDuplicateEligibility.isEligibleFile(
            path: "\(dataRoot)/opt/x", within: dataRoot))
        #expect(!SweepDuplicateEligibility.isEligibleFile(
            path: "\(dataRoot)/OPT/x", within: dataRoot))
        for name in ["System", "uSr", "BIN", "sbin", "opt", "cores", "dev", "Applications"] {
            #expect(!SweepDuplicateEligibility.isEligibleFile(
                path: "/\(name)/file.bin", within: "/\(name)"))
            #expect(!SweepDuplicateEligibility.isEligibleFile(
                path: "\(dataRoot)/\(name)/file.bin", within: "\(dataRoot)/\(name)"))
        }
        #expect(!SweepDuplicateEligibility.isEligibleFile(
            path: "\(dataRoot)/System/Volumes/Data/Users/file.bin",
            within: "\(dataRoot)/System/Volumes/Data/Users"))
        #expect(!SweepDuplicateEligibility.isEligibleFile(
            path: "\(dataRoot)/Users/u/Library/x", within: dataRoot))
        #expect(SweepDuplicateEligibility.isEligibleFile(
            path: "\(dataRoot)/Users/u/Documents/x", within: dataRoot))
        #expect(SweepDuplicateEligibility.isEligibleFile(
            path: "/Volumes/Ext/a.bin", within: "/Volumes/Ext"))
        #expect(SweepDuplicateEligibility.isEligibleFile(
            path: "/private/var/folders/user/temp.bin", within: "/private/var/folders/user"))
        #expect(!SweepDuplicateEligibility.isEligibleFile(
            path: "/tmp/root/private/tmp/entry.bin", within: "/tmp/root"))
        #expect(SweepDuplicateEligibility.isEligibleFile(
            path: "/tmp/root/nested/private/tmp/entry.bin", within: "/tmp/root"))
        #expect(!SweepDuplicateEligibility.isEligibleFile(
            path: "/tmp/root/Volumes/Ext/entry.bin", within: "/tmp/root"))
        #expect(SweepDuplicateEligibility.isEligibleFile(
            path: "/tmp/root/nested/Volumes/Ext/entry.bin", within: "/tmp/root"))
    }

    @Test func ineligibleScanRootReturnsAnEmptyIncompleteResultBeforeOpeningIt() throws {
        let root = URL(fileURLWithPath: "/opt/homebrew/halcyon-nonexistent-\(UUID().uuidString)")
        let result = try #require(SweepDuplicateEnumerator.enumerate(
            root: root, options: SweepDuplicateOptions(minimumSize: 1),
            progress: { _, _ in }, isCancelled: { false }))
        #expect(result.files.isEmpty)
        #expect(result.unreadableCount == 0)
        #expect(result.rootIssue == .excludedLocation)
        #expect(!result.isCoverageComplete)
    }

    @Test func resolvedScanRootStillRejectsPackageAncestors() throws {
        let root = try makeTemporaryRoot()
        defer { try? FileManager.default.removeItem(at: root) }
        let package = root.appendingPathComponent("Example.app", isDirectory: true)
        let contents = package.appendingPathComponent("Contents", isDirectory: true)
        try makeDirectory(contents)
        try writeFile(contents.appendingPathComponent("payload.bin"), size: 16)
        let alias = root.appendingPathComponent("alias", isDirectory: true)
        try FileManager.default.createSymbolicLink(at: alias, withDestinationURL: package)

        let result = try #require(SweepDuplicateEnumerator.enumerate(
            root: alias.appendingPathComponent("Contents", isDirectory: true),
            options: SweepDuplicateOptions(minimumSize: 1),
            progress: { _, _ in }, isCancelled: { false }))
        #expect(result.files.isEmpty)
        #expect(result.unreadableCount == 0)
    }

    @Test func filesWithNonemptyResourceForksAreNotCandidates() throws {
        let root = try makeTemporaryRoot()
        defer { try? FileManager.default.removeItem(at: root) }
        let forked = root.appendingPathComponent("forked.bin")
        try writeFile(forked, size: 16)
        let ordinary = root.appendingPathComponent("ordinary.bin")
        try writeFile(ordinary, size: 16)
        let resourceFork = Data(repeating: 0x52, count: 24)
        let setStatus = resourceFork.withUnsafeBytes { bytes in
            forked.path.withCString {
                setxattr($0, "com.apple.ResourceFork", bytes.baseAddress, bytes.count, 0, 0)
            }
        }
        try #require(setStatus == 0)

        let result = try #require(SweepDuplicateEnumerator.enumerate(
            root: root, options: SweepDuplicateOptions(minimumSize: 1),
            progress: { _, _ in }, isCancelled: { false }))
        #expect(result.files.map { $0.url.lastPathComponent } == ["ordinary.bin"])
        #expect(result.unreadableCount == 0)
    }

    @Test func stopsAtCandidateLimitAndMarksTheResultTruncated() throws {
        let root = try makeTemporaryRoot()
        defer { try? FileManager.default.removeItem(at: root) }
        for name in ["a.bin", "b.bin", "c.bin"] {
            try writeFile(root.appendingPathComponent(name), size: 8)
        }

        let result = try #require(SweepDuplicateEnumerator.enumerate(
            root: root, options: SweepDuplicateOptions(minimumSize: 1, maximumCandidates: 2),
            progress: { _, _ in }, isCancelled: { false }))
        #expect(result.files.map { $0.url.lastPathComponent } == ["a.bin", "b.bin"])
        #expect(result.isTruncated)
    }

    @Test func countsFilesItCannotOpen() throws {
        guard geteuid() != 0 else { return }
        let root = try makeTemporaryRoot()
        defer { try? FileManager.default.removeItem(at: root) }
        let unreadable = root.appendingPathComponent("unreadable.bin")
        try writeFile(unreadable, size: 16)
        try #require(unreadable.path.withCString { chmod($0, mode_t(0)) == 0 })

        let result = try #require(SweepDuplicateEnumerator.enumerate(
            root: root, options: SweepDuplicateOptions(minimumSize: 1),
            progress: { _, _ in }, isCancelled: { false }))
        #expect(result.files.isEmpty)
        #expect(result.unreadableCount == 1)
    }

    @Test func countsUnreadableDirectories() throws {
        guard geteuid() != 0 else { return }
        let root = try makeTemporaryRoot()
        let unreadableDirectory = root.appendingPathComponent("unreadable-directory", isDirectory: true)
        try makeDirectory(unreadableDirectory)
        defer {
            _ = unreadableDirectory.path.withCString { chmod($0, mode_t(0o700)) }
            try? FileManager.default.removeItem(at: root)
        }
        try #require(unreadableDirectory.path.withCString { chmod($0, mode_t(0)) == 0 })

        let result = try #require(SweepDuplicateEnumerator.enumerate(
            root: root, options: SweepDuplicateOptions(minimumSize: 1),
            progress: { _, _ in }, isCancelled: { false }))
        #expect(result.unreadableCount == 1)
        #expect(result.permissionDeniedCount == 1)
    }

    @Test func skipsInjectedDatalessDirectoriesAndRestoresThreadPolicy() throws {
        let root = try makeTemporaryRoot()
        defer { try? FileManager.default.removeItem(at: root) }
        let datalessDirectory = root.appendingPathComponent("cloud-placeholder", isDirectory: true)
        try makeDirectory(datalessDirectory)
        try writeFile(datalessDirectory.appendingPathComponent("large.bin"), size: 16)

        var placeholderInfo = stat()
        try #require(datalessDirectory.path.withCString { lstat($0, &placeholderInfo) == 0 })
        let previousPolicy = Darwin.getiopolicy_np(
            IOPOL_TYPE_VFS_MATERIALIZE_DATALESS_FILES, IOPOL_SCOPE_THREAD)
        try #require(previousPolicy >= 0)
        var observedPolicy: Int32?
        let result = try #require(SweepDuplicateEnumerator.enumerate(
            root: root, options: SweepDuplicateOptions(minimumSize: 1),
            progress: { _, _ in }, isCancelled: { false },
            isDataless: { info in
                observedPolicy = Darwin.getiopolicy_np(
                    IOPOL_TYPE_VFS_MATERIALIZE_DATALESS_FILES, IOPOL_SCOPE_THREAD)
                return info.st_dev == placeholderInfo.st_dev
                    && info.st_ino == placeholderInfo.st_ino
            }))

        #expect(result.files.isEmpty)
        #expect(result.cloudNotDownloadedCount == 1)
        #expect(!result.isCoverageComplete)
        #expect(observedPolicy == IOPOL_MATERIALIZE_DATALESS_FILES_OFF)
        #expect(Darwin.getiopolicy_np(
            IOPOL_TYPE_VFS_MATERIALIZE_DATALESS_FILES, IOPOL_SCOPE_THREAD) == previousPolicy)
    }

    @Test func returnsNilWhenCancelled() throws {
        let root = try makeTemporaryRoot()
        defer { try? FileManager.default.removeItem(at: root) }
        try writeFile(root.appendingPathComponent("file.bin"), size: 16)

        #expect(SweepDuplicateEnumerator.enumerate(
            root: root, options: SweepDuplicateOptions(minimumSize: 1),
            progress: { _, _ in }, isCancelled: { true }) == nil)
    }

    @Test func reportsCloneSharingOnAPFS() throws {
        let root = try makeTemporaryRoot()
        defer { try? FileManager.default.removeItem(at: root) }
        guard isAPFS(at: root) else {
            // 非 APFS 临时卷不支持该属性，本测试按契约跳过克隆共享断言。
            return
        }

        let source = root.appendingPathComponent("source.bin")
        let clone = root.appendingPathComponent("clone.bin")
        try writeFile(source, size: 32_768)
        try #require(clonefile(source.path, clone.path, 0) == 0)
        #expect(SweepDuplicateEnumerator.mayShareBlocks(at: clone))
    }
}

private func makeTemporaryRoot() throws -> URL {
    let root = FileManager.default.temporaryDirectory
        .appendingPathComponent("sweep-duplicate-\(UUID().uuidString)", isDirectory: true)
    try FileManager.default.createDirectory(
        at: root, withIntermediateDirectories: false, attributes: [.posixPermissions: 0o700])
    return root
}

private func makeDirectory(_ url: URL) throws {
    try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
}

private func writeFile(_ url: URL, size: Int) throws {
    try Data(repeating: 0x5a, count: size).write(to: url)
}

private func isAPFS(at url: URL) -> Bool {
    var volume = statfs()
    guard url.path.withCString({ statfs($0, &volume) }) == 0 else { return false }
    return withUnsafeBytes(of: &volume.f_fstypename) {
        strncmp($0.baseAddress!.assumingMemoryBound(to: CChar.self), "apfs", 5) == 0
    }
}
