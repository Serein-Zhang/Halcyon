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
                PageHeader(
                    page.title, subtitle: String(localized: "开发中"), symbol: page.symbol,
                    tint: page.tint)
                HStack(alignment: .center, spacing: 28) {
                    PlannedTile(symbol: page.symbol, tint: page.tint)
                    VStack(alignment: .leading, spacing: 12) {
                        Text("计划")
                            .font(.app(.caption).weight(.semibold))
                            .foregroundStyle(page.tint)
                            .padding(.horizontal, 10)
                            .padding(.vertical, 3)
                            .background(Capsule().fill(page.tint.opacity(0.12)))
                        Text(summary)
                            .font(.app(.body))
                            .lineSpacing(3)
                            .fixedSize(horizontal: false, vertical: true)
                        Label {
                            Text("完成前这里不会读取或改动任何内容。")
                        } icon: {
                            Image(systemName: "eye.slash")
                        }
                        .font(.app(.caption))
                        .foregroundStyle(.secondary)
                        .padding(.top, 2)
                    }
                    .frame(maxWidth: 560, alignment: .leading)
                    Spacer(minLength: 0)
                }
                .padding(28)
                .frame(maxWidth: .infinity, alignment: .leading)
                .instrumentCard()
            }
            .padding(Theme.pagePadding)
        }
    }
}

/// The module's tile in a dashed outline: a place kept for something not built yet.
private struct PlannedTile: View {
    let symbol: String
    let tint: Color

    var body: some View {
        IconTile(symbol, tint: tint, size: 60)
            .padding(14)
            .background(
                RoundedRectangle(cornerRadius: 26, style: .continuous)
                    .fill(tint.opacity(0.06))
            )
            .overlay(
                RoundedRectangle(cornerRadius: 26, style: .continuous)
                    .strokeBorder(
                        tint.opacity(0.35), style: StrokeStyle(lineWidth: 1.2, dash: [5, 4]))
            )
            .accessibilityHidden(true)
    }
}
