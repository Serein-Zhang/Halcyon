import HalcyonUI
import SwiftUI

struct SweepWorkspaceSwitcher: View {
    @Binding var workspace: SweepWorkspace

    var body: some View {
        CategoryTabs(
            String(localized: "拂尘工作区"),
            iconOptions: [
                .init(String(localized: "垃圾清理"), value: .junk, symbol: "trash"),
                .init(String(localized: "空间透镜"), value: .browse, symbol: "square.grid.2x2"),
                .init(String(localized: "重复内容"), value: .duplicates, symbol: "square.on.square"),
                .init(String(localized: "性能加速"), value: .boost, symbol: "speedometer"),
            ],
            selection: $workspace)
    }
}
