import HalcyonCore
import HalcyonPlatform
import HalcyonUI
import SwiftUI

struct SweepSmartCleanWorkspace: View {
    @ObservedObject private var model: SweepViewModel
    @Environment(\.sweepService) private var service
    private let result: SweepScanResult

    init(model: SweepViewModel, result: SweepScanResult, onBrowse: @escaping () -> Void) {
        self.model = model
        self.result = result
        self.onBrowse = onBrowse
    }

    private let onBrowse: () -> Void

    var body: some View {
        SweepSmartCleanWorkspaceContent(
            model: model, features: model.features, result: result, service: service,
            onBrowse: onBrowse)
    }
}

private struct SweepSmartCleanWorkspaceContent: View {
    @ObservedObject var model: SweepViewModel
    @ObservedObject var features: SweepFeaturesModel
    let result: SweepScanResult
    let service: any SweepService
    let onBrowse: () -> Void

    private var selectedTotals: SweepSmartCleanPlan.Totals? {
        features.smartCleanPlan?.selectedTotals(isRemoved: { model.isRemoved($0) })
    }

    private var hasSuggestions: Bool {
        features.smartCleanPlan?.suggestions.contains { suggestion in
            suggestion.nodes.contains { node in
                guard let url = node.url else { return false }
                return !model.isRemoved(url)
            }
        } == true
    }

    private var allSuggestionsCleaned: Bool {
        guard let suggestions = features.smartCleanPlan?.suggestions, !suggestions.isEmpty else {
            return false
        }
        return suggestions.allSatisfy { suggestion in
            !suggestion.nodes.isEmpty && suggestion.nodes.allSatisfy { node in
                guard let url = node.url else { return false }
                return model.isRemoved(url)
            }
        }
    }


    var body: some View {
        VStack(alignment: .leading, spacing: DesignTokens.Spacing.x4) {
            if let outcome = features.smartCleanOutcome {
                outcomeCard(outcome)
            }
            if hasSuggestions {
                summaryCard
            }
            phaseContent
        }
        .task(id: features.smartCleanSource(for: model)) {
            guard model.scanResult?.id == result.id else { return }
            features.refreshSmartClean(model: model)
        }
    }
    private var summaryCard: some View {
        DesignCard(hoverable: false) {
            CardHeaderRow(String(localized: "智能清理"), symbol: "sparkles")
        } content: {
            VStack(alignment: .leading, spacing: DesignTokens.Spacing.x3) {
                VStack(alignment: .leading, spacing: DesignTokens.Spacing.x1) {
                    DesignReadout(
                        label: String(localized: "已选分配大小"), value: displayedSize,
                        size: 44
                    )
                    .monospacedDigit()
                    Text(selectedSummaryNote)
                        .font(DesignTokens.TypeSize.metadataFont.monospacedDigit())
                        .foregroundStyle(DesignTokens.Colors.textSecondary)
                }
                Text(
                    String(
                        localized:
                            "分配大小为估算；清空废纸篓后才释放，快照或共用文件也可能影响实际释放量。")
                )
                .font(DesignTokens.TypeSize.metadataFont)
                .foregroundStyle(DesignTokens.Colors.textSecondary)
                .fixedSize(horizontal: false, vertical: true)
                if result.coverage.isPermissionLimited {
                    Text(
                        String(
                            localized:
                                "部分位置因权限暂时无法读取；以上建议仅针对已读取的位置。")
                    )
                    .font(DesignTokens.TypeSize.metadataFont)
                    .foregroundStyle(DesignTokens.Colors.statusAttention)
                    .fixedSize(horizontal: false, vertical: true)
                }
            }
        }
    }

    private var displayedSize: String? {
        guard let totals = selectedTotals, totals.count > 0,
            !(totals.isLowerBound && totals.allocated == 0)
        else { return nil }

        let formattedSize = SweepFormat.bytes(totals.allocated)
        return totals.isLowerBound ? String(localized: "至少 \(formattedSize)") : formattedSize
    }

    private var selectedSummaryNote: String {
        guard let totals = selectedTotals, totals.count > 0 else {
            return String(localized: "未勾选项目")
        }
        if totals.isLowerBound && totals.allocated == 0 {
            return String(localized: "部分项目大小未知")
        }
        return String(
            localized: "\(SweepFormat.count(totals.count)) 项已勾选",
            locale: SweepFormat.pluralLocale())
    }

    @ViewBuilder
    private var phaseContent: some View {
        switch features.smartCleanPhase {
        case .idle, .analyzing:
            analysisStatus
        case .ready:
            if hasSuggestions {
                tierSections
            } else if allSuggestionsCleaned {
                allSuggestionsCleanedState
            } else {
                noSuggestionsState
            }
        case .cleaning:
            cleaningProgress
            if hasSuggestions {
                tierSections
            }
        }
    }


    private var allSuggestionsCleanedState: some View {
        EmptyStateView(
            symbol: "checkmark.circle",
            title: String(localized: "本次建议已全部移入废纸篓"),
            message: String(localized: "清倒废纸篓后才会释放空间；重新扫描后会按当前内容更新建议。"))
    }

    @ViewBuilder
    private var noSuggestionsState: some View {
        DesignCard(hoverable: false) {
            CardHeaderRow(String(localized: "智能清理"), symbol: "sparkles")
        } content: {
            VStack(spacing: DesignTokens.Spacing.x3) {
                EmptyStateView(
                    symbol: result.coverage.isPermissionLimited ? "hand.raised" : "sparkles",
                    title: String(localized: "这次扫描没有符合规则的清理建议"),
                    message: String(
                        localized:
                            "已检查应用缓存、日志、Xcode DerivedData、模拟器与 iOS DeviceSupport、npm、pip、Homebrew、Gradle、Cargo、Go、CocoaPods、Yarn、pnpm 缓存、可能已解压的压缩包、较旧安装包、浏览器缓存、大型旧下载与 Xcode 归档。")
                )
                if result.coverage.isPermissionLimited {
                    Text(
                        String(
                            localized:
                                "部分位置因权限暂时无法读取；以上结果仅适用于已读取的位置。")
                    )
                    .font(DesignTokens.TypeSize.metadataFont)
                    .foregroundStyle(DesignTokens.Colors.statusAttention)
                    .fixedSize(horizontal: false, vertical: true)
                    SweepPermissionGuide(isCompact: true)
                }
                Button(action: onBrowse) {
                    Label(String(localized: "去浏览"), systemImage: "folder")
                }
                .buttonStyle(SoftButtonStyle())
            }
        }
    }

    private var analysisStatus: some View {
        DesignCard(hoverable: false) {
            CardHeaderRow(String(localized: "正在整理清理建议"), symbol: "sparkles")
        } content: {
            HStack(alignment: .top, spacing: DesignTokens.Spacing.x2) {
                BusyIndicator(label: String(localized: "正在整理清理建议"))
                    .padding(.top, DesignTokens.Spacing.x1)
                Text(String(localized: "正在检查哪些项目适合清理。"))
                    .font(DesignTokens.TypeSize.bodyFont)
                    .foregroundStyle(DesignTokens.Colors.textSecondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
    }

    @ViewBuilder
    private var tierSections: some View {
        if let plan = features.smartCleanPlan {
            VStack(alignment: .leading, spacing: DesignTokens.Spacing.x4) {
                ForEach(SweepSmartCleanTier.allCases, id: \.self) { tier in
                    if !plan.suggestions(in: tier).isEmpty {
                        SweepSmartCleanTierSection(tier: tier, model: model, features: features)
                    }
                }
            }
        }
    }

    private var cleaningProgress: some View {
        let progress = model.batchProgress
        let fraction = progress.flatMap { value in
            value.total > 0 ? Double(value.completed) / Double(value.total) : nil
        }

        return DesignCard(hoverable: false) {
            CardHeaderRow(String(localized: "正在移入废纸篓"), symbol: "trash")
        } content: {
            VStack(alignment: .leading, spacing: DesignTokens.Spacing.x2) {
                HStack(spacing: DesignTokens.Spacing.x2) {
                    if let progress, progress.total > 0 {
                        Text(
                            String(
                                localized: "已处理 \(progress.completed) / \(progress.total) 项",
                                locale: SweepFormat.pluralLocale())
                        )
                        .font(DesignTokens.TypeSize.bodyFont.monospacedDigit())
                        .foregroundStyle(DesignTokens.Colors.textPrimary)
                    } else {
                        BusyIndicator(label: String(localized: "正在移入废纸篓"))
                        Text(String(localized: "正在清理所选项目"))
                            .font(DesignTokens.TypeSize.bodyFont)
                            .foregroundStyle(DesignTokens.Colors.textSecondary)
                    }
                }
                .accessibilityElement(children: .combine)
                .accessibilityLabel(String(localized: "清理进度"))
                .accessibilityValue(
                    progress.flatMap { value in
                        value.total > 0 ? "\(value.completed) / \(value.total)" : nil
                    } ?? String(localized: "正在进行"))

                LoadIntensityBar(
                    fraction: fraction, tint: DesignTokens.Colors.accentFill, height: 4
                )
                .accessibilityHidden(true)
            }
        }
    }

    private func outcomeCard(_ outcome: SweepWorkspaceOutcome) -> some View {
        let hasIssue =
            outcome.failedCount > 0 || outcome.skippedCount > 0 || outcome.errorMessage != nil
        let approximateSize =
            outcome.trashedCount == 0
            ? String(localized: "已移入项目的大小未知")
            : String(localized: "已移入项目的分配大小约 \(SweepFormat.bytes(outcome.reclaimedBytes))")

        return DesignCard(hoverable: false) {
            HStack(alignment: .top, spacing: DesignTokens.Spacing.x2) {
                Image(
                    systemName: hasIssue ? "exclamationmark.triangle.fill" : "checkmark.circle.fill"
                )
                .foregroundStyle(
                    hasIssue
                        ? DesignTokens.Colors.statusAttention : DesignTokens.Colors.textSecondary
                )
                .accessibilityHidden(true)
                VStack(alignment: .leading, spacing: DesignTokens.Spacing.x1) {
                    Text(
                        String(
                            localized: "已移入废纸篓 \(outcome.trashedCount) 项",
                            locale: SweepFormat.pluralLocale())
                    )
                    .font(DesignTokens.TypeSize.cardTitleFont)
                    .foregroundStyle(DesignTokens.Colors.textPrimary)
                    Text(approximateSize)
                        .font(DesignTokens.TypeSize.metadataFont.monospacedDigit())
                        .foregroundStyle(DesignTokens.Colors.textSecondary)
                    Text(
                        String(
                            localized: "失败 \(outcome.failedCount) 项 · 跳过 \(outcome.skippedCount) 项",
                            locale: SweepFormat.pluralLocale())
                    )
                    .font(DesignTokens.TypeSize.metadataFont.monospacedDigit())
                    .foregroundStyle(
                        hasIssue
                            ? DesignTokens.Colors.statusAttention
                            : DesignTokens.Colors.textSecondary)
                    if let errorMessage = outcome.errorMessage {
                        Text(errorMessage)
                            .font(DesignTokens.TypeSize.metadataFont)
                            .foregroundStyle(DesignTokens.Colors.statusAttention)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                    SweepTrashRecoveryGuide(locations: outcome.trashAccessDeniedLocations)
                }
                Spacer(minLength: DesignTokens.Spacing.x2)
                if features.canUndo(outcome, model: model) {
                    Button(String(localized: "撤销")) {
                        Task { await features.undoSmartClean(model: model, service: service) }
                    }
                    .buttonStyle(SoftButtonStyle())
                    .disabled(model.isBusy)
                    .fixedSize()
                }
                Button {
                    features.smartCleanOutcome = nil
                } label: {
                    Image(systemName: "xmark")
                        .font(.system(size: 11, weight: .semibold))
                        .frame(width: 26, height: 26)
                        .contentShape(Rectangle())
                }
                .buttonStyle(QuietButtonStyle())
                .accessibilityLabel(String(localized: "关闭操作结果"))
            }
        }
    }
}
struct SweepSmartCleanActionBar: View {
    @ObservedObject var model: SweepViewModel
    @ObservedObject var features: SweepFeaturesModel
    let service: any SweepService

    private var selectedTotals: SweepSmartCleanPlan.Totals? {
        features.smartCleanPlan?.selectedTotals(isRemoved: { model.isRemoved($0) })
    }

    private var hasSuggestions: Bool {
        features.smartCleanPlan?.suggestions.contains { suggestion in
            suggestion.nodes.contains { node in
                guard let url = node.url else { return false }
                return node.canClean && !model.isRemoved(url)
            }
        } == true
    }

    private var canRunSmartClean: Bool {
        (selectedTotals?.count ?? 0) > 0
            && !model.isBusy
            && features.smartCleanPhase == .ready
    }

    private var selectedSize: String? {
        guard let totals = selectedTotals, totals.count > 0 else { return nil }
        if totals.isLowerBound && totals.allocated == 0 {
            return String(localized: "部分项目大小未知")
        }
        let formattedSize = SweepFormat.bytes(totals.allocated)
        return totals.isLowerBound ? "≥ \(formattedSize)" : formattedSize
    }

    var body: some View {
        if features.smartCleanPhase == .ready, hasSuggestions {
            VStack(alignment: .leading, spacing: DesignTokens.Spacing.x3) {
                if let totals = selectedTotals, totals.count > 0, let selectedSize {
                    ViewThatFits(in: .horizontal) {
                        HStack(alignment: .center, spacing: DesignTokens.Spacing.x3) {
                            selectionReadout(totals: totals, size: selectedSize)
                            Spacer(minLength: DesignTokens.Spacing.x2)
                            primaryActionButton
                        }
                        VStack(alignment: .leading, spacing: DesignTokens.Spacing.x2) {
                            selectionReadout(totals: totals, size: selectedSize)
                            primaryActionButton
                                .frame(maxWidth: .infinity, alignment: .trailing)
                        }
                        }
                } else {
                    Text(String(localized: "勾选要清理的建议"))
                        .font(DesignTokens.TypeSize.bodyFont)
                        .foregroundStyle(DesignTokens.Colors.textSecondary)
                        .frame(maxWidth: .infinity, alignment: .leading)
                }
            }
            .background {
                if canRunSmartClean {
                    Button(action: runSmartClean) {
                        Text(String(localized: "移入废纸篓"))
                    }
                    .keyboardShortcut(.delete, modifiers: .command)
                    .frame(width: 0, height: 0)
                    .opacity(0)
                    .accessibilityHidden(true)
                    .allowsHitTesting(false)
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

    private func selectionReadout(
        totals: SweepSmartCleanPlan.Totals, size: String
    ) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: DesignTokens.Spacing.x2) {
            Text(String(localized: "已选"))
            Text(smartCleanItemCount(totals.count))
            Text(verbatim: "·")
                .foregroundStyle(DesignTokens.Colors.textTertiary)
                .accessibilityHidden(true)
            Text(size)
        }
        .font(.system(size: 20, weight: .semibold).monospacedDigit())
        .foregroundStyle(DesignTokens.Colors.textPrimary)
        .accessibilityElement(children: .combine)
    }

    private var primaryActionButton: some View {
        Button(action: runSmartClean) {
            HStack(spacing: DesignTokens.Spacing.x2) {
                Label(String(localized: "移入废纸篓"), systemImage: "trash")
                Text(verbatim: "⌘⌫")
                    .font(DesignTokens.TypeSize.metadataFont.monospacedDigit())
                    .accessibilityHidden(true)
            }
        }
        .buttonStyle(PrimaryButtonStyle())
        .disabled(!canRunSmartClean)
        .accessibilityLabel(String(localized: "移入废纸篓"))
        .accessibilityHint(String(localized: "快捷键 Command-Delete"))
    }

    private func runSmartClean() {
        guard canRunSmartClean else { return }
        Task { await features.runSmartClean(model: model, service: service) }
    }
}
