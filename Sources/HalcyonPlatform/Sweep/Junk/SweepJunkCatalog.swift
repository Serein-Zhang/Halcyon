import Foundation

/// 垃圾清理的规则表：拂尘只在这些已知位置里找可清理的项目。
///
/// 这是安全边界的一部分，修改时同时更新 `SweepJunkCatalogTests`：
/// - 只收「位置固定、用途明确」的子项；不收应用包内部（例如语言文件），不收系统保护目录。
/// - 同一个 URL 被多条规则命中时，以本表中靠前的规则为准；所以具体规则必须排在通用规则前面。
/// - 不同规则产出的项目之间不能互相包含，否则一次清理里会出现重叠项目。根目录可以嵌套
///   （例如 `Application Support` 与其中的 `MobileSync/Backup`），但外层规则的匹配方式必须排除内层位置
///   （残留匹配只收 bundle id 形式的名字，且排除 `com.apple.`）。
/// - 需要完全磁盘访问的位置标 `requiresFullDiskAccess`：没有权限时根本不去打开它们，
///   避免触发系统的「数据访问被阻止」通知或文件夹访问提示。
package enum SweepJunkCatalog {
    private static let day: TimeInterval = 24 * 60 * 60
    private static let mebibyte: Int64 = 1_024 * 1_024

    /// 浏览器缓存目录（位于 `~/Library/Caches` 下）与对应应用。只清缓存，不碰历史、Cookie、登录数据：
    /// 那些数据都在 `~/Library/Application Support` 或 `~/Library/Safari`，不在任何规则的根目录里。
    private static let browserCacheNames: [String] = [
        "Google", "com.google.Chrome", "com.google.Chrome.beta", "com.google.Chrome.canary",
        "Firefox", "org.mozilla.firefox",
        "Microsoft Edge", "com.microsoft.edgemac",
        "BraveSoftware", "com.brave.Browser",
        "company.thebrowser.Browser", "Arc",
        "com.operasoftware.Opera", "com.vivaldi.Vivaldi",
    ]
    private static let browserBundleIdentifiers: [String] = [
        "com.google.Chrome", "com.google.Chrome.beta", "com.google.Chrome.canary",
        "org.mozilla.firefox", "com.microsoft.edgemac", "com.brave.Browser",
        "company.thebrowser.Browser", "com.operasoftware.Opera", "com.vivaldi.Vivaldi",
    ]

    /// 包管理器与开发工具在 `~/Library/Caches` 下的缓存目录。
    private static let developerCacheNames: [String] = [
        "org.swift.swiftpm", "CocoaPods", "Homebrew", "pip", "Yarn", "pnpm", "go-build",
    ]
    private static let xcodeBundleIdentifiers = ["com.apple.dt.Xcode"]
    private static let simulatorBundleIdentifiers = ["com.apple.iphonesimulator"]

    /// `~/Library/Caches` 下不当垃圾处理的条目：清掉会丢数据、打断进行中的下载或同步，
    /// 或者属于清晏自己。
    private static let protectedCacheNames: [String] = [
        "com.serein.halcyon*",
        "CloudKit", "com.apple.bird*", "com.apple.cloudd*", "com.apple.CloudDocs*",
        "com.apple.nsurlsessiond*", "com.apple.containermanagerd*", "com.apple.akd*",
        "com.apple.HomeKit*", "com.apple.homed*", "FamilyCircle", "com.apple.findmy*",
        "com.apple.icloud*", "com.apple.iCloudHelper*", "com.apple.ap.adprivacyd*",
        "com.apple.amsengagementd*", "com.apple.Passbook*", "com.apple.passd*",
        "com.apple.keychain*", "com.apple.security*", "com.apple.TCC*",
        "com.docker.docker", "Docker",
        // Safari 的缓存需要完全磁盘访问，只由 `browser.safari` 规则处理；通用缓存规则一律不收。
        "com.apple.Safari*",
    ]

    package static let rules: [SweepJunkRule] = [
        // MARK: 浏览器缓存（排在通用缓存之前）
        SweepJunkRule(
            id: "browser.safari", category: .browserCaches, group: .browserCaches,
            root: .home(["Library", "Caches"]),
            match: .named(["com.apple.Safari", "com.apple.SafariTechnologyPreview"]),
            risk: .safe, requiresFullDiskAccess: true,
            ownerBundleIdentifiers: ["com.apple.Safari", "com.apple.SafariTechnologyPreview"]),
        SweepJunkRule(
            id: "browser.caches", category: .browserCaches, group: .browserCaches,
            root: .home(["Library", "Caches"]), match: .named(browserCacheNames),
            risk: .safe, ownerBundleIdentifiers: browserBundleIdentifiers),

        // MARK: 开发者垃圾
        SweepJunkRule(
            id: "developer.xcodeCache", category: .developer, group: .xcodeCaches,
            root: .home(["Library", "Caches"]), match: .named(["com.apple.dt.Xcode"]),
            risk: .safe, ownerBundleIdentifiers: xcodeBundleIdentifiers),
        SweepJunkRule(
            id: "developer.packageCaches.library", category: .developer, group: .packageCaches,
            root: .home(["Library", "Caches"]), match: .named(developerCacheNames),
            risk: .review),
        SweepJunkRule(
            id: "developer.derivedData", category: .developer, group: .xcodeDerivedData,
            root: .home(["Library", "Developer", "Xcode", "DerivedData"]), match: .children,
            risk: .safe, ownerBundleIdentifiers: xcodeBundleIdentifiers),
        SweepJunkRule(
            id: "developer.archives", category: .developer, group: .xcodeArchives,
            root: .home(["Library", "Developer", "Xcode", "Archives"]), match: .children,
            risk: .confirm),
        SweepJunkRule(
            id: "developer.deviceSupport.iOS", category: .developer, group: .deviceSupport,
            root: .home(["Library", "Developer", "Xcode", "iOS DeviceSupport"]), match: .children,
            risk: .review, ownerBundleIdentifiers: xcodeBundleIdentifiers, minimumAge: 90 * day),
        SweepJunkRule(
            id: "developer.deviceSupport.watchOS", category: .developer, group: .deviceSupport,
            root: .home(["Library", "Developer", "Xcode", "watchOS DeviceSupport"]), match: .children,
            risk: .review, ownerBundleIdentifiers: xcodeBundleIdentifiers, minimumAge: 90 * day),
        SweepJunkRule(
            id: "developer.deviceSupport.tvOS", category: .developer, group: .deviceSupport,
            root: .home(["Library", "Developer", "Xcode", "tvOS DeviceSupport"]), match: .children,
            risk: .review, ownerBundleIdentifiers: xcodeBundleIdentifiers, minimumAge: 90 * day),
        SweepJunkRule(
            id: "developer.deviceSupport.visionOS", category: .developer, group: .deviceSupport,
            root: .home(["Library", "Developer", "Xcode", "visionOS DeviceSupport"]), match: .children,
            risk: .review, ownerBundleIdentifiers: xcodeBundleIdentifiers, minimumAge: 90 * day),
        SweepJunkRule(
            id: "developer.simulatorCaches", category: .developer, group: .simulatorCaches,
            root: .home(["Library", "Developer", "CoreSimulator", "Caches"]), match: .children,
            risk: .safe, ownerBundleIdentifiers: simulatorBundleIdentifiers + xcodeBundleIdentifiers),
        SweepJunkRule(
            id: "developer.unavailableSimulators", category: .developer, group: .unavailableSimulators,
            root: .home(["Library", "Developer", "CoreSimulator", "Devices"]),
            match: .unavailableSimulatorDevices, risk: .review,
            ownerBundleIdentifiers: simulatorBundleIdentifiers + xcodeBundleIdentifiers),
        SweepJunkRule(
            id: "developer.npm", category: .developer, group: .packageCaches,
            root: .home([".npm"]), match: .named(["_cacache"]), risk: .review),
        SweepJunkRule(
            id: "developer.pnpmStore", category: .developer, group: .packageCaches,
            root: .home(["Library", "pnpm"]), match: .named(["store"]), risk: .review),
        SweepJunkRule(
            id: "developer.yarnBerry", category: .developer, group: .packageCaches,
            root: .home([".yarn", "berry"]), match: .named(["cache"]), risk: .review),

        // MARK: 用户缓存（通用，排在浏览器与开发者规则之后）
        SweepJunkRule(
            id: "caches.system", category: .userCaches, group: .systemCaches,
            root: .home(["Library", "Caches"]), match: .prefixed(["com.apple."]),
            excluding: protectedCacheNames, risk: .review),
        SweepJunkRule(
            id: "caches.applications", category: .userCaches, group: .applicationCaches,
            root: .home(["Library", "Caches"]), match: .children,
            excluding: protectedCacheNames, risk: .safe),

        // MARK: 日志与诊断报告
        SweepJunkRule(
            id: "logs.diagnosticReports", category: .logs, group: .diagnosticReports,
            root: .home(["Library", "Logs"]), match: .named(["DiagnosticReports"]), risk: .safe),
        SweepJunkRule(
            id: "logs.user", category: .logs, group: .userLogs,
            root: .home(["Library", "Logs"]), match: .children,
            excluding: ["com.serein.halcyon*", "Halcyon*"], risk: .safe),

        // MARK: 邮件下载的附件
        SweepJunkRule(
            id: "mail.downloads", category: .mailDownloads, group: .mailDownloads,
            root: .home(["Library", "Containers", "com.apple.mail", "Data", "Library", "Mail Downloads"]),
            match: .children, risk: .review, requiresFullDiskAccess: true,
            ownerBundleIdentifiers: ["com.apple.mail"]),

        // MARK: 废纸篓（只列出，在访达里清倒）
        SweepJunkRule(
            id: "trash", category: .trash, group: .trash, root: .home([".Trash"]),
            match: .wholeRoot, risk: .confirm, disposition: .revealOnly,
            requiresFullDiskAccess: true),

        // MARK: 已删除应用的残留（只提示，需要用户逐项确认）
        SweepJunkRule(
            id: "leftovers.applicationSupport", category: .appLeftovers, group: .appLeftovers,
            root: .home(["Library", "Application Support"]), match: .leftoverBundleIdentifiers,
            risk: .confirm),
        SweepJunkRule(
            id: "leftovers.preferences", category: .appLeftovers, group: .appLeftovers,
            root: .home(["Library", "Preferences"]), match: .leftoverBundleIdentifiers,
            risk: .confirm),
        SweepJunkRule(
            id: "leftovers.savedState", category: .appLeftovers, group: .appLeftovers,
            root: .home(["Library", "Saved Application State"]), match: .leftoverBundleIdentifiers,
            risk: .confirm),
        SweepJunkRule(
            id: "leftovers.httpStorages", category: .appLeftovers, group: .appLeftovers,
            root: .home(["Library", "HTTPStorages"]), match: .leftoverBundleIdentifiers,
            risk: .confirm),
        SweepJunkRule(
            id: "leftovers.webKit", category: .appLeftovers, group: .appLeftovers,
            root: .home(["Library", "WebKit"]), match: .leftoverBundleIdentifiers,
            risk: .confirm),
        SweepJunkRule(
            id: "leftovers.containers", category: .appLeftovers, group: .appLeftovers,
            root: .home(["Library", "Containers"]), match: .leftoverBundleIdentifiers,
            risk: .confirm, requiresFullDiskAccess: true),

        // MARK: 旧的 iOS 备份与设备软件更新（需要确认）
        SweepJunkRule(
            id: "iosBackups", category: .iosBackups, group: .iosBackups,
            root: .home(["Library", "Application Support", "MobileSync", "Backup"]),
            match: .children, risk: .confirm, requiresFullDiskAccess: true),
        SweepJunkRule(
            id: "softwareUpdates.iPhone", category: .softwareUpdates, group: .iosSoftwareUpdates,
            root: .home(["Library", "iTunes", "iPhone Software Updates"]),
            match: .pathExtensions(["ipsw"]), risk: .review),
        SweepJunkRule(
            id: "softwareUpdates.iPad", category: .softwareUpdates, group: .iosSoftwareUpdates,
            root: .home(["Library", "iTunes", "iPad Software Updates"]),
            match: .pathExtensions(["ipsw"]), risk: .review),

        // MARK: 下载文件夹里的旧安装包
        SweepJunkRule(
            id: "downloads.oldInstallers", category: .oldInstallers, group: .oldInstallers,
            root: .home(["Downloads"]), match: .pathExtensions(["dmg", "pkg", "mpkg", "xip"]),
            risk: .review, requiresFullDiskAccess: true, minimumAge: 30 * day),

        // MARK: 大而旧的文件（只列出，从不默认勾选）
        SweepJunkRule(
            id: "largeOld.downloads", category: .largeOldFiles, group: .largeOldFiles,
            root: .home(["Downloads"]), match: .largeOldFiles, risk: .confirm,
            requiresFullDiskAccess: true, minimumAge: 180 * day, minimumAllocatedBytes: 500 * mebibyte),
        SweepJunkRule(
            id: "largeOld.desktop", category: .largeOldFiles, group: .largeOldFiles,
            root: .home(["Desktop"]), match: .largeOldFiles, risk: .confirm,
            requiresFullDiskAccess: true, minimumAge: 180 * day, minimumAllocatedBytes: 500 * mebibyte),
        SweepJunkRule(
            id: "largeOld.documents", category: .largeOldFiles, group: .largeOldFiles,
            root: .home(["Documents"]), match: .largeOldFiles, risk: .confirm,
            requiresFullDiskAccess: true, minimumAge: 180 * day, minimumAllocatedBytes: 500 * mebibyte),
        SweepJunkRule(
            id: "largeOld.movies", category: .largeOldFiles, group: .largeOldFiles,
            root: .home(["Movies"]), match: .largeOldFiles, risk: .confirm,
            requiresFullDiskAccess: true, minimumAge: 180 * day, minimumAllocatedBytes: 500 * mebibyte),
    ]
}
