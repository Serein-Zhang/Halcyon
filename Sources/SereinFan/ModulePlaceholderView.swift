import HalcyonUI
import SwiftUI

/// A planned module that is not built yet. It only describes the plan: no buttons, no switches,
/// and nothing is read or changed.
struct ModulePlaceholderView: View {
    let page: SidebarPage
    let summary: String

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: Theme.sectionSpacing) {
                PageHeader(page.title, subtitle: String(localized: "开发中"))
                VStack(alignment: .leading, spacing: 12) {
                    CardHeader(String(localized: "计划"), symbol: page.symbol)
                    Text(summary)
                        .font(.app(.callout))
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                    Text("完成前这里不会读取或改动任何内容。")
                        .font(.app(.caption))
                        .foregroundStyle(.secondary)
                }
                .padding(20)
                .frame(maxWidth: .infinity, alignment: .leading)
                .instrumentCard()
            }
            .padding(Theme.pagePadding)
        }
    }
}
