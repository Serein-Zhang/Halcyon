import HalcyonUI
import SwiftUI

struct SweepWorkspaceSwitcher: View {
    @Binding var workspace: SweepWorkspace

    var body: some View {
        CategoryTabs(
            String(localized: "拂尘工作区"),
            iconOptions: [
                .init(String(localized: "缓存与残留"), value: .junk, symbol: "trash"),
                .init(String(localized: "磁盘图谱"), value: .browse, symbol: "square.grid.2x2"),
                .init(String(localized: "副本比对"), value: .duplicates, symbol: "square.on.square"),
                .init(String(localized: "应用负载"), value: .boost, symbol: "speedometer"),
            ],
            selection: $workspace)
    }
}
