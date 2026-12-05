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
}
