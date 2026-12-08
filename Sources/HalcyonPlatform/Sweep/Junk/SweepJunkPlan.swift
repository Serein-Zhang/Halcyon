import Foundation

package struct SweepJunkPlan: Equatable, Sendable {
    package struct Totals: Equatable, Sendable {
        package let count: Int
        package let allocated: Int64
        package let isLowerBound: Bool
    }

    package enum Mark: Equatable, Sendable {
        case none
        case some
        case all
    }

    package private(set) var items: [SweepJunkItem]

    private var selectedURLs: Set<URL>
    private var removedURLs: Set<URL>
    private let selectableURLs: Set<URL>
    private let indexesByCategory: [SweepJunkCategory: [Int]]
    private let indexesByGroup: [SweepJunkGroup: [Int]]
    private let cleanableIndexes: [Int]

    package init(report: SweepJunkReport, preserving previous: SweepJunkPlan? = nil) {
        let reportItems = report.items
        self.items = reportItems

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
            if item.disposition == .trash {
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

    package mutating func setSelected(_ selected: Bool, url: URL) {
        guard selected else {
            selectedURLs.remove(url)
            return
        }
        guard selectableURLs.contains(url), !removedURLs.contains(url) else { return }
        selectedURLs.insert(url)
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

    package var cleanableTotals: Totals {
        totals(at: cleanableIndexes, cleanableOnly: true)
    }

    package func selectedTotals() -> Totals {
        totals(at: items.indices, selectedOnly: true)
    }

    package func itemsToClean(limit: Int) -> [SweepJunkItem] {
        guard limit > 0 else { return [] }
        var result: [SweepJunkItem] = []
        result.reserveCapacity(min(limit, items.count))
        for item in items {
            guard item.isSelectable, selectedURLs.contains(item.url), !removedURLs.contains(item.url) else { continue }
            result.append(item)
            if result.count == limit { break }
        }
        return result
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

    private func totals<S: Sequence>(
        at indexes: S, selectedOnly: Bool = false, cleanableOnly: Bool = false
    ) -> Totals where S.Element == Int {
        var count = 0
        var allocated: Int64 = 0
        var isLowerBound = false
        for index in indexes {
            let item = items[index]
            guard !removedURLs.contains(item.url) else { continue }
            if selectedOnly && (!item.isSelectable || !selectedURLs.contains(item.url)) { continue }
            if cleanableOnly && item.disposition != .trash { continue }

            count += 1
            guard let usage = item.usage else {
                isLowerBound = true
                continue
            }
            let (sum, overflow) = allocated.addingReportingOverflow(usage.allocated)
            allocated = overflow ? .max : sum
        }
        return Totals(count: count, allocated: allocated, isLowerBound: isLowerBound)
    }
}
