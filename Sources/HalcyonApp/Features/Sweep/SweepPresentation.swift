import Foundation
import HalcyonCore
import HalcyonUI
import SwiftUI

struct SweepSizeLabel: Equatable {
    let text: String
    let accessibilityText: String
    let isUnknown: Bool
    let isLowerBound: Bool
}

enum SweepFormat {
    static func bytes(_ value: Int64) -> String {
        let formatter = ByteCountFormatter()
        formatter.countStyle = .file
        // 「0 字节」 rather than 「Zero KB」: a reading, not a word.
        formatter.allowsNonnumericFormatting = false
        return formatter.string(fromByteCount: max(0, value))
    }
    /// Paths as Finder shows them: normalize the startup volume's data firmlink and abbreviate
    /// the current user's home directory.
    static func displayPath(_ url: URL) -> String {
        let data = "/System/Volumes/Data"
        let rawPath = url.standardizedFileURL.path
        let path = rawPath.hasPrefix(data + "/") ? String(rawPath.dropFirst(data.count)) : rawPath
        let rawHome = FileManager.default.homeDirectoryForCurrentUser.standardizedFileURL.path
        let home = rawHome.hasPrefix(data + "/") ? String(rawHome.dropFirst(data.count)) : rawHome
        guard path == home || path.hasPrefix(home + "/") else { return path }
        return "~" + String(path.dropFirst(home.count))
    }
    static func size(_ usage: SweepUsage?, isComplete: Bool) -> SweepSizeLabel {
        guard let usage else {
            return SweepSizeLabel(
                text: "—", accessibilityText: String(localized: "未知大小"), isUnknown: true,
                isLowerBound: false)
        }
        let value = bytes(usage.allocated)
        return isComplete
            ? SweepSizeLabel(
                text: value, accessibilityText: value, isUnknown: false, isLowerBound: false)
            : SweepSizeLabel(
                text: "≥ \(value)", accessibilityText: String(localized: "至少 \(value)"),
                isUnknown: false, isLowerBound: true)
    }
    /// Share of a whole, with one decimal under 10 % so small items do not all read as 0 %.
    static func share(_ value: Int64?, of total: Int64?) -> String? {
        guard let value, let total, total > 0, value > 0 else { return nil }
        let fraction = Double(value) / Double(total)
        guard fraction >= 0.001 else { return "<0.1%" }
        return fraction.formatted(.percent.precision(.fractionLength(fraction < 0.1 ? 1 : 0)))
    }
    static func count(_ value: Int) -> String {
        let formatter = NumberFormatter()
        formatter.numberStyle = .decimal
        formatter.locale = Locale.current
        return formatter.string(from: NSNumber(value: value)) ?? String(value)
    }

    /// Plural rules follow the displayed language, while numbers retain the user's regional format.
    static func pluralLocale(
        for bundle: Bundle = .main, formattingLocale: Locale = .current
    ) -> Locale {
        let localization =
            bundle.bundleURL.pathExtension == "lproj"
            ? bundle.bundleURL.deletingPathExtension().lastPathComponent
            : bundle.preferredLocalizations.first ?? formattingLocale.identifier
        let language = Locale.Language.Components(identifier: localization)
        var components = Locale.Components(locale: formattingLocale)
        components.languageComponents.languageCode = language.languageCode
        components.languageComponents.script = language.script
        components.numberingSystem = formattingLocale.numberingSystem
        return Locale(components: components)
    }
}

extension SweepCategory {
    var title: String {
        switch self {
        case .cache: String(localized: "缓存文件")
        case .log: String(localized: "日志")
        case .application: String(localized: "应用程序")
        case .applicationData: String(localized: "应用数据")
        case .developerArtifact: String(localized: "开发产物")
        case .download: String(localized: "下载项")
        case .largeFile: String(localized: "大文件")
        case .other: String(localized: "其他")
        }
    }
    var symbol: String {
        switch self {
        case .cache: "archivebox"
        case .log: "doc.text"
        case .application: "macwindow"
        case .applicationData: "tray.full"
        case .developerArtifact: "hammer"
        case .download: "arrow.down.circle"
        case .largeFile: "doc.zipper"
        case .other: "folder"
        }
    }
    var color: Color {
        switch self {
        case .cache: DesignTokens.Colors.networkDownload
        case .log: DesignTokens.Colors.fan1
        case .application: DesignTokens.Colors.gpu
        case .applicationData: DesignTokens.Colors.memory
        case .developerArtifact: DesignTokens.Colors.networkUpload
        case .download: DesignTokens.Colors.power
        case .largeFile: DesignTokens.Colors.cpu
        case .other: DesignTokens.Colors.disk
        }
    }
}

extension SweepSafety {
    var title: String {
        switch self {
        case .safe: String(localized: "可清理")
        case .resetsApplicationState: String(localized: "会重置应用状态")
        case .protectedReadOnly: String(localized: "受保护 · 只读")
        }
    }
    var symbol: String {
        switch self {
        case .safe: "checkmark.circle"
        case .resetsApplicationState: "exclamationmark.circle"
        case .protectedReadOnly: "lock.fill"
        }
    }
    var tint: Color {
        switch self {
        case .safe: DesignTokens.Colors.textSecondary
        case .resetsApplicationState: DesignTokens.Colors.statusAttention
        case .protectedReadOnly: DesignTokens.Colors.textTertiary
        }
    }
}

extension SweepNode {
    var displayName: String {
        if case .aggregate = id {
            guard let directItemCount, directItemCount > 0 else {
                return String(localized: "其余项目")
            }
            return String(localized: "其余 \(directItemCount) 项", locale: SweepFormat.pluralLocale())
        }
        return name.isEmpty ? String(localized: "未命名项目") : name
    }
    /// Secondary to the 「其余 N 项」 title: everything inside, counted recursively.
    var aggregateContentsDescription: String? {
        guard case .aggregate = id,
              let directItemCount,
              itemCount > directItemCount else { return nil }
        return String(localized: "内含 \(SweepFormat.count(itemCount)) 项")
    }
    /// The parent directory is the shortest useful clue when a group contains duplicate names.
    var locationHint: String? {
        guard case .item = id, let url else { return nil }
        return SweepFormat.displayPath(url.deletingLastPathComponent())
    }
    /// Names the ownership scope for locations that commonly collide in grouped views.
    var locationScopeLabel: String? {
        guard let url else { return nil }
        let path = SweepFormat.displayPath(url)
        if path == "~" || path.hasPrefix("~/") { return String(localized: "用户级") }
        if path.hasPrefix("/Users/"), path.split(separator: "/").count > 2 {
            return String(localized: "用户级")
        }
        if path == "/Library" || path.hasPrefix("/Library/") {
            return String(localized: "所有用户")
        }
        if path == "/System" || path.hasPrefix("/System/") { return String(localized: "系统") }
        return nil
    }
    var kindSymbol: String {
        switch kind {
        case .folder: "folder.fill"
        case .file: "doc.fill"
        case .symbolicLink: "arrow.up.right.square"
        case .package: "shippingbox.fill"
        case .aggregate: "square.grid.2x2"
        case .unavailable: "questionmark.folder"
        }
    }
    /// A folder whose rows were not materialised by the scan still holds items (its count covers
    /// itself and every descendant), so it opens too: the view model expands it on demand.
    var isDrillable: Bool { url != nil && kind == .folder && (!children.isEmpty || itemCount > 1) }
    /// Folder names read best from the start; file and bundle names keep their extension.
    var nameTruncation: Text.TruncationMode {
        switch kind {
        case .file, .package, .symbolicLink: .middle
        case .folder, .aggregate, .unavailable: .tail
        }
    }
    var allocated: Int64? { usage?.allocated }

    /// Aggregates carry the protected flag only because they have no path; say what they are.
    var safetyStyle: SweepSafetyStyle {
        if case .aggregate = kind {
            return SweepSafetyStyle(
                title: String(localized: "汇总项 · 不可选"), symbol: "square.grid.2x2",
                tint: DesignTokens.Colors.textTertiary)
        }
        return SweepSafetyStyle(title: safety.title, symbol: safety.symbol, tint: safety.tint)
    }
}

struct SweepSafetyStyle {
    let title: String
    let symbol: String
    let tint: Color
}

extension SweepScanCoverage {
    var summary: String {
        String(
            localized:
                "权限拒绝 \(permissionDenied) 处 · 其他不可读 \(otherUnreadable) 处 · 跳过挂载点 \(skippedMounts) 处",
            locale: SweepFormat.pluralLocale())
    }
}
