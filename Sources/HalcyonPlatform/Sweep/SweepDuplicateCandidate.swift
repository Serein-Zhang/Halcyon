import Darwin
import Foundation

private func sweepDuplicateRealPath(_ path: String) -> String? {
    guard let pointer = path.withCString({ realpath($0, nil) }) else { return nil }
    defer { free(pointer) }
    return String(cString: pointer)
}

/// 为 `/private/tmp` 别名返回 Data 卷稳定路径，避免 no-follow 清理落到 `/tmp` 符号链接。
func sweepDuplicateStableRootPath(for root: URL) -> String {
    let requestedPath = root.path
    let dataPrefix = SweepClassification.dataPath + "/"
    if requestedPath == SweepClassification.dataPath || requestedPath.hasPrefix(dataPrefix) {
        return requestedPath
    }
    guard let canonicalPath = sweepDuplicateRealPath(requestedPath) else { return requestedPath }
    guard canonicalPath == "/private/tmp" || canonicalPath.hasPrefix("/private/tmp/") else {
        return root.resolvingSymlinksInPath().standardizedFileURL.path
    }

    let dataPath = SweepClassification.dataPath + canonicalPath
    let dataURL = URL(fileURLWithPath: dataPath, isDirectory: true)
    guard dataURL.standardizedFileURL.path == dataPath,
          sweepDuplicateRealPath(dataPath) == dataPath else {
        return canonicalPath
    }

    var canonicalInfo = stat()
    var dataInfo = stat()
    guard lstat(canonicalPath, &canonicalInfo) == 0,
          lstat(dataPath, &dataInfo) == 0,
          canonicalInfo.st_mode & S_IFMT == S_IFDIR,
          dataInfo.st_mode & S_IFMT == S_IFDIR,
          canonicalInfo.st_dev == dataInfo.st_dev,
          canonicalInfo.st_ino == dataInfo.st_ino else {
        return canonicalPath
    }
    return dataPath
}

extension SweepCandidate {
    /// 重查普通文件身份，并构造仅允许移入废纸篓的候选项。
    package static func duplicate(_ file: SweepDuplicateFile, scanRoot: URL) throws -> SweepCandidate {
        let requestedRootPath = scanRoot.path
        let rootPath = sweepDuplicateStableRootPath(for: scanRoot)
        let requestedFilePath = file.url.standardizedFileURL.path
        let rootPrefix = rootPath == "/" ? "/" : rootPath + "/"
        let relativePath: Substring
        if requestedFilePath.hasPrefix(rootPrefix) {
            relativePath = requestedFilePath.dropFirst(rootPrefix.count)
        } else {
            let requestedRootPath = scanRoot.standardizedFileURL.path
            let requestedRootPrefix = requestedRootPath == "/" ? "/" : requestedRootPath + "/"
            guard requestedFilePath.hasPrefix(requestedRootPrefix) else {
                throw SweepFailure.protectedLocation
            }
            relativePath = requestedFilePath.dropFirst(requestedRootPrefix.count)
        }
        let stableFilePath = (rootPath == "/" ? "/" : rootPath + "/") + relativePath
        let stableFileURL = URL(fileURLWithPath: stableFilePath)
        let parentURL = stableFileURL.deletingLastPathComponent()
        let resolvedParentPath: String
        if rootPath == SweepClassification.dataPath
            || rootPath.hasPrefix(SweepClassification.dataPath + "/") {
            guard let path = sweepDuplicateRealPath(parentURL.path) else {
                throw SweepFailure.protectedLocation
            }
            resolvedParentPath = path
        } else {
            resolvedParentPath = parentURL.resolvingSymlinksInPath().standardizedFileURL.path
        }
        let resolvedFilePath = (resolvedParentPath == "/" ? "/" : resolvedParentPath + "/")
            + stableFileURL.lastPathComponent
        let isEligible = SweepDuplicateEligibility.isEligibleFile(path: resolvedFilePath, within: rootPath)
        guard resolvedFilePath == stableFilePath, isEligible else {
            throw SweepFailure.protectedLocation
        }

        var rootInfo = stat()
        var resolvedRootInfo = stat()
        let requestedRootStatus = lstat(requestedRootPath, &rootInfo)
        let resolvedRootStatus = lstat(rootPath, &resolvedRootInfo)
        guard requestedRootStatus == 0,
              rootInfo.st_mode & S_IFMT == S_IFDIR,
              resolvedRootStatus == 0,
              resolvedRootInfo.st_mode & S_IFMT == S_IFDIR,
              resolvedRootInfo.st_dev == rootInfo.st_dev,
              resolvedRootInfo.st_ino == rootInfo.st_ino,
              Int64(rootInfo.st_dev) == file.device else {
            throw SweepFailure.protectedLocation
        }

        var info = stat()
        guard lstat(stableFilePath, &info) == 0 else { throw SweepFailure.changedSinceScan }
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

        let fileDescriptor = stableFilePath.withCString {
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
            url: stableFileURL,
            usage: identity.usage,
            identity: identity,
            digest: nil,
            isTrashOnly: true,
            reuseProof: nil,
            digestVersion: .legacy)
    }
}
