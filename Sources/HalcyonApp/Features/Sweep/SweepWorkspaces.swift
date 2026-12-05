import HalcyonCore
import SwiftUI

/// 扫描完成后拂尘可切换的工作区。切换控件的样式与位置由 `SweepView` 决定；
/// 「浏览」由 `SweepExplorer` 负责，「智能清理」与「重复内容」由下面两个视图负责。
enum SweepWorkspace: String, CaseIterable, Hashable {
    case browse, smartClean, duplicates
}

/// 智能清理与重复内容的状态，挂在 `SweepViewModel.features` 上，切换工作区时不丢失。
@MainActor
final class SweepFeaturesModel: ObservableObject {}

/// 智能清理工作区。
struct SweepSmartCleanWorkspace: View {
    @ObservedObject var model: SweepViewModel
    let result: SweepScanResult

    var body: some View {
        SweepSuggestionsCard(model: model)
    }
}

/// 重复内容工作区。
struct SweepDuplicatesWorkspace: View {
    @ObservedObject var model: SweepViewModel
    let result: SweepScanResult

    var body: some View {
        Label(String(localized: "重复内容"), systemImage: "square.on.square")
            .foregroundStyle(.secondary)
    }
}
