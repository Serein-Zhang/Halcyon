import HalcyonCore
import HalcyonUI
import SwiftUI

struct OverviewCustomizePopover: View {
    @Binding var layout: OverviewLayoutConfiguration
    let enabledModules: Set<AppModule>

    var body: some View {
        VStack(alignment: .leading, spacing: DesignTokens.Spacing.x4) {
            HStack(alignment: .firstTextBaseline) {
                Text("自定义概览")
                    .font(DesignTokens.TypeSize.cardTitleFont)
                    .foregroundStyle(DesignTokens.Colors.textPrimary)
                Spacer(minLength: 12)
                Button("恢复默认") {
                    layout = .standard
                }
                .buttonStyle(QuietButtonStyle(isLink: true))
                .font(DesignTokens.TypeSize.metadataFont)
                .disabled(layout == .standard)
            }
            ScrollView {
                VStack(alignment: .leading, spacing: DesignTokens.Spacing.x4) {
                    section(
                        title: String(localized: "关键读数"),
                        items: orderedMetrics,
                        isSelected: { layout.metrics.contains($0) },
                        titleOf: \.title,
                        moduleOf: \.module,
                        selectedCount: layout.metrics.count,
                        selectedIndex: { layout.metrics.firstIndex(of: $0) },
                        toggle: { layout.toggleMetric($0) },
                        move: { layout.moveMetric($0, offset: $1) })
                    HairlineDivider()
                    section(
                        title: String(localized: "底部摘要"),
                        items: orderedSummaries,
                        isSelected: { layout.summaries.contains($0) },
                        titleOf: \.title,
                        moduleOf: \.module,
                        selectedCount: layout.summaries.count,
                        selectedIndex: { layout.summaries.firstIndex(of: $0) },
                        toggle: { layout.toggleSummary($0) },
                        move: { layout.moveSummary($0, offset: $1) })
                }
            }
            .frame(maxHeight: 360)
        }
        .padding(16)
        .frame(width: 310)
        .background(DesignTokens.Colors.surface)
    }

    private var orderedMetrics: [OverviewMetricKind] {
        layout.metrics + OverviewMetricKind.allCases.filter { !layout.metrics.contains($0) }
    }

    private var orderedSummaries: [OverviewSummaryKind] {
        layout.summaries + OverviewSummaryKind.allCases.filter { !layout.summaries.contains($0) }
    }

    private func section<Item: Identifiable & Equatable>(
        title: String,
        items: [Item],
        isSelected: @escaping (Item) -> Bool,
        titleOf: KeyPath<Item, String>,
        moduleOf: KeyPath<Item, AppModule>,
        selectedCount: Int,
        selectedIndex: @escaping (Item) -> Int?,
        toggle: @escaping (Item) -> Void,
        move: @escaping (Item, Int) -> Void
    ) -> some View {
        VStack(alignment: .leading, spacing: DesignTokens.Spacing.x2) {
            Text(title)
                .font(DesignTokens.TypeSize.metadataFont)
                .foregroundStyle(DesignTokens.Colors.textTertiary)
            VStack(spacing: DesignTokens.Spacing.x1) {
                ForEach(items) { item in
                    let selected = isSelected(item)
                    let moduleEnabled = enabledModules.contains(item[keyPath: moduleOf])
                    let index = selectedIndex(item)
                    HStack(spacing: 8) {
                        Button {
                            toggle(item)
                        } label: {
                            HStack(spacing: 8) {
                                Image(systemName: selected ? "checkmark.square.fill" : "square")
                                    .font(.system(size: 13))
                                    .foregroundStyle(
                                        selected
                                            ? DesignTokens.Colors.accentFill
                                            : DesignTokens.Colors.textTertiary)
                                Text(item[keyPath: titleOf])
                                    .font(DesignTokens.TypeSize.bodyFont)
                                    .foregroundStyle(
                                        moduleEnabled
                                            ? DesignTokens.Colors.textPrimary
                                            : DesignTokens.Colors.textTertiary)
                                if !moduleEnabled {
                                    Text("模块已关")
                                        .font(DesignTokens.TypeSize.metadataFont)
                                        .foregroundStyle(DesignTokens.Colors.textTertiary)
                                }
                                Spacer(minLength: 0)
                            }
                            .padding(.vertical, 4)
                            .contentShape(Rectangle())
                        }
                        .buttonStyle(QuietButtonStyle())
                        if let index {
                            HStack(spacing: 2) {
                                Button {
                                    move(item, -1)
                                } label: {
                                    Image(systemName: "chevron.up")
                                        .font(.system(size: 10, weight: .semibold))
                                        .frame(width: 20, height: 20)
                                }
                                .disabled(index == 0)
                                .help("上移")
                                .accessibilityLabel(Text("上移 \(item[keyPath: titleOf])"))
                                Button {
                                    move(item, 1)
                                } label: {
                                    Image(systemName: "chevron.down")
                                        .font(.system(size: 10, weight: .semibold))
                                        .frame(width: 20, height: 20)
                                }
                                .disabled(index + 1 >= selectedCount)
                                .help("下移")
                                .accessibilityLabel(Text("下移 \(item[keyPath: titleOf])"))
                            }
                            .foregroundStyle(DesignTokens.Colors.textSecondary)
                            .buttonStyle(QuietButtonStyle())
                        }
                    }
                }
            }
        }
    }
}
