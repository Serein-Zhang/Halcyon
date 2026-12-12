import Foundation

// 缓存与残留（拂尘「缓存与残留」工作区）的共享契约。
// 规则表见 `SweepJunkCatalog.swift`，扫描编排见 `SweepJunkScanner.swift`，
// 勾选状态见 `SweepJunkPlan.swift`。本文件只放类型，不做任何文件系统操作。

/// 垃圾清理的大类，`allCases` 的顺序就是界面上的顺序。
package enum SweepJunkCategory: String, CaseIterable, Hashable, Sendable {
    case userCaches
    case logs
    case developer
    case browserCaches
    case mailDownloads
    case trash
    case appLeftovers
    case iosBackups
    case softwareUpdates
    case oldInstallers
    case largeOldFiles
}

/// 大类下的分组：界面上的二级标题，也决定说明文字（位置、为什么能清、会不会自动重建）。
package enum SweepJunkGroup: String, CaseIterable, Hashable, Sendable {
    case applicationCaches
    case systemCaches
    case userLogs
    case diagnosticReports
    case xcodeDerivedData
    case xcodeCaches
    case simulatorCaches
    case unavailableSimulators
    case deviceSupport
    case xcodeArchives
    case packageCaches
    case browserCaches
    case mailDownloads
    case trash
    case appLeftovers
    case iosBackups
    case iosSoftwareUpdates
    case oldInstallers
    case largeOldFiles
}

/// 风险等级。只有 `safe` 会被默认勾选；`review` 需要用户看过再勾；
/// `confirm` 只做提示，必须由用户逐项勾选，整类全选也不会勾上它们。
package enum SweepJunkRisk: Int, CaseIterable, Comparable, Hashable, Sendable {
    case safe
    case review
    case confirm

    package static func < (lhs: Self, rhs: Self) -> Bool { lhs.rawValue < rhs.rawValue }
}

/// 一条规则命中的项目怎么处理。
package enum SweepJunkDisposition: Hashable, Sendable {
    /// 可勾选，经拂尘的清理流程移入废纸篓（可撤销）。
    case trash
    /// 只列出，提供「在访达中显示」；应用内不清理（例如废纸篓本身、没有清理凭据的深层文件）。
    case revealOnly
}

/// 规则的根目录。
package enum SweepJunkRoot: Hashable, Sendable {
    /// 相对当前用户主目录，例如 `["Library", "Caches"]`。
    case home([String])
    /// 绝对路径。
    case absolute(String)

    package func url(home: URL) -> URL {
        switch self {
        case .home(let components):
            return components.reduce(home) { $0.appendingPathComponent($1, isDirectory: true) }
                .standardizedFileURL
        case .absolute(let path):
            return URL(fileURLWithPath: path, isDirectory: true).standardizedFileURL
        }
    }
}

/// 规则如何从根目录挑出项目。名字比较一律不区分大小写，并先做 Unicode 规范化。
package enum SweepJunkMatch: Hashable, Sendable {
    /// 根目录下的每个直接子项。
    case children
    /// 只要这些名字的直接子项。
    case named([String])
    /// 名字以任一前缀开头的直接子项。
    case prefixed([String])
    /// 扩展名为其中之一的直接子文件（不含点，例如 `"dmg"`）。
    case pathExtensions([String])
    /// 名字能解析成 bundle id、且同一开发者没有任何已安装或正在运行的应用的直接子项。
    case leftoverBundleIdentifiers
    /// `CoreSimulator/Devices` 下所用运行时已不存在的设备目录。
    case unavailableSimulatorDevices
    /// 扫描树里已经展开的大而旧的文件（任意深度，只取文件）。
    case largeOldFiles
    /// 根目录本身作为一个只读项目（例如废纸篓），大小单独测量，不进入扫描器。
    case wholeRoot
}

/// 一条清理规则。规则表是安全边界的一部分，只在 `SweepJunkCatalog` 里定义。
package struct SweepJunkRule: Identifiable, Hashable, Sendable {
    /// 稳定 id，例如 `"caches.applications"`；也用作测试和日志里的名字。
    package let id: String
    package let category: SweepJunkCategory
    package let group: SweepJunkGroup
    package let root: SweepJunkRoot
    package let match: SweepJunkMatch
    /// 不收的直接子项名字（不区分大小写）。以 `*` 结尾表示前缀，例如 `"com.apple.bird*"`。
    package let excluding: [String]
    package let risk: SweepJunkRisk
    package let disposition: SweepJunkDisposition
    /// 没有完全磁盘访问时整条规则不扫描，并在报告里如实标出。
    package let requiresFullDiskAccess: Bool
    /// 其中任一应用在运行时，这条规则命中的项目一律标为「正在运行」，不可勾选。
    package let ownerBundleIdentifiers: [String]
    /// 修改时间早于 `now - minimumAge` 才收；`nil` 表示不看时间。
    package let minimumAge: TimeInterval?
    /// 分配大小至少这么大才收；`nil` 表示不看大小。
    package let minimumAllocatedBytes: Int64?

    package init(
        id: String, category: SweepJunkCategory, group: SweepJunkGroup, root: SweepJunkRoot,
        match: SweepJunkMatch, excluding: [String] = [], risk: SweepJunkRisk,
        disposition: SweepJunkDisposition = .trash, requiresFullDiskAccess: Bool = false,
        ownerBundleIdentifiers: [String] = [], minimumAge: TimeInterval? = nil,
        minimumAllocatedBytes: Int64? = nil
    ) {
        self.id = id
        self.category = category
        self.group = group
        self.root = root
        self.match = match
        self.excluding = excluding
        self.risk = risk
        self.disposition = disposition
        self.requiresFullDiskAccess = requiresFullDiskAccess
        self.ownerBundleIdentifiers = ownerBundleIdentifiers
        self.minimumAge = minimumAge
        self.minimumAllocatedBytes = minimumAllocatedBytes
    }
}

/// 扫描出的一个可清理（或只提示）的项目。
package struct SweepJunkItem: Identifiable, Equatable, Sendable {
    package enum Availability: Hashable, Sendable {
        /// 可以勾选。
        case ready
        /// 归属应用正在运行；退出它之后重新扫描才能清理。
        case applicationRunning(name: String)
        /// 拂尘的保护规则不允许清理（系统保护、应用包内部等）。
        case protected
        /// 大小没能完整读取，清理前无法核对，不可勾选。
        case incomplete
    }

    package var id: URL { url }
    package let url: URL
    package let name: String
    package let ruleID: String
    package let category: SweepJunkCategory
    package let group: SweepJunkGroup
    package let risk: SweepJunkRisk
    package let disposition: SweepJunkDisposition
    /// `nil` 表示没能读到大小；不能当成 0。
    package let usage: SweepUsage?
    package let itemCount: Int
    package let modified: Date?
    /// 扫描器解析出的归属应用（可能为空）。
    package let owner: SweepOwner?
    /// 附加说明，例如模拟器的设备名与系统、残留项对应的 bundle id、iOS 备份的设备名。
    package let detail: String?
    package let availability: Availability

    package init(
        url: URL, name: String, ruleID: String, category: SweepJunkCategory, group: SweepJunkGroup,
        risk: SweepJunkRisk, disposition: SweepJunkDisposition, usage: SweepUsage?, itemCount: Int,
        modified: Date?, owner: SweepOwner?, detail: String?, availability: Availability
    ) {
        self.url = url
        self.name = name
        self.ruleID = ruleID
        self.category = category
        self.group = group
        self.risk = risk
        self.disposition = disposition
        self.usage = usage
        self.itemCount = itemCount
        self.modified = modified
        self.owner = owner
        self.detail = detail
        self.availability = availability
    }

    /// 只有能移入废纸篓且现在可以清理的项目才能勾选。
    package var isSelectable: Bool { availability == .ready && disposition == .trash }
}

/// 每个根目录的扫描情况，供界面如实说明哪些位置没扫到。
package struct SweepJunkLocationReport: Hashable, Sendable {
    package enum State: Hashable, Sendable {
        /// 已扫描；`unreadable` 是没能读取的条目数（权限或其他原因）。
        case scanned(unreadable: Int)
        /// 位置不存在，跳过。
        case absent
        /// 需要完全磁盘访问；没有去碰它，因此不会触发系统的访问提示。
        case needsFullDiskAccess
        /// 根目录是符号链接，不跟随，跳过。
        case symbolicLink
        /// 扫描失败（附简短原因）。
        case failed(String)
    }

    package let root: URL
    package let categories: [SweepJunkCategory]
    package let state: State

    package init(root: URL, categories: [SweepJunkCategory], state: State) {
        self.root = root
        self.categories = categories
        self.state = state
    }
}

package struct SweepJunkReport: Equatable, Sendable {
    /// 按 `SweepJunkCategory.allCases`、规则表顺序，再按大小从大到小排列。
    package let items: [SweepJunkItem]
    package let locations: [SweepJunkLocationReport]
    package let hasFullDiskAccess: Bool
    package let finishedAt: Date
    /// 从开始扫描到出结果的墙钟时间。
    package let duration: Duration

    package init(
        items: [SweepJunkItem], locations: [SweepJunkLocationReport], hasFullDiskAccess: Bool,
        finishedAt: Date, duration: Duration
    ) {
        self.items = items
        self.locations = locations
        self.hasFullDiskAccess = hasFullDiskAccess
        self.finishedAt = finishedAt
        self.duration = duration
    }
}

/// 扫描器的完整输出：报告加上可清理项目的清理凭据（只交给清理服务，不给界面）。
package struct SweepJunkScanOutput: Sendable {
    package let report: SweepJunkReport
    /// 键是 `SweepJunkItem.url`；只有 `isSelectable` 的项目才有凭据。
    package let candidates: [URL: SweepCandidate]

    package init(report: SweepJunkReport, candidates: [URL: SweepCandidate]) {
        self.report = report
        self.candidates = candidates
    }
}

package struct SweepJunkProgress: Equatable, Sendable {
    package let completedLocations: Int
    package let totalLocations: Int
    /// 已经找到的可清理项目分配大小合计（下限）。
    package let foundBytes: Int64

    package init(completedLocations: Int, totalLocations: Int, foundBytes: Int64) {
        self.completedLocations = completedLocations
        self.totalLocations = totalLocations
        self.foundBytes = foundBytes
    }
}

/// `lstat` 看到的条目类型（不跟随符号链接）。
package enum SweepJunkEntryKind: Hashable, Sendable {
    case directory
    case file
    case symbolicLink
    case other
}

/// 扫描器依赖的外部能力。测试里全部替换成假的；真实环境由 `SweepJunkEnvironment.live()` 构造，
/// 每次扫描开始时构造一次（正在运行的应用、已安装应用都是那一刻的快照）。
package struct SweepJunkEnvironment: Sendable {
    package var home: URL
    package var hasFullDiskAccess: Bool
    package var now: Date
    /// `lstat` 一个路径；不存在或读不到时返回 nil。
    package var entryKind: @Sendable (URL) -> SweepJunkEntryKind?
    /// 用拂尘的扫描器扫描一个目录：不跟随符号链接，遵守隐私与保护规则，返回带清理凭据的扫描树。
    package var scanFolder: @Sendable (URL) async throws -> SweepInventory
    /// 只读测量一个目录的大小（不跟随符号链接），只用于 `.wholeRoot` 规则；读不到返回 nil。
    package var measure: @Sendable (URL) -> SweepUsage?
    /// `lstat` 的修改时间；读不到返回 nil（此时 `minimumAge` 规则不收该项）。
    package var modificationDate: @Sendable (URL) -> Date?
    /// 正在运行的应用：bundle id（小写）→ 显示名。
    package var runningApplications: [String: String]
    /// 条目名 → 若是已删除应用的残留，返回对应的 bundle id；否则 nil。
    package var leftoverBundleIdentifier: @Sendable (String) -> String?
    /// 模拟器设备目录 → 若它用的运行时已不存在，返回说明（设备名 · 系统版本）；否则或无法确定时返回 nil。
    package var unavailableSimulatorDevice: @Sendable (URL) -> String?

    package init(
        home: URL, hasFullDiskAccess: Bool, now: Date,
        entryKind: @escaping @Sendable (URL) -> SweepJunkEntryKind?,
        scanFolder: @escaping @Sendable (URL) async throws -> SweepInventory,
        measure: @escaping @Sendable (URL) -> SweepUsage?,
        modificationDate: @escaping @Sendable (URL) -> Date?,
        runningApplications: [String: String],
        leftoverBundleIdentifier: @escaping @Sendable (String) -> String?,
        unavailableSimulatorDevice: @escaping @Sendable (URL) -> String?
    ) {
        self.home = home
        self.hasFullDiskAccess = hasFullDiskAccess
        self.now = now
        self.entryKind = entryKind
        self.scanFolder = scanFolder
        self.measure = measure
        self.modificationDate = modificationDate
        self.runningApplications = runningApplications
        self.leftoverBundleIdentifier = leftoverBundleIdentifier
        self.unavailableSimulatorDevice = unavailableSimulatorDevice
    }
}
