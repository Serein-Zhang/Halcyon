import Foundation

package struct SweepDuplicateRemovalBatch: Sendable {
    package let groups: [(groupID: String, keeper: SweepDuplicateFile, files: [SweepDuplicateFile])]
    package let fileCount: Int
    package let allocatedBytes: Int64
    /// 仍勾选、符合条件但不在本批上限内的文件。
    package let remainingCount: Int
    /// 该组已没有任何未移除的保留副本，不可纳入清理。
    package let unavailableCount: Int
}

/// 一份重复文件组的保留项与移除勾选状态。
package struct SweepDuplicateSelection: Equatable, Sendable {
    private struct GroupState: Equatable, Sendable {
        let files: [SweepDuplicateFile]
        let indices: [URL: Int]
        var keeper: Int?
        let recommendationReason: SweepDuplicateRecommendationReason
        var markedForRemoval: Set<Int>

        func index(for url: URL) -> Int? { indices[url] ?? indices[url.standardizedFileURL] }
    }

    private let groupIDs: [String]
    private var groups: [String: GroupState]

    package init(
        report: SweepDuplicateReport,
        home: URL = FileManager.default.homeDirectoryForCurrentUser
    ) {
        var groups: [String: GroupState] = [:]
        groups.reserveCapacity(report.groups.count)

        for group in report.groups {
            var indices: [URL: Int] = [:]
            indices.reserveCapacity(group.files.count)
            let recommendationReason = SweepDuplicateKeeper.recommendationReason(
                for: group.files, home: home)
            let keeper: Int? = recommendationReason == .uncertain ? nil : group.files.indices.first
            var marked: Set<Int> = []
            for (index, file) in group.files.enumerated() {
                indices[file.url] = index
                indices[file.url.standardizedFileURL] = index
                if let keeper, index != keeper, !file.isInGitWorkTree { marked.insert(index) }
            }
            groups[group.id] = GroupState(
                files: group.files, indices: indices,
                keeper: keeper, recommendationReason: recommendationReason,
                markedForRemoval: marked)
        }
        self.groupIDs = report.groups.map(\.id)
        self.groups = groups
    }

    package func keeper(in groupID: String) -> URL? {
        guard let state = groups[groupID], let keeper = state.keeper else { return nil }
        return state.files[keeper].url
    }

    package func recommendationReason(in groupID: String) -> SweepDuplicateRecommendationReason? {
        groups[groupID]?.recommendationReason
    }

    package func isMarkedForRemoval(_ url: URL, in groupID: String) -> Bool {
        guard let state = groups[groupID], let index = state.index(for: url) else { return false }
        return state.markedForRemoval.contains(index)
    }

    /// 本组全部可清理勾选的分配大小，不受单批上限影响。
    package func markedReclaimableBytes(
        in groupID: String, isRemoved: (URL) -> Bool
    ) -> Int64 {
        guard let state = groups[groupID], !state.markedForRemoval.isEmpty,
              availableKeeper(in: state, isRemoved: isRemoved) != nil else { return 0 }
        var total: Int64 = 0
        for (index, file) in state.files.enumerated()
        where state.markedForRemoval.contains(index) && !isRemoved(file.url) {
            let (sum, overflow) = total.addingReportingOverflow(file.allocated)
            total = overflow ? .max : sum
        }
        return total
    }

    package mutating func setKeeper(_ url: URL, in groupID: String) {
        guard var state = groups[groupID], let index = state.index(for: url),
              state.keeper != index else { return }

        if let previous = state.keeper, !state.files[previous].isInGitWorkTree {
            state.markedForRemoval.insert(previous)
        }
        state.keeper = index
        state.markedForRemoval.remove(index)
        groups[groupID] = state
    }

    package mutating func setMarkedForRemoval(_ marked: Bool, url: URL, in groupID: String) {
        guard var state = groups[groupID], let index = state.index(for: url),
              state.keeper != index, state.markedForRemoval.contains(index) != marked else { return }

        if marked {
            state.markedForRemoval.insert(index)
        } else {
            state.markedForRemoval.remove(index)
        }
        groups[groupID] = state
    }

    /// 按报告与组内顺序生成同一份预览及执行计划。超出上限的勾选不是跳过。
    package func removalBatch(
        limit: Int, isRemoved: (URL) -> Bool
    ) -> SweepDuplicateRemovalBatch {
        var batch: [(groupID: String, keeper: SweepDuplicateFile, files: [SweepDuplicateFile])] = []
        var fileCount = 0
        var allocatedBytes: Int64 = 0
        var remainingCount = 0
        var unavailableCount = 0
        for groupID in groupIDs {
            guard let state = groups[groupID], !state.markedForRemoval.isEmpty else { continue }
            var keeper: SweepDuplicateFile?
            var checkedKeeper = false
            var files: [SweepDuplicateFile] = []
            for (index, file) in state.files.enumerated() {
                guard state.markedForRemoval.contains(index), !isRemoved(file.url) else { continue }
                // 清理过的一整组无需再检查保留项；等遇到实际候选再做路径复核。
                if !checkedKeeper {
                    checkedKeeper = true
                    keeper = availableKeeper(in: state, isRemoved: isRemoved)
                }
                if keeper == nil {
                    unavailableCount += 1
                } else if fileCount >= limit {
                    remainingCount += 1
                } else {
                    files.append(file)
                    fileCount += 1
                    let (sum, overflow) = allocatedBytes.addingReportingOverflow(file.allocated)
                    allocatedBytes = overflow ? .max : sum
                }
            }
            if let keeper, !files.isEmpty {
                batch.append((groupID: groupID, keeper: keeper, files: files))
            }
        }
        return SweepDuplicateRemovalBatch(
            groups: batch, fileCount: fileCount, allocatedBytes: allocatedBytes,
            remainingCount: remainingCount, unavailableCount: unavailableCount)
    }

    private func availableKeeper(in state: GroupState, isRemoved: (URL) -> Bool) -> SweepDuplicateFile? {
        if let index = state.keeper, !isRemoved(state.files[index].url) {
            return state.files[index]
        }
        return state.files.enumerated().first { index, file in
            index != state.keeper && !state.markedForRemoval.contains(index) && !isRemoved(file.url)
        }?.element
    }
}
