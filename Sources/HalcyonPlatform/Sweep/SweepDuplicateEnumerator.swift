import Darwin
import Darwin.sys.vnode
import Foundation

package enum SweepDuplicateEnumerator {
    private static let protectedFileFlags = UInt32(
        UF_IMMUTABLE | SF_IMMUTABLE | SF_RESTRICTED | UF_APPEND | SF_APPEND)

    private struct FileIdentity: Hashable {
        let device: Int64
        let inode: Int64
    }

    private struct DirectoryListing {
        let names: [String]
        let unreadableCount: Int
        let permissionDeniedCount: Int
        let cloudNotDownloadedCount: Int
    }

    private enum DirectoryListingResult {
        case cancelled
        case listed(DirectoryListing)
    }

    private struct DirectoryFrame {
        let descriptor: Int32
        let path: String
        let names: [String]
        var nextName = 0
    }

    /// 返回 nil 表示被取消。候选达到上限后即停止遍历，并将结果标记为截断。
    package static func enumerate(
        root: URL, options: SweepDuplicateOptions,
        progress: (Int, String?) -> Void, isCancelled: () -> Bool,
        isDataless: (stat) -> Bool = { SweepDuplicateEligibility.isDataless($0) }
    ) -> SweepDuplicateEnumeration? {
        guard !isCancelled() else { return nil }
        let previousPolicy = Darwin.getiopolicy_np(
            IOPOL_TYPE_VFS_MATERIALIZE_DATALESS_FILES, IOPOL_SCOPE_THREAD)
        guard previousPolicy >= 0 else {
            return SweepDuplicateEnumeration(
                files: [], filesExamined: 0, unreadableCount: 1, isTruncated: false,
                rootIssue: .unreadable)
        }
        guard Darwin.setiopolicy_np(
            IOPOL_TYPE_VFS_MATERIALIZE_DATALESS_FILES, IOPOL_SCOPE_THREAD,
            IOPOL_MATERIALIZE_DATALESS_FILES_OFF) == 0 else {
            let errorCode = errno
            return SweepDuplicateEnumeration(
                files: [], filesExamined: 0, unreadableCount: 1, isTruncated: false,
                permissionDeniedCount: isPermissionDenied(errorCode) ? 1 : 0,
                cloudNotDownloadedCount: errorCode == EDEADLK ? 1 : 0, rootIssue: .unreadable)
        }
        defer {
            _ = Darwin.setiopolicy_np(
                IOPOL_TYPE_VFS_MATERIALIZE_DATALESS_FILES, IOPOL_SCOPE_THREAD, previousPolicy)
        }
        let requestedRootPath = root.standardizedFileURL.path
        // /private/tmp 的 URL 别名会折叠为 /tmp；改用 Data 卷路径供后续 no-follow 清理。
        let rootPath = sweepDuplicateStableRootPath(for: root)
        let probePath = rootPath == "/" ? "/sweep-duplicate-probe" : rootPath + "/sweep-duplicate-probe"
        progress(0, rootPath)

        // 不从本身就受保护的根目录开始向下枚举。
        guard SweepDuplicateEligibility.isEligibleFile(path: probePath, within: rootPath) else {
            return isCancelled() ? nil : SweepDuplicateEnumeration(
                files: [], filesExamined: 0, unreadableCount: 0, isTruncated: false,
                rootIssue: .excludedLocation)
        }

        let rootDescriptor = requestedRootPath.withCString {
            open($0, O_RDONLY | O_DIRECTORY | O_NOFOLLOW | O_CLOEXEC)
        }
        guard rootDescriptor >= 0 else {
            let errorCode = errno
            let rootIssue: SweepDuplicateRootIssue
            if isPermissionDenied(errorCode) {
                rootIssue = .permissionDenied
            } else if errorCode == ENOENT || errorCode == ENOTDIR {
                rootIssue = .unavailable
            } else {
                rootIssue = .unreadable
            }
            return isCancelled() ? nil : SweepDuplicateEnumeration(
                files: [], filesExamined: 0, unreadableCount: 0, isTruncated: false,
                permissionDeniedCount: isPermissionDenied(errorCode) ? 1 : 0,
                cloudNotDownloadedCount: errorCode == EDEADLK ? 1 : 0, rootIssue: rootIssue)
        }

        var rootInfo = stat()
        var resolvedRootInfo = stat()
        let rootStatus = fstat(rootDescriptor, &rootInfo)
        let rootError = errno
        let resolvedRootStatus = lstat(rootPath, &resolvedRootInfo)
        let resolvedRootError = errno
        guard rootStatus == 0,
              rootInfo.st_mode & S_IFMT == S_IFDIR,
              resolvedRootStatus == 0,
              resolvedRootInfo.st_mode & S_IFMT == S_IFDIR,
              resolvedRootInfo.st_dev == rootInfo.st_dev,
              resolvedRootInfo.st_ino == rootInfo.st_ino else {
            _ = close(rootDescriptor)
            let errorCode = rootStatus != 0 ? rootError : resolvedRootStatus != 0 ? resolvedRootError : 0
            return isCancelled() ? nil : SweepDuplicateEnumeration(
                files: [], filesExamined: 0,
                unreadableCount: errorCode == EDEADLK ? 0 : 1, isTruncated: false,
                cloudNotDownloadedCount: errorCode == EDEADLK ? 1 : 0,
                rootIssue: errorCode == 0 ? .notDirectory : .unreadable)
        }
        let rootDevice = Int64(rootInfo.st_dev)

        let rootListing: DirectoryListing
        switch readDirectory(rootDescriptor, isCancelled: isCancelled) {
        case .cancelled:
            _ = close(rootDescriptor)
            return nil
        case .listed(let listing):
            rootListing = listing
        }
        let rootIssue: SweepDuplicateRootIssue? =
            rootListing.names.isEmpty && rootListing.unreadableCount > 0
            ? (rootListing.permissionDeniedCount > 0 ? .permissionDenied : .unreadable)
            : nil

        var stack = [DirectoryFrame(
            descriptor: rootDescriptor, path: rootPath, names: rootListing.names)]
        defer {
            for frame in stack { _ = close(frame.descriptor) }
        }

        var unreadableCount = rootListing.unreadableCount
        var permissionDeniedCount = rootListing.permissionDeniedCount
        var cloudNotDownloadedCount = rootListing.cloudNotDownloadedCount
        var filesExamined = 0
        var candidates: [SweepDuplicateFile] = []
        candidates.reserveCapacity(min(options.maximumCandidates, 4_096))
        var seenHardLinks: Set<FileIdentity> = []
        var isTruncated = false
        var currentPath = rootPath
        var lastProgressCount = 0

        enumeration: while !stack.isEmpty {
            guard !isCancelled() else { return nil }
            let frameIndex = stack.count - 1
            guard stack[frameIndex].nextName < stack[frameIndex].names.count else {
                let finished = stack.removeLast()
                _ = close(finished.descriptor)
                continue
            }

            let parentDescriptor = stack[frameIndex].descriptor
            let parentPath = stack[frameIndex].path
            let name = stack[frameIndex].names[stack[frameIndex].nextName]
            stack[frameIndex].nextName += 1
            let path = parentPath == "/" ? "/" + name : parentPath + "/" + name

            var observed = stat()
            let statStatus = name.withCString {
                fstatat(parentDescriptor, $0, &observed, AT_SYMLINK_NOFOLLOW)
            }
            guard statStatus == 0 else {
                let errorCode = errno
                unreadableCount += 1
                if errorCode == EDEADLK { cloudNotDownloadedCount += 1 }
                if isPermissionDenied(errorCode) { permissionDeniedCount += 1 }
                filesExamined += 1
                currentPath = path
                if filesExamined - lastProgressCount >= 256 {
                    progress(filesExamined, currentPath)
                    lastProgressCount = filesExamined
                }
                continue
            }
            if observed.st_mode & S_IFMT == S_IFDIR {
                if isDataless(observed) {
                    cloudNotDownloadedCount += 1
                    continue
                }
                // skipsDirectory receives a path relative to root so root-level exclusions
                // apply only to direct children of the selected scan root.
                guard !SweepDuplicateEligibility.skipsDirectory(
                    named: name, path: pathRelativeToRoot(path, root: rootPath)),
                      Int64(observed.st_dev) == rootDevice else { continue }

                let childDescriptor = name.withCString {
                    openat(parentDescriptor, $0, O_RDONLY | O_DIRECTORY | O_NOFOLLOW | O_CLOEXEC)
                }
                guard childDescriptor >= 0 else {
                    let errorCode = errno
                    unreadableCount += 1
                    if isPermissionDenied(errorCode) { permissionDeniedCount += 1 }
                    if errorCode == EDEADLK { cloudNotDownloadedCount += 1 }
                    continue
                }

                var openedDirectory = stat()
                let directoryStatus = fstat(childDescriptor, &openedDirectory)
                let directoryError = errno
                guard directoryStatus == 0,
                      openedDirectory.st_mode & S_IFMT == S_IFDIR,
                      openedDirectory.st_dev == observed.st_dev,
                      openedDirectory.st_ino == observed.st_ino,
                      Int64(openedDirectory.st_dev) == rootDevice else {
                    _ = close(childDescriptor)
                    unreadableCount += 1
                    if directoryStatus != 0 && isPermissionDenied(directoryError) {
                        permissionDeniedCount += 1
                    }
                    if directoryStatus != 0 && directoryError == EDEADLK {
                        cloudNotDownloadedCount += 1
                    }
                    continue
                }

                switch readDirectory(childDescriptor, isCancelled: isCancelled) {
                case .cancelled:
                    _ = close(childDescriptor)
                    return nil
                case .listed(let listing):
                    unreadableCount += listing.unreadableCount
                    permissionDeniedCount += listing.permissionDeniedCount
                    cloudNotDownloadedCount += listing.cloudNotDownloadedCount
                    stack.append(DirectoryFrame(
                        descriptor: childDescriptor, path: path, names: listing.names))
                }
                continue
            }

            filesExamined += 1
            currentPath = path
            if filesExamined - lastProgressCount >= 256 {
                progress(filesExamined, currentPath)
                lastProgressCount = filesExamined
            }

            guard observed.st_mode & S_IFMT == S_IFREG,
                  Int64(observed.st_dev) == rootDevice,
                  SweepDuplicateEligibility.isEligibleFile(path: path, within: rootPath) else {
                continue
            }
            if isDataless(observed) {
                cloudNotDownloadedCount += 1
                continue
            }
            guard isCandidateMetadata(observed, options: options) else { continue }

            let fileDescriptor = name.withCString {
                openat(parentDescriptor, $0, O_RDONLY | O_NOFOLLOW | O_CLOEXEC)
            }
            guard fileDescriptor >= 0 else {
                let errorCode = errno
                unreadableCount += 1
                if isPermissionDenied(errorCode) { permissionDeniedCount += 1 }
                if errorCode == EDEADLK { cloudNotDownloadedCount += 1 }
                continue
            }
            var openedFile = stat()
            let fileStatus = fstat(fileDescriptor, &openedFile)
            let fileError = errno
            guard fileStatus == 0,
                  openedFile.st_mode & S_IFMT == S_IFREG,
                  openedFile.st_dev == observed.st_dev,
                  openedFile.st_ino == observed.st_ino else {
                _ = close(fileDescriptor)
                unreadableCount += 1
                if fileStatus != 0 && isPermissionDenied(fileError) { permissionDeniedCount += 1 }
                if fileStatus != 0 && fileError == EDEADLK {
                    cloudNotDownloadedCount += 1
                }
                continue
            }
            let openedFileIsDataless = isDataless(openedFile)
            guard Int64(openedFile.st_dev) == rootDevice,
                  !openedFileIsDataless,
                  isCandidateMetadata(openedFile, options: options) else {
                if openedFileIsDataless { cloudNotDownloadedCount += 1 }
                _ = close(fileDescriptor)
                continue
            }

            // 描述符由 O_NOFOLLOW 打开；Darwin 的 fgetxattr 不接受 XATTR_NOFOLLOW。
            let resourceForkSize = fgetxattr(
                fileDescriptor, "com.apple.ResourceFork", nil, 0, 0, 0)
            let resourceForkError = errno
            _ = close(fileDescriptor)
            guard resourceForkSize == 0
                || (resourceForkSize < 0
                    && (resourceForkError == ENOATTR || resourceForkError == ENOTSUP)) else {
                if resourceForkSize < 0 {
                    unreadableCount += 1
                    if isPermissionDenied(resourceForkError) { permissionDeniedCount += 1 }
                    if resourceForkError == EDEADLK { cloudNotDownloadedCount += 1 }
                }
                continue
            }
            let identity = FileIdentity(
                device: Int64(openedFile.st_dev), inode: Int64(bitPattern: openedFile.st_ino))
            if openedFile.st_nlink > 1, !seenHardLinks.insert(identity).inserted { continue }

            let blocks = Int64(openedFile.st_blocks)
            let (allocation, overflow) = blocks.multipliedReportingOverflow(by: 512)
            candidates.append(SweepDuplicateFile(
                url: URL(fileURLWithPath: path),
                size: Int64(openedFile.st_size),
                allocated: overflow ? Int64.max : max(0, allocation),
                device: identity.device,
                inode: identity.inode,
                modified: Date(
                    timeIntervalSince1970: TimeInterval(openedFile.st_mtimespec.tv_sec)
                        + TimeInterval(openedFile.st_mtimespec.tv_nsec) / 1_000_000_000)))

            if candidates.count >= options.maximumCandidates {
                isTruncated = true
                break enumeration
            }
        }

        progress(filesExamined, currentPath)
        guard !isCancelled() else { return nil }
        return SweepDuplicateEnumeration(
            files: candidates, filesExamined: filesExamined,
            unreadableCount: unreadableCount, isTruncated: isTruncated,
            permissionDeniedCount: permissionDeniedCount,
            cloudNotDownloadedCount: cloudNotDownloadedCount, rootIssue: rootIssue)
    }

    /// APFS 是否报告该文件可能与克隆共享数据块；读不到返回 false。
    package static func mayShareBlocks(at url: URL) -> Bool {
        var attributes = attrlist()
        attributes.bitmapcount = UInt16(ATTR_BIT_MAP_COUNT)
        attributes.forkattr = attrgroup_t(ATTR_CMNEXT_EXT_FLAGS)

        var storage = SIMD2<UInt64>()
        let options = UInt32(FSOPT_ATTR_CMN_EXTENDED | FSOPT_NOFOLLOW)
        let status = withUnsafeMutableBytes(of: &storage) { bytes in
            url.path.withCString {
                getattrlist($0, &attributes, bytes.baseAddress!, bytes.count, options)
            }
        }
        guard status == 0 else { return false }

        return withUnsafeBytes(of: &storage) { bytes in
            guard bytes.count >= MemoryLayout<UInt32>.size + MemoryLayout<UInt64>.size,
                  bytes.loadUnaligned(as: UInt32.self)
                    >= UInt32(MemoryLayout<UInt32>.size + MemoryLayout<UInt64>.size)
            else { return false }
            let flags = bytes.loadUnaligned(
                fromByteOffset: MemoryLayout<UInt32>.size, as: UInt64.self)
            return flags & UInt64(EF_MAY_SHARE_BLOCKS) != 0
        }
    }

    private static func isCandidateMetadata(_ info: stat, options: SweepDuplicateOptions) -> Bool {
        let flags = UInt32(info.st_flags)
        return info.st_size > 0 && info.st_size >= options.minimumSize
            && flags & protectedFileFlags == 0
    }

    private static func isPermissionDenied(_ errorCode: Int32) -> Bool {
        errorCode == EACCES || errorCode == EPERM
    }

    private static func pathRelativeToRoot(_ path: String, root: String) -> String {
        let pathParts = SweepClassification.components(
            URL(fileURLWithPath: path).standardizedFileURL.path)
        let rootParts = SweepClassification.components(
            URL(fileURLWithPath: root).standardizedFileURL.path)
        guard pathParts.count > rootParts.count,
              Array(pathParts.prefix(rootParts.count)) == rootParts else { return path }
        return "/" + pathParts.dropFirst(rootParts.count).joined(separator: "/")
    }

    private static func readDirectory(
        _ descriptor: Int32, isCancelled: () -> Bool
    ) -> DirectoryListingResult {
        let duplicate = dup(descriptor)
        guard duplicate >= 0 else {
            let errorCode = errno
            return .listed(DirectoryListing(
                names: [], unreadableCount: 1,
                permissionDeniedCount: isPermissionDenied(errorCode) ? 1 : 0,
                cloudNotDownloadedCount: errorCode == EDEADLK ? 1 : 0))
        }
        guard let directory = fdopendir(duplicate) else {
            let errorCode = errno
            _ = close(duplicate)
            return .listed(DirectoryListing(
                names: [], unreadableCount: 1,
                permissionDeniedCount: isPermissionDenied(errorCode) ? 1 : 0,
                cloudNotDownloadedCount: errorCode == EDEADLK ? 1 : 0))
        }
        defer { _ = closedir(directory) }

        var names: [String] = []
        var unreadableCount = 0
        var permissionDeniedCount = 0
        var cloudNotDownloadedCount = 0
        while !isCancelled() {
            errno = 0
            guard let entry = readdir(directory) else {
                let errorCode = errno
                if errorCode != 0 {
                    unreadableCount += 1
                    if isPermissionDenied(errorCode) { permissionDeniedCount += 1 }
                    if errorCode == EDEADLK { cloudNotDownloadedCount += 1 }
                }
                break
            }
            let length = Int(entry.pointee.d_namlen)
            let bytes = withUnsafeBytes(of: &entry.pointee.d_name) {
                Array($0.prefix(length))
            }
            if bytes == [46] || bytes == [46, 46] { continue }
            guard let name = String(bytes: bytes, encoding: .utf8) else {
                unreadableCount += 1
                continue
            }
            names.append(name)
        }
        guard !isCancelled() else { return .cancelled }
        names.sort { $0.utf8.lexicographicallyPrecedes($1.utf8) }
        return .listed(DirectoryListing(
            names: names, unreadableCount: unreadableCount,
            permissionDeniedCount: permissionDeniedCount,
            cloudNotDownloadedCount: cloudNotDownloadedCount))
    }
}
