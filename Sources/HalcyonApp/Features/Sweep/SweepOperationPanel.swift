import AppKit
import HalcyonCore
import HalcyonUI
import SwiftUI

struct SweepOperationPanel: View {
    @ObservedObject var model: SweepViewModel
    let service: any SweepService

    @State private var showsAllCompleted = false
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        Group {
            if let result = model.batchResult {
                DesignCard(hoverable: false) {
                    header(for: result)
                } content: {
                    resultContent(result)
                } footer: {
                    if model.scanResult != nil {
                        Text("扫描结果不会自动刷新，已移除的项目已在图中标出；重新扫描可得到最新占用。")
                            .font(DesignTokens.TypeSize.metadataFont)
                            .foregroundStyle(DesignTokens.Colors.textSecondary)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                }
            } else {
                EmptyView()
            }
        }
    }

    private func header(for result: SweepBatchResult) -> some View {
        let recoverySummary = model.trashRecoverySummary
        let hasUndo = canUndo(result)
        let hasUnfinished = hasUnfinishedItems(in: result)
        let partiallyDeletedCount = result.items.compactMap(\.partialDeletedCount).reduce(0, +)

        return HStack(alignment: .top, spacing: DesignTokens.Spacing.x2) {
            Image(systemName: hasUnfinished ? "exclamationmark.triangle.fill" : completionSymbol)
                .foregroundStyle(
                    hasUnfinished
                        ? DesignTokens.Colors.statusAttention : DesignTokens.Colors.textSecondary
                )
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: DesignTokens.Spacing.x1) {
                Text(completionTitle(for: result))
                    .font(DesignTokens.TypeSize.cardTitleFont)
                    .foregroundStyle(DesignTokens.Colors.textPrimary)
                Text(completionSize(for: result))
                    .font(DesignTokens.TypeSize.metadataFont.monospacedDigit())
                    .foregroundStyle(DesignTokens.Colors.textSecondary)
                    .fixedSize(horizontal: false, vertical: true)
                if partiallyDeletedCount > 0 {
                    Text(
                        String(
                            localized: "部分清理中已删除 \(partiallyDeletedCount) 项；其余项目尚未清理",
                            locale: SweepFormat.pluralLocale())
                    )
                    .font(DesignTokens.TypeSize.metadataFont.monospacedDigit())
                    .foregroundStyle(DesignTokens.Colors.statusAttention)
                    .fixedSize(horizontal: false, vertical: true)
                }
                if hasUndo, model.lastBatchKind == .trash, !model.isBusy {
                    let count =
                        recoverySummary.trashedItemCount - recoverySummary.finderOnlyRestoreCount
                    Text(
                        String(localized: "撤销会把 \(count) 项放回原处", locale: SweepFormat.pluralLocale())
                    )
                    .font(DesignTokens.TypeSize.metadataFont.monospacedDigit())
                    .foregroundStyle(DesignTokens.Colors.textSecondary)
                    .fixedSize(horizontal: false, vertical: true)
                }
                if recoverySummary.finderOnlyRestoreCount > 0 {
                    Text(trashRecoveryMessage(for: recoverySummary))
                        .font(DesignTokens.TypeSize.metadataFont)
                        .foregroundStyle(DesignTokens.Colors.textSecondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
                if model.lastBatchKind == .direct,
                    result.items.contains(where: { $0.outcome == .deleted })
                {
                    Text(String(localized: "已直接删除的项目不可撤销"))
                        .font(DesignTokens.TypeSize.metadataFont)
                        .foregroundStyle(DesignTokens.Colors.statusCritical)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
            Spacer(minLength: DesignTokens.Spacing.x2)
            if hasUndo, result.trashAccessDeniedLocations.isEmpty {
                Button("撤销") {
                    Task { await model.undo(using: service) }
                }
                .buttonStyle(SoftButtonStyle())
                .disabled(model.isBusy)
                .fixedSize()
            }
            Button {
                model.dismissBatchResult()
            } label: {
                Image(systemName: "xmark")
                    .font(.system(size: 11, weight: .semibold))
                    .frame(width: 26, height: 26)
                    .contentShape(Rectangle())
            }
            .buttonStyle(QuietButtonStyle())
            .accessibilityLabel("关闭操作结果")
        }
    }
    private func canUndo(_ result: SweepBatchResult) -> Bool {
        let recoverySummary = model.trashRecoverySummary
        guard (model.lastBatchKind == .trash || model.lastBatchKind == .undo),
            let receipt = result.undoReceipt,
            receipt == model.undoReceipt,
            !recoverySummary.allTrashedItemsRequireFinderRestore
        else { return false }
        return model.allowsAppUndo(afterDeniedLocations: result.trashAccessDeniedLocations)
    }


    @ViewBuilder
    private func resultContent(_ result: SweepBatchResult) -> some View {
        let unfinished = result.items.filter { isUnfinished($0.outcome) }
        let completed = result.items.filter { isCompleted($0.outcome) }

        VStack(alignment: .leading, spacing: DesignTokens.Spacing.x2) {
            if model.lastBatchKind == .undo, !result.trashAccessDeniedLocations.isEmpty {
                SweepTrashRecoveryGuide(
                    locations: result.trashAccessDeniedLocations,
                    canRetryUndo: { canUndo(result) },
                    onRetryUndo: { Task { await model.undo(using: service) } })
            }
            ForEach(unfinished, id: \.url) { item in
                SweepOperationItemRow(item: item, name: itemName(for: item.url))
            }
            if !completed.isEmpty {
                if completed.count <= 5 {
                    ForEach(completed, id: \.url) { item in
                        SweepOperationItemRow(item: item, name: itemName(for: item.url))
                    }
                } else {
                    ForEach(Array(completed.prefix(5)), id: \.url) { item in
                        SweepOperationItemRow(item: item, name: itemName(for: item.url))
                    }
                    Button {
                        withAnimation(
                            DesignTokens.Motion.animation(
                                for: .standard, reduceMotion: reduceMotion)
                        ) {
                            showsAllCompleted.toggle()
                        }
                    } label: {
                        HStack(spacing: DesignTokens.Spacing.x2) {
                            Image(systemName: showsAllCompleted ? "chevron.up" : "chevron.down")
                            Text(
                                showsAllCompleted
                                    ? String(localized: "收起已完成项目")
                                    : String(
                                        localized: "以及 \(completed.count - 5) 项已完成",
                                        locale: SweepFormat.pluralLocale()))
                        }
                    }
                    .buttonStyle(QuietButtonStyle())
                    .padding(.top, DesignTokens.Spacing.x1)
                    if showsAllCompleted {
                        ForEach(Array(completed.dropFirst(5)), id: \.url) { item in
                            SweepOperationItemRow(item: item, name: itemName(for: item.url))
                                .transition(.opacity)
                        }
                    }
                }
            }
        }
    }

    private var completionSymbol: String {
        switch model.lastBatchKind {
        case .some(.trash): "checkmark.circle.fill"
        case .some(.direct): "trash.slash.fill"
        case .some(.undo): "arrow.uturn.backward.circle.fill"
        case .none: "checkmark.circle.fill"
        }
    }

    private func completionTitle(for result: SweepBatchResult) -> String {
        let completed = result.items.filter { isCompleted($0.outcome) }.count
        let unfinished = result.items.filter { isUnfinished($0.outcome) }.count
        let completedCount = completed
        let unfinishedCount = unfinished
        switch model.lastBatchKind {
        case .some(.trash):
            return unfinished == 0
                ? String(
                    localized: "已移入废纸篓 \(completedCount) 项", locale: SweepFormat.pluralLocale())
                : String(
                    localized: "已移入废纸篓 \(completedCount) 项，\(unfinishedCount) 项未完成",
                    locale: SweepFormat.pluralLocale())
        case .some(.direct):
            return unfinished == 0
                ? String(
                    localized: "直接删除完成 \(completedCount) 项", locale: SweepFormat.pluralLocale())
                : String(
                    localized: "直接删除完成 \(completedCount) 项，\(unfinishedCount) 项未完成",
                    locale: SweepFormat.pluralLocale())
        case .some(.undo):
            return unfinished == 0
                ? String(localized: "已恢复 \(completedCount) 项", locale: SweepFormat.pluralLocale())
                : String(
                    localized: "已恢复 \(completedCount) 项，\(unfinishedCount) 项未完成",
                    locale: SweepFormat.pluralLocale())
        case .none:
            return unfinished == 0
                ? String(localized: "已完成 \(completedCount) 项", locale: SweepFormat.pluralLocale())
                : String(
                    localized: "已完成 \(completedCount) 项，\(unfinishedCount) 项未完成",
                    locale: SweepFormat.pluralLocale())
        }
    }

    private func completionSize(for result: SweepBatchResult) -> String {
        let completed = result.items.filter { isCompleted($0.outcome) }
        var total: Int64 = 0
        var hasLowerBound = result.items.contains { $0.partialDeletedCount != nil }
        var knownCount = 0
        for item in completed {
            guard let selected = model.lastBatchItems[item.url], let usage = selected.usage else {
                hasLowerBound = true
                continue
            }
            let sum = total.addingReportingOverflow(usage.allocated)
            total = sum.overflow ? .max : sum.partialValue
            knownCount += 1
            hasLowerBound = hasLowerBound || !selected.isComplete
        }
        let formattedSize = SweepFormat.bytes(total)
        if model.lastBatchKind == .undo {
            guard knownCount > 0 else { return String(localized: "恢复的分配大小 —") }
            return hasLowerBound
                ? String(localized: "恢复的分配大小 ≥ \(formattedSize)")
                : String(localized: "恢复的分配大小 \(formattedSize)")
        }
        if model.lastBatchKind == .direct {
            guard knownCount > 0 else { return String(localized: "已删除的分配大小 —") }
            return hasLowerBound
                ? String(localized: "已删除的分配大小 ≥ \(formattedSize)")
                : String(localized: "已删除的分配大小 \(formattedSize)")
        }
        // Trashed items still occupy the disk until the Trash is emptied.
        guard knownCount > 0 else { return String(localized: "移入废纸篓的分配大小 —") }
        return hasLowerBound
            ? String(localized: "移入废纸篓的分配大小 ≥ \(formattedSize)")
            : String(localized: "移入废纸篓的分配大小 \(formattedSize)")
    }
    private func trashRecoveryMessage(for summary: SweepViewModel.TrashRecoverySummary) -> String {
        summary.allTrashedItemsRequireFinderRestore
            ? String(localized: "只能在访达废纸篓中恢复")
            : String(
                localized: "其中 \(summary.finderOnlyRestoreCount) 项只能在访达废纸篓中恢复",
                locale: SweepFormat.pluralLocale())
    }

    private func hasUnfinishedItems(in result: SweepBatchResult) -> Bool {
        result.items.contains { isUnfinished($0.outcome) }
    }

    private func isCompleted(_ outcome: SweepItemOutcome) -> Bool {
        switch (model.lastBatchKind, outcome) {
        case (.some(.trash), .trashed), (.some(.direct), .deleted), (.some(.undo), .restored): true
        case (.none, .trashed), (.none, .deleted), (.none, .restored): true
        default: false
        }
    }

    private func isUnfinished(_ outcome: SweepItemOutcome) -> Bool {
        switch outcome {
        case .failed, .notStarted: true
        default: false
        }
    }

    private func itemName(for url: URL) -> String {
        model.lastBatchItems[url]?.name ?? url.lastPathComponent
    }
}

private struct SweepOperationItemRow: View {
    let item: SweepBatchItemResult
    let name: String

    var body: some View {
        HStack(alignment: .top, spacing: DesignTokens.Spacing.x2) {
            Image(systemName: statusSymbol)
                .foregroundStyle(
                    isFailure
                        ? DesignTokens.Colors.statusAttention : DesignTokens.Colors.textTertiary
                )
                .frame(width: 16)
                .padding(.top, 1)
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: DesignTokens.Spacing.x1) {
                HStack(alignment: .firstTextBaseline, spacing: DesignTokens.Spacing.x2) {
                    Text(name)
                        .font(DesignTokens.TypeSize.bodyFont)
                        .foregroundStyle(DesignTokens.Colors.textPrimary)
                        .lineLimit(1)
                    Spacer(minLength: DesignTokens.Spacing.x2)
                    if case .notStarted = item.outcome {
                        Text("未执行")
                            .font(DesignTokens.TypeSize.metadataFont)
                            .foregroundStyle(DesignTokens.Colors.statusAttention)
                    }
                }
                Text(SweepFormat.displayPath(item.url))
                    .font(DesignTokens.TypeSize.metadataFont)
                    .foregroundStyle(DesignTokens.Colors.textTertiary)
                    .lineLimit(2)
                    .truncationMode(.middle)
                    .textSelection(.enabled)
                if case .trashed = item.outcome, item.canRestoreInFinderOnly {
                    Text(String(localized: "只能在访达废纸篓中恢复"))
                        .font(DesignTokens.TypeSize.metadataFont)
                        .foregroundStyle(DesignTokens.Colors.textSecondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
                if case .failed(let failure) = item.outcome {
                    if !isTrashAccessDenied(failure) {
                        Text(failure.userMessage)
                            .font(DesignTokens.TypeSize.metadataFont)
                            .foregroundStyle(DesignTokens.Colors.statusAttention)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                    if let location = recoveryLocation(for: failure) {
                        HStack(spacing: DesignTokens.Spacing.x2) {
                            Text(SweepFormat.displayPath(location))
                                .font(DesignTokens.TypeSize.metadataFont)
                                .foregroundStyle(DesignTokens.Colors.textSecondary)
                                .textSelection(.enabled)
                                .lineLimit(2)
                                .truncationMode(.middle)
                            Button("在访达中显示") {
                                NSWorkspace.shared.activateFileViewerSelecting([location])
                            }
                            .buttonStyle(QuietButtonStyle())
                            .fixedSize()
                        }
                    }
                }
            }
        }
        .padding(.vertical, DesignTokens.Spacing.x1)
        .accessibilityElement(children: .contain)
    }

    private var isFailure: Bool {
        if case .failed = item.outcome { return true }
        if case .notStarted = item.outcome { return true }
        return false
    }

    private var statusSymbol: String {
        switch item.outcome {
        case .trashed, .deleted: "checkmark.circle.fill"
        case .restored: "arrow.uturn.backward.circle"
        case .failed, .notStarted: "exclamationmark.circle.fill"
        }
    }

    private func isTrashAccessDenied(_ failure: SweepFailure) -> Bool {
        switch failure {
        case .trashAccessDenied:
            true
        default:
            false
        }
    }
    private func recoveryLocation(for failure: SweepFailure) -> URL? {
        switch failure {
        case .partialRemoval(let location): location
        case .recoveryRequired(let location): location
        default: nil
        }
    }
}
