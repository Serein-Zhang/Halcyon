import Foundation
import HalcyonPlatform

struct SweepJunkQuery: Equatable, Sendable {
    enum Scope: Hashable, CaseIterable, Sendable { case all, selected, needsReview, skipped }
    enum Arrangement: Hashable, CaseIterable, Sendable { case grouped, largest, name, oldest }

    var category: SweepJunkCategory? = nil
    var searchText: String = "" {
        didSet { searchTerms = Self.makeSearchTerms(searchText) }
    }
    var scope: Scope = .all
    var arrangement: Arrangement = .grouped
    /// 按空白切分、去掉空串后的搜索词。
    var searchTerms: [String]

    /// 搜索或范围在收窄结果（类别聚焦不算）。
    var isNarrowing: Bool { !searchTerms.isEmpty || scope != .all }

    init(
        category: SweepJunkCategory? = nil,
        searchText: String = "",
        scope: Scope = .all,
        arrangement: Arrangement = .grouped
    ) {
        self.category = category
        self.searchText = searchText
        self.scope = scope
        self.arrangement = arrangement
        self.searchTerms = Self.makeSearchTerms(searchText)
    }

    private static func makeSearchTerms(_ text: String) -> [String] {
        text.split(whereSeparator: { $0.isWhitespace }).map(String.init)
    }
}

/// 暂不可清理与只读项目的统计口径：覆盖全部扫描结果，不随分类、搜索、范围筛选变化；
/// 已移入废纸篓的不计。当前结果里的这类项目见 `SweepJunkSelectionSummary.visibleUnavailableCount`。
struct SweepJunkSkipSummary: Equatable, Sendable {
    var runningCount = 0
    var runningApplications: [String] = []
    var protectedCount = 0
    var incompleteCount = 0
    var revealOnlyCount = 0

    var isEmpty: Bool {
        runningCount == 0 && protectedCount == 0 && incompleteCount == 0 && revealOnlyCount == 0
    }

    static let empty = SweepJunkSkipSummary()
}

struct SweepJunkBrowse: Equatable {
    struct CategoryEntry: Equatable, Identifiable {
        let category: SweepJunkCategory
        let itemCount: Int
        let matchCount: Int
        let totals: SweepJunkPlan.Totals
        let highestRisk: SweepJunkRisk?

        var id: SweepJunkCategory { category }
    }

    struct Section: Equatable, Identifiable {
        let category: SweepJunkCategory?
        let group: SweepJunkGroup?
        let items: [SweepJunkItem]
        let highestRisk: SweepJunkRisk?

        var id: String {
            let categoryID = category?.rawValue ?? "all"
            let groupID = group?.rawValue ?? "flat"
            return "\(categoryID).\(groupID)"
        }
    }

    let query: SweepJunkQuery
    let categories: [CategoryEntry]
    let sections: [Section]
    let visibleURLs: Set<URL>
    let visibleCount: Int
    let visibleTotals: SweepJunkPlan.Totals
    let skipped: SweepJunkSkipSummary
    private let sectionsByCategory: [SweepJunkCategory: [Section]]
    private let visibleItemsByCategory: [SweepJunkCategory: [SweepJunkItem]]
    private let visibleItemStorage: [SweepJunkItem]

    var isGrouped: Bool { query.arrangement == .grouped }

    func sections(in category: SweepJunkCategory) -> [Section] {
        sectionsByCategory[category] ?? []
    }

    func visibleItems(in category: SweepJunkCategory) -> [SweepJunkItem] {
        visibleItemsByCategory[category] ?? []
    }

    var visibleItems: [SweepJunkItem] { visibleItemStorage }

    static let empty = SweepJunkBrowse(
        query: SweepJunkQuery(),
        categories: [],
        sections: [],
        visibleURLs: [],
        visibleCount: 0,
        visibleTotals: .zero,
        skipped: .empty,
        sectionsByCategory: [:],
        visibleItemsByCategory: [:],
        visibleItemStorage: []
    )

    init(plan: SweepJunkPlan, query: SweepJunkQuery) {
        var categoryStats: [SweepJunkCategory: CategoryAccumulator] = [:]
        var visibleByCategoryAndGroup: [SweepJunkCategory: [SweepJunkGroup: [SweepJunkItem]]] = [:]
        var matchingVisibleItems: [SweepJunkItem] = []
        var visibleURLs: Set<URL> = []
        var visibleTotals = TotalsAccumulator()
        var skipped = SweepJunkSkipSummary()
        var runningApplications: Set<String> = []
        let searchOptions: String.CompareOptions = [.caseInsensitive, .diacriticInsensitive, .widthInsensitive]

        for item in plan.items {
            guard !plan.isRemoved(item.url) else { continue }

            let matches = Self.matches(item, query: query, plan: plan, searchOptions: searchOptions)
            var categoryStatsForItem = categoryStats[item.category] ?? CategoryAccumulator()
            categoryStatsForItem.include(item, matches: matches)
            categoryStats[item.category] = categoryStatsForItem
            Self.recordSkip(for: item, in: &skipped, runningApplications: &runningApplications)

            guard matches, query.category == nil || query.category == item.category else { continue }
            visibleURLs.insert(item.url)
            visibleTotals.include(item)
            if query.arrangement == .grouped {
                visibleByCategoryAndGroup[item.category, default: [:]][item.group, default: []].append(item)
            } else {
                matchingVisibleItems.append(item)
            }
        }

        skipped.runningApplications = runningApplications.sorted {
            $0.localizedStandardCompare($1) == .orderedAscending
        }

        var categories: [CategoryEntry] = []
        for category in SweepJunkCategory.allCases {
            guard let stats = categoryStats[category] else { continue }
            categories.append(
                CategoryEntry(
                    category: category,
                    itemCount: stats.itemCount,
                    matchCount: stats.matchCount,
                    totals: stats.totals.value,
                    highestRisk: stats.highestRisk
                )
            )
        }

        var sections: [Section] = []
        var sectionsByCategory: [SweepJunkCategory: [Section]] = [:]
        var visibleItemsByCategory: [SweepJunkCategory: [SweepJunkItem]] = [:]
        var visibleItemStorage: [SweepJunkItem] = []

        if query.arrangement == .grouped {
            for category in SweepJunkCategory.allCases {
                guard query.category == nil || query.category == category,
                      let groups = visibleByCategoryAndGroup[category]
                else {
                    continue
                }

                var categorySections: [Section] = []
                for group in SweepJunkGroup.allCases {
                    guard var items = groups[group], !items.isEmpty else { continue }
                    items.sort(by: Self.largerItemsFirst)
                    let section = Section(
                        category: category,
                        group: group,
                        items: items,
                        highestRisk: Self.highestRisk(in: items)
                    )
                    categorySections.append(section)
                    sections.append(section)
                    visibleItemsByCategory[category, default: []].append(contentsOf: items)
                    visibleItemStorage.append(contentsOf: items)
                }
                if !categorySections.isEmpty {
                    sectionsByCategory[category] = categorySections
                }
            }
        } else {
            matchingVisibleItems.sort { Self.precedes($0, $1, arrangement: query.arrangement) }
            if !matchingVisibleItems.isEmpty {
                sections = [
                    Section(
                        category: nil,
                        group: nil,
                        items: matchingVisibleItems,
                        highestRisk: Self.highestRisk(in: matchingVisibleItems)
                    )
                ]
                for item in matchingVisibleItems {
                    visibleItemsByCategory[item.category, default: []].append(item)
                }
                visibleItemStorage = matchingVisibleItems
            }
        }

        self.query = query
        self.categories = categories
        self.sections = sections
        self.visibleURLs = visibleURLs
        self.visibleCount = visibleTotals.count
        self.visibleTotals = visibleTotals.value
        self.skipped = skipped
        self.sectionsByCategory = sectionsByCategory
        self.visibleItemsByCategory = visibleItemsByCategory
        self.visibleItemStorage = visibleItemStorage
    }

    private init(
        query: SweepJunkQuery,
        categories: [CategoryEntry],
        sections: [Section],
        visibleURLs: Set<URL>,
        visibleCount: Int,
        visibleTotals: SweepJunkPlan.Totals,
        skipped: SweepJunkSkipSummary,
        sectionsByCategory: [SweepJunkCategory: [Section]],
        visibleItemsByCategory: [SweepJunkCategory: [SweepJunkItem]],
        visibleItemStorage: [SweepJunkItem]
    ) {
        self.query = query
        self.categories = categories
        self.sections = sections
        self.visibleURLs = visibleURLs
        self.visibleCount = visibleCount
        self.visibleTotals = visibleTotals
        self.skipped = skipped
        self.sectionsByCategory = sectionsByCategory
        self.visibleItemsByCategory = visibleItemsByCategory
        self.visibleItemStorage = visibleItemStorage
    }

    private static func matches(
        _ item: SweepJunkItem,
        query: SweepJunkQuery,
        plan: SweepJunkPlan,
        searchOptions: String.CompareOptions
    ) -> Bool {
        switch query.scope {
        case .all:
            break
        case .selected:
            guard plan.isSelected(item.url) else { return false }
        case .needsReview:
            guard item.risk != .safe else { return false }
        case .skipped:
            guard !item.isSelectable else { return false }
        }

        for term in query.searchTerms {
            guard item.displayName.range(of: term, options: searchOptions) != nil
                    || item.name.range(of: term, options: searchOptions) != nil
                    || item.url.path.range(of: term, options: searchOptions) != nil
                    || item.detail?.range(of: term, options: searchOptions) != nil
                    || item.owner?.name.range(of: term, options: searchOptions) != nil
                    || item.owner?.identifier.range(of: term, options: searchOptions) != nil
                    || item.group.title.range(of: term, options: searchOptions) != nil
            else {
                return false
            }
        }
        return true
    }

    private static func recordSkip(
        for item: SweepJunkItem,
        in summary: inout SweepJunkSkipSummary,
        runningApplications: inout Set<String>
    ) {
        switch item.availability {
        case .applicationRunning(let name):
            summary.runningCount = saturatedCountAdd(summary.runningCount)
            runningApplications.insert(name)
        case .protected:
            summary.protectedCount = saturatedCountAdd(summary.protectedCount)
        case .incomplete:
            summary.incompleteCount = saturatedCountAdd(summary.incompleteCount)
        case .ready where item.disposition == .revealOnly:
            summary.revealOnlyCount = saturatedCountAdd(summary.revealOnlyCount)
        case .ready:
            break
        }
    }

    private static func highestRisk(in items: [SweepJunkItem]) -> SweepJunkRisk? {
        var highestRisk: SweepJunkRisk?
        for item in items {
            if let current = highestRisk {
                if current < item.risk { highestRisk = item.risk }
            } else {
                highestRisk = item.risk
            }
        }
        return highestRisk
    }

    private static func precedes(
        _ lhs: SweepJunkItem,
        _ rhs: SweepJunkItem,
        arrangement: SweepJunkQuery.Arrangement
    ) -> Bool {
        switch arrangement {
        case .grouped, .largest:
            return largerItemsFirst(lhs, rhs)
        case .name:
            let nameOrder = lhs.displayName.localizedStandardCompare(rhs.displayName)
            if nameOrder != .orderedSame { return nameOrder == .orderedAscending }
            return lhs.url.path < rhs.url.path
        case .oldest:
            switch (lhs.modified, rhs.modified) {
            case let (lhsDate?, rhsDate?) where lhsDate != rhsDate:
                return lhsDate < rhsDate
            case (.some, .none):
                return true
            case (.none, .some):
                return false
            default:
                return compareSize(lhs, rhs) == .orderedAscending
            }
        }
    }

    private static func largerItemsFirst(_ lhs: SweepJunkItem, _ rhs: SweepJunkItem) -> Bool {
        let sizeOrder = compareSize(lhs, rhs)
        if sizeOrder != .orderedSame { return sizeOrder == .orderedAscending }
        return lhs.displayName.localizedStandardCompare(rhs.displayName) == .orderedAscending
    }

    private static func compareSize(_ lhs: SweepJunkItem, _ rhs: SweepJunkItem) -> ComparisonResult {
        switch (lhs.usage?.allocated, rhs.usage?.allocated) {
        case let (lhsSize?, rhsSize?) where lhsSize != rhsSize:
            return lhsSize > rhsSize ? .orderedAscending : .orderedDescending
        case (.some, .none):
            return .orderedAscending
        case (.none, .some):
            return .orderedDescending
        default:
            return .orderedSame
        }
    }

    private struct CategoryAccumulator {
        private(set) var itemCount = 0
        private(set) var matchCount = 0
        private(set) var totals = TotalsAccumulator()
        private(set) var highestRisk: SweepJunkRisk?

        mutating func include(_ item: SweepJunkItem, matches: Bool) {
            itemCount = saturatedCountAdd(itemCount)
            if matches { matchCount = saturatedCountAdd(matchCount) }
            totals.include(item)
            if let current = highestRisk {
                if current < item.risk { highestRisk = item.risk }
            } else {
                highestRisk = item.risk
            }
        }
    }

    private struct TotalsAccumulator {
        private(set) var count = 0
        private(set) var allocated: Int64 = 0
        private(set) var isLowerBound = false

        mutating func include(_ item: SweepJunkItem) {
            count = saturatedCountAdd(count)
            if item.availability == .incomplete {
                isLowerBound = true
            }
            guard let usage = item.usage else {
                isLowerBound = true
                return
            }
            let (sum, overflow) = allocated.addingReportingOverflow(usage.allocated)
            allocated = overflow ? .max : sum
        }

        var value: SweepJunkPlan.Totals {
            SweepJunkPlan.Totals(count: count, allocated: allocated, isLowerBound: isLowerBound)
        }
    }
}

/// 勾选与清理范围。「当前结果」是分类、搜索、范围筛选后的全部匹配项目，
/// 包括折叠或未分页显示的行；未筛选时就是全部项目。
/// 主按钮只处理当前结果里已勾选的项目（`visible`），每批最多 `batch.count` 项；
/// 不在当前结果中的已勾选项目（`hidden`）保留勾选、不会处理，要清理须先「复核已选」。
struct SweepJunkSelectionSummary: Equatable {
    /// 全部已勾选项目，含不在当前结果中的。
    let total: SweepJunkPlan.Totals
    /// 当前结果中的已勾选项目，即主按钮的处理范围。
    let visible: SweepJunkPlan.Totals
    /// 不在当前结果中的已勾选项目：保留勾选，不会处理。
    let hidden: SweepJunkPlan.Totals
    let byCategory: [SweepJunkCategory: SweepJunkPlan.Totals]
    /// 本批会移入废纸篓的项目：`visible` 中按报告顺序的前若干项，与 `SweepJunkModel.clean` 一致。
    let batch: SweepJunkPlan.Totals
    let visibleMark: SweepJunkPlan.Mark
    let visibleSelectableCount: Int
    let visibleBulkSelectableCount: Int
    /// 当前结果中暂不可清理或只读的项目数；它们不会被勾选，也不会被处理。
    let visibleUnavailableCount: Int

    var isBatchLimited: Bool { visible.count > batch.count }
    /// 当前结果中超出本批上限、留到下一批的已勾选项目数。
    var deferredCount: Int { visible.count - batch.count }
    var visibleConfirmCount: Int { visibleSelectableCount - visibleBulkSelectableCount }

    static let empty = SweepJunkSelectionSummary(
        total: .zero,
        visible: .zero,
        hidden: .zero,
        byCategory: [:],
        batch: .zero,
        visibleMark: .none,
        visibleSelectableCount: 0,
        visibleBulkSelectableCount: 0,
        visibleUnavailableCount: 0
    )

    init(plan: SweepJunkPlan, browse: SweepJunkBrowse, batchLimit: Int) {
        let visibleURLs = browse.visibleURLs
        self.total = plan.selectedTotals()
        self.visible = plan.selectedTotals { visibleURLs.contains($0.url) }
        self.hidden = plan.selectedTotals { !visibleURLs.contains($0.url) }
        self.byCategory = plan.selectedTotalsByCategory()
        self.batch = plan.cleanBatchTotals(limit: batchLimit, within: visibleURLs)
        self.visibleMark = plan.bulkMark(for: visibleURLs)

        var visibleSelectableCount = 0
        var visibleBulkSelectableCount = 0
        var visibleUnavailableCount = 0
        for item in browse.visibleItems {
            guard item.isSelectable else {
                visibleUnavailableCount = saturatedCountAdd(visibleUnavailableCount)
                continue
            }
            visibleSelectableCount = saturatedCountAdd(visibleSelectableCount)
            if item.risk != .confirm {
                visibleBulkSelectableCount = saturatedCountAdd(visibleBulkSelectableCount)
            }
        }
        self.visibleSelectableCount = visibleSelectableCount
        self.visibleBulkSelectableCount = visibleBulkSelectableCount
        self.visibleUnavailableCount = visibleUnavailableCount
    }

    private init(
        total: SweepJunkPlan.Totals,
        visible: SweepJunkPlan.Totals,
        hidden: SweepJunkPlan.Totals,
        byCategory: [SweepJunkCategory: SweepJunkPlan.Totals],
        batch: SweepJunkPlan.Totals,
        visibleMark: SweepJunkPlan.Mark,
        visibleSelectableCount: Int,
        visibleBulkSelectableCount: Int,
        visibleUnavailableCount: Int
    ) {
        self.total = total
        self.visible = visible
        self.hidden = hidden
        self.byCategory = byCategory
        self.batch = batch
        self.visibleMark = visibleMark
        self.visibleSelectableCount = visibleSelectableCount
        self.visibleBulkSelectableCount = visibleBulkSelectableCount
        self.visibleUnavailableCount = visibleUnavailableCount
    }
}

private func saturatedCountAdd(_ value: Int) -> Int {
    let (sum, overflow) = value.addingReportingOverflow(1)
    return overflow ? .max : sum
}
