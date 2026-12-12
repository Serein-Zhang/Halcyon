import Foundation
import Testing

@testable import HalcyonCore
@testable import HalcyonPlatform
@testable import HalcyonApp

@Suite struct SweepLevelListTests {
    private let parentURL = URL(fileURLWithPath: "/sweep-level-list", isDirectory: true)

    private func item(_ name: String, allocated: Int64?, kind: SweepNode.Kind = .file) -> SweepNode {
        let usage = allocated.map { SweepUsage(allocated: $0, logical: $0) }
        return SweepNode(
            id: .item(parentURL.appendingPathComponent(name)), name: name, kind: kind,
            usage: usage, isComplete: true, itemCount: 1, safety: .safe)
    }

    private func layout(mapItems: [SweepNode], undrawn: [SweepNode] = []) -> SweepLevelLayout {
        SweepLevelLayout(mapItems: mapItems, folded: [], undrawn: undrawn)
    }

    private func rows(
        _ layout: SweepLevelLayout, restExpanded: Bool = false,
        itemLimit: Int = SweepLevelRows.pageSize,
        restChildLimit: Int = SweepLevelRows.pageSize
    ) -> SweepLevelRows {
        SweepLevelRows.make(
            layout: layout, restExpanded: restExpanded,
            page: .init(itemLimit: itemLimit, restChildLimit: restChildLimit))
    }

    private func listedNodes(in rows: SweepLevelRows) -> [SweepNode] {
        rows.elements.compactMap { element in
            switch element {
            case .item(let node), .folded(let node, _, _): node
            case .moreRestChildren, .moreItems: nil
            }
        }
    }

    @Test func emptyLevelProducesNoRows() {
        let result = rows(layout(mapItems: []))

        #expect(result.itemCount == 0)
        #expect(result.isEmpty)
        #expect(result.elements.isEmpty)
    }

    @Test func exactlyOnePageHasNoMoreButton() {
        let items = (0..<SweepLevelRows.pageSize).map {
            item("item-\($0)", allocated: Int64($0 + 1))
        }
        let result = rows(layout(mapItems: items))

        #expect(result.itemCount == SweepLevelRows.pageSize)
        #expect(result.count == SweepLevelRows.pageSize)
        #expect(result.elements.last?.id != .moreItems)
    }

    @Test func onePagePlusOneShowsMoreAndSecondPageContainsTheRemainder() {
        let items = (0...SweepLevelRows.pageSize).map {
            item("item-\($0)", allocated: Int64($0 + 1))
        }
        let currentLayout = layout(mapItems: items)
        let firstPage = rows(currentLayout)
        let secondPage = rows(currentLayout, itemLimit: SweepLevelRows.pageSize * 2)

        #expect(firstPage.itemCount == SweepLevelRows.pageSize + 1)
        #expect(firstPage.count == SweepLevelRows.pageSize + 1)
        #expect(firstPage.elements.last?.id == .moreItems)
        #expect(secondPage.count == SweepLevelRows.pageSize + 1)
        #expect(secondPage.elements.last?.id != .moreItems)
    }

    @Test func unknownSizesFollowKnownSizesWithoutBecomingZero() {
        let measured = item("measured", allocated: 10)
        let zero = item("zero", allocated: 0)
        let unknown = item("unknown", allocated: nil)
        let result = rows(layout(mapItems: [measured], undrawn: [unknown, zero]))
        let listed = listedNodes(in: result)

        #expect(listed.map(\.id) == [measured.id, zero.id, unknown.id])
        #expect(zero.usage?.allocated == 0)
        #expect(unknown.usage == nil)
        #expect(listed.last?.usage == nil)
    }

    @Test func allUnknownSizesRemainListedAndUnknown() {
        let laterName = item("zeta", allocated: nil)
        let earlierName = item("alpha", allocated: nil)
        let result = rows(layout(mapItems: [], undrawn: [laterName, earlierName]))
        let listed = listedNodes(in: result)

        #expect(listed.map(\.id) == [earlierName.id, laterName.id])
        #expect(listed.allSatisfy { $0.usage == nil })
    }

    @Test func expandedRestChildrenAreGroupedAfterTheirAggregate() {
        let smaller = item("smaller", allocated: 4)
        let larger = item("larger", allocated: 12)
        let rest = SweepNode(
            id: .aggregate(parent: parentURL), name: "", kind: .aggregate,
            usage: SweepUsage(allocated: 16, logical: 16), isComplete: true,
            itemCount: 2, directItemCount: 2, children: [smaller, larger], safety: .safe)
        let result = rows(layout(mapItems: [rest]), restExpanded: true)

        #expect(result.elements.map(\.id) == [
            .item(rest.id), .folded(larger.id), .folded(smaller.id)
        ])
        if case .folded(_, parent: let parent, startsGroup: let startsGroup) = result.elements[1] {
            #expect(parent == rest.id)
            #expect(startsGroup)
        } else {
            #expect(Bool(false))
        }
    }

    @Test func emptyRestAggregateDoesNotProduceExpansionRows() {
        let rest = SweepNode(
            id: .aggregate(parent: parentURL), name: "", kind: .aggregate,
            usage: SweepUsage(allocated: 0, logical: 0), isComplete: true,
            itemCount: 0, directItemCount: 0, children: [], safety: .safe)
        let result = rows(layout(mapItems: [rest]), restExpanded: true)

        #expect(result.itemCount == 1)
        #expect(result.count == 1)
        #expect(result.elements.first?.id == .item(rest.id))
        #expect(result.restChildCount == 0)
    }
}
