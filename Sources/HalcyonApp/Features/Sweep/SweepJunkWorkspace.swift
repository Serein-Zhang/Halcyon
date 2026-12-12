import AppKit
import Foundation
import HalcyonCore
import HalcyonPlatform
import HalcyonUI
import SwiftUI

struct SweepJunkWorkspace: View {
    @ObservedObject var junk: SweepJunkModel
    let service: any SweepService
    // The bundle chooses the page's language; the SwiftUI locale supplies regional formatting.
    var dateLocalizationBundle: Bundle = .main
    @Environment(\.locale) private var formattingLocale

    private var relativeDateLocale: Locale {
        SweepFormat.pluralLocale(for: dateLocalizationBundle, formattingLocale: formattingLocale)
    }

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
        let completed = progress?.completedLocations ?? 0
        let total = progress?.totalLocations ?? 0
        let foundBytes = progress?.foundBytes ?? 0
        let fraction = total > 0 ? Double(completed) / Double(total) : nil
        let checkedValue: String? = total > 0 ? "\(completed)/\(total)" : nil
        let checkedSpokenValue = total > 0 ? String(localized: "已检查 \(completed) 个位置，共 \(total) 个") : nil

        return DesignCard(hoverable: false) {
            CardHeaderRow(String(localized: "缓存与残留"), symbol: "magnifyingglass") {
                Button(String(localized: "取消")) {
                    junk.cancelScan()
                }
                .buttonStyle(SoftButtonStyle())
            }
        } content: {
            SweepScanDeck(
                activity: SweepScanActivity(
                    phase: .measure,
                    fraction: fraction,
                    pulseSeed: completed &* 31 &+ Int(truncatingIfNeeded: foundBytes)
                )
            ) {
                VStack(alignment: .leading, spacing: DesignTokens.Spacing.x2) {
                    Text(String(localized: "正在检查缓存、日志和应用残留…"))
                        .font(DesignTokens.TypeSize.metadataFont)
                        .foregroundStyle(DesignTokens.Colors.textSecondary)
                        .fixedSize(horizontal: false, vertical: true)
                        .accessibilityLabel(String(localized: "正在检查缓存与残留"))
                        .accessibilityAddTraits(.updatesFrequently)

                    SweepScanReadoutStrip([
                        SweepScanReadout(
                            id: "checked-locations",
                            title: String(localized: "已检查位置"),
                            value: checkedValue,
                            spokenValue: checkedSpokenValue
                        ),
                        SweepScanReadout(
                            id: "found-bytes",
                            title: String(localized: "已找到"),
                            value: progress.map { _ in SweepJunkFormat.bytes(foundBytes, lowerBound: true) }
                        )
                    ])
                }
            }
            .accessibilityElement(children: .contain)
        } footer: {
            fullDiskAccessNotice
        }
    }

    private func readySummaryCard(plan: SweepJunkPlan, report: SweepJunkReport) -> some View {
        let cleanableTotals = plan.cleanableTotals
        let selectedTotals = junk.selectionSummary.total
        let finishedAt =
            SweepJunkFormat.relativeDate(report.finishedAt, locale: relativeDateLocale)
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
                    value: SweepJunkFormat.totals(cleanableTotals),
                    size: 44)

                Text(
                    String(
                        localized:
                            "已勾选 \(selectedTotals.count) 项 · \(SweepJunkFormat.totals(selectedTotals))"))
                    .font(DesignTokens.TypeSize.bodyFont.monospacedDigit())
                    .foregroundStyle(DesignTokens.Colors.textPrimary)
                    .fixedSize(horizontal: false, vertical: true)

                if let message = junk.browse.skipped.message {
                    HStack(alignment: .top, spacing: DesignTokens.Spacing.x2) {
                        Image(systemName: "hand.raised")
                            .accessibilityHidden(true)
                        Text(message)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                    .font(DesignTokens.TypeSize.metadataFont)
                    .foregroundStyle(DesignTokens.Colors.textSecondary)
                }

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
        if showsPlanContent, !junk.browse.categories.isEmpty {
            SweepJunkCategoryGrid(junk: junk)

            DesignCard(hoverable: false) {
                if let category = junk.query.category {
                    CardHeaderRow(category.title, symbol: category.symbolName)
                } else {
                    CardHeaderRow(String(localized: "全部项目"), symbol: "list.bullet")
                }
            } content: {
                VStack(spacing: DesignTokens.Spacing.x3) {
                    SweepJunkFilterBar(junk: junk)
                    HairlineDivider()
                    SweepJunkItemList(junk: junk, relativeDateLocale: relativeDateLocale)
                }
            }
        } else if isReady, junk.browse.categories.isEmpty {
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

                if outcome.outsideResultsCount > 0 {
                    Text(
                        String(
                            localized:
                                "另有 \(outcome.outsideResultsCount) 项已勾选但不在当前结果中，未处理，仍保持勾选"))
                        .font(DesignTokens.TypeSize.metadataFont)
                        .foregroundStyle(DesignTokens.Colors.textSecondary)
                        .fixedSize(horizontal: false, vertical: true)
                }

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
                    if outcome.outsideResultsCount > 0 {
                        Text(
                            String(
                                localized:
                                    "当前结果中还有 \(outcome.deferredCount) 项已勾选，超出单次上限，再点「移入废纸篓」处理下一批"))
                            .font(DesignTokens.TypeSize.metadataFont)
                            .foregroundStyle(DesignTokens.Colors.textSecondary)
                            .fixedSize(horizontal: false, vertical: true)
                    } else {
                        Text(
                            String(
                                localized:
                                    "还有 \(outcome.deferredCount) 项已勾选，超出单次上限，再点「移入废纸篓」处理下一批"))
                            .font(DesignTokens.TypeSize.metadataFont)
                            .foregroundStyle(DesignTokens.Colors.textSecondary)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                }

                if outcome.restoredCount > 0 {
                    Text(String(localized: "已放回 \(outcome.restoredCount) 项，放回的项目未勾选"))
                        .font(DesignTokens.TypeSize.bodyFont)
                        .foregroundStyle(DesignTokens.Colors.textPrimary)
                }

                if !recoveryLocations.isEmpty {
                    SweepTrashRecoveryGuide(
                        locations: recoveryLocations,
                        canRetryUndo: outcome.trashAccessDeniedLocations.isEmpty ? nil : { @MainActor in junk.canUndo },
                        onRetryUndo: outcome.trashAccessDeniedLocations.isEmpty
                            ? nil
                            : { @MainActor in Task { await junk.undo(using: service) } })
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
        if shouldShowBar {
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
                        statusLabel
                        Spacer(minLength: DesignTokens.Spacing.x2)
                        cleanButton
                    }
                    VStack(alignment: .leading, spacing: DesignTokens.Spacing.x2) {
                        statusLabel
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
    private var statusLabel: some View {
        switch junk.phase {
        case .cleaning(let completed, let total):
            operationProgress(String(localized: "正在移入废纸篓 \(completed)/\(total)"))
        case .undoing(let completed, let total):
            operationProgress(String(localized: "正在放回 \(completed)/\(total)"))
        case .idle, .scanning(_), .ready:
            selectionStatus
        }
    }

    private var selectionStatus: some View {
        let selection = junk.selectionSummary

        return VStack(alignment: .leading, spacing: DesignTokens.Spacing.x1) {
            Text(
                String(
                    localized:
                        "已勾选 \(selection.total.count) 项 · \(SweepJunkFormat.totals(selection.total))"))
                .font(DesignTokens.TypeSize.bodyFont.weight(.semibold).monospacedDigit())
                .foregroundStyle(DesignTokens.Colors.textPrimary)
                .fixedSize(horizontal: false, vertical: true)

            if selection.hidden.count > 0 {
                HStack(alignment: .top, spacing: DesignTokens.Spacing.x1) {
                    Text(
                        selection.visible.count > 0
                            ? String(
                                localized:
                                    "只处理当前结果中的 \(selection.visible.count) 项（\(SweepJunkFormat.totals(selection.visible))）；另有 \(selection.hidden.count) 项不在当前结果中，保留勾选，不会处理")
                            : String(
                                localized:
                                    "已勾选的 \(selection.hidden.count) 项都不在当前结果中，不会处理"))
                        .font(DesignTokens.TypeSize.metadataFont)
                        .foregroundStyle(DesignTokens.Colors.statusAttention)
                        .fixedSize(horizontal: false, vertical: true)

                    Button(String(localized: "复核已选")) {
                        junk.reviewSelection()
                    }
                    .buttonStyle(QuietButtonStyle(isLink: true))
                    .fixedSize()
                }
            }

            if selection.isBatchLimited {
                Text(
                    String(
                        localized:
                            "本次先处理 \(selection.batch.count) 项 · \(SweepJunkFormat.totals(selection.batch))"))
                    .font(DesignTokens.TypeSize.metadataFont)
                    .foregroundStyle(DesignTokens.Colors.textSecondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
    }

    private func operationProgress(_ title: String) -> some View {
        Text(title)
            .font(DesignTokens.TypeSize.bodyFont.weight(.semibold).monospacedDigit())
            .foregroundStyle(DesignTokens.Colors.textPrimary)
            .fixedSize(horizontal: false, vertical: true)
            .accessibilityElement(children: .combine)
    }

    private var cleanButton: some View {
        Button {
            Task { await junk.clean(using: service) }
        } label: {
            Label(cleanButtonTitle, systemImage: "trash")
        }
        .buttonStyle(PrimaryButtonStyle())
        .help(cleanButtonHelp)
        .keyboardShortcut(.delete, modifiers: .command)
        .disabled(junk.selectionSummary.visible.count == 0 || junk.isBusy)
    }

    private var cleanButtonTitle: String {
        let selection = junk.selectionSummary
        if selection.visible.count == 0 {
            return String(localized: "移入废纸篓")
        }
        if selection.isBatchLimited {
            return String(localized: "移入废纸篓（本批 \(selection.batch.count) 项）")
        }
        if selection.hidden.count > 0 {
            return String(localized: "移入废纸篓（当前结果 \(selection.visible.count) 项）")
        }
        return String(localized: "移入废纸篓（\(selection.visible.count) 项）")
    }

    private var cleanButtonHelp: String {
        let selection = junk.selectionSummary
        if selection.visible.count == 0, selection.hidden.count > 0 {
            return String(
                localized:
                    "已勾选的项目都不在当前结果中。点「复核已选」查看全部已勾选项目后再清理。")
        }
        if selection.visible.count == 0 {
            return String(localized: "先勾选要移入废纸篓的项目。")
        }
        if selection.isBatchLimited {
            if selection.hidden.count > 0 {
                return String(
                    localized:
                        "本批将移入废纸篓 \(selection.batch.count) 项（\(SweepJunkFormat.totals(selection.batch))），当前结果中共勾选 \(selection.visible.count) 项，其余可再次点击处理；不在当前结果中的 \(selection.hidden.count) 项保留勾选，不会处理。")
            }
            return String(
                localized:
                    "本批将移入废纸篓 \(selection.batch.count) 项（\(SweepJunkFormat.totals(selection.batch))），共勾选 \(selection.visible.count) 项；其余项目可再次点击处理。")
        }
        if selection.hidden.count > 0 {
            return String(
                localized:
                    "将移入废纸篓当前结果中的 \(selection.visible.count) 项（\(SweepJunkFormat.totals(selection.visible))）；不在当前结果中的 \(selection.hidden.count) 项保留勾选，不会处理。")
        }
        return String(
            localized:
                "将移入废纸篓 \(selection.visible.count) 项（\(SweepJunkFormat.totals(selection.visible))）。")
    }
}
