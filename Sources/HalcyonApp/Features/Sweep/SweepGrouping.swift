import Foundation
import HalcyonCore

struct SweepGroup: Identifiable {
    enum Key: Hashable { case owner(String), category(SweepCategory) }
    let id: Key
    let title: String
    let owner: SweepOwner?
    let category: SweepCategory?
    let nodes: [SweepNode]
    let allocated: Int64
    let isLowerBound: Bool
    let unknownCount: Int
}

enum SweepGrouping {
    static func byOwner(_ root: SweepNode) -> [SweepGroup] {
        var buckets: [String: (SweepOwner, [SweepNode])] = [:]
        walk(root.children) { node in
            guard case .item = node.id, let owner = node.owner else { return false }
            if buckets[owner.identifier] == nil { buckets[owner.identifier] = (owner, []) }
            buckets[owner.identifier]?.1.append(node)
            return true
        }
        return buckets.map { key, bucket in
            makeGroup(id: .owner(key), title: bucket.0.name, owner: bucket.0, category: nil, nodes: bucket.1)
        }.sorted(by: groupOrder)
    }

    static func byCategory(_ root: SweepNode) -> [SweepGroup] {
        var buckets: [SweepCategory: [SweepNode]] = [:]
        walk(root.children) { node in
            guard case .item = node.id else { return false }
            if node.category == .other { return false }
            buckets[node.category, default: []].append(node)
            return true
        }
        return buckets.map { category, nodes in
            makeGroup(id: .category(category), title: category.title, owner: nil, category: category, nodes: nodes)
        }.sorted(by: groupOrder)
    }

    static func categoryBreakdown(of node: SweepNode) -> [(category: SweepCategory, allocated: Int64)] {
        var totals: [SweepCategory: Int64] = [:]
        for child in node.children where child.kind != .aggregate {
            guard let amount = child.usage?.allocated else { continue }
            let (sum, overflow) = totals[child.category, default: 0].addingReportingOverflow(amount)
            totals[child.category] = overflow ? .max : sum
        }
        return totals.map { (category: $0.key, allocated: $0.value) }
            .sorted { $0.allocated == $1.allocated ? $0.category.title < $1.category.title : $0.allocated > $1.allocated }
    }

    private static func walk(_ nodes: [SweepNode], consume: (SweepNode) -> Bool) {
        for node in nodes where node.kind != .aggregate {
            if !consume(node) { walk(node.children, consume: consume) }
        }
    }
    private static func makeGroup(
        id: SweepGroup.Key, title: String, owner: SweepOwner?, category: SweepCategory?, nodes: [SweepNode]
    ) -> SweepGroup {
        let sorted = nodes.sorted {
            switch ($0.usage?.allocated, $1.usage?.allocated) {
            case let (left?, right?): return left == right ? $0.name.localizedStandardCompare($1.name) == .orderedAscending : left > right
            case (_?, nil): return true
            case (nil, _?): return false
            case (nil, nil): return $0.name.localizedStandardCompare($1.name) == .orderedAscending
            }
        }
        let total = sorted.reduce(Int64(0)) { sum, node in
            let (next, overflow) = sum.addingReportingOverflow(node.usage?.allocated ?? 0)
            return overflow ? .max : next
        }
        return SweepGroup(id: id, title: title, owner: owner, category: category, nodes: sorted, allocated: total,
                          isLowerBound: sorted.contains { !$0.isComplete || $0.usage == nil },
                          unknownCount: sorted.filter { $0.usage == nil }.count)
    }
    private static func groupOrder(_ left: SweepGroup, _ right: SweepGroup) -> Bool {
        left.allocated == right.allocated ? left.title.localizedStandardCompare(right.title) == .orderedAscending : left.allocated > right.allocated
    }
}
