import Foundation

/// 重复内容检测的可调参数。默认值面向一次交互式查找：只看 1 MB 及以上的文件，
/// 保留的候选记录有上限，读取并发与缓冲区固定，因此峰值内存与扫描范围大小无关。
package struct SweepDuplicateOptions: Equatable, Sendable {
    package static let defaultMinimumSize: Int64 = 1_048_576

    /// 小于此逻辑大小的文件不参与比较；0 字节文件无论如何都跳过。
    package var minimumSize: Int64
    /// 枚举阶段最多保留的候选文件数；超出后停止收集并在报告里标记 `isTruncated`。
    package var maximumCandidates: Int
    /// 同时读取文件内容的最大数量。每个读取者持有一个 `readBufferSize` 缓冲区。
    package var maximumConcurrentReads: Int
    /// 首尾片段各读取的字节数。
    package var sampleSize: Int
    /// 全量哈希时每次读取的字节数。
    package var readBufferSize: Int

    package init(
        minimumSize: Int64 = defaultMinimumSize, maximumCandidates: Int = 500_000,
        maximumConcurrentReads: Int = 4, sampleSize: Int = 16_384, readBufferSize: Int = 1_048_576
    ) {
        self.minimumSize = max(1, minimumSize)
        self.maximumCandidates = max(1, maximumCandidates)
        self.maximumConcurrentReads = max(1, maximumConcurrentReads)
        self.sampleSize = max(1, sampleSize)
        self.readBufferSize = max(4_096, readBufferSize)
    }
}

/// 参与比较的一个普通文件。身份字段在移入废纸篓前会重新核对。
package struct SweepDuplicateFile: Identifiable, Hashable, Sendable {
    package var id: URL { url }
    package let url: URL
    /// 逻辑大小（字节）。
    package let size: Int64
    /// 分配大小（字节）；移走后理论上最多释放这么多。
    package let allocated: Int64
    package let device: Int64
    package let inode: Int64
    package let modified: Date
    /// APFS 报告该文件可能与克隆共享数据块（`EF_MAY_SHARE_BLOCKS`）。为真时删除未必释放空间。
    package var mayShareBlocks: Bool
    /// 扫描时文件位于带有 `.git` 标记的目录下；不自动勾选。
    package var isInGitWorkTree: Bool

    package init(
        url: URL, size: Int64, allocated: Int64, device: Int64, inode: Int64, modified: Date,
        mayShareBlocks: Bool = false, isInGitWorkTree: Bool = false
    ) {
        self.url = url
        self.size = max(0, size)
        self.allocated = max(0, allocated)
        self.device = device
        self.inode = inode
        self.modified = modified
        self.mayShareBlocks = mayShareBlocks
        self.isInGitWorkTree = isInGitWorkTree
    }

    /// 放进清理篮时使用的节点：只能移入废纸篓。
    package var node: SweepNode {
        SweepNode(
            id: .item(url), name: url.lastPathComponent, kind: .file,
            usage: SweepUsage(allocated: allocated, logical: size), category: .other,
            safety: .safe, isTrashOnly: true)
    }
}

/// 内容完全相同的一组文件（至少两份，且两两不是同一 inode）。
package struct SweepDuplicateGroup: Identifiable, Equatable, Sendable {
    /// 全量内容哈希的十六进制串。
    package let id: String
    /// 每份的逻辑大小。
    package let size: Int64
    /// 已按推荐保留顺序排好；`files[0]` 是推荐保留项。
    package let files: [SweepDuplicateFile]

    package init(id: String, size: Int64, files: [SweepDuplicateFile]) {
        self.id = id
        self.size = size
        self.files = files
    }

    package var recommendedKeeper: SweepDuplicateFile { files[0] }
    package var mayShareStorage: Bool { files.contains { $0.mayShareBlocks } }

    /// 保留推荐项、其余全部移走时最多可回收的分配大小。
    package var reclaimableBytes: Int64 {
        files.dropFirst().reduce(Int64(0)) { total, file in
            let (sum, overflow) = total.addingReportingOverflow(file.allocated)
            return overflow ? .max : sum
        }
    }
}

package enum SweepDuplicateStage: Equatable, Sendable {
    /// 遍历目录、收集候选文件。
    case enumerating
    /// 同大小的文件读取首尾片段比较。
    case sampling
    /// 片段一致的文件做全量哈希。
    case hashing
}

package struct SweepDuplicateProgress: Equatable, Sendable {
    package let stage: SweepDuplicateStage
    package let filesExamined: Int
    package let candidateFiles: Int
    package let bytesHashed: Int64
    /// 当前阶段需要读取的总字节数；枚举阶段为 0。
    package let bytesToHash: Int64
    package let currentPath: String?

    package init(
        stage: SweepDuplicateStage, filesExamined: Int = 0, candidateFiles: Int = 0,
        bytesHashed: Int64 = 0, bytesToHash: Int64 = 0, currentPath: String? = nil
    ) {
        self.stage = stage
        self.filesExamined = filesExamined
        self.candidateFiles = candidateFiles
        self.bytesHashed = bytesHashed
        self.bytesToHash = bytesToHash
        self.currentPath = currentPath
    }

    /// 只有读取阶段有确定进度。
    package var fraction: Double? {
        guard stage != .enumerating, bytesToHash > 0 else { return nil }
        return min(1, Double(bytesHashed) / Double(bytesToHash))
    }
}

package enum SweepDuplicateRootIssue: Equatable, Sendable {
    case excludedLocation
    case permissionDenied
    case unavailable
    case notDirectory
    case unreadable
}

/// 枚举阶段的产物。
package struct SweepDuplicateEnumeration: Sendable {
    /// 已按 (device, inode) 去重：同一 inode 的硬链接只保留遍历顺序中的第一条。
    package let files: [SweepDuplicateFile]
    package let filesExamined: Int
    package let unreadableCount: Int
    package let permissionDeniedCount: Int
    package let cloudNotDownloadedCount: Int
    package let rootIssue: SweepDuplicateRootIssue?
    package let isTruncated: Bool

    package init(
        files: [SweepDuplicateFile], filesExamined: Int, unreadableCount: Int,
        isTruncated: Bool, permissionDeniedCount: Int = 0, cloudNotDownloadedCount: Int = 0,
        rootIssue: SweepDuplicateRootIssue? = nil
    ) {
        self.files = files
        self.filesExamined = filesExamined
        self.unreadableCount = unreadableCount
        self.permissionDeniedCount = permissionDeniedCount
        self.cloudNotDownloadedCount = cloudNotDownloadedCount
        self.rootIssue = rootIssue
        self.isTruncated = isTruncated
    }

    package var isCoverageComplete: Bool {
        rootIssue == nil && unreadableCount == 0 && permissionDeniedCount == 0
            && cloudNotDownloadedCount == 0 && !isTruncated
    }
}


/// 哈希阶段的产物：全量内容哈希相同的文件集合（未排序保留项）。
package struct SweepDuplicateHashedSet: Equatable, Sendable {
    package let digest: String
    package let files: [SweepDuplicateFile]

    package init(digest: String, files: [SweepDuplicateFile]) {
        self.digest = digest
        self.files = files
    }
}

package struct SweepDuplicateHashing: Sendable {
    package let sets: [SweepDuplicateHashedSet]
    package let unreadableCount: Int
    package let permissionDeniedCount: Int

    package init(
        sets: [SweepDuplicateHashedSet], unreadableCount: Int, permissionDeniedCount: Int = 0
    ) {
        self.sets = sets
        self.unreadableCount = unreadableCount
        self.permissionDeniedCount = permissionDeniedCount
    }
}

package struct SweepDuplicateReport: Equatable, Sendable {
    package let root: URL
    package let options: SweepDuplicateOptions
    /// 按可回收空间从大到小，其次按 `id` 排序。
    package let groups: [SweepDuplicateGroup]
    package let filesExamined: Int
    package let candidateFiles: Int
    package let unreadableCount: Int
    package let permissionDeniedCount: Int
    package let cloudNotDownloadedCount: Int
    package let rootIssue: SweepDuplicateRootIssue?
    package let isTruncated: Bool
    package let duration: Duration

    package init(
        root: URL, options: SweepDuplicateOptions, groups: [SweepDuplicateGroup], filesExamined: Int,
        candidateFiles: Int, unreadableCount: Int, isTruncated: Bool, duration: Duration,
        permissionDeniedCount: Int = 0, cloudNotDownloadedCount: Int = 0,
        rootIssue: SweepDuplicateRootIssue? = nil
    ) {
        self.root = root
        self.options = options
        self.groups = groups
        self.filesExamined = filesExamined
        self.candidateFiles = candidateFiles
        self.unreadableCount = unreadableCount
        self.permissionDeniedCount = permissionDeniedCount
        self.cloudNotDownloadedCount = cloudNotDownloadedCount
        self.rootIssue = rootIssue
        self.isTruncated = isTruncated
        self.duration = duration
    }

    package var isCoverageComplete: Bool {
        rootIssue == nil && unreadableCount == 0 && permissionDeniedCount == 0
            && cloudNotDownloadedCount == 0 && !isTruncated
    }

    package var reclaimableBytes: Int64 {
        groups.reduce(Int64(0)) { total, group in
            let (sum, overflow) = total.addingReportingOverflow(group.reclaimableBytes)
            return overflow ? .max : sum
        }
    }

    /// 除每组推荐保留项之外的文件数。
    package var redundantFileCount: Int { groups.reduce(0) { $0 + $1.files.count - 1 } }
}
