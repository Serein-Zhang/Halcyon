import Foundation

package enum SweepSmartCleanTier: Int, CaseIterable, Comparable, Sendable {
    case safe
    case review
    case confirm

    package init(_ risk: SweepCleanupSuggestion.Risk) {
        switch risk {
        case .automaticallyRecreated:
            self = .safe
        case .redownloadOrRecompile:
            self = .review
        case .confirmFirst:
            self = .confirm
        }
    }

    package static func < (lhs: Self, rhs: Self) -> Bool {
        lhs.rawValue < rhs.rawValue
    }
}

package struct SweepSmartCleanPlan: Sendable {
    package let suggestions: [SweepCleanupSuggestion]
    private var selectedURLs: Set<URL>

    /// By default, only cleanable nodes in the safe tier are selected.
    /// When updating a plan, retain selections for URLs that remain cleanable.
    package init(suggestions: [SweepCleanupSuggestion], preserving previous: SweepSmartCleanPlan? = nil) {
        self.suggestions = suggestions

        var cleanableURLs = Set<URL>()
        for suggestion in suggestions {
            for node in suggestion.nodes where node.canClean {
                if let url = node.url {
                    cleanableURLs.insert(url)
                }
            }
        }

        if let previous {
            selectedURLs = previous.selectedURLs.intersection(cleanableURLs)
        } else {
            var initialSelection = Set<URL>()
            for suggestion in suggestions where SweepSmartCleanTier(suggestion.risk) == .safe {
                for node in suggestion.nodes where node.canClean {
                    if let url = node.url {
                        initialSelection.insert(url)
                    }
                }
            }
            selectedURLs = initialSelection
        }
    }

    package func suggestions(in tier: SweepSmartCleanTier) -> [SweepCleanupSuggestion] {
        suggestions.filter { SweepSmartCleanTier($0.risk) == tier }
    }

    package func isSelected(_ url: URL) -> Bool {
        selectedURLs.contains(url)
    }

    package mutating func setSelected(_ selected: Bool, url: URL) {
        guard selected else {
            selectedURLs.remove(url)
            return
        }

        for suggestion in suggestions {
            if suggestion.nodes.contains(where: { $0.url == url && $0.canClean }) {
                selectedURLs.insert(url)
                return
            }
        }
    }

    package mutating func setSelected(_ selected: Bool, category: SweepCleanupSuggestion.Category) {
        for suggestion in suggestions where suggestion.category == category {
            for node in suggestion.nodes {
                guard let url = node.url else { continue }
                if selected {
                    if node.canClean {
                        selectedURLs.insert(url)
                    }
                } else {
                    selectedURLs.remove(url)
                }
            }
        }
    }

    package enum Mark: Equatable, Sendable {
        case none
        case some
        case all
    }

    package func mark(
        for category: SweepCleanupSuggestion.Category,
        isRemoved: (URL) -> Bool
    ) -> Mark {
        mark(where: { $0.category == category }, isRemoved: isRemoved)
    }

    package func mark(for tier: SweepSmartCleanTier, isRemoved: (URL) -> Bool) -> Mark {
        mark(where: { SweepSmartCleanTier($0.risk) == tier }, isRemoved: isRemoved)
    }

    package mutating func setSelected(_ selected: Bool, tier: SweepSmartCleanTier) {
        for suggestion in suggestions where SweepSmartCleanTier(suggestion.risk) == tier {
            for node in suggestion.nodes {
                guard let url = node.url else { continue }
                if selected {
                    if node.canClean {
                        selectedURLs.insert(url)
                    }
                } else {
                    selectedURLs.remove(url)
                }
            }
        }
    }

    package struct Totals: Equatable, Sendable {
        package let count: Int
        package let allocated: Int64
        package let isLowerBound: Bool
    }

    package func selectedTotals(isRemoved: (URL) -> Bool) -> Totals {
        totals(where: { _ in true }, selectedOnly: true, isRemoved: isRemoved)
    }

    package func totals(for tier: SweepSmartCleanTier, isRemoved: (URL) -> Bool) -> Totals {
        totals(where: { SweepSmartCleanTier($0.risk) == tier }, selectedOnly: false, isRemoved: isRemoved)
    }

    package func totals(for category: SweepCleanupSuggestion.Category, isRemoved: (URL) -> Bool) -> Totals {
        totals(where: { $0.category == category }, selectedOnly: false, isRemoved: isRemoved)
    }

    /// Returns selected, still-present, cleanable nodes in tier and suggestion order.
    package func nodesToClean(isRemoved: (URL) -> Bool) -> [SweepNode] {
        var result: [SweepNode] = []
        for tier in SweepSmartCleanTier.allCases {
            for suggestion in suggestions where SweepSmartCleanTier(suggestion.risk) == tier {
                for node in suggestion.nodes {
                    guard node.canClean, let url = node.url,
                          selectedURLs.contains(url), !isRemoved(url) else { continue }
                    result.append(node)
                }
            }
        }
        return result
    }

    private func mark(
        where matches: (SweepCleanupSuggestion) -> Bool,
        isRemoved: (URL) -> Bool
    ) -> Mark {
        var eligibleCount = 0
        var selectedCount = 0
        for suggestion in suggestions where matches(suggestion) {
            for node in suggestion.nodes {
                guard node.canClean, let url = node.url, !isRemoved(url) else { continue }
                eligibleCount += 1
                if selectedURLs.contains(url) {
                    selectedCount += 1
                }
            }
        }

        guard eligibleCount > 0, selectedCount > 0 else { return .none }
        return selectedCount == eligibleCount ? .all : .some
    }

    private func totals(
        where matches: (SweepCleanupSuggestion) -> Bool,
        selectedOnly: Bool,
        isRemoved: (URL) -> Bool
    ) -> Totals {
        var count = 0
        var allocated: Int64 = 0
        var isLowerBound = false

        for suggestion in suggestions where matches(suggestion) {
            for node in suggestion.nodes {
                if selectedOnly {
                    guard let url = node.url, selectedURLs.contains(url) else { continue }
                }
                if let url = node.url, isRemoved(url) { continue }

                count += 1
                guard let usage = node.usage else {
                    isLowerBound = true
                    continue
                }
                if !node.isComplete {
                    isLowerBound = true
                }
                let size = max(0, usage.allocated)
                let sum = allocated.addingReportingOverflow(size)
                allocated = sum.overflow ? .max : sum.partialValue
            }
        }

        return Totals(count: count, allocated: allocated, isLowerBound: isLowerBound)
    }
}
