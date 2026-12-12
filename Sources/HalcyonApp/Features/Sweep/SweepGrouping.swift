import Foundation
import HalcyonCore

enum SweepGroupingMode: Hashable, Sendable {
    case owner
    case category
}

struct SweepGroup: Identifiable, Equatable, Sendable {
    enum Key: Hashable, Sendable {
        case owner(String)
        case category(SweepCategory)
    }

    let id: Key
    let title: String
    let owner: SweepOwner?
    let category: SweepCategory?
    let nodes: [SweepNode]
    let duplicateNames: Set<String>
    let allocated: Int64
    let isLowerBound: Bool
    let unknownCount: Int
    let hasResetApplicationState: Bool
    let hasIncompleteNodes: Bool
    let isProtectedReadOnly: Bool
}

enum SweepGroupMapItem: Equatable, Sendable {
    case group(index: Int)
    case rest
}

struct SweepGroupMapInput: Equatable, Sendable {
    let items: [SweepGroupMapItem]
    let foldedRange: Range<Int>?
    let foldedIDs: Set<SweepGroup.Key>
    let measuredCount: Int
    let restAllocated: Int64
    let restIsLowerBound: Bool
    let groupIndexByID: [SweepGroup.Key: Int]
    let layoutWeights: [Double]
}

struct SweepGroupingResult: Equatable, Sendable {
    let groups: [SweepGroup]
    let groupIDs: [SweepGroup.Key]
    let map: SweepGroupMapInput
}

enum SweepGrouping {
    static let tileLimit = 12

    static func byOwner(_ root: SweepNode) -> [SweepGroup] {
        compute(root: root, mode: .owner).groups
    }

    static func byCategory(_ root: SweepNode) -> [SweepGroup] {
        compute(root: root, mode: .category).groups
    }

    /// Synchronous entry point for isolated performance measurements and screenshot prewarming.
    static func compute(root: SweepNode, mode: SweepGroupingMode) -> SweepGroupingResult {
        compute(root: root, mode: mode, isCancelled: { false })!
    }

    static func compute(
        root: SweepNode, mode: SweepGroupingMode, isCancelled: @Sendable () -> Bool
    ) -> SweepGroupingResult? {
        var ownerBuckets: [String: (SweepOwner, [SweepNode])] = [:]
        var categoryBuckets: [SweepCategory: [SweepNode]] = [:]
        var seenURLs: Set<URL> = []

        let completed = walk(root, isCancelled: isCancelled) { node in
            switch mode {
            case .owner:
                guard case .item = node.id, let owner = node.owner, let url = node.url else { return false }
                guard seenURLs.insert(url.standardizedFileURL).inserted else { return true }
                if ownerBuckets[owner.identifier] == nil {
                    ownerBuckets[owner.identifier] = (owner, [])
                }
                ownerBuckets[owner.identifier]?.1.append(node)
                return true
            case .category:
                guard case .item = node.id, node.category != .other, let url = node.url else { return false }
                guard seenURLs.insert(url.standardizedFileURL).inserted else { return true }
                categoryBuckets[node.category, default: []].append(node)
                return true
            }
        }
        guard completed, !isCancelled() else { return nil }

        var groups: [SweepGroup] = []
        switch mode {
        case .owner:
            groups.reserveCapacity(ownerBuckets.count)
            for (identifier, bucket) in ownerBuckets {
                guard !isCancelled(),
                      let group = makeGroup(
                        id: .owner(identifier), title: bucket.0.name, owner: bucket.0,
                        category: nil, nodes: bucket.1, isCancelled: isCancelled)
                else { return nil }
                groups.append(group)
            }
        case .category:
            groups.reserveCapacity(categoryBuckets.count)
            for (category, nodes) in categoryBuckets {
                guard !isCancelled(),
                      let group = makeGroup(
                        id: .category(category), title: category.title, owner: nil,
                        category: category, nodes: nodes, isCancelled: isCancelled)
                else { return nil }
                groups.append(group)
            }
        }
        guard !isCancelled() else { return nil }
        groups.sort(by: groupOrder)
        guard !isCancelled() else { return nil }
        guard let map = makeMapInput(for: groups, isCancelled: isCancelled) else { return nil }
        let groupIDs = groups.map(\.id)
        return SweepGroupingResult(groups: groups, groupIDs: groupIDs, map: map)
    }

    static func categoryBreakdown(of node: SweepNode) -> [(category: SweepCategory, allocated: Int64?)] {
        var categories: Set<SweepCategory> = []
        var totals: [SweepCategory: Int64] = [:]
        for child in node.children where child.kind != .aggregate {
            categories.insert(child.category)
            guard let amount = child.usage?.allocated else { continue }
            let (sum, overflow) = totals[child.category, default: 0].addingReportingOverflow(amount)
            totals[child.category] = overflow ? .max : sum
        }
        return categories.map { (category: $0, allocated: totals[$0]) }.sorted { left, right in
            switch (left.allocated, right.allocated) {
            case let (leftAmount?, rightAmount?) where leftAmount != rightAmount:
                return leftAmount > rightAmount
            case (.some, .none):
                return true
            case (.none, .some):
                return false
            default:
                let titleOrder = left.category.title.localizedStandardCompare(right.category.title)
                if titleOrder != .orderedSame { return titleOrder == .orderedAscending }
                return stringOrder(left.category.rawValue, right.category.rawValue)
            }
        }
    }

    private struct WalkFrame {
        let nodes: [SweepNode]
        var index: Int
    }

    private static func walk(
        _ root: SweepNode, isCancelled: @Sendable () -> Bool, consume: (SweepNode) -> Bool
    ) -> Bool {
        var frames = [WalkFrame(nodes: root.children, index: 0)]
        var visited = 0
        while !frames.isEmpty {
            if visited & 63 == 0, isCancelled() { return false }
            let frameIndex = frames.count - 1
            if frames[frameIndex].index == frames[frameIndex].nodes.count {
                frames.removeLast()
                continue
            }
            let nodeIndex = frames[frameIndex].index
            let node = frames[frameIndex].nodes[nodeIndex]
            frames[frameIndex].index += 1
            visited += 1
            guard node.kind != .aggregate else { continue }
            if !consume(node), !node.children.isEmpty {
                frames.append(WalkFrame(nodes: node.children, index: 0))
            }
        }
        return !isCancelled()
    }

    private static func makeGroup(
        id: SweepGroup.Key, title: String, owner: SweepOwner?, category: SweepCategory?,
        nodes: [SweepNode], isCancelled: @Sendable () -> Bool
    ) -> SweepGroup? {
        let sorted = nodes.sorted {
            switch ($0.usage?.allocated, $1.usage?.allocated) {
            case let (left?, right?) where left != right: return left > right
            case (_?, nil): return true
            case (nil, _?): return false
            default: break
            }
            let nameOrder = $0.name.localizedStandardCompare($1.name)
            if nameOrder != .orderedSame { return nameOrder == .orderedAscending }
            return nodeIDOrder($0.id, $1.id)
        }
        guard !isCancelled() else { return nil }

        var total: Int64 = 0
        var unknownCount = 0
        var hasLowerBound = false
        var hasResetApplicationState = false
        var hasIncompleteNodes = false
        var isProtectedReadOnly = !sorted.isEmpty
        var seenDisplayNames: Set<String> = []
        var duplicateNames: Set<String> = []
        seenDisplayNames.reserveCapacity(sorted.count)
        for (index, node) in sorted.enumerated() {
            if index & 63 == 0, isCancelled() { return nil }
            let displayName = node.displayName
            if !seenDisplayNames.insert(displayName).inserted {
                duplicateNames.insert(displayName)
            }
            if let amount = node.usage?.allocated {
                let (next, overflow) = total.addingReportingOverflow(amount)
                total = overflow ? .max : next
            }
            unknownCount += node.usage == nil ? 1 : 0
            hasLowerBound = hasLowerBound || !node.isComplete || node.usage == nil
            hasResetApplicationState = hasResetApplicationState || node.safety == .resetsApplicationState
            hasIncompleteNodes = hasIncompleteNodes || !node.isComplete
            isProtectedReadOnly = isProtectedReadOnly && node.safety == .protectedReadOnly
        }
        return SweepGroup(
            id: id, title: title, owner: owner, category: category, nodes: sorted,
            duplicateNames: duplicateNames,
            allocated: total, isLowerBound: hasLowerBound, unknownCount: unknownCount,
            hasResetApplicationState: hasResetApplicationState,
            hasIncompleteNodes: hasIncompleteNodes, isProtectedReadOnly: isProtectedReadOnly)
    }

    private static func makeMapInput(
        for groups: [SweepGroup], isCancelled: @Sendable () -> Bool
    ) -> SweepGroupMapInput? {
        var groupIndexByID: [SweepGroup.Key: Int] = [:]
        groupIndexByID.reserveCapacity(groups.count)
        for (index, group) in groups.enumerated() {
            if index & 63 == 0, isCancelled() { return nil }
            groupIndexByID[group.id] = index
        }

        let measuredCount = groups.prefix { $0.allocated > 0 }.count
        let foldedRange = measuredCount > tileLimit ? (tileLimit - 1)..<measuredCount : nil
        let visibleCount = foldedRange == nil ? measuredCount : tileLimit - 1
        var items = (0..<visibleCount).map { SweepGroupMapItem.group(index: $0) }
        var foldedIDs: Set<SweepGroup.Key> = []
        var restAllocated: Int64 = 0
        var restIsLowerBound = false
        if let foldedRange {
            foldedIDs.reserveCapacity(foldedRange.count)
            for index in foldedRange {
                if index & 63 == 0, isCancelled() { return nil }
                let group = groups[index]
                foldedIDs.insert(group.id)
                let (sum, overflow) = restAllocated.addingReportingOverflow(group.allocated)
                restAllocated = overflow ? .max : sum
                restIsLowerBound = restIsLowerBound || group.isLowerBound
            }
            items.append(.rest)
            items.sort { left, right in
                let leftAllocated: Int64
                let rightAllocated: Int64
                switch left {
                case .group(let index): leftAllocated = groups[index].allocated
                case .rest: leftAllocated = restAllocated
                }
                switch right {
                case .group(let index): rightAllocated = groups[index].allocated
                case .rest: rightAllocated = restAllocated
                }
                guard leftAllocated == rightAllocated else { return leftAllocated > rightAllocated }
                switch (left, right) {
                case let (.group(leftIndex), .group(rightIndex)):
                    return leftIndex < rightIndex
                case (.group, .rest):
                    return true
                case (.rest, .group):
                    return false
                case (.rest, .rest):
                    return false
                }
            }
        }
        let layoutWeights = items.map { item in
            switch item {
            case .group(let index): Double(groups[index].allocated)
            case .rest: Double(restAllocated)
            }
        }
        return SweepGroupMapInput(
            items: items, foldedRange: foldedRange, foldedIDs: foldedIDs,
            measuredCount: measuredCount, restAllocated: restAllocated,
            restIsLowerBound: restIsLowerBound, groupIndexByID: groupIndexByID,
            layoutWeights: layoutWeights)
    }

    private static func groupOrder(_ left: SweepGroup, _ right: SweepGroup) -> Bool {
        guard left.allocated == right.allocated else { return left.allocated > right.allocated }
        let titleOrder = left.title.localizedStandardCompare(right.title)
        if titleOrder != .orderedSame { return titleOrder == .orderedAscending }
        return groupKeyOrder(left.id, right.id)
    }

    private static func nodeIDOrder(_ left: SweepNode.ID, _ right: SweepNode.ID) -> Bool {
        switch (left, right) {
        case let (.item(leftURL), .item(rightURL)):
            return stringOrder(leftURL.absoluteString, rightURL.absoluteString)
        case let (.aggregate(leftURL), .aggregate(rightURL)):
            return stringOrder(leftURL.absoluteString, rightURL.absoluteString)
        case (.item, .aggregate):
            return true
        case (.aggregate, .item):
            return false
        }
    }

    private static func groupKeyOrder(_ left: SweepGroup.Key, _ right: SweepGroup.Key) -> Bool {
        switch (left, right) {
        case let (.owner(leftID), .owner(rightID)):
            return stringOrder(leftID, rightID)
        case let (.category(leftCategory), .category(rightCategory)):
            return stringOrder(leftCategory.rawValue, rightCategory.rawValue)
        case (.owner, .category):
            return true
        case (.category, .owner):
            return false
        }
    }

    private static func stringOrder(_ left: String, _ right: String) -> Bool {
        left.utf8.lexicographicallyPrecedes(right.utf8)
    }
}
