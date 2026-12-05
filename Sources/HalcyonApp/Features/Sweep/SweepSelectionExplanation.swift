import Foundation
import HalcyonCore

/// Why an item cannot be selected, said where the item is: in its tooltip, beside its row, and
/// when Space is pressed on it. Protection reasons restate the scanner's read-only path rules in
/// words; the scanner alone decides what is protected.
struct SweepSelectionExplanation: Equatable {
    enum Kind: Equatable {
        case runningApplication
        case systemLocation
        case personalData
        case containerFolder
        case application
        case specialFolder
        case protectedLocation
        case incomplete
        case scannerAggregate
        case foldedRest
        case removed
        case limitReached
        case coveredByAncestor
        case scanPreview
    }

    let kind: Kind

    /// Nil when the item can be selected or already is.
    static func reason(
        for node: SweepNode, state: SweepViewModel.NodeSelectionState
    ) -> SweepSelectionExplanation? {
        switch state {
        case .selectable, .selected: nil
        case .coveredByAncestor: Self(kind: .coveredByAncestor)
        case .removed: Self(kind: .removed)
        case .limitReached: Self(kind: .limitReached)
        case .unavailable(.aggregate):
            Self(kind: node.children.isEmpty ? .scannerAggregate : .foldedRest)
        case .unavailable(.incomplete): Self(kind: .incomplete)
        case .unavailable(.preview): Self(kind: .scanPreview)
        case .unavailable(.protected): Self(kind: protectionKind(for: node))
        }
    }

    /// Whether the item is read-only for good, as opposed to unavailable for now.
    var isProtection: Bool {
        switch kind {
        case .runningApplication, .systemLocation, .personalData, .containerFolder, .application,
            .specialFolder,
            .protectedLocation:
            true
        case .incomplete, .scannerAggregate, .foldedRest, .removed, .limitReached,
            .coveredByAncestor, .scanPreview:
            false
        }
    }

    var title: String {
        switch kind {
        case .runningApplication: String(localized: "正在使用 · 只读")
        case .systemLocation: String(localized: "系统目录 · 只读")
        case .personalData: String(localized: "个人数据 · 只读")
        case .containerFolder: String(localized: "上级目录 · 只读")
        case .application: String(localized: "应用程序 · 只读")
        case .specialFolder: String(localized: "系统维护目录 · 只读")
        case .protectedLocation: String(localized: "受保护 · 只读")
        case .incomplete: String(localized: "内容不完整")
        case .scannerAggregate: String(localized: "扫描器汇总 · 不可选")
        case .foldedRest: String(localized: "地图聚合 · 不可选")
        case .removed: String(localized: "已移除")
        case .limitReached: String(localized: "已达选择上限")
        case .coveredByAncestor: String(localized: "已包含在上级选择中")
        case .scanPreview: String(localized: "扫描完成后才能选择和清理")
        }
    }

    var detail: String {
        switch kind {
        case .runningApplication:
            String(localized: "对应的应用正在运行，清理可能让它出错；退出该应用后重新扫描即可清理。")
        case .systemLocation:
            String(localized: "macOS 运行需要这里的文件，拂尘只展示占用，不清理。")
        case .personalData:
            String(localized: "邮件、信息、钥匙串和 iCloud 等数据由对应应用管理，请在应用内整理。")
        case .containerFolder:
            String(localized: "这一层装着许多其他项目，不能整体移除；请进入后选择具体项目。")
        case .application:
            String(localized: "拂尘不删除受保护的应用程序；需要卸载时请在访达中进行。")
        case .specialFolder:
            String(localized: "废纸篓、Spotlight 索引等由系统维护，拂尘不清理。")
        case .protectedLocation:
            String(localized: "扫描器把这个位置判定为受保护，只展示，不清理。")
        case .incomplete:
            String(localized: "有部分内容读不到，大小只是下限；为避免误删，不能整体清理。")
        case .scannerAggregate:
            String(localized: "扫描器为限制结果树大小，把尚未展开的项目折叠为汇总项；它没有可供逐项选择的路径。")
        case .foldedRest:
            String(localized: "为保持地图易读，当前层的较小项目被临时合并为纯展示项；可在列表展开后逐项选择。")
        case .removed:
            String(localized: "已在本次清理中移除；扫描结果不会自动刷新。")
        case .limitReached:
            String(localized: "一次最多清理 1024 项；可先清理已选项目，或改选它们的上级文件夹。")
        case .coveredByAncestor:
            String(localized: "它所在的文件夹已整体加入清理。")
        case .scanPreview:
            String(localized: "这是扫描途中显示的结果，只供查看；扫描完成后才能选择和清理。")
        }
    }

    var symbol: String {
        switch kind {
        case .runningApplication, .systemLocation, .personalData, .containerFolder, .application,
            .specialFolder,
            .protectedLocation:
            "lock.fill"
        case .incomplete: "circle.dashed"
        case .scannerAggregate, .foldedRest: "square.grid.2x2"
        case .removed: "checkmark.circle"
        case .limitReached: "exclamationmark.circle"
        case .coveredByAncestor: "checkmark.circle.fill"
        case .scanPreview: "hourglass"
        }
    }

    private static let systemTrees: Set<String> = [
        "system", "library", "bin", "sbin", "etc", "dev", "cores", "var", "usr", "volumesbackup",
        "private",
    ]
    private static let specialNames: Set<String> = [
        ".trash", ".trashes", ".spotlight-v100", ".fseventsd", ".documentrevisions-v100",
        ".appledouble", ".appledesktop", ".temporaryitems",
    ]
    private static let personalLibraryTrees: Set<String> = [
        "keychains", "mail", "messages", "safari", "accounts", "calendars", "cloudstorage",
        "mobile documents",
    ]

    /// Mirrors the scanner's path rules to name the kind of protection; anything else it marked
    /// read-only (file flags, other reasons) keeps the general wording. The scanner marks every
    /// ancestor of a running app as running too, so a location the path rules already name (system,
    /// container, personal data) keeps that name; "running" only replaces the general wording.
    static func protectionKind(for node: SweepNode) -> Kind {
        let kind = pathProtectionKind(for: node)
        return kind == .protectedLocation && node.protectionReason == .runningApplication
            ? .runningApplication : kind
    }

    private static func pathProtectionKind(for node: SweepNode) -> Kind {
        guard let url = node.url else { return .protectedLocation }
        var parts = url.standardizedFileURL.path.split(separator: "/").map { $0.lowercased() }
        if parts.starts(with: ["system", "volumes", "data"]) { parts.removeFirst(3) }
        if parts.first == "volumes", parts.count > 2 { parts.removeFirst(2) }
        if parts.contains(where: { specialNames.contains($0) || $0.hasPrefix(".sweep-cleanup") }) {
            return .specialFolder
        }
        if node.kind == .package, parts.last?.hasSuffix(".app") == true { return .application }
        guard let first = parts.first else { return .containerFolder }
        if systemTrees.contains(first) { return .systemLocation }
        if first == "volumes" { return .containerFolder }
        if ["users", "applications", "opt"].contains(first), parts.count == 1 {
            return .containerFolder
        }
        if first == "users" {
            if parts.count == 2 { return .containerFolder }
            if parts.count >= 3, parts[2] == "library" {
                if parts.count == 3 { return .containerFolder }
                if personalLibraryTrees.contains(parts[3]) { return .personalData }
            }
        }
        return .protectedLocation
    }
}
