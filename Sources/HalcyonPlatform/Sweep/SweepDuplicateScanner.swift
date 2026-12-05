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

        let (unreadableCount, overflow) = enumeration.unreadableCount.addingReportingOverflow(hashing.unreadableCount)
        return SweepDuplicateReport(
            root: root,
            options: options,
            groups: groups,
            filesExamined: enumeration.filesExamined,
            candidateFiles: candidateCount,
            unreadableCount: overflow ? .max : unreadableCount,
            isTruncated: enumeration.isTruncated,
            duration: start.duration(to: clock.now)
        )
    }
}
