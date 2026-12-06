import Darwin
import Foundation

package enum SweepDuplicateScanner {
    package static func scan(
        root: URL, home: URL, options: SweepDuplicateOptions,
        progress: @Sendable (SweepDuplicateProgress) -> Void,
        isCancelled: @Sendable () -> Bool
    ) -> SweepDuplicateReport? {
        let clock = ContinuousClock()
        let start = clock.now
        guard !isCancelled() else { return nil }

        guard let enumeration = SweepDuplicateEnumerator.enumerate(
            root: root,
            options: options,
            progress: { filesExamined, currentPath in
                progress(SweepDuplicateProgress(
                    stage: .enumerating,
                    filesExamined: filesExamined,
                    currentPath: currentPath
                ))
            },
            isCancelled: isCancelled
        ) else {
            return nil
        }
        guard !isCancelled() else { return nil }

        let candidateCount = enumeration.files.count
        progress(SweepDuplicateProgress(
            stage: .enumerating,
            filesExamined: enumeration.filesExamined,
            candidateFiles: candidateCount
        ))

        guard let hashing = SweepDuplicateHasher.duplicateSets(
            among: enumeration.files,
            options: options,
            progress: { stage, bytesHashed, bytesToHash in
                progress(SweepDuplicateProgress(
                    stage: stage,
                    filesExamined: enumeration.filesExamined,
                    candidateFiles: candidateCount,
                    bytesHashed: bytesHashed,
                    bytesToHash: bytesToHash
                ))
            },
            isCancelled: isCancelled
        ) else {
            return nil
        }
        guard !isCancelled() else { return nil }

        var gitWorkTreeCache = GitWorkTreeCache()
        var groups: [SweepDuplicateGroup] = []
        groups.reserveCapacity(hashing.sets.count)
        for set in hashing.sets {
            guard !isCancelled() else { return nil }
            let rankedFiles = SweepDuplicateKeeper.ranked(set.files, home: home)
            var files: [SweepDuplicateFile] = []
            files.reserveCapacity(rankedFiles.count)
            for var file in rankedFiles {
                guard !isCancelled() else { return nil }
                file.mayShareBlocks = SweepDuplicateEnumerator.mayShareBlocks(at: file.url)
                file.isInGitWorkTree = gitWorkTreeCache.containsMarker(forFileAt: file.url)
                files.append(file)
            }
            groups.append(SweepDuplicateGroup(id: set.digest, size: set.files[0].size, files: files))
        }
        guard !isCancelled() else { return nil }

        groups.sort {
            if $0.reclaimableBytes != $1.reclaimableBytes {
                return $0.reclaimableBytes > $1.reclaimableBytes
            }
            return $0.id < $1.id
        }

        let (unreadableCount, unreadableOverflow) =
            enumeration.unreadableCount.addingReportingOverflow(hashing.unreadableCount)
        let (permissionDeniedCount, permissionOverflow) =
            enumeration.permissionDeniedCount.addingReportingOverflow(hashing.permissionDeniedCount)
        return SweepDuplicateReport(
            root: root,
            options: options,
            groups: groups,
            filesExamined: enumeration.filesExamined,
            candidateFiles: candidateCount,
            unreadableCount: unreadableOverflow ? .max : unreadableCount,
            isTruncated: enumeration.isTruncated,
            duration: start.duration(to: clock.now),
            permissionDeniedCount: permissionOverflow ? .max : permissionDeniedCount,
            cloudNotDownloadedCount: enumeration.cloudNotDownloadedCount,
            rootIssue: enumeration.rootIssue
        )
    }
}

private struct GitWorkTreeCache {
    private var workTreeByDirectory: [String: Bool] = [:]

    mutating func containsMarker(forFileAt url: URL) -> Bool {
        var directory = parentDirectory(of: url.path)
        var visited: [String] = []

        while true {
            if let cached = workTreeByDirectory[directory] {
                for path in visited {
                    workTreeByDirectory[path] = cached
                }
                return cached
            }

            visited.append(directory)
            if hasGitMarker(in: directory) {
                for path in visited {
                    workTreeByDirectory[path] = true
                }
                return true
            }

            guard directory != "/" else {
                for path in visited {
                    workTreeByDirectory[path] = false
                }
                return false
            }
            directory = parentDirectory(of: directory)
        }
    }

    private func hasGitMarker(in directory: String) -> Bool {
        let markerPath = directory == "/" ? "/.git" : directory + "/.git"
        var info = stat()
        // 读取目录项本身，不跟随 `.git` 可能指向的其他路径。
        return markerPath.withCString { lstat($0, &info) } == 0
    }

    private func parentDirectory(of path: String) -> String {
        guard let separator = path.lastIndex(of: "/") else { return "/" }
        return separator == path.startIndex ? "/" : String(path[..<separator])
    }
}
