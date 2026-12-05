import Darwin
import Foundation

extension SweepCandidate {
    /// 重查普通文件身份，并构造仅允许移入废纸篓的候选项。
    package static func duplicate(_ file: SweepDuplicateFile, scanRoot: URL) throws -> SweepCandidate {
        let requestedRootPath = scanRoot.standardizedFileURL.path
        let rootPath = scanRoot.resolvingSymlinksInPath().standardizedFileURL.path
        let requestedFileURL = file.url.standardizedFileURL
        let requestedFilePath = requestedFileURL.path
        let resolvedParentPath = requestedFileURL.deletingLastPathComponent()
            .resolvingSymlinksInPath().standardizedFileURL.path
        let resolvedFilePath = (resolvedParentPath == "/" ? "/" : resolvedParentPath + "/")
            + requestedFileURL.lastPathComponent
        let requestedRootPrefix = requestedRootPath == "/" ? "/" : requestedRootPath + "/"
        let expectedFilePath: String
        if requestedFilePath.hasPrefix(requestedRootPrefix) {
            let relativePath = requestedFilePath.dropFirst(requestedRootPrefix.count)
            expectedFilePath = (rootPath == "/" ? "/" : rootPath + "/") + relativePath
        } else {
            expectedFilePath = requestedFilePath
        }
        guard resolvedFilePath == expectedFilePath,
              SweepDuplicateEligibility.isEligibleFile(path: resolvedFilePath, within: rootPath) else {
            throw SweepFailure.protectedLocation
        }

        var rootInfo = stat()
        var resolvedRootInfo = stat()
        guard lstat(requestedRootPath, &rootInfo) == 0,
              rootInfo.st_mode & S_IFMT == S_IFDIR,
              lstat(rootPath, &resolvedRootInfo) == 0,
              resolvedRootInfo.st_mode & S_IFMT == S_IFDIR,
              resolvedRootInfo.st_dev == rootInfo.st_dev,
              resolvedRootInfo.st_ino == rootInfo.st_ino,
              Int64(rootInfo.st_dev) == file.device else {
            throw SweepFailure.protectedLocation
        }

        var info = stat()
        guard lstat(requestedFilePath, &info) == 0 else { throw SweepFailure.changedSinceScan }
        let identity = SweepIdentity(info)
        guard identity.isRegular,
              identity.device == file.device,
              identity.inode == file.inode,
              identity.size == file.size
        else { throw SweepFailure.changedSinceScan }

        let currentModified = Date(
            timeIntervalSince1970: TimeInterval(identity.modificationSeconds)
                + TimeInterval(identity.modificationNanos) / 1_000_000_000)
        guard abs(currentModified.timeIntervalSince(file.modified)) < 0.000_001 else {
            throw SweepFailure.changedSinceScan
        }

        let fileDescriptor = requestedFilePath.withCString {
            open($0, O_RDONLY | O_NOFOLLOW | O_CLOEXEC)
        }
        guard fileDescriptor >= 0 else { throw SweepFailure.changedSinceScan }
        defer { _ = close(fileDescriptor) }

        var openedInfo = stat()
        guard fstat(fileDescriptor, &openedInfo) == 0,
              openedInfo.st_mode & S_IFMT == S_IFREG,
              openedInfo.st_dev == info.st_dev,
              openedInfo.st_ino == info.st_ino,
              openedInfo.st_size == info.st_size,
              openedInfo.st_mtimespec.tv_sec == info.st_mtimespec.tv_sec,
              openedInfo.st_mtimespec.tv_nsec == info.st_mtimespec.tv_nsec
        else { throw SweepFailure.changedSinceScan }

        // 描述符由 O_NOFOLLOW 打开；Darwin 的 fgetxattr 不接受 XATTR_NOFOLLOW。
        let resourceForkSize = fgetxattr(
            fileDescriptor, "com.apple.ResourceFork", nil, 0, 0, 0)
        let resourceForkError = errno
        guard resourceForkSize == 0
            || (resourceForkSize < 0
                && (resourceForkError == ENOATTR || resourceForkError == ENOTSUP)) else {
            throw SweepFailure.changedSinceScan
        }
        return SweepCandidate(
            url: file.url,
            usage: identity.usage,
            identity: identity,
            digest: nil,
            isTrashOnly: true,
            reuseProof: nil,
            digestVersion: .legacy)
    }
}
