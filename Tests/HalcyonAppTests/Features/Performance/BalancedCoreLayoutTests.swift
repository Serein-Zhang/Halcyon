import SwiftUI
import Testing

@testable import HalcyonApp

@Suite
@MainActor
struct BalancedCoreLayoutTests {
    @Test
    func tenCoresUseFiveColumnsAtBothWindowWidths() {
        let layout = BalancedCoreLayout()
        // Window minus 220 pt sidebar, 48 pt page margins and 36 pt card padding.
        #expect(layout.columnCount(for: 10, width: 876) == 5)
        #expect(layout.columnCount(for: 10, width: 596) == 5)
    }

    @Test(arguments: [0, 1, 2, 6, 8, 10, 12, 16, 24, 32])
    func columnsRespectAvailableWidthAndBalanceRows(count: Int) {
        let layout = BalancedCoreLayout()
        for width: CGFloat in [104, 224, 556, 596, 876, 1084] {
            let columns = layout.columnCount(for: count, width: width)
            let capacity = max(1, Int((width + layout.spacing) / (layout.minimumWidth + layout.spacing)))
            #expect(columns >= 1)
            #expect(columns <= capacity)
            if count > 0 {
                #expect(columns <= count)
                let rows = (count + columns - 1) / columns
                #expect(rows == (count + capacity - 1) / capacity)
            }
        }
    }
}
