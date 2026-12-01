import Foundation
import Testing

@testable import HalcyonApp
@testable import HalcyonCore

@Test(arguments: [-1, 1])
func statusItemsMovingSwapsNeighborsAndKeepsFocusedIdentity(_ offset: Int) throws {
    let items: [StatusItemsConfiguration.Item] = [
        .init(kind: .temperature), .init(kind: .fan, fanID: 2), .init(kind: .cpu),
    ]
    let focusedID = items[1].id
    let moved = try #require(StatusItemsOrdering.moving(items, id: focusedID, by: offset))

    #expect(moved[1 + offset].id == focusedID)
    #expect(moved[1] == items[1 + offset])
    #expect(moved[1 - offset] == items[1 - offset])
}

@Test func statusItemsMovingRejectsMovesPastTheListEdges() {
    let items: [StatusItemsConfiguration.Item] = [.init(kind: .temperature), .init(kind: .cpu)]
    #expect(StatusItemsOrdering.moving(items, id: items[0].id, by: -1) == nil)
    #expect(StatusItemsOrdering.moving(items, id: items[1].id, by: 1) == nil)
}

@Test func statusItemsNeighborFindsAdjacentRowsWithoutWrapping() {
    let items: [StatusItemsConfiguration.Item] = [.init(kind: .temperature), .init(kind: .cpu)]
    let first = items[0].id
    let second = items[1].id
    #expect(StatusItemsOrdering.neighbor(of: first, in: items, offset: 1) == second)
    #expect(StatusItemsOrdering.neighbor(of: second, in: items, offset: -1) == first)
    #expect(StatusItemsOrdering.neighbor(of: first, in: items, offset: -1) == nil)
    #expect(StatusItemsOrdering.neighbor(of: second, in: items, offset: 1) == nil)
    #expect(StatusItemsOrdering.neighbor(of: UUID(), in: items, offset: 1) == nil)
}

@Test func statusItemsFocusRingAppearsOnlyOnTheKeyboardFocusedRow() {
    let row = UUID()
    let anotherRow = UUID()
    let cases: [(focusedID: UUID?, keyboardFocused: Bool, visible: Bool)] = [
        (row, true, true), (row, false, false),
        (anotherRow, true, false), (anotherRow, false, false),
        (nil, true, false), (nil, false, false),
    ]
    for (focusedID, keyboardFocused, visible) in cases {
        #expect(StatusItemFocusRing.isVisible(
            focusedID: focusedID, rowID: row, keyboardFocused: keyboardFocused
        ) == visible)
    }
}
