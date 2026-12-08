import AppKit
import Foundation
import HalcyonCore
import HalcyonPlatform
import HalcyonUI
import SwiftUI

struct SweepJunkWorkspace: View {
    @ObservedObject var junk: SweepJunkModel
    let service: any SweepService

    var body: some View {
        VStack(alignment: .leading, spacing: DesignTokens.Spacing.x4) {
            summaryCard
            if let outcome = junk.outcome {
                outcomeCard(outcome)
            }
            categoryContent
            unscannedLocationsCard
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    @ViewBuilder
    private var summaryCard: some View {
        switch junk.phase {
        case .idle:
            idleSummaryCard
        case .scanning(let progress):
            scanningSummaryCard(progress)
        case .ready, .cleaning(_, _), .undoing(_, _):
            if let plan = junk.plan, let report = junk.result?.report {
                readySummaryCard(plan: plan, report: report)
            }
        }
    }

    private var idleSummaryCard: some View {
        DesignCard(hoverable: false) {
            CardHeaderRow(String(localized: "找出可以安全清理的垃圾"), symbol: "trash")
        } content: {
            VStack(alignment: .leading, spacing: DesignTokens.Spacing.x3) {
                Text(
                    String(
                        localized:
                            "按已知位置检查缓存、日志、开发者垃圾等，几秒内出结果，不需要整盘扫描。"))
                    .font(DesignTokens.TypeSize.bodyFont)
                    .foregroundStyle(DesignTokens.Colors.textSecondary)
                    .fixedSize(horizontal: false, vertical: true)

                Button {
                    junk.startScan(using: service)
                } label: {
                    Label(String(localized: "扫描垃圾"), systemImage: "magnifyingglass")
                }
                .buttonStyle(PrimaryButtonStyle())
            }
        } footer: {
            fullDiskAccessNotice
        }
    }

    private func scanningSummaryCard(_ progress: SweepJunkProgress?) -> some View {
        DesignCard(hoverable: false) {
            CardHeaderRow(String(localized: "垃圾清理"), symbol: "magnifyingglass")
        } content: {
            HStack(alignment: .top, spacing: DesignTokens.Spacing.x2) {
                BusyIndicator(label: String(localized: "正在检查垃圾"))
                    .padding(.top, DesignTokens.Spacing.x1)
                VStack(alignment: .leading, spacing: DesignTokens.Spacing.x2) {
                    Text(
                        String(
                            localized:
                                "正在检查 \(progress?.completedLocations ?? 0)/\(progress?.totalLocations ?? 0) 个位置 · 已找到 \(SweepJunkFormat.bytes(progress?.foundBytes ?? 0, lowerBound: true))"))
                        .font(DesignTokens.TypeSize.bodyFont.monospacedDigit())
                        .foregroundStyle(DesignTokens.Colors.textPrimary)
                        .fixedSize(horizontal: false, vertical: true)

                    Button(String(localized: "取消")) {
                        junk.cancelScan()
                    }
                    .buttonStyle(SoftButtonStyle())
                }
            }
            .accessibilityElement(children: .contain)
        } footer: {
            fullDiskAccessNotice
        }
    }

    private func readySummaryCard(plan: SweepJunkPlan, report: SweepJunkReport) -> some View {
        let cleanableTotals = plan.cleanableTotals
        let selectedTotals = plan.selectedTotals()
        let finishedAt =
            SweepJunkFormat.relativeDate(report.finishedAt)
            ?? report.finishedAt.formatted(date: .omitted, time: .shortened)

        return DesignCard(hoverable: false) {
            CardHeaderRow(String(localized: "扫描结果"), symbol: "checkmark.circle") {
                Button(String(localized: "重新扫描")) {
                    junk.startScan(using: service)
                }
                .buttonStyle(QuietButtonStyle())
                .disabled(junk.isBusy)
            }
        } content: {
            VStack(alignment: .leading, spacing: DesignTokens.Spacing.x2) {
                DesignReadout(
                    label: String(localized: "可清理总量"),
                    value: displayedBytes(for: cleanableTotals),
                    size: 44)

                Text(selectionSummary(for: selectedTotals))
                    .font(DesignTokens.TypeSize.bodyFont.monospacedDigit())
                    .foregroundStyle(DesignTokens.Colors.textPrimary)
                    .fixedSize(horizontal: false, vertical: true)

                Text(
                    String(
                        localized:
                            "用时 \(SweepJunkFormat.duration(report.duration)) · \(finishedAt)"))
                    .font(DesignTokens.TypeSize.metadataFont.monospacedDigit())
                    .foregroundStyle(DesignTokens.Colors.textTertiary)
                    .fixedSize(horizontal: false, vertical: true)
            }
        } footer: {
            fullDiskAccessNotice
        }
    }

    @ViewBuilder
    private var fullDiskAccessNotice: some View {
        if shouldShowFullDiskAccessNotice {
            HStack(alignment: .top, spacing: DesignTokens.Spacing.x2) {
                Text(
                    String(
                        localized:
                            "未开启完全磁盘访问：Safari 缓存、邮件附件、废纸篓、iOS 备份与下载文件夹不会被检查。"))
                    .font(DesignTokens.TypeSize.metadataFont)
                    .foregroundStyle(DesignTokens.Colors.statusAttention)
                    .fixedSize(horizontal: false, vertical: true)

                Spacer(minLength: DesignTokens.Spacing.x2)

                Button {
                    SystemPermission.fullDiskAccess.openSettings()
                } label: {
                    Label(String(localized: "打开隐私设置"), systemImage: "arrow.up.forward.square")
                }
                .buttonStyle(QuietButtonStyle(isLink: true))
                .fixedSize()
            }
        }
    }

    private var shouldShowFullDiskAccessNotice: Bool {
        if let report = junk.result?.report {
            return !report.hasFullDiskAccess
        }
        guard case .idle = junk.phase else { return false }
        return FullDiskAccessProbe.openError() != 0
    }

    @ViewBuilder
    private var categoryContent: some View {
        if let plan = junk.plan, showsPlanContent {
            let categories = SweepJunkCategory.allCases.filter {
                !plan.items(in: $0).isEmpty
            }
            if categories.isEmpty {
                if isReady {
                    emptyCategoriesState
                }
            } else {
                DesignCard(hoverable: false) {
                    CardHeaderRow(String(localized: "按类别清理"), symbol: "square.grid.2x2")
                } content: {
                    VStack(spacing: 0) {
                        ForEach(Array(categories.enumerated()), id: \.offset) { entry in
                            SweepJunkCategoryRow(category: entry.element, junk: junk)
                            if entry.offset < categories.count - 1 {
                                HairlineDivider()
                            }
                        }
                    }
                }
            }
        } else if isReady {
            emptyCategoriesState
        }
    }

    private var emptyCategoriesState: some View {
        EmptyStateView(
            symbol: "checkmark.circle",
            title: String(localized: "没有找到需要清理的垃圾"),
            message: String(localized: "已检查的已知位置中没有符合清理条件的项目。"))
    }

    private var showsPlanContent: Bool {
        switch junk.phase {
        case .ready, .cleaning(_, _), .undoing(_, _): true
        case .idle, .scanning(_): false
        }
    }

    private var isReady: Bool {
        if case .ready = junk.phase { return true }
        return false
    }

    @ViewBuilder
    private var unscannedLocationsCard: some View {
        let locations = unscannedLocationGroups
        if showsPlanContent, !locations.isEmpty {
            DesignCard(hoverable: false) {
                CardHeaderRow(String(localized: "未检查的位置"), symbol: "hand.raised")
            } content: {
                VStack(alignment: .leading, spacing: DesignTokens.Spacing.x2) {
                    ForEach(Array(locations.enumerated()), id: \.offset) { entry in
                        Text(
                            String(
                                localized:
                                    "\(entry.element.paths.joined(separator: "、")) · \(entry.element.message)"))
                            .font(DesignTokens.TypeSize.bodyFont)
                            .foregroundStyle(DesignTokens.Colors.textSecondary)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                }
            }
        }
    }

    private var unscannedLocationGroups: [(message: String, paths: [String])] {
        guard let report = junk.result?.report else { return [] }

        var orderedMessages: [String] = []
        var pathsByMessage: [String: [String]] = [:]
        for location in report.locations {
            guard let message = location.message else { continue }
            if pathsByMessage[message] == nil {
                orderedMessages.append(message)
            }
            pathsByMessage[message, default: []].append(displayPath(location.root))
        }

        return orderedMessages.map { message in
            (message: message, paths: pathsByMessage[message] ?? [])
        }
    }

    private func displayPath(_ url: URL) -> String {
        (url.path as NSString).abbreviatingWithTildeInPath
    }

    private func displayedBytes(for totals: SweepJunkPlan.Totals) -> String? {
        guard totals.count == 0 || totals.allocated != 0 || !totals.isLowerBound else {
            return nil
        }
        return SweepJunkFormat.bytes(totals.allocated, lowerBound: totals.isLowerBound)
    }

    private func selectionSummary(for totals: SweepJunkPlan.Totals) -> String {
        let size = displayedBytes(for: totals) ?? String(localized: "—")
        return String(localized: "已勾选 \(totals.count) 项 · \(size)")
    }

    private func outcomeCard(_ outcome: SweepJunkOutcome) -> some View {
        let recoveryLocations = uniqueRecoveryLocations(for: outcome)

        return DesignCard(hoverable: false) {
            CardHeaderRow(String(localized: "清理结果"), symbol: "checkmark.circle")
        } content: {
            VStack(alignment: .leading, spacing: DesignTokens.Spacing.x2) {
                Text(
                    String(
                        localized:
                            "已移入废纸篓 \(outcome.trashedCount) 项，释放 \(SweepJunkFormat.bytes(outcome.reclaimedBytes))"))
                    .font(DesignTokens.TypeSize.bodyFont.monospacedDigit())
                    .foregroundStyle(DesignTokens.Colors.textPrimary)
                    .fixedSize(horizontal: false, vertical: true)

                if !outcome.failures.isEmpty {
                    VStack(alignment: .leading, spacing: DesignTokens.Spacing.x1) {
                        ForEach(Array(outcome.failures.prefix(5).enumerated()), id: \.offset) { entry in
                            Text(
                                String(
                                    localized:
                                        "\(entry.element.name)：\(entry.element.message)"))
                                .font(DesignTokens.TypeSize.metadataFont)
                                .foregroundStyle(DesignTokens.Colors.statusAttention)
                                .fixedSize(horizontal: false, vertical: true)
                        }
                        if outcome.failures.count > 5 {
                            Text(String(localized: "还有 \(outcome.failures.count - 5) 项"))
                                .font(DesignTokens.TypeSize.metadataFont)
                                .foregroundStyle(DesignTokens.Colors.textSecondary)
                        }
                    }
                }

                if outcome.deferredCount > 0 {
                    Text(
                        String(
                            localized:
                                "还有 \(outcome.deferredCount) 项已勾选，超出单次上限，请再清理一次"))
                        .font(DesignTokens.TypeSize.metadataFont)
                        .foregroundStyle(DesignTokens.Colors.textSecondary)
                        .fixedSize(horizontal: false, vertical: true)
                }

                if outcome.restoredCount > 0 {
                    Text(String(localized: "已放回 \(outcome.restoredCount) 项"))
                        .font(DesignTokens.TypeSize.bodyFont)
                        .foregroundStyle(DesignTokens.Colors.textPrimary)
                }

                if !recoveryLocations.isEmpty {
                    SweepTrashRecoveryGuide(
                        locations: recoveryLocations,
                        canRetryUndo: outcome.trashAccessDeniedLocations.isEmpty ? nil : { junk.canUndo },
                        onRetryUndo: outcome.trashAccessDeniedLocations.isEmpty
                            ? nil
                            : { Task { await junk.undo(using: service) } })
                        .padding(.top, DesignTokens.Spacing.x1)
                }

                HStack(spacing: DesignTokens.Spacing.x2) {
                    if outcome.trashAccessDeniedLocations.isEmpty, junk.canUndo {
                        Button(String(localized: "撤销")) {
                            Task { await junk.undo(using: service) }
                        }
                        .buttonStyle(SoftButtonStyle())
                        .disabled(junk.isBusy)
                    }

                    Button(String(localized: "完成")) {
                        junk.dismissOutcome()
                    }
                    .buttonStyle(QuietButtonStyle())
                    .disabled(junk.isBusy)
                }
            }
        }
    }

    private func uniqueRecoveryLocations(for outcome: SweepJunkOutcome) -> [URL] {
        var seen = Set<URL>()
        return (outcome.finderOnlyLocations + outcome.trashAccessDeniedLocations).filter {
            seen.insert($0).inserted
        }
    }
}

struct SweepJunkActionBar: View {
    @ObservedObject var junk: SweepJunkModel
    let service: any SweepService

    var body: some View {
        if shouldShowBar, let plan = junk.plan {
            let selectedTotals = plan.selectedTotals()
            VStack(alignment: .leading, spacing: DesignTokens.Spacing.x2) {
                if let errorMessage = junk.errorMessage, !errorMessage.isEmpty {
                    HStack(alignment: .top, spacing: DesignTokens.Spacing.x2) {
                        Image(systemName: "exclamationmark.triangle.fill")
                            .accessibilityHidden(true)
                        Text(errorMessage)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                    .font(DesignTokens.TypeSize.metadataFont)
                    .foregroundStyle(DesignTokens.Colors.statusAttention)
                }

                ViewThatFits(in: .horizontal) {
                    HStack(alignment: .center, spacing: DesignTokens.Spacing.x3) {
                        statusLabel(selectedTotals: selectedTotals)
                        Spacer(minLength: DesignTokens.Spacing.x2)
                        cleanButton
                    }
                    VStack(alignment: .leading, spacing: DesignTokens.Spacing.x2) {
                        statusLabel(selectedTotals: selectedTotals)
                        cleanButton
                            .frame(maxWidth: .infinity, alignment: .trailing)
                    }
                }
            }
            .padding(.horizontal, DesignTokens.Spacing.pagePadding)
            .padding(.vertical, DesignTokens.Spacing.x3)
            .frame(maxWidth: DesignTokens.Layout.pageMaxWidth, alignment: .leading)
            .frame(maxWidth: .infinity)
            .background {
                DesignTokens.Colors.floatingSurface
                    .overlay(alignment: .top) {
                        Rectangle().fill(DesignTokens.Colors.hairline).frame(height: 1)
                    }
                    .shadow(color: DesignTokens.Colors.floatingShadow, radius: 14, x: 0, y: -4)
                    .ignoresSafeArea(edges: .bottom)
            }
        } else {
            EmptyView()
        }
    }

    private var shouldShowBar: Bool {
        guard junk.plan != nil else { return false }
        switch junk.phase {
        case .ready, .cleaning, .undoing: return true
        case .idle, .scanning: return false
        }
    }

    @ViewBuilder
    private func statusLabel(selectedTotals: SweepJunkPlan.Totals) -> some View {
        switch junk.phase {
        case .cleaning(let completed, let total):
            operationProgress(String(localized: "正在移入废纸篓 \(completed)/\(total)"))
        case .undoing(let completed, let total):
            operationProgress(String(localized: "正在放回 \(completed)/\(total)"))
        case .idle, .scanning(_), .ready:
            Text(selectionSummary(for: selectedTotals))
                .font(DesignTokens.TypeSize.bodyFont.weight(.semibold).monospacedDigit())
                .foregroundStyle(DesignTokens.Colors.textPrimary)
                .fixedSize(horizontal: false, vertical: true)
        }
    }

    private func operationProgress(_ title: String) -> some View {
        Text(title)
            .font(DesignTokens.TypeSize.bodyFont.weight(.semibold).monospacedDigit())
            .foregroundStyle(DesignTokens.Colors.textPrimary)
            .fixedSize(horizontal: false, vertical: true)
            .accessibilityElement(children: .combine)
    }

    private func selectionSummary(for totals: SweepJunkPlan.Totals) -> String {
        let size: String
        if totals.count == 0 || totals.allocated != 0 || !totals.isLowerBound {
            size = SweepJunkFormat.bytes(totals.allocated, lowerBound: totals.isLowerBound)
        } else {
            size = String(localized: "—")
        }
        return String(localized: "已勾选 \(totals.count) 项 · \(size)")
    }

    private var cleanButton: some View {
        Button {
            Task { await junk.clean(using: service) }
        } label: {
            Label(String(localized: "移入废纸篓"), systemImage: "trash")
        }
        .buttonStyle(PrimaryButtonStyle())
        .keyboardShortcut(.delete, modifiers: .command)
        .disabled((junk.plan?.selectedTotals().count ?? 0) == 0 || junk.isBusy)
    }
}
