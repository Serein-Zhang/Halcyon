import Foundation
import Testing

@testable import HalcyonApp

/// Rows never end in an empty slot and stay as even as the width allows.
@Suite struct OverviewReadoutGridTests {
    @Test func defaultFiveReadoutsSpanOneRowWideAndThreeThenTwoNarrow() {
        #expect(OverviewReadoutGrid.rows(count: 5, width: 912) == [5])
        #expect(OverviewReadoutGrid.rows(count: 5, width: 632) == [3, 2])
    }

    @Test func extraReadoutsBalanceRowsInsteadOfLeavingOrphans() {
        #expect(OverviewReadoutGrid.rows(count: 8, width: 912) == [4, 4])
        #expect(OverviewReadoutGrid.rows(count: 6, width: 912) == [3, 3])
        #expect(OverviewReadoutGrid.rows(count: 7, width: 912) == [4, 3])
        #expect(OverviewReadoutGrid.rows(count: 8, width: 632) == [3, 3, 2])
        #expect(OverviewReadoutGrid.rows(count: 4, width: 632) == [2, 2])
    }

    /// A tile that needs 158 points (a long English title plus padding) cannot share a 712-point
    /// row five ways, so the row folds to three and two instead of clipping.
    @Test func tilesThatCannotFitFoldBeforeTheWidthBreakpoint() {
        #expect(OverviewReadoutGrid.rows(count: 5, width: 712, minimumItemWidth: 158) == [3, 2])
        #expect(OverviewReadoutGrid.rows(count: 5, width: 912, minimumItemWidth: 158) == [5])
        #expect(OverviewReadoutGrid.rows(count: 3, width: 340, minimumItemWidth: 158) == [2, 1])
        #expect(OverviewReadoutGrid.rows(count: 3, width: 300, minimumItemWidth: 158) == [1, 1, 1])
    }

    @Test func everyReadoutIsPlacedExactlyOnce() {
        for count in 0...12 {
            for width in [CGFloat(400), 632, 712, 1120] {
                let rows = OverviewReadoutGrid.rows(count: count, width: width)
                #expect(rows.reduce(0, +) == count)
                #expect(rows.allSatisfy { $0 > 0 && $0 <= (width >= 712 ? 5 : 3) })
            }
        }
    }
}
