import CryptoKit
import Darwin
import Foundation

package enum SweepDuplicateVerifier {
    /// 清理前复核每组保留项与待移除文件的当前内容；只返回仍与保留项匹配的文件。
    package static func verify(
        _ plan: [(groupID: String, keeper: SweepDuplicateFile, files: [SweepDuplicateFile])],
        options: SweepDuplicateOptions,
        isCancelled: @Sendable () -> Bool
    ) -> [SweepDuplicateFile]? {
        guard !isCancelled() else { return nil }

        var accepted: [SweepDuplicateFile] = []
        accepted.reserveCapacity(plan.reduce(0) { $0 + $1.files.count })

        for group in plan {
            guard !isCancelled() else { return nil }
            guard !group.files.isEmpty else { continue }

            var filesToHash: [SweepDuplicateFile] = [group.keeper]
            filesToHash.append(contentsOf: group.files)
            guard let hashing = SweepDuplicateHasher.duplicateSets(
                among: filesToHash,
                options: options,
                progress: { _, _, _ in },
                isCancelled: isCancelled
            ) else {
                return nil
            }
            guard !isCancelled() else { return nil }

            guard let verifiedSet = hashing.sets.first(where: { set in
                set.digest == group.groupID && set.files.contains { $0.url == group.keeper.url }
            }) else {
                continue
            }

            let verifiedURLs = Set(verifiedSet.files.map(\.url))
            accepted.append(contentsOf: group.files.filter { verifiedURLs.contains($0.url) })
        }

        guard !isCancelled() else { return nil }
        return accepted
    }

    /// 注册候选后重新检查保留项，任何无法确认的组都不交给清理服务。
    package static func verifyKeepers(
        _ plan: [(groupID: String, keeper: SweepDuplicateFile, files: [SweepDuplicateFile])],
        options: SweepDuplicateOptions,
        isCancelled: @Sendable () -> Bool
    ) -> [SweepDuplicateFile]? {
        guard !isCancelled() else { return nil }
        let previousPolicy = Darwin.getiopolicy_np(
            IOPOL_TYPE_VFS_MATERIALIZE_DATALESS_FILES, IOPOL_SCOPE_THREAD)
        guard previousPolicy >= 0,
              Darwin.setiopolicy_np(
                IOPOL_TYPE_VFS_MATERIALIZE_DATALESS_FILES, IOPOL_SCOPE_THREAD,
                IOPOL_MATERIALIZE_DATALESS_FILES_OFF) == 0 else { return [] }
        defer {
            _ = Darwin.setiopolicy_np(
                IOPOL_TYPE_VFS_MATERIALIZE_DATALESS_FILES, IOPOL_SCOPE_THREAD, previousPolicy)
        }

        var buffer = [UInt8](repeating: 0, count: options.readBufferSize)
        var accepted: [SweepDuplicateFile] = []
        accepted.reserveCapacity(plan.reduce(0) { $0 + $1.files.count })
        for group in plan {
            guard !isCancelled() else { return nil }
            guard !group.files.isEmpty,
                  keeperMatches(group.keeper, digest: group.groupID, buffer: &buffer, isCancelled: isCancelled)
            else { continue }
            accepted.append(contentsOf: group.files)
        }
        return isCancelled() ? nil : accepted
    }

    private static func keeperMatches(
        _ file: SweepDuplicateFile, digest: String, buffer: inout [UInt8],
        isCancelled: @Sendable () -> Bool
    ) -> Bool {
        let descriptor: Int32 = file.url.withUnsafeFileSystemRepresentation { path in
            guard let path else { return -1 }
            return Darwin.open(path, O_RDONLY | O_NOFOLLOW | O_CLOEXEC | O_NONBLOCK)
        }
        guard descriptor >= 0 else { return false }
        defer { Darwin.close(descriptor) }
        _ = Darwin.fcntl(descriptor, F_NOCACHE, 1)

        var initial = stat()
        guard Darwin.fstat(descriptor, &initial) == 0,
              (initial.st_mode & S_IFMT) == S_IFREG,
              Int64(initial.st_dev) == file.device, Int64(initial.st_ino) == file.inode,
              Int64(initial.st_size) == file.size else { return false }

        var hasher = SHA256()
        var completed: Int64 = 0
        while completed < file.size {
            guard !isCancelled() else { return false }
            let amount = Int(min(file.size - completed, Int64(buffer.count)))
            let bytesRead = buffer.withUnsafeMutableBytes { storage in
                let count = Darwin.read(descriptor, storage.baseAddress, amount)
                if count > 0 {
                    hasher.update(bufferPointer: UnsafeRawBufferPointer(start: storage.baseAddress, count: count))
                }
                return count
            }
            if bytesRead < 0 && errno == EINTR { continue }
            guard bytesRead > 0 else { return false }
            completed += Int64(bytesRead)
        }

        var final = stat()
        var pathInfo = stat()
        let pathStatus: Int32 = file.url.withUnsafeFileSystemRepresentation { path in
            guard let path else { return -1 }
            return Darwin.lstat(path, &pathInfo)
        }
        guard Darwin.fstat(descriptor, &final) == 0, pathStatus == 0,
              (pathInfo.st_mode & S_IFMT) == S_IFREG,
              sameVersion(initial, final), sameVersion(initial, pathInfo) else { return false }

        let digits = Array("0123456789abcdef".utf8)
        var hexadecimal: [UInt8] = []
        hexadecimal.reserveCapacity(SHA256.byteCount * 2)
        for byte in hasher.finalize() {
            hexadecimal.append(digits[Int(byte >> 4)])
            hexadecimal.append(digits[Int(byte & 0x0f)])
        }
        return digest.utf8.elementsEqual(hexadecimal)
    }

    private static func sameVersion(_ lhs: stat, _ rhs: stat) -> Bool {
        lhs.st_dev == rhs.st_dev && lhs.st_ino == rhs.st_ino && lhs.st_size == rhs.st_size
            && lhs.st_mtimespec.tv_sec == rhs.st_mtimespec.tv_sec
            && lhs.st_mtimespec.tv_nsec == rhs.st_mtimespec.tv_nsec
            && lhs.st_ctimespec.tv_sec == rhs.st_ctimespec.tv_sec
            && lhs.st_ctimespec.tv_nsec == rhs.st_ctimespec.tv_nsec
    }
}
