import Darwin
import Darwin.sys.vnode
import Foundation

package struct SweepCleanupSuggestion: Identifiable, Equatable, Sendable {
    package enum Category: String, CaseIterable, Hashable, Sendable {
        case applicationCache
        case logs
        case xcodeDerivedData
        case simulatorCache
        case iosDeviceSupport
        case npmCache
        case pipCache
        case homebrewCache
        case gradleCache
        case cargoCache
        case goCache
        case cocoaPodsCache
        case yarnCache
        case pnpmCache
        case extractedArchive
        case oldInstaller
        case browserCache
        case largeOldDownload
        case xcodeArchives

        package var title: String {
            switch self {
            case .applicationCache: String(localized: "应用缓存")
            case .logs: String(localized: "日志")
            case .xcodeDerivedData: String(localized: "Xcode DerivedData")
            case .simulatorCache: String(localized: "模拟器缓存")
            case .iosDeviceSupport: String(localized: "iOS DeviceSupport")
            case .npmCache: String(localized: "npm 缓存")
            case .pipCache: String(localized: "pip 缓存")
            case .homebrewCache: String(localized: "Homebrew 缓存")
            case .gradleCache: String(localized: "Gradle 缓存")
            case .cargoCache: String(localized: "Cargo 缓存")
            case .goCache: String(localized: "Go 模块缓存")
            case .cocoaPodsCache: String(localized: "CocoaPods 缓存")
            case .yarnCache: String(localized: "Yarn 缓存")
            case .pnpmCache: String(localized: "pnpm 缓存")
            case .extractedArchive: String(localized: "可能已解压的压缩包")
            case .oldInstaller: String(localized: "较旧的安装包")
            case .browserCache: String(localized: "浏览器缓存")
            case .largeOldDownload: String(localized: "大型旧下载")
            case .xcodeArchives: String(localized: "Xcode 归档")
            }
        }

        package var risk: Risk {
            switch self {
            case .applicationCache, .browserCache:
                .automaticallyRecreated
            case .logs, .extractedArchive, .oldInstaller, .largeOldDownload, .xcodeArchives:
                .confirmFirst
            case .xcodeDerivedData, .simulatorCache, .iosDeviceSupport,
                 .npmCache, .pipCache, .homebrewCache, .gradleCache, .cargoCache,
                 .goCache, .cocoaPodsCache, .yarnCache, .pnpmCache:
                .redownloadOrRecompile
            }
        }

        package var reason: String {
            switch self {
            case .applicationCache:
                String(localized: "应用通常会按需重新生成缓存；首次加载可能慢一些。")
            case .logs:
                String(localized: "系统和应用会继续记录新日志，旧日志不会重建。")
            case .xcodeDerivedData:
                String(localized: "Xcode 通常会按需重新生成构建临时文件；首次构建可能慢一些。")
            case .simulatorCache:
                String(localized: "模拟器通常会按需重新生成缓存数据；之后启动或测试可能会慢一些。")
            case .iosDeviceSupport:
                String(localized: "连接设备时，Xcode 可能需要重新下载对应的支持文件。")
            case .npmCache, .pipCache, .homebrewCache, .gradleCache, .cargoCache,
                 .goCache, .cocoaPodsCache, .yarnCache, .pnpmCache:
                String(localized: "开发工具通常会按需重新下载或整理依赖；下次安装或构建可能要多等一会儿。")
            case .extractedArchive:
                String(localized: "旁边有同名文件夹；压缩包可能仍是备份，请先确认。")
            case .oldInstaller:
                String(localized: "已超过 30 天；重装应用时可能需要重新下载。")
            case .browserCache:
                String(localized: "浏览器通常会按需重新生成缓存；清理后网页首次打开可能变慢，不影响书签、密码与历史记录。")
            case .largeOldDownload:
                String(localized: "已超过 90 天未修改；请先确认内容。")
            case .xcodeArchives:
                String(localized: "这些归档可能用于排查已发布应用的崩溃问题；删除后，相关报告可能无法对应到具体代码。")
            }
        }
    }

    package enum Risk: String, Equatable, Sendable {
        case automaticallyRecreated
        case redownloadOrRecompile
        case confirmFirst

        package var title: String {
            switch self {
            case .automaticallyRecreated: String(localized: "可放心清理：会自动重建")
            case .redownloadOrRecompile: String(localized: "可重建但要重新下载或编译")
            case .confirmFirst: String(localized: "请先确认")
            }
        }
    }

    package let category: Category
    package let nodes: [SweepNode]
    package let risk: Risk
    package let reason: String
    /// Nil is reserved for an unknown estimate; unreadable sizes are never presented as zero.
    package let expectedFreedBytes: Int64?

    package var id: Category { category }
    package var nodeIDs: [SweepNode.ID] { nodes.map(\.id) }
    package var urls: [URL] { nodes.compactMap(\.url) }
}

package enum SweepCleanupAdvisor {
    private static let minimumSuggestionBytes: Int64 = 50 * 1_024 * 1_024
    private static let oldInstallerAge: TimeInterval = 30 * 24 * 60 * 60
    private static let largeOldDownloadAge: TimeInterval = 90 * 24 * 60 * 60
    private static let minimumLargeDownloadBytes: Int64 = 500 * 1_024 * 1_024

    private struct PathRule {
        let path: String
        let category: SweepCleanupSuggestion.Category
    }

    private enum GitMarkerStatus {
        case absent
        case present
        case unreadable
    }

    private struct SafetyDirectoryFrame {
        let descriptor: Int32
        let path: String
        let depth: Int
    }

    private static let maximumSafetyEntries = 20_000
    private static let maximumSafetyDepth = 12

    /// 只引用扫描树中实际存在且可清理的节点。时间读取由调用方注入，便于避免遍历时做文件系统 I/O。
    package static func suggestions(
        in root: SweepNode,
        home: URL,
        now: Date,
        fileDates: @Sendable (URL) -> Date?,
        isDataless: @Sendable (URL) -> Bool?,
        isCancelled: () -> Bool = { false },
        candidateSafetyOverride: (@Sendable (URL) -> Bool?)? = nil
    ) -> [SweepCleanupSuggestion] {
        guard !isCancelled() else { return [] }
        let homePath = normalizedPath(home)
        let homeCachesPath = subpath(homePath, "Library", "Caches")
        let systemCachesPath = "/Library/Caches"
        let homeLogsPath = subpath(homePath, "Library", "Logs")
        let systemLogsPath = "/Library/Logs"
        let homeDownloadsPath = subpath(homePath, "Downloads")
        let homeCacheRootPath = subpath(homePath, ".cache")

        let pathRules: [PathRule] = [
            PathRule(
                path: subpath(homePath, "Library", "Caches", "Google", "Chrome"),
                category: .browserCache),
            PathRule(
                path: subpath(homePath, "Library", "Caches", "com.google.Chrome"),
                category: .browserCache),
            PathRule(
                path: subpath(homePath, "Library", "Caches", "com.apple.Safari"),
                category: .browserCache),
            PathRule(
                path: subpath(homePath, "Library", "Caches", "Firefox"),
                category: .browserCache),
            PathRule(
                path: subpath(homePath, "Library", "Caches", "org.mozilla.firefox"),
                category: .browserCache),
            PathRule(
                path: subpath(homePath, "Library", "Caches", "Microsoft Edge"),
                category: .browserCache),
            PathRule(
                path: subpath(homePath, "Library", "Caches", "com.microsoft.edgemac"),
                category: .browserCache),
            PathRule(
                path: subpath(homePath, "Library", "Caches", "BraveSoftware"),
                category: .browserCache),
            PathRule(
                path: subpath(homePath, "Library", "Caches", "com.brave.Browser"),
                category: .browserCache),
            PathRule(
                path: subpath(homePath, "Library", "Caches", "company.thebrowser.Browser"),
                category: .browserCache),
            PathRule(
                path: subpath(homePath, "Library", "Developer", "Xcode", "Archives"),
                category: .xcodeArchives),
            PathRule(
                path: subpath(homePath, "Library", "Developer", "Xcode", "DerivedData"),
                category: .xcodeDerivedData),
            PathRule(
                path: subpath(homePath, "Library", "Developer", "CoreSimulator", "Caches"),
                category: .simulatorCache),
            PathRule(
                path: subpath(homePath, "Library", "Developer", "Xcode", "iOS DeviceSupport"),
                category: .iosDeviceSupport),
            PathRule(path: subpath(homePath, ".npm"), category: .npmCache),
            PathRule(path: subpath(homePath, ".cache", "pip"), category: .pipCache),
            PathRule(path: subpath(homePath, ".cache", "yarn"), category: .yarnCache),
            PathRule(path: subpath(homePath, ".cache", "pnpm"), category: .pnpmCache),
            PathRule(path: subpath(homePath, ".cache", "go-build"), category: .goCache),
            PathRule(path: subpath(homePath, ".gradle", "caches"), category: .gradleCache),
            PathRule(path: subpath(homePath, ".cargo", "registry"), category: .cargoCache),
            PathRule(path: subpath(homePath, ".cargo", "git"), category: .cargoCache),
            PathRule(path: subpath(homePath, "go", "pkg", "mod"), category: .goCache),
            PathRule(
                path: subpath(homePath, "Library", "Caches", "Homebrew"), category: .homebrewCache),
            PathRule(path: subpath(homePath, "Library", "Caches", "npm"), category: .npmCache),
            PathRule(path: subpath(homePath, "Library", "Caches", "pip"), category: .pipCache),
            PathRule(
                path: subpath(homePath, "Library", "Caches", "Gradle"), category: .gradleCache),
            PathRule(path: subpath(homePath, "Library", "Caches", "Cargo"), category: .cargoCache),
            PathRule(path: subpath(homePath, "Library", "Caches", "Go"), category: .goCache),
            PathRule(
                path: subpath(homePath, "Library", "Caches", "go-build"), category: .goCache),
            PathRule(
                path: subpath(homePath, "Library", "Caches", "CocoaPods"), category: .cocoaPodsCache),
            PathRule(
                path: subpath(homePath, "Library", "Caches", "Yarn"), category: .yarnCache),
            PathRule(path: subpath(homePath, "Library", "Caches", "pnpm"), category: .pnpmCache),
        ]
        let targetPaths = Set(pathRules.map(\.path))
        let browserCachePaths = Set(pathRules.filter { $0.category == .browserCache }.map(\.path))
        let watchedParents: Set<String> = [
            homeCachesPath, systemCachesPath, homeLogsPath, systemLogsPath,
            homeDownloadsPath, homeCacheRootPath,
        ]

        var matchingNodes: [String: SweepNode] = [:]
        var directChildren: [String: [SweepNode]] = [:]
        var pending = [root]
        while let node = pending.popLast() {
            guard !isCancelled() else { return [] }
            if let url = node.url {
                let path = normalizedPath(url)
                if targetPaths.contains(path) {
                    matchingNodes[path] = node
                }
                if let parent = parentPath(of: path), watchedParents.contains(parent) {
                    directChildren[parent, default: []].append(node)
                }
            }
            pending.append(contentsOf: node.children)
        }
        guard let scanRootPath = root.url.map(normalizedPath) else { return [] }
        var gitMarkerCache: [String: GitMarkerStatus] = [:]

        var grouped: [SweepCleanupSuggestion.Category: [SweepNode]] = [:]
        var includedPaths: Set<String> = []
        var pathsWithIncludedDescendants: Set<String> = []

        func include(_ node: SweepNode, path: String, category: SweepCleanupSuggestion.Category) {
            guard node.canClean, node.usage != nil, let url = node.url else { return }
            let isDirectory: Bool
            if case .folder = node.kind {
                isDirectory = true
            } else {
                isDirectory = false
            }
            guard let isSafe = withDatalessMaterializationDisabled({
                let gitIsSafe: Bool
                if let candidateSafetyOverride {
                    gitIsSafe = candidateSafetyOverride(url) == true
                } else {
                    gitIsSafe = isSafeCandidatePath(
                        path, scanRootPath: scanRootPath, isDirectory: isDirectory,
                        gitMarkerCache: &gitMarkerCache)
                }
                guard gitIsSafe else { return false }
                if isDirectory, !isKnownCacheCategory(category), candidateSafetyOverride == nil {
                    guard directoryContentsAreSafe(
                        at: url, isDataless: isDataless, isCancelled: isCancelled)
                    else { return false }
                }
                return isDataless(url) == false
            }), isSafe else { return }
            var ancestor = parentPath(of: path)
            while let parent = ancestor {
                if includedPaths.contains(parent) { return }
                if parent == "/" { break }
                ancestor = parentPath(of: parent)
            }
            guard !includedPaths.contains(path),
                  !pathsWithIncludedDescendants.contains(path)
            else { return }
            includedPaths.insert(path)
            ancestor = parentPath(of: path)
            while let parent = ancestor {
                pathsWithIncludedDescendants.insert(parent)
                if parent == "/" { break }
                ancestor = parentPath(of: parent)
            }
            grouped[category, default: []].append(node)
        }

        for rule in pathRules {
            guard !isCancelled() else { return [] }
            if let node = matchingNodes[rule.path], !isExcludedDockerPath(rule.path) {
                include(node, path: rule.path, category: rule.category)
            }
        }

        for parentPath in [homeCacheRootPath, homeCachesPath, systemCachesPath] {
            for node in directChildren[parentPath] ?? [] {
                guard !isCancelled() else { return [] }
                guard let url = node.url else { continue }
                let path = normalizedPath(url)
                guard !isExcludedDockerPath(path) else { continue }
                guard !browserCachePaths.contains(where: { $0.hasPrefix(path + "/") }) else { continue }
                if let category = managerCacheCategory(named: node.name) {
                    include(node, path: path, category: category)
                } else if parentPath != homeCacheRootPath {
                    include(node, path: path, category: .applicationCache)
                }
            }
        }

        for parentPath in [homeLogsPath, systemLogsPath] {
            for node in directChildren[parentPath] ?? [] {
                guard !isCancelled() else { return [] }
                guard let url = node.url else { continue }
                include(node, path: normalizedPath(url), category: .logs)
            }
        }

        let downloads = directChildren[homeDownloadsPath] ?? []
        var extractedFolderNames = Set<String>()
        for node in downloads {
            guard !isCancelled() else { return [] }
            if case .folder = node.kind {
                extractedFolderNames.insert(normalizedFilename(node.name))
            }
        }
        var claimedDownloadPaths: Set<String> = []
        for node in downloads {
            guard !isCancelled() else { return [] }
            guard node.kind == .file, node.canClean, node.usage != nil, let url = node.url else { continue }
            let path = normalizedPath(url)
            if let basename = extractedArchiveBasename(node.name),
               extractedFolderNames.contains(normalizedFilename(basename))
            {
                claimedDownloadPaths.insert(path)
                include(node, path: path, category: .extractedArchive)
            }
            if isInstaller(node.name) {
                guard !isCancelled() else { return [] }
                if let modifiedAt = fileDates(url),
                   now.timeIntervalSince(modifiedAt) > oldInstallerAge
                {
                    claimedDownloadPaths.insert(path)
                    include(node, path: path, category: .oldInstaller)
                }
            }
        }

        for node in downloads {
            guard !isCancelled() else { return [] }
            switch node.kind {
            case .file, .folder: break
            default: continue
            }
            guard node.canClean, let url = node.url,
                  let allocated = node.usage?.allocated,
                  allocated >= minimumLargeDownloadBytes
            else { continue }
            let path = normalizedPath(url)
            guard !claimedDownloadPaths.contains(path),
                  let modifiedAt = fileDates(url),
                  now.timeIntervalSince(modifiedAt) > largeOldDownloadAge
            else { continue }
            include(node, path: path, category: .largeOldDownload)
        }

        var suggestions: [SweepCleanupSuggestion] = []
        for category in SweepCleanupSuggestion.Category.allCases {
            guard !isCancelled() else { return [] }
            guard let candidates = grouped[category], !candidates.isEmpty else { continue }
            let nodes = candidates.sorted {
                ($0.url?.path ?? $0.name) < ($1.url?.path ?? $1.name)
            }
            guard !isCancelled() else { return [] }
            guard let allocatedBytes = allocatedBytes(in: nodes, isCancelled: isCancelled) else {
                if isCancelled() { return [] }
                continue
            }
            guard allocatedBytes >= minimumSuggestionBytes else { continue }
            suggestions.append(SweepCleanupSuggestion(
                category: category,
                nodes: nodes,
                risk: category.risk,
                reason: category.reason,
                expectedFreedBytes: allocatedBytes))
        }
        return isCancelled() ? [] : suggestions
    }

    private static func allocatedBytes(
        in nodes: [SweepNode],
        isCancelled: () -> Bool
    ) -> Int64? {
        var total: Int64 = 0
        for node in nodes {
            guard !isCancelled() else { return nil }
            guard let allocated = node.usage?.allocated else { return nil }
            let (sum, overflow) = total.addingReportingOverflow(allocated)
            total = overflow ? .max : sum
        }
        return total
    }

    private static func withDatalessMaterializationDisabled<Value>(
        _ operation: () -> Value
    ) -> Value? {
        let previousPolicy = Darwin.getiopolicy_np(
            IOPOL_TYPE_VFS_MATERIALIZE_DATALESS_FILES, IOPOL_SCOPE_THREAD)
        guard previousPolicy >= 0,
              Darwin.setiopolicy_np(
                IOPOL_TYPE_VFS_MATERIALIZE_DATALESS_FILES, IOPOL_SCOPE_THREAD,
                IOPOL_MATERIALIZE_DATALESS_FILES_OFF) == 0 else {
            return nil
        }
        defer {
            _ = Darwin.setiopolicy_np(
                IOPOL_TYPE_VFS_MATERIALIZE_DATALESS_FILES, IOPOL_SCOPE_THREAD, previousPolicy)
        }
        return operation()
    }

    private static func isKnownCacheCategory(_ category: SweepCleanupSuggestion.Category) -> Bool {
        switch category {
        case .applicationCache, .xcodeDerivedData, .simulatorCache, .iosDeviceSupport,
             .npmCache, .pipCache, .homebrewCache, .gradleCache, .cargoCache, .goCache,
             .cocoaPodsCache, .yarnCache, .pnpmCache, .browserCache:
            true
        case .logs, .extractedArchive, .oldInstaller, .largeOldDownload, .xcodeArchives:
            false
        }
    }

    private static func isSafeCandidatePath(
        _ path: String,
        scanRootPath: String,
        isDirectory: Bool,
        gitMarkerCache: inout [String: GitMarkerStatus]
    ) -> Bool {
        guard isPath(path, within: scanRootPath) else { return false }
        let candidateDirectory = isDirectory ? path : parentPath(of: path)
        guard let candidateDirectory, isPath(candidateDirectory, within: scanRootPath) else {
            return false
        }

        var directoryPath = candidateDirectory
        while true {
            switch gitMarkerStatus(in: directoryPath, cache: &gitMarkerCache) {
            case .present, .unreadable:
                return false
            case .absent:
                break
            }
            if directoryPath == scanRootPath { return true }
            guard let parent = parentPath(of: directoryPath),
                  isPath(parent, within: scanRootPath) else {
                return false
            }
            directoryPath = parent
        }
    }

    private static func gitMarkerStatus(
        in directoryPath: String,
        cache: inout [String: GitMarkerStatus]
    ) -> GitMarkerStatus {
        if let status = cache[directoryPath] { return status }
        let markerPath = directoryPath == "/" ? "/.git" : directoryPath + "/.git"
        var markerInfo = stat()
        let status: GitMarkerStatus
        if markerPath.withCString({
            fstatat(AT_FDCWD, $0, &markerInfo, AT_SYMLINK_NOFOLLOW)
        }) == 0 {
            status = .present
        } else if errno == ENOENT {
            status = .absent
        } else {
            status = .unreadable
        }
        cache[directoryPath] = status
        return status
    }

    private static func isPath(_ path: String, within root: String) -> Bool {
        path == root || path.hasPrefix(root == "/" ? "/" : root + "/")
    }

    private static func directoryContentsAreSafe(
        at url: URL,
        isDataless: @Sendable (URL) -> Bool?,
        isCancelled: () -> Bool
    ) -> Bool {
        guard !isCancelled() else { return false }
        let rootPath = normalizedPath(url)
        let rootDescriptor = rootPath.withCString {
            open($0, O_RDONLY | O_DIRECTORY | O_NOFOLLOW | O_CLOEXEC)
        }
        guard rootDescriptor >= 0 else { return false }
        var rootInfo = stat()
        var resolvedRootInfo = stat()
        guard fstat(rootDescriptor, &rootInfo) == 0,
              lstat(rootPath, &resolvedRootInfo) == 0,
              rootInfo.st_mode & S_IFMT == S_IFDIR,
              resolvedRootInfo.st_mode & S_IFMT == S_IFDIR,
              rootInfo.st_dev == resolvedRootInfo.st_dev,
              rootInfo.st_ino == resolvedRootInfo.st_ino else {
            _ = close(rootDescriptor)
            return false
        }

        var pending = [SafetyDirectoryFrame(
            descriptor: rootDescriptor, path: rootPath, depth: 0)]
        defer {
            for frame in pending { _ = close(frame.descriptor) }
        }
        let rootDevice = rootInfo.st_dev
        var entriesExamined = 0
        while let frame = pending.popLast() {
            defer { _ = close(frame.descriptor) }
            guard !isCancelled(),
                  let names = safetyDirectoryNames(
                    frame.descriptor, maximumEntries: maximumSafetyEntries - entriesExamined) else {
                return false
            }
            for name in names {
                guard !isCancelled() else { return false }
                entriesExamined += 1
                guard entriesExamined <= maximumSafetyEntries, name != ".git" else {
                    return false
                }
                var observed = stat()
                guard name.withCString({
                    fstatat(frame.descriptor, $0, &observed, AT_SYMLINK_NOFOLLOW)
                }) == 0 else {
                    return false
                }
                let entryPath = frame.path == "/" ? "/" + name : frame.path + "/" + name
                guard isDataless(URL(fileURLWithPath: entryPath)) == false else { return false }
                guard observed.st_mode & S_IFMT == S_IFDIR else { continue }
                guard frame.depth < maximumSafetyDepth else { return false }

                let childDescriptor = name.withCString {
                    openat(frame.descriptor, $0, O_RDONLY | O_DIRECTORY | O_NOFOLLOW | O_CLOEXEC)
                }
                guard childDescriptor >= 0 else { return false }
                var openedDirectory = stat()
                guard fstat(childDescriptor, &openedDirectory) == 0,
                      openedDirectory.st_mode & S_IFMT == S_IFDIR,
                      openedDirectory.st_dev == observed.st_dev,
                      openedDirectory.st_ino == observed.st_ino,
                      openedDirectory.st_dev == rootDevice else {
                    _ = close(childDescriptor)
                    return false
                }
                pending.append(SafetyDirectoryFrame(
                    descriptor: childDescriptor, path: entryPath, depth: frame.depth + 1))
            }
        }
        return true
    }

    private static func safetyDirectoryNames(
        _ descriptor: Int32, maximumEntries: Int
    ) -> [String]? {
        let duplicate = dup(descriptor)
        guard duplicate >= 0 else { return nil }
        guard let directory = fdopendir(duplicate) else {
            _ = close(duplicate)
            return nil
        }
        defer { _ = closedir(directory) }

        var names: [String] = []
        while true {
            errno = 0
            guard let entry = readdir(directory) else {
                return errno == 0 ? names : nil
            }
            let length = Int(entry.pointee.d_namlen)
            let bytes = withUnsafeBytes(of: &entry.pointee.d_name) {
                Array($0.prefix(length))
            }
            if bytes == [46] || bytes == [46, 46] { continue }
            guard let name = String(bytes: bytes, encoding: .utf8) else { return nil }
            guard names.count < maximumEntries else { return nil }
            names.append(name)
        }
    }

    private static func managerCacheCategory(named name: String) -> SweepCleanupSuggestion.Category? {
        switch name.lowercased() {
        case "npm": .npmCache
        case "pip": .pipCache
        case "homebrew": .homebrewCache
        case "gradle": .gradleCache
        case "cargo": .cargoCache
        case "go", "go-build", "gocache": .goCache
        case "cocoapods", "org.cocoapods.cocoapods": .cocoaPodsCache
        case "yarn": .yarnCache
        case "pnpm": .pnpmCache
        default: nil
        }
    }

    private static func isExcludedDockerPath(_ path: String) -> Bool {
        path.split(separator: "/").contains { $0.lowercased().contains("docker") }
    }

    private static func extractedArchiveBasename(_ name: String) -> String? {
        let lowercased = name.lowercased()
        for suffix in [".tar.gz", ".tgz", ".zip", ".7z"] where lowercased.hasSuffix(suffix) {
            let basename = String(name.dropLast(suffix.count))
            return basename.isEmpty ? nil : basename
        }
        return nil
    }

    private static func isInstaller(_ name: String) -> Bool {
        let lowercased = name.lowercased()
        return [".dmg", ".pkg", ".xip"].contains(where: lowercased.hasSuffix)
    }

    private static func normalizedFilename(_ name: String) -> String { name.lowercased() }

    private static func parentPath(of path: String) -> String? {
        guard let slash = path.lastIndex(of: "/") else { return nil }
        return slash == path.startIndex ? "/" : String(path[..<slash])
    }

    private static func normalizedPath(_ url: URL) -> String {
        normalizedPath(url.standardizedFileURL.path)
    }

    private static func normalizedPath(_ path: String) -> String {
        let dataRoot = "/System/Volumes/Data"
        guard path == dataRoot || path.hasPrefix(dataRoot + "/") else { return path }
        // The physical Data-volume root backs the user-visible root path.
        let logicalPath = String(path.dropFirst(dataRoot.count))
        return logicalPath.isEmpty ? "/" : logicalPath
    }

    private static func subpath(_ root: String, _ components: String...) -> String {
        let url = components.reduce(URL(fileURLWithPath: root, isDirectory: true)) {
            $0.appendingPathComponent($1, isDirectory: true)
        }
        return normalizedPath(url.standardizedFileURL.path)
    }
}
