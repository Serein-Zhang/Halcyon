import HalcyonUI
import SwiftUI

struct SweepWorkspaceSwitcher: View {
    @Binding var workspace: SweepWorkspace

    var body: some View {
        CategoryTabs(
            String(localized: "拂尘工作区"),
            iconOptions: [
                .init(String(localized: "浏览"), value: .browse, symbol: "square.grid.2x2"),
                .init(String(localized: "智能清理"), value: .smartClean, symbol: "sparkles"),
                .init(String(localized: "重复内容"), value: .duplicates, symbol: "square.on.square"),
            ],
            selection: $workspace)

    }
}
