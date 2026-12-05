import Foundation

/// 一份重复文件组的保留项与移除勾选状态。
package struct SweepDuplicateSelection: Equatable, Sendable {
    private struct GroupState: Equatable, Sendable {
        let members: Set<URL>
        var keeper: URL?
        var markedForRemoval: Set<URL>
    }

    private var groups: [String: GroupState]

    package init(report: SweepDuplicateReport) {
        var groups: [String: GroupState] = [:]
        groups.reserveCapacity(report.groups.count)

        for group in report.groups {
            let members = Set(group.files.map { Self.key($0.url) })
            let keeper = group.files.first.map { Self.key($0.url) }
            let markedForRemoval = Set(group.files.dropFirst().map { Self.key($0.url) })
            groups[group.id] = GroupState(
                members: members, keeper: keeper, markedForRemoval: markedForRemoval)
        }
        self.groups = groups
    }

    package func keeper(in groupID: String) -> URL? {
        groups[groupID]?.keeper
    }

    package func isMarkedForRemoval(_ url: URL, in groupID: String) -> Bool {
        guard let state = groups[groupID] else { return false }
        let url = Self.key(url)
        guard state.members.contains(url), state.keeper != url else { return false }
        return state.markedForRemoval.contains(url)
    }

    package mutating func setKeeper(_ url: URL, in groupID: String) {
        guard var state = groups[groupID] else { return }
        let url = Self.key(url)
        guard state.members.contains(url) else { return }

        if let previousKeeper = state.keeper, previousKeeper != url {
            state.markedForRemoval.insert(previousKeeper)
        }
        state.keeper = url
        state.markedForRemoval.remove(url)
        groups[groupID] = state
    }

    package mutating func setMarkedForRemoval(_ marked: Bool, url: URL, in groupID: String) {
        guard var state = groups[groupID] else { return }
        let url = Self.key(url)
        guard state.members.contains(url), state.keeper != url else { return }

        if marked {
            state.markedForRemoval.insert(url)
        } else {
            state.markedForRemoval.remove(url)
        }
        groups[groupID] = state
    }

    /// 按报告顺序返回已勾选且尚未移除的文件；若整组没有可留下的文件，则整组跳过。
    package func filesToRemove(
        in report: SweepDuplicateReport, isRemoved: (URL) -> Bool
    ) -> [SweepDuplicateFile] {
        var result: [SweepDuplicateFile] = []
        for group in report.groups {
            guard let state = groups[group.id] else { continue }

            let hasRemainingFile = group.files.contains { file in
                !isRemoved(file.url) && !state.markedForRemoval.contains(Self.key(file.url))
            }
            guard hasRemainingFile else { continue }

            result.append(contentsOf: group.files.filter { file in
                let url = Self.key(file.url)
                return state.members.contains(url)
                    && state.keeper != url
                    && state.markedForRemoval.contains(url)
                    && !isRemoved(file.url)
            })
        }
        return result
    }

    package func reclaimableBytes(in report: SweepDuplicateReport, isRemoved: (URL) -> Bool) -> Int64 {
        filesToRemove(in: report, isRemoved: isRemoved).reduce(Int64(0)) { total, file in
            Self.saturatingAdd(total, file.allocated)
        }
    }

    private static func key(_ url: URL) -> URL { url.standardizedFileURL }

    private static func saturatingAdd(_ lhs: Int64, _ rhs: Int64) -> Int64 {
        let (sum, overflow) = lhs.addingReportingOverflow(rhs)
        return overflow ? .max : sum
    }
}
