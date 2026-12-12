import Foundation
import HalcyonCore
import HalcyonPlatform
import HalcyonUI
import SwiftUI

extension SweepJunkCategory {
    var title: String {
        switch self {
        case .userCaches: String(localized: "用户缓存")
        case .logs: String(localized: "日志与诊断报告")
        case .developer: String(localized: "开发者垃圾")
        case .browserCaches: String(localized: "浏览器缓存")
        case .mailDownloads: String(localized: "邮件附件")
        case .trash: String(localized: "废纸篓")
        case .appLeftovers: String(localized: "已删除应用的残留")
        case .iosBackups: String(localized: "iOS 备份")
        case .softwareUpdates: String(localized: "设备软件更新")
        case .oldInstallers: String(localized: "旧安装包")
        case .largeOldFiles: String(localized: "大而旧的文件")
        }
    }

    var symbolName: String {
        switch self {
        case .userCaches: "archivebox"
        case .logs: "doc.text"
        case .developer: "hammer"
        case .browserCaches: "globe"
        case .mailDownloads: "paperclip"
        case .trash: "trash"
        case .appLeftovers: "app.dashed"
        case .iosBackups: "iphone"
        case .softwareUpdates: "arrow.down.circle"
        case .oldInstallers: "shippingbox"
        case .largeOldFiles: "doc.badge.clock"
        }
    }
}

extension SweepJunkGroup {
    var title: String {
        switch self {
        case .applicationCaches: String(localized: "应用缓存")
        case .systemCaches: String(localized: "系统组件缓存")
        case .userLogs: String(localized: "应用日志")
        case .diagnosticReports: String(localized: "诊断报告")
        case .xcodeDerivedData: String(localized: "Xcode 派生数据")
        case .xcodeCaches: String(localized: "Xcode 缓存")
        case .simulatorCaches: String(localized: "模拟器缓存")
        case .unavailableSimulators: String(localized: "不再可用的模拟器")
        case .deviceSupport: String(localized: "旧的设备支持文件")
        case .xcodeArchives: String(localized: "Xcode 归档")
        case .packageCaches: String(localized: "包管理器缓存")
        case .browserCaches: String(localized: "浏览器缓存")
        case .mailDownloads: String(localized: "邮件附件下载")
        case .trash: String(localized: "废纸篓")
        case .appLeftovers: String(localized: "已删除应用的残留")
        case .iosBackups: String(localized: "iOS 设备备份")
        case .iosSoftwareUpdates: String(localized: "设备软件更新")
        case .oldInstallers: String(localized: "旧安装包")
        case .largeOldFiles: String(localized: "大而旧的文件")
        }
    }

    var locationText: String {
        switch self {
        case .applicationCaches: String(localized: "~/Library/Caches")
        case .systemCaches: String(localized: "~/Library/Caches/com.apple.*")
        case .userLogs: String(localized: "~/Library/Logs")
        case .diagnosticReports: String(localized: "~/Library/Logs/DiagnosticReports")
        case .xcodeDerivedData: String(localized: "~/Library/Developer/Xcode/DerivedData")
        case .xcodeCaches: String(localized: "~/Library/Caches/com.apple.dt.Xcode")
        case .simulatorCaches: String(localized: "~/Library/Developer/CoreSimulator/Caches")
        case .unavailableSimulators: String(localized: "~/Library/Developer/CoreSimulator/Devices")
        case .deviceSupport: String(localized: "~/Library/Developer/Xcode/*DeviceSupport")
        case .xcodeArchives: String(localized: "~/Library/Developer/Xcode/Archives")
        case .packageCaches: String(localized: "~/Library/Caches、~/.npm、~/Library/pnpm、~/.yarn/berry")
        case .browserCaches: String(localized: "~/Library/Caches 下的浏览器目录")
        case .mailDownloads: String(localized: "~/Library/Containers/com.apple.mail/…/Mail Downloads")
        case .trash: String(localized: "~/.Trash")
        case .appLeftovers:
            String(localized: "~/Library/Application Support、~/Library/Preferences、~/Library/Saved Application State、~/Library/HTTPStorages、~/Library/WebKit、~/Library/Containers")
        case .iosBackups: String(localized: "~/Library/Application Support/MobileSync/Backup")
        case .iosSoftwareUpdates: String(localized: "~/Library/iTunes/i*Software Updates")
        case .oldInstallers: String(localized: "~/Downloads")
        case .largeOldFiles: String(localized: "~/Downloads、~/Desktop、~/Documents、~/Movies")
        }
    }

    var explanation: String {
        switch self {
        case .applicationCaches:
            String(localized: "应用为加快加载保存的临时数据，下次使用时自动重建，首次打开可能稍慢")
        case .systemCaches:
            String(localized: "macOS 自带应用与服务的缓存，会自动重建，部分内容可能需要重新同步或下载")
        case .userLogs:
            String(localized: "运行记录只用于排查问题；旧日志不会恢复，新日志照常生成")
        case .diagnosticReports:
            String(localized: "崩溃与卡顿报告；删除后无法再提交给开发者")
        case .xcodeDerivedData:
            String(localized: "构建中间产物与索引，下次构建自动重建（首次较慢）")
        case .xcodeCaches:
            String(localized: "Xcode 的下载与文档缓存，自动重建")
        case .simulatorCaches:
            String(localized: "模拟器启动时生成的共享缓存，自动重建")
        case .unavailableSimulators:
            String(localized: "所需系统运行时已删除，无法再启动；设备里的应用数据会一起移走")
        case .deviceSupport:
            String(localized: "超过 90 天未用的调试符号；再连接该系统版本的设备时 Xcode 会重新准备")
        case .xcodeArchives:
            String(localized: "已发布版本的归档与符号；删除后无法再对应该版本的崩溃报告或重新导出")
        case .packageCaches:
            String(localized: "下次安装时会重新下载")
        case .browserCaches:
            String(localized: "只清缓存，不碰历史记录、Cookie、密码与登录状态；浏览时自动重建；浏览器运行时跳过")
        case .mailDownloads:
            String(localized: "邮件 App 打开附件时保存的副本，附件仍在邮件里，可重新下载")
        case .trash:
            String(localized: "拂尘不直接清倒废纸篓，只显示大小，提供「打开废纸篓」")
        case .appLeftovers:
            String(localized: "以应用标识命名、但找不到对应应用的设置与支持文件；如果应用只是装在别处，删除会丢失它的设置")
        case .iosBackups:
            String(localized: "在访达中为 iPhone、iPad 做的本地备份；删除后无法再从这份备份恢复")
        case .iosSoftwareUpdates:
            String(localized: "更新设备时下载的系统固件（.ipsw），需要时会重新下载")
        case .oldInstallers:
            String(localized: "超过 30 天的 .dmg、.pkg、.xip，应用装好后通常不再需要")
        case .largeOldFiles:
            String(localized: "大于 500 MB 且超过 180 天未修改；可能是重要资料，不会默认勾选，请逐项确认")
        }
    }
}

extension SweepJunkRisk {
    var label: String {
        switch self {
        case .safe: String(localized: "可放心清理")
        case .review: String(localized: "建议看一下")
        case .confirm: String(localized: "请逐项确认")
        }
    }

    var tint: Color {
        switch self {
        case .safe: DesignTokens.Colors.statusNormal
        case .review: DesignTokens.Colors.statusAttention
        case .confirm: DesignTokens.Colors.statusCritical
        }
    }
}

extension SweepJunkItem {
    var displayName: String {
        switch group {
        case .xcodeDerivedData:
            return Self.derivedDataDisplayName(name)
        case .xcodeArchives, .deviceSupport, .simulatorCaches:
            return name
        case .unavailableSimulators:
            return detail ?? name
        default:
            return owner?.name ?? name
        }
    }

    private static func derivedDataDisplayName(_ name: String) -> String {
        guard let separator = name.lastIndex(of: "-"), separator != name.startIndex else {
            return name
        }
        let suffix = name[name.index(after: separator)...]
        guard suffix.utf8.count >= 20,
            suffix.utf8.allSatisfy({
                ($0 >= 48 && $0 <= 57) || ($0 >= 65 && $0 <= 90) || ($0 >= 97 && $0 <= 122)
            })
        else {
            return name
        }
        return String(name[..<separator])
    }

    var availabilityMessage: String? {
        switch availability {
        case .ready: nil
        case .applicationRunning(let name):
            String(localized: "\(name) 正在运行，退出后重新扫描即可清理")
        case .protected: String(localized: "受保护，不能清理")
        case .incomplete: String(localized: "大小没能完整读取，暂不能清理")
        }
    }
}

extension SweepJunkLocationReport {
    var message: String? {
        switch state {
        case .scanned(let unreadable) where unreadable > 0:
            String(localized: "有 \(unreadable) 项没能读取")
        case .scanned, .absent:
            nil
        case .needsFullDiskAccess:
            String(localized: "需要完全磁盘访问，未检查")
        case .symbolicLink:
            String(localized: "是符号链接，未跟随")
        case .failed(let reason):
            String(localized: "没能扫描：\(reason)")
        }
    }
}

enum SweepJunkFormat {
    static func bytes(_ value: Int64?, lowerBound: Bool = false) -> String {
        guard let value else { return "—" }
        let formatted = SweepFormat.bytes(value)
        return lowerBound ? String(localized: "至少 \(formatted)") : formatted
    }

    static func duration(_ value: Duration) -> String {
        let components = value.components
        let totalSeconds = Double(components.seconds) + Double(components.attoseconds) / 1_000_000_000_000_000_000

        if totalSeconds < 60 {
            let seconds = (totalSeconds * 10).rounded() / 10
            let formatted = seconds.formatted(.number.precision(.fractionLength(1)))
            return String(localized: "\(formatted) 秒")
        }

        let roundedSeconds = Int64(totalSeconds.rounded())
        let minutes = roundedSeconds / 60
        let seconds = roundedSeconds % 60
        return String(localized: "\(minutes) 分 \(seconds) 秒")
    }

    static func relativeDate(_ date: Date?, locale: Locale) -> String? {
        date?.formatted(.relative(presentation: .named).locale(locale))
    }

    static func itemMetadata(for item: SweepJunkItem, locale: Locale) -> String {
        var parts = [SweepFormat.displayPath(item.url)]
        if let detail = item.detail, !detail.isEmpty {
            parts.append(detail)
        }
        if let modified = relativeDate(item.modified, locale: locale) {
            parts.append(modified)
        }
        return parts.joined(separator: " · ")
    }
}
extension SweepJunkQuery.Scope {
    var title: String {
        switch self {
        case .all: String(localized: "全部")
        case .selected: String(localized: "已勾选")
        case .needsReview: String(localized: "需复核")
        case .skipped: String(localized: "不可清理")
        }
    }
}

extension SweepJunkQuery.Arrangement {
    var title: String {
        switch self {
        case .grouped: String(localized: "按分组")
        case .largest: String(localized: "最大优先")
        case .name: String(localized: "按名称")
        case .oldest: String(localized: "最久未改")
        }
    }
}

extension SweepJunkRisk {
    var shortLabel: String {
        switch self {
        case .safe: String(localized: "可放心")
        case .review: String(localized: "需复核")
        case .confirm: String(localized: "需确认")
        }
    }
}

extension SweepJunkSkipSummary {
    var message: String? {
        var parts: [String] = []

        if runningCount > 0 {
            let applications = runningApplications.prefix(3)
                .joined(separator: String(localized: "、"))
            let applicationNames = runningApplications.count > 3
                ? String(localized: "\(applications) 等")
                : applications
            parts.append(String(localized: "\(runningCount) 项所属应用正在运行（\(applicationNames)）"))
        }
        if protectedCount > 0 {
            parts.append(String(localized: "\(protectedCount) 项受保护，只读"))
        }
        if incompleteCount > 0 {
            parts.append(String(localized: "\(incompleteCount) 项大小没读全，暂不能清理"))
        }
        if revealOnlyCount > 0 {
            parts.append(String(localized: "\(revealOnlyCount) 项只能在访达中查看"))
        }

        guard !parts.isEmpty else { return nil }
        return parts.joined(separator: String(localized: " · "))
    }
}

extension SweepJunkFormat {
    static func totals(_ totals: SweepJunkPlan.Totals) -> String {
        if totals.count == 0 { return bytes(0) }
        if totals.allocated == 0 && totals.isLowerBound { return "—" }
        return bytes(totals.allocated, lowerBound: totals.isLowerBound)
    }
}
