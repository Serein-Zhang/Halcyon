import HalcyonPlatform
import HalcyonUI
import SwiftUI

struct SweepJunkFilterBar: View {
    @ObservedObject var junk: SweepJunkModel
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    private var searchTextBinding: Binding<String> {
        Binding(
            get: { junk.query.searchText },
            set: { junk.query.searchText = $0 })
    }

    private var scopeBinding: Binding<SweepJunkQuery.Scope> {
        Binding(
            get: { junk.query.scope },
            set: { junk.query.scope = $0 })
    }

    private var arrangementBinding: Binding<SweepJunkQuery.Arrangement> {
        Binding(
            get: { junk.query.arrangement },
            set: { junk.query.arrangement = $0 })
    }

    private var hasBatchActions: Bool {
        junk.query.isNarrowing || junk.query.category != nil || junk.selectionSummary.total.count > 0
    }

    var body: some View {
        let browse = junk.browse
        let summary = junk.selectionSummary

        VStack(alignment: .leading, spacing: DesignTokens.Spacing.x2) {
            ViewThatFits(in: .horizontal) {
                horizontalFilterRow
                stackedFilterRow
            }

            batchSelectionRow(browse: browse, summary: summary)

            if summary.visibleConfirmCount > 0 {
                Text(String(localized: "其中 \(summary.visibleConfirmCount) 项需逐项确认，不会被批量勾选"))
                    .font(DesignTokens.TypeSize.metadataFont.monospacedDigit())
                    .foregroundStyle(DesignTokens.Colors.textTertiary)
                    .fixedSize(horizontal: false, vertical: true)
            }

            if summary.visibleUnavailableCount > 0 {
                Text(String(localized: "其中 \(summary.visibleUnavailableCount) 项暂不可清理或只读，不会被勾选或处理"))
                    .font(DesignTokens.TypeSize.metadataFont.monospacedDigit())
                    .foregroundStyle(DesignTokens.Colors.textTertiary)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
        .transaction { transaction in
            if reduceMotion { transaction.animation = nil }
        }
    }

    private var horizontalFilterRow: some View {
        HStack(spacing: DesignTokens.Spacing.x2) {
            searchField
            scopeControl
            arrangementControl
        }
    }

    private var stackedFilterRow: some View {
        VStack(alignment: .leading, spacing: DesignTokens.Spacing.x2) {
            searchField
            scopeAndArrangement
        }
    }

    private var scopeAndArrangement: some View {
        ViewThatFits(in: .horizontal) {
            HStack(spacing: DesignTokens.Spacing.x2) {
                scopeControl
                arrangementControl
            }
            VStack(alignment: .leading, spacing: DesignTokens.Spacing.x2) {
                scopeControl
                arrangementControl
            }
        }
    }

    private var scopeControl: some View {
        SegmentedControl(
            String(localized: "范围"),
            options: SweepJunkQuery.Scope.allCases.map { .init($0.title, value: $0) },
            selection: scopeBinding)
    }

    private var arrangementControl: some View {
        SelectMenu(
            String(localized: "排列"),
            selection: arrangementBinding,
            options: SweepJunkQuery.Arrangement.allCases.map { .init($0.title, value: $0) })
            .controlSize(.small)
    }

    private var searchField: some View {
        SweepJunkSearchField(text: searchTextBinding)
    }

    private func batchSelectionRow(
        browse: SweepJunkBrowse, summary: SweepJunkSelectionSummary
    ) -> some View {
        ViewThatFits(in: .horizontal) {
            HStack(alignment: .center, spacing: DesignTokens.Spacing.x2) {
                selectionCheckbox(summary: summary)
                selectionMetadata(browse: browse, summary: summary)
                    .layoutPriority(1)
                Spacer(minLength: DesignTokens.Spacing.x2)
                batchActions
            }

            VStack(alignment: .leading, spacing: DesignTokens.Spacing.x1) {
                HStack(alignment: .center, spacing: DesignTokens.Spacing.x2) {
                    selectionCheckbox(summary: summary)
                    selectionMetadata(browse: browse, summary: summary)
                        .layoutPriority(1)
                }
                if hasBatchActions {
                    HStack {
                        Spacer(minLength: 0)
                        batchActions
                    }
                }
            }
        }
    }

    private func selectionCheckbox(summary: SweepJunkSelectionSummary) -> some View {
        SweepJunkCheckbox(
            mark: summary.visibleMark,
            label: String(localized: "勾选当前结果"),
            isDisabled: junk.isBusy
                || (summary.visibleBulkSelectableCount == 0 && summary.visibleMark == .none)
        ) { selected in
            junk.setSelectedVisible(selected)
        }
        .accessibilityLabel(String(localized: "勾选当前结果"))
    }

    private func selectionMetadata(
        browse: SweepJunkBrowse, summary: SweepJunkSelectionSummary
    ) -> some View {
        Text(String(localized: "当前结果 \(browse.visibleCount) 项 · \(SweepJunkFormat.totals(browse.visibleTotals)) · 已勾选 \(summary.visible.count) 项"))
            .font(DesignTokens.TypeSize.metadataFont.monospacedDigit())
            .foregroundStyle(DesignTokens.Colors.textSecondary)
            .fixedSize(horizontal: false, vertical: true)
    }

    @ViewBuilder
    private var batchActions: some View {
        if junk.query.isNarrowing || junk.query.category != nil {
            Button {
                junk.resetFilters()
            } label: {
                Text(String(localized: "清除筛选"))
            }
            .buttonStyle(QuietButtonStyle())
            .frame(minHeight: 28)
            .accessibilityLabel(String(localized: "清除筛选"))
        }

        if junk.selectionSummary.total.count > 0 {
            Button {
                junk.clearSelection()
            } label: {
                Text(String(localized: "取消全部勾选"))
            }
            .buttonStyle(QuietButtonStyle())
            .frame(minHeight: 28)
            .disabled(junk.isBusy)
            .help(String(localized: "包括不在当前结果中的项目"))
            .accessibilityLabel(String(localized: "取消全部勾选"))
            .accessibilityHint(String(localized: "包括不在当前结果中的项目"))
        }
    }
}

private struct SweepJunkSearchField: View {
    @Binding var text: String
    @FocusState private var isFocused: Bool

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: DesignTokens.Corner.control, style: .continuous)

        HStack(spacing: DesignTokens.Spacing.x1) {
            Image(systemName: "magnifyingglass")
                .font(.system(size: 12, weight: .medium))
                .foregroundStyle(DesignTokens.Colors.textTertiary)
                .accessibilityHidden(true)

            TextField(
                "", text: $text,
                prompt: Text(String(localized: "搜索名称、路径或应用")))
                .textFieldStyle(.plain)
                .focused($isFocused)
                .accessibilityLabel(String(localized: "搜索垃圾项目"))

            if !text.isEmpty {
                Button {
                    text = ""
                } label: {
                    Image(systemName: "xmark.circle.fill")
                        .foregroundStyle(DesignTokens.Colors.textTertiary)
                }
                .buttonStyle(.plain)
                .help(String(localized: "清除搜索"))
                .accessibilityLabel(String(localized: "清除搜索"))
            }
        }
        .padding(.horizontal, DesignTokens.Spacing.x2)
        .frame(minWidth: 180, maxWidth: 260, minHeight: 30, maxHeight: 30)
        .background(DesignTokens.Colors.surfaceRaised, in: shape)
        .overlay {
            shape.strokeBorder(
                DesignTokens.Colors.accentFill.opacity(isFocused ? 0.7 : 0),
                lineWidth: DesignTokens.Focus.ringWidth)
        }
    }
}
