import HalcyonCore
import HalcyonPlatform
import HalcyonUI
import SwiftUI

struct SweepSmartCleanWorkspace: View {
    @ObservedObject private var model: SweepViewModel
    @Environment(\.sweepService) private var service
    private let result: SweepScanResult

    init(model: SweepViewModel, result: SweepScanResult) {
        self.model = model
        self.result = result
    }

    var body: some View {
        SweepSmartCleanWorkspaceContent(
            model: model, features: model.features, result: result, service: service)
    }
}

private struct SweepSmartCleanWorkspaceContent: View {
    @ObservedObject var model: SweepViewModel
    @ObservedObject var features: SweepFeaturesModel
    let result: SweepScanResult
    let service: any SweepService

    private var selectedTotals: SweepSmartCleanPlan.Totals? {
        features.smartCleanPlan?.selectedTotals(isRemoved: { model.isRemoved($0) })
    }

    private var hasSuggestions: Bool {
        features.smartCleanPlan?.suggestions.isEmpty == false
    }

    private var canRunSmartClean: Bool {
        (selectedTotals?.count ?? 0) > 0
            && !model.isBusy
            && features.smartCleanPhase != .cleaning
    }

    var body: some View {
        VStack(alignment: .leading, spacing: DesignTokens.Spacing.x4) {
            if let outcome = features.smartCleanOutcome {
                outcomeCard(outcome)
            }
            summaryCard
            phaseContent
        }
        .task(id: features.smartCleanSource(for: model)) {
            guard model.scanResult?.id == result.id else { return }
            features.refreshSmartClean(model: model)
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

    private var selectedActionSummary: String? {
        guard let totals = selectedTotals else { return nil }
        let selectedSize: String
        if totals.count == 0 || (totals.isLowerBound && totals.allocated == 0) {
            selectedSize = "—"
        } else {
            let formattedSize = SweepFormat.bytes(totals.allocated)
            selectedSize = totals.isLowerBound ? "≥ \(formattedSize)" : formattedSize
        }
        return String(
            localized: "已勾选 \(selectedSize) · \(smartCleanItemCount(totals.count))",
            locale: SweepFormat.pluralLocale())
    }

    @ViewBuilder
    private var smartCleanButton: some View {
        if canRunSmartClean {
            Button(action: runSmartClean) {
                Label(String(localized: "移入废纸篓"), systemImage: "trash")
            }
            .buttonStyle(PrimaryButtonStyle())
            .accessibilityLabel(String(localized: "移入废纸篓"))
            .accessibilityHint(
                String(localized: "只处理仍可清理的已勾选项目；文件会先移入废纸篓。"))
        } else {
            Button(action: runSmartClean) {
                Label(String(localized: "移入废纸篓"), systemImage: "trash")
                    .opacity(0)
            }
            .buttonStyle(SoftButtonStyle())
            .disabled(true)
            .overlay {
                Label(String(localized: "移入废纸篓"), systemImage: "trash")
                    .font(DesignTokens.TypeSize.bodyFont)
                    .foregroundStyle(DesignTokens.Colors.textSecondary)
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                    .accessibilityHidden(true)
            }
            .accessibilityLabel(String(localized: "移入废纸篓"))
            .accessibilityHint(
                String(localized: "只处理仍可清理的已勾选项目；文件会先移入废纸篓。"))
        }
    }

    private var summaryCard: some View {
        DesignCard(hoverable: false) {
            CardHeaderRow(String(localized: "智能清理"), symbol: "sparkles")
        } content: {
            HStack(alignment: .center, spacing: DesignTokens.Spacing.x4) {
                VStack(alignment: .leading, spacing: DesignTokens.Spacing.x1) {
                    DesignReadout(
                        label: String(localized: "已勾选可回收大小"), value: displayedSize,
                        size: 44)
                    Text(selectedSummaryNote)
                        .font(DesignTokens.TypeSize.metadataFont.monospacedDigit())
                        .foregroundStyle(DesignTokens.Colors.textSecondary)
                }
                Spacer(minLength: DesignTokens.Spacing.x2)
                smartCleanButton
            }
        } footer: {
            Text(
                String(
                    localized: "按分配大小计。移入废纸篓的项目要在清倒废纸篓后才释放空间；APFS 快照或共享数据可能使实际释放更少。")
            )
            .font(DesignTokens.TypeSize.metadataFont)
            .foregroundStyle(DesignTokens.Colors.textSecondary)
            .fixedSize(horizontal: false, vertical: true)
        }
    }

    private func runSmartClean() {
        guard canRunSmartClean else { return }
        Task { await features.runSmartClean(model: model, service: service) }
    }

    @ViewBuilder
    private var selectedActionRow: some View {
        if hasSuggestions, let selectedActionSummary {
            HStack(spacing: DesignTokens.Spacing.x2) {
                Text(selectedActionSummary)
                    .font(DesignTokens.TypeSize.metadataFont.monospacedDigit())
                    .foregroundStyle(DesignTokens.Colors.textSecondary)
                    .fixedSize(horizontal: false, vertical: true)
                Spacer(minLength: DesignTokens.Spacing.x2)
                smartCleanButton
            }
            .padding(.horizontal, DesignTokens.Spacing.x2)
            .frame(maxWidth: .infinity, alignment: .trailing)
        }
    }

    @ViewBuilder
    private var phaseContent: some View {
        switch features.smartCleanPhase {
        case .idle, .analyzing:
            analysisStatus
        case .ready:
            if hasSuggestions {
                tierSections
            } else {
                EmptyStateView(
                    symbol: "sparkles",
                    title: String(localized: "暂时没有智能清理建议"),
                    message: String(localized: "当前扫描中没有符合安全规则的建议项目。"))
            }
        case .cleaning:
            cleaningProgress
            if hasSuggestions {
                tierSections
            }
        }
    }

    private var analysisStatus: some View {
        DesignCard(hoverable: false) {
            CardHeaderRow(String(localized: "正在分析清理建议"), symbol: "sparkles")
        } content: {
            HStack(alignment: .top, spacing: DesignTokens.Spacing.x2) {
                BusyIndicator(label: String(localized: "正在分析清理建议"))
                    .padding(.top, DesignTokens.Spacing.x1)
                Text(String(localized: "正在按安全等级整理可清理项目。"))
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
                selectedActionRow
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
