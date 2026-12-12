import Foundation
import Testing

@testable import HalcyonApp
@testable import HalcyonCore
@testable import HalcyonPlatform

@Suite struct SweepMapTooltipTests {
    private let parent = URL(fileURLWithPath: "/tooltip-fixture", isDirectory: true)

    private func file(
        _ name: String,
        usage: Int64? = 10,
        safety: SweepSafety = .safe
    ) -> SweepNode {
        let url = parent.appendingPathComponent(name)
        return SweepNode(
            id: .item(url), name: name, kind: .file,
            usage: usage.map { SweepUsage(allocated: $0, logical: $0) }, safety: safety)
    }

    @Test func statusRowsDescribeEverySelectionState() {
        let safe = file("safe")
        let protected = file("protected", safety: .protectedReadOnly)
        let incomplete = SweepNode(
            id: .item(parent.appendingPathComponent("incomplete")), name: "incomplete",
            kind: .folder, usage: SweepUsage(allocated: 10, logical: 10), isComplete: false,
            safety: .safe)
        let scannerAggregate = SweepNode(
            id: .aggregate(parent: parent), name: "", kind: .aggregate, usage: nil)
        let foldedRest = SweepNode(
            id: .aggregate(parent: parent), name: "", kind: .aggregate,
            usage: SweepUsage(allocated: 10, logical: 10), children: [safe])
        let cases: [(
            node: SweepNode,
            state: SweepViewModel.NodeSelectionState,
            expected: [SweepMapTooltipStatusLine]
        )] = [
            (safe, .selectable, [.init(key: String(localized: "可清理"), symbol: "checkmark.circle")]),
            (safe, .selected, [
                .init(key: String(localized: "可清理"), symbol: "checkmark.circle"),
                .init(key: String(localized: "已选"), symbol: "checkmark.circle.fill"),
            ]),
            (safe, .coveredByAncestor, [
                .init(key: String(localized: "已包含在上级选择中"), symbol: "checkmark.circle.fill")
            ]),
            (safe, .removed, [.init(key: String(localized: "已移除"), symbol: "checkmark.circle")]),
            (safe, .limitReached, [
                .init(key: String(localized: "已达选择上限"), symbol: "exclamationmark.circle")
            ]),
            (protected, .unavailable(.protected), [
                .init(key: String(localized: "受保护 · 只读"), symbol: "lock.fill")
            ]),
            (incomplete, .unavailable(.incomplete), [
                .init(key: String(localized: "内容不完整"), symbol: "circle.dashed")
            ]),
            (scannerAggregate, .unavailable(.aggregate), [
                .init(key: String(localized: "扫描器汇总 · 不可选"), symbol: "square.grid.2x2")
            ]),
            (foldedRest, .unavailable(.aggregate), [
                .init(key: String(localized: "地图聚合 · 不可选"), symbol: "square.grid.2x2")
            ]),
            (safe, .unavailable(.preview), [
                .init(key: String(localized: "只读预览"), symbol: "hourglass")
            ]),
        ]

        for (node, state, expected) in cases {
            #expect(SweepMapTooltipStatus.rows(for: node, state: state, isPreview: false) == expected)
        }
    }

    @Test func explanationStatusesKeepTheirLocalizedMeaningAndSymbol() {
        let node = file("safe")
        let cases: [(SweepSelectionExplanation.Kind, String, String)] = [
            (.runningApplication, String(localized: "正在使用 · 只读"), "lock.fill"),
            (.systemLocation, String(localized: "系统目录 · 只读"), "lock.fill"),
            (.personalData, String(localized: "个人数据 · 只读"), "lock.fill"),
            (.containerFolder, String(localized: "上级目录 · 只读"), "lock.fill"),
            (.application, String(localized: "应用程序 · 只读"), "lock.fill"),
            (.specialFolder, String(localized: "系统维护目录 · 只读"), "lock.fill"),
            (.protectedLocation, String(localized: "受保护 · 只读"), "lock.fill"),
            (.incomplete, String(localized: "内容不完整"), "circle.dashed"),
            (.scannerAggregate, String(localized: "扫描器汇总 · 不可选"), "square.grid.2x2"),
            (.foldedRest, String(localized: "地图聚合 · 不可选"), "square.grid.2x2"),
            (.removed, String(localized: "已移除"), "checkmark.circle"),
            (.limitReached, String(localized: "已达选择上限"), "exclamationmark.circle"),
            (.coveredByAncestor, String(localized: "已包含在上级选择中"), "checkmark.circle.fill"),
            (.scanPreview, String(localized: "只读预览"), "hourglass"),
        ]
        for (kind, title, symbol) in cases {
            let rows = SweepMapTooltipStatus.rows(
                for: node, state: .selectable, isPreview: false, explanation: .init(kind: kind))
            #expect(rows == [.init(key: title, symbol: symbol)])
        }

        let resetting = file("resetting", safety: .resetsApplicationState)
        #expect(SweepMapTooltipStatus.rows(for: resetting, state: .selectable, isPreview: false) == [
            .init(key: String(localized: "会重置应用状态"), symbol: "exclamationmark.circle")
        ])
    }

    @Test func statusMessagesHaveEnglishTranslations() throws {
        let root = URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent().deletingLastPathComponent()
            .deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
        let bundle = try #require(Bundle(url: root.appendingPathComponent(
            "Resources/App/Localization/en.lproj", isDirectory: true)))
        let messages = [
            "只读预览", "地图聚合 · 不可选", "内容不完整", "受保护 · 只读", "已选",
            "已包含在上级选择中", "已移除", "已达选择上限", "扫描器汇总 · 不可选",
            "正在使用 · 只读", "系统目录 · 只读", "个人数据 · 只读", "上级目录 · 只读",
            "应用程序 · 只读", "系统维护目录 · 只读", "可清理", "会重置应用状态",
        ]
        for message in messages {
            let translated = bundle.localizedString(forKey: message, value: nil, table: nil)
            #expect(!translated.isEmpty)
            #expect(translated != message)
        }
    }

    @Test func previewOverridesSelectableStateAndNeverOffersSelectionAction() throws {
        let child = file("child")
        let folder = SweepNode(
            id: .item(parent.appendingPathComponent("folder", isDirectory: true)),
            name: "folder", kind: .folder, usage: SweepUsage(allocated: 20, logical: 20),
            children: [child], safety: .safe)

        let rows = SweepMapTooltipStatus.rows(for: folder, state: .selectable, isPreview: true)
        #expect(rows == [.init(key: String(localized: "只读预览"), symbol: "hourglass")])

        let hint = try #require(SweepMapTooltipStatus.operationHint(
            for: folder, state: .selectable, isPreview: true, reason: nil))
        #expect(hint.action == String(localized: "点按进入文件夹"))
        #expect(hint.key == nil)
        #expect(hint.keyAction == nil)
        #expect(!hint.action.contains(String(localized: "加入清理")))
    }

    @Test func unknownUsageRemainsUnknownInsteadOfRenderingAsZero() {
        let unknown = file("unknown", usage: nil)
        let size = SweepFormat.size(unknown.usage, isComplete: unknown.isComplete)

        #expect(size.text == "—")
        #expect(size.accessibilityText == String(localized: "未知大小"))
        #expect(size.isUnknown)
        #expect(!size.text.contains("0"))
    }
}
