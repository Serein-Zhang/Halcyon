import Foundation

package struct SweepJunkPlan: Equatable, Sendable {
    package struct Totals: Equatable, Sendable {
        package let count: Int
        package let allocated: Int64
        package let isLowerBound: Bool

        package init(count: Int, allocated: Int64, isLowerBound: Bool) {
            self.count = count
            self.allocated = allocated
            self.isLowerBound = isLowerBound
        }

        package static let zero = Totals(count: 0, allocated: 0, isLowerBound: false)
    }

    package enum Mark: Equatable, Sendable {
        case none
        case some
        case all
    }

    package private(set) var items: [SweepJunkItem]

    private var selectedURLs: Set<URL>
    private var removedURLs: Set<URL>
    private let indexByURL: [URL: Int]
    private let selectableURLs: Set<URL>
    private let indexesByCategory: [SweepJunkCategory: [Int]]
    private let indexesByGroup: [SweepJunkGroup: [Int]]
    private let cleanableIndexes: [Int]

    package init(report: SweepJunkReport, preserving previous: SweepJunkPlan? = nil) {
        var indexByURL: [URL: Int] = [:]
        indexByURL.reserveCapacity(report.items.count)
        var uniqueItems: [SweepJunkItem]?
        for (index, item) in report.items.enumerated() {
            if indexByURL[item.url] != nil {
                if uniqueItems == nil {
                    uniqueItems = Array(report.items.prefix(index))
                    uniqueItems?.reserveCapacity(report.items.count)
                }
                continue
            }
            indexByURL[item.url] = uniqueItems?.count ?? index
            uniqueItems?.append(item)
        }
        let reportItems = uniqueItems ?? report.items
        self.items = reportItems
        self.indexByURL = indexByURL

        var selectableURLs: Set<URL> = []
        var indexesByCategory: [SweepJunkCategory: [Int]] = [:]
        var indexesByGroup: [SweepJunkGroup: [Int]] = [:]
        var cleanableIndexes: [Int] = []
        for (index, item) in reportItems.enumerated() {
            indexesByCategory[item.category, default: []].append(index)
            indexesByGroup[item.group, default: []].append(index)
            if item.isSelectable {
                selectableURLs.insert(item.url)
            }
            if item.disposition == .trash, item.availability != .protected {
                cleanableIndexes.append(index)
            }
        }

        self.selectableURLs = selectableURLs
        self.indexesByCategory = indexesByCategory
        self.indexesByGroup = indexesByGroup
        self.cleanableIndexes = cleanableIndexes
        self.removedURLs = []

        if let previous {
            self.selectedURLs = Set(reportItems.compactMap { item in
                guard item.isSelectable, previous.selectedURLs.contains(item.url) else { return nil }
                return item.url
            })
        } else {
            self.selectedURLs = Set(reportItems.compactMap { item in
                guard item.isSelectable, item.risk == .safe else { return nil }
                return item.url
            })
        }
    }

    package func isSelected(_ url: URL) -> Bool {
        selectedURLs.contains(url)
    }

    package func isRemoved(_ url: URL) -> Bool {
        removedURLs.contains(url)
    }

    package var selectedCount: Int {
        selectedURLs.count
    }

    package func item(for url: URL) -> SweepJunkItem? {
        guard let index = indexByURL[url] else { return nil }
        return items[index]
    }

    package mutating func setSelected(_ selected: Bool, url: URL) {
        guard selected else {
            selectedURLs.remove(url)
            return
        }
        guard selectableURLs.contains(url), !removedURLs.contains(url) else { return }
        selectedURLs.insert(url)
    }

    package mutating func setSelected(_ selected: Bool, urls: some Sequence<URL>) {
        for url in urls {
            guard selected else {
                selectedURLs.remove(url)
                continue
            }
            guard let item = item(for: url),
                  item.isSelectable,
                  item.risk != .confirm,
                  !removedURLs.contains(url)
            else { continue }
            selectedURLs.insert(url)
        }
    }

    package mutating func setSelected(_ selected: Bool, group: SweepJunkGroup) {
        guard let indexes = indexesByGroup[group] else { return }
        setSelected(selected, at: indexes)
    }

    package mutating func setSelected(_ selected: Bool, category: SweepJunkCategory) {
        guard let indexes = indexesByCategory[category] else { return }
        setSelected(selected, at: indexes)
    }

    package func items(in category: SweepJunkCategory) -> [SweepJunkItem] {
        guard let indexes = indexesByCategory[category] else { return [] }
        return nonRemovedItems(at: indexes)
    }

    package func items(in group: SweepJunkGroup) -> [SweepJunkItem] {
        guard let indexes = indexesByGroup[group] else { return [] }
        return nonRemovedItems(at: indexes)
    }

    package func groups(in category: SweepJunkCategory) -> [SweepJunkGroup] {
        guard let indexes = indexesByCategory[category] else { return [] }
        var availableGroups: Set<SweepJunkGroup> = []
        for index in indexes where !removedURLs.contains(items[index].url) {
            availableGroups.insert(items[index].group)
        }
        return SweepJunkGroup.allCases.filter { availableGroups.contains($0) }
    }

    package func mark(for category: SweepJunkCategory) -> Mark {
        guard let indexes = indexesByCategory[category] else { return .none }
        return mark(at: indexes)
    }

    package func mark(for group: SweepJunkGroup) -> Mark {
        guard let indexes = indexesByGroup[group] else { return .none }
        return mark(at: indexes)
    }

    package func bulkMark(for urls: some Sequence<URL>) -> Mark {
        var selectableCount = 0
        var selectedCount = 0
        for url in urls {
            guard let item = item(for: url),
                  item.isSelectable,
                  !removedURLs.contains(url),
                  item.risk != .confirm || selectedURLs.contains(url)
            else { continue }
            selectableCount += 1
            if selectedURLs.contains(url) {
                selectedCount += 1
            }
        }
        guard selectableCount > 0, selectedCount > 0 else { return .none }
        return selectedCount == selectableCount ? .all : .some
    }

    package func totals(for category: SweepJunkCategory) -> Totals {
        guard let indexes = indexesByCategory[category] else {
            return Totals(count: 0, allocated: 0, isLowerBound: false)
        }
        return totals(at: indexes)
    }

    package func totals(for group: SweepJunkGroup) -> Totals {
        guard let indexes = indexesByGroup[group] else {
            return Totals(count: 0, allocated: 0, isLowerBound: false)
        }
        return totals(at: indexes)
    }

    /// 「可清理总量」的口径：能移入废纸篓的项目，含暂不可清理的（所属应用正在运行、大小没读全），
    /// 不含受保护只读和只能在访达中查看的项目；已移入废纸篓的不计。
    package var cleanableTotals: Totals {
        totals(at: cleanableIndexes, cleanableOnly: true)
    }

    package func selectedTotals() -> Totals {
        selectedTotals(where: { _ in true })
    }

    package func selectedTotals(where include: (SweepJunkItem) -> Bool) -> Totals {
        var accumulator = TotalsAccumulator()
        forEachSelectedItem { item in
            guard include(item) else { return }
            accumulator.add(item)
        }
        return accumulator.totals
    }

    package func selectedTotalsByCategory() -> [SweepJunkCategory: Totals] {
        var accumulators: [SweepJunkCategory: TotalsAccumulator] = [:]
        forEachSelectedItem { item in
            accumulators[item.category, default: TotalsAccumulator()].add(item)
        }

        var result: [SweepJunkCategory: Totals] = [:]
        result.reserveCapacity(accumulators.count)
        for (category, accumulator) in accumulators {
            result[category] = accumulator.totals
        }
        return result
    }

    /// 本批要移入废纸篓的项目：按报告顺序取 `scope` 内已勾选、可清理且未移走的项目，最多 `limit` 项。
    /// `scope` 外的已勾选项目不处理，也不改变其勾选状态。
    package func itemsToClean(limit: Int, within scope: Set<URL>) -> [SweepJunkItem] {
        var result: [SweepJunkItem] = []
        result.reserveCapacity(min(max(0, limit), scope.count))
        forEachItemToClean(limit: limit, within: scope) { result.append($0) }
        return result
    }

    /// 与 `itemsToClean(limit:within:)` 同一批项目的数量与大小，不分配数组。
    package func cleanBatchTotals(limit: Int, within scope: Set<URL>) -> Totals {
        var accumulator = TotalsAccumulator()
        forEachItemToClean(limit: limit, within: scope) { accumulator.add($0) }
        return accumulator.totals
    }

    package mutating func markRemoved(_ urls: some Sequence<URL>) {
        for url in urls {
            removedURLs.insert(url)
            selectedURLs.remove(url)
        }
    }

    package mutating func markRestored(_ urls: some Sequence<URL>) {
        for url in urls {
            removedURLs.remove(url)
        }
    }

    private mutating func setSelected(_ selected: Bool, at indexes: [Int]) {
        for index in indexes {
            let item = items[index]
            guard selected else {
                selectedURLs.remove(item.url)
                continue
            }
            guard item.isSelectable, item.risk != .confirm, !removedURLs.contains(item.url) else { continue }
            selectedURLs.insert(item.url)
        }
    }

    private func nonRemovedItems(at indexes: [Int]) -> [SweepJunkItem] {
        var result: [SweepJunkItem] = []
        result.reserveCapacity(indexes.count)
        for index in indexes {
            let item = items[index]
            if !removedURLs.contains(item.url) {
                result.append(item)
            }
        }
        return result
    }

    private func mark(at indexes: [Int]) -> Mark {
        var selectableCount = 0
        var selectedCount = 0
        for index in indexes {
            let item = items[index]
            guard item.isSelectable, !removedURLs.contains(item.url) else { continue }
            selectableCount += 1
            if selectedURLs.contains(item.url) {
                selectedCount += 1
            }
        }
        guard selectableCount > 0, selectedCount > 0 else { return .none }
        return selectedCount == selectableCount ? .all : .some
    }

    private func forEachItemToClean(
        limit: Int, within scope: Set<URL>, _ body: (SweepJunkItem) -> Void
    ) {
        guard limit > 0, !scope.isEmpty, !selectedURLs.isEmpty else { return }
        var count = 0
        for item in items {
            guard item.isSelectable,
                  selectedURLs.contains(item.url),
                  !removedURLs.contains(item.url),
                  scope.contains(item.url)
            else { continue }
            body(item)
            count += 1
            if count == limit { return }
        }
    }

    private func forEachSelectedItem(_ body: (SweepJunkItem) -> Void) {
        for url in selectedURLs {
            guard let item = item(for: url),
                  item.isSelectable,
                  !removedURLs.contains(url)
            else { continue }
            body(item)
        }
    }

    private func totals<S: Sequence>(
        at indexes: S, cleanableOnly: Bool = false
    ) -> Totals where S.Element == Int {
        var accumulator = TotalsAccumulator()
        for index in indexes {
            let item = items[index]
            guard !removedURLs.contains(item.url) else { continue }
            if cleanableOnly && item.disposition != .trash { continue }

            accumulator.add(item)
        }
        return accumulator.totals
    }

    private struct TotalsAccumulator {
        private var count = 0
        private var allocated: Int64 = 0
        private var isLowerBound = false

        mutating func add(_ item: SweepJunkItem) {
            count += 1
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

        var totals: Totals {
            Totals(count: count, allocated: allocated, isLowerBound: isLowerBound)
        }
    }
}
