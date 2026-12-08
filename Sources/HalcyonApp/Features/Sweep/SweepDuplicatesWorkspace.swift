import HalcyonCore
import HalcyonPlatform
import HalcyonUI
import SwiftUI

struct SweepDuplicatesWorkspace: View {
    let model: SweepViewModel
    let result: SweepScanResult

    init(model: SweepViewModel, result: SweepScanResult) {
        self.model = model
        self.result = result
    }

    var body: some View {
        SweepDuplicatesWorkspaceContent(model: model, features: model.features, result: result)
    }
}

private struct SweepDuplicatesWorkspaceContent: View {
    @ObservedObject var model: SweepViewModel
    @ObservedObject var features: SweepFeaturesModel
    let result: SweepScanResult

    @Environment(\.sweepService) private var service
    @State private var displayedGroupLimit = 100

    var body: some View {
        VStack(alignment: .leading, spacing: DesignTokens.Spacing.x4) {
            if let outcome = features.duplicateOutcome {
                outcomeCard(outcome)
            }
            phaseContent
        }
        .onAppear {
            features.syncDuplicates(with: result)
        }
        .onChange(of: result.id) { _ in
            displayedGroupLimit = 100
            features.syncDuplicates(with: result)
        }
    }

    @ViewBuilder
    private var phaseContent: some View {
        switch features.duplicatePhase {
        case .idle:
            idleCard
        case .scanning(let progress):
            scanningCard(progress)
        case .finished:
            if let report = features.duplicateReport {
                finishedContent(report)
            }
        case .cancelled:
            stoppedCard
        case .failed(let message):
            failureCard(message)
        case .cleaning:
            cleaningCard
        }
    }

    private var idleCard: some View {
        DesignCard {
            CardHeaderRow(String(localized: "重复内容检测"), symbol: "doc.on.doc")
        } content: {
            VStack(alignment: .leading, spacing: DesignTokens.Spacing.x3) {
                VStack(alignment: .leading, spacing: DesignTokens.Spacing.x1) {
                    Text(String(localized: "只比较内容完全相同的文件，不按文件名判断。"))
                    Text(String(localized: "跳过应用包，以及系统和资料库位置。"))
                    Text(String(localized: "硬链接指向同一份数据，不计作重复文件。"))
                    Text(String(localized: "跳过隐藏文件与文件夹、node_modules，以及尚未下载的云端文件。"))
                }
                .font(DesignTokens.TypeSize.bodyFont)
                .foregroundStyle(DesignTokens.Colors.textSecondary)
                .fixedSize(horizontal: false, vertical: true)

                minimumSizeControl

                Button(String(localized: "查找重复内容")) {
                    features.startDuplicateScan(result: result)
                }
                .buttonStyle(PrimaryButtonStyle())
                .disabled(model.isBusy)
                .fixedSize()
            }
        }
    }
    private var minimumSizeControl: some View {
        VStack(alignment: .leading, spacing: DesignTokens.Spacing.x2) {
            Text(String(localized: "最小文件大小"))
                .font(DesignTokens.TypeSize.cardTitleFont)
                .foregroundStyle(DesignTokens.Colors.textPrimary)

            SegmentedControl(
                String(localized: "最小文件大小"),
                options: [
                    .init(String(localized: "1 MB"), value: 1_048_576),
                    .init(String(localized: "10 MB"), value: 10_485_760),
                    .init(String(localized: "100 MB"), value: 104_857_600),
                ],
                selection: Binding(
                    get: { features.duplicateOptions.minimumSize },
                    set: { features.setDuplicateMinimumSize($0) }))
                .frame(maxWidth: 360, alignment: .leading)

            Text(String(localized: "小于此大小的文件不参与比较。"))
                .font(DesignTokens.TypeSize.bodyFont)
                .foregroundStyle(DesignTokens.Colors.textSecondary)
                .fixedSize(horizontal: false, vertical: true)
        }
    }

    private func scanningCard(_ progress: SweepDuplicateProgress) -> some View {
        let stageTitle = stageTitle(for: progress.stage)
        return DesignCard(hoverable: false) {
            CardHeaderRow(String(localized: "正在查找重复内容"), symbol: "doc.on.doc")
        } content: {
            VStack(alignment: .leading, spacing: DesignTokens.Spacing.x3) {
                HStack(spacing: DesignTokens.Spacing.x2) {
                    if progress.fraction == nil {
                        BusyIndicator(size: 13, label: stageTitle)
                    }
                    Text(stageTitle)
                        .font(DesignTokens.TypeSize.bodyFont)
                        .foregroundStyle(DesignTokens.Colors.textPrimary)
                    Spacer(minLength: DesignTokens.Spacing.x2)
                    Button(String(localized: "停止")) {
                        features.cancelDuplicateScan()
                    }
                    .buttonStyle(QuietButtonStyle())
                }

                if let scanRoot = result.root.url {
                    Text(
                        String(
                            localized:
                                "扫描范围：\(SweepFormat.displayPath(scanRoot)) · 最小文件大小：\(SweepFormat.bytes(features.duplicateOptions.minimumSize))"
                        )
                    )
                    .font(DesignTokens.TypeSize.metadataFont)
                    .foregroundStyle(DesignTokens.Colors.textSecondary)
                    .lineLimit(1)
                    .truncationMode(.middle)
                    .help(scanRoot.path)
                }
                if let fraction = progress.fraction {
                    LoadIntensityBar(
                        fraction: fraction, tint: DesignTokens.Colors.accentFill, height: 4
                    )
                    .accessibilityElement()
                    .accessibilityLabel(Text(stageTitle))
                    .accessibilityValue(
                        Text(String(localized: "已完成百分之 \(Int((fraction * 100).rounded()))")))
                }
                if progress.stage != .enumerating, progress.bytesToHash > 0 {
                    Text(
                        String(
                            localized:
                                "当前阶段 \(SweepFormat.bytes(progress.bytesHashed)) / \(SweepFormat.bytes(progress.bytesToHash))"
                        )
                    )
                    .font(DesignTokens.TypeSize.metadataFont.monospacedDigit())
                    .foregroundStyle(DesignTokens.Colors.textSecondary)
                }

                HStack(spacing: DesignTokens.Spacing.x4) {
                    progressMetric(
                        title: String(localized: "已检查文件"),
                        value: SweepFormat.count(progress.filesExamined))
                    progressMetric(
                        title: String(localized: "候选文件"),
                        value: SweepFormat.count(progress.candidateFiles))
                    Spacer(minLength: 0)
                }

                if let currentPath = progress.currentPath {
                    Text(SweepFormat.displayPath(URL(fileURLWithPath: currentPath)))
                        .font(DesignTokens.TypeSize.metadataFont)
                        .foregroundStyle(DesignTokens.Colors.textTertiary)
                        .lineLimit(1)
                        .truncationMode(.middle)
                        .textSelection(.enabled)
                }
            }
        }
    }

    private func progressMetric(title: String, value: String) -> some View {
        VStack(alignment: .leading, spacing: DesignTokens.Spacing.x1) {
            Text(title)
                .font(DesignTokens.TypeSize.metadataFont)
                .foregroundStyle(DesignTokens.Colors.textTertiary)
            Text(value)
                .font(DesignTokens.TypeSize.bodyFont.monospacedDigit())
                .foregroundStyle(DesignTokens.Colors.textPrimary)
        }
        .accessibilityElement(children: .combine)
    }

    private func finishedContent(_ report: SweepDuplicateReport) -> some View {
        Group {
            if report.groups.isEmpty {
                emptyResult(report)
            } else if let batch = features.duplicateRemovalBatch(model: model) {
                LazyVStack(alignment: .leading, spacing: DesignTokens.Spacing.x2) {
                    summaryCard(report: report, batch: batch)
                        .padding(.bottom, DesignTokens.Spacing.x2)

                    ForEach(report.groups.prefix(displayedGroupLimit)) { group in
                        SweepDuplicateGroupRow(group: group, model: model, features: features)
                    }

                    if report.groups.count > displayedGroupLimit {
                        Button(String(localized: "显示更多")) {
                            displayedGroupLimit = min(
                                displayedGroupLimit + 100, report.groups.count)
                        }
                        .buttonStyle(QuietButtonStyle())
                        .padding(.top, DesignTokens.Spacing.x1)
                    }
                }
            }
        }
    }

    private func emptyResult(_ report: SweepDuplicateReport) -> some View {
        let title = report.isCoverageComplete
            ? String(localized: "未发现重复内容")
            : String(localized: "扫描覆盖不完整")
        let checked = SweepFormat.count(report.filesExamined)
        let message = report.isCoverageComplete
            ? String(
                localized: "本次检查了 \(checked) 个文件，没有发现内容完全相同的文件。",
                locale: SweepFormat.pluralLocale())
            : String(
                localized: "在可读取的 \(checked) 个文件中未发现重复内容。",
                locale: SweepFormat.pluralLocale())
        let thresholdChanged = report.options.minimumSize != features.duplicateOptions.minimumSize
        return VStack(alignment: .leading, spacing: DesignTokens.Spacing.x4) {
            EmptyStateView(symbol: "doc.on.doc", title: title, message: message)
                .frame(maxWidth: .infinity)
            if !report.isCoverageComplete {
                cautionNote(coverageDetails(report))
                if report.permissionDeniedCount > 0 {
                    SweepPermissionGuide(isCompact: true)
                }
            }
            if thresholdChanged {
                cautionNote(
                    String(
                        localized:
                            "结果按 \(SweepFormat.bytes(report.options.minimumSize)) 以上文件查找，重新查找以应用新设置"))
            } else {
                Text(String(
                    localized: "只比较了 \(SweepFormat.bytes(report.options.minimumSize)) 及以上的文件。"))
                    .font(DesignTokens.TypeSize.metadataFont)
                    .foregroundStyle(DesignTokens.Colors.textSecondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            minimumSizeControl
            retryButton
        }
    }

    private func coverageDetails(_ report: SweepDuplicateReport) -> String {
        var details: [String] = []
        if let rootIssue = report.rootIssue {
            let message: String
            switch rootIssue {
            case .excludedLocation:
                message = String(localized: "所选扫描根位于受保护或不参与比较的位置。")
            case .permissionDenied:
                message = String(localized: "无法访问所选扫描根：权限被拒绝。")
            case .unavailable:
                message = String(localized: "所选扫描根不存在或当前不可用。")
            case .notDirectory:
                message = String(localized: "所选扫描根不是可读取的目录。")
            case .unreadable:
                message = String(localized: "无法读取所选扫描根。")
            }
            details.append(message)
        }
        if report.unreadableCount > 0 {
            details.append(
                String(
                    localized: "有 \(SweepFormat.count(report.unreadableCount)) 项无法读取",
                    locale: SweepFormat.pluralLocale()))
        }
        if report.permissionDeniedCount > 0 {
            details.append(
                String(
                    localized: "其中 \(SweepFormat.count(report.permissionDeniedCount)) 项因权限拒绝",
                    locale: SweepFormat.pluralLocale()))
        }
        if report.cloudNotDownloadedCount > 0 {
            details.append(
                String(
                    localized: "有 \(SweepFormat.count(report.cloudNotDownloadedCount)) 个云端文件尚未下载，未参与比较",
                    locale: SweepFormat.pluralLocale()))
        }
        if report.isTruncated {
            details.append(String(localized: "候选文件达到上限，扫描已提前停止。"))
        }
        return details.joined(separator: "；")
    }

    private func summaryCard(
        report: SweepDuplicateReport, batch: SweepDuplicateRemovalBatch
    ) -> some View {
        let readout = byteReadout(for: batch.allocatedBytes)
        return DesignCard(hoverable: false) {
            CardHeaderRow(String(localized: "查找结果"), symbol: "doc.on.doc") {
                Button(String(localized: "重新查找")) {
                    features.startDuplicateScan(result: result)
                }
                .buttonStyle(SoftButtonStyle())
                .disabled(model.isBusy)
            }
        } content: {
            VStack(alignment: .leading, spacing: DesignTokens.Spacing.x3) {
                VStack(alignment: .leading, spacing: DesignTokens.Spacing.x1) {
                    DesignReadout(
                        value: readout.value,
                        unit: readout.unit,
                        size: DesignTokens.TypeSize.primaryReadout,
                        fit: .init(alignment: .leading, minimumScale: 0.8))
                    Text(String(localized: "本批分配大小"))
                        .font(DesignTokens.TypeSize.metadataFont)
                        .foregroundStyle(DesignTokens.Colors.textSecondary)
                }

                HStack(spacing: DesignTokens.Spacing.x6) {
                    summaryMetric(
                        title: String(localized: "重复组"),
                        value: SweepFormat.count(report.groups.count))
                    summaryMetric(
                        title: String(localized: "本批文件数"),
                        value: SweepFormat.count(batch.fileCount))
                }

                if batch.remainingCount > 0 {
                    remainingBatchNote(batch.remainingCount)
                }
                if batch.unavailableCount > 0 {
                    cautionNote(
                        String(
                            localized:
                                "有 \(SweepFormat.count(batch.unavailableCount)) 个仍勾选的文件没有可用保留副本，暂不能移入废纸篓。",
                            locale: SweepFormat.pluralLocale()))
                }
                if report.groups.contains(where: \.mayShareStorage) {
                    cautionNote(String(localized: "部分文件可能与克隆共享存储，删除后未必释放空间。"))
                }
                if !report.isCoverageComplete {
                    cautionNote(coverageDetails(report))
                    if report.permissionDeniedCount > 0 {
                        SweepPermissionGuide(isCompact: true)
                    }
                }

                let estimateNote = String(
                    localized:
                        "按分配大小估算；实际释放量可能不同，清倒废纸篓后才释放空间。")
                Text(estimateNote)
                    .font(DesignTokens.TypeSize.metadataFont)
                    .foregroundStyle(DesignTokens.Colors.textSecondary)
                    .lineLimit(1)
                    .help(estimateNote)

            }
        }
    }


    private func byteReadout(for bytes: Int64) -> (value: String, unit: String?) {
        let formatted = SweepFormat.bytes(bytes)
        guard let separator = formatted.lastIndex(where: { $0.isWhitespace }) else {
            return (formatted, nil)
        }
        let value = String(formatted[..<separator])
        let unit = String(formatted[formatted.index(after: separator)...])
        return (value, unit.isEmpty ? nil : unit)
    }

    private func summaryMetric(title: String, value: String) -> some View {
        VStack(alignment: .leading, spacing: DesignTokens.Spacing.x1) {
            Text(title)
                .font(DesignTokens.TypeSize.metadataFont)
                .foregroundStyle(DesignTokens.Colors.textTertiary)
            Text(value)
                .font(DesignTokens.TypeSize.cardReadoutFont.monospacedDigit())
                .foregroundStyle(DesignTokens.Colors.textPrimary)
        }
        .accessibilityElement(children: .combine)
    }

    private func cautionNote(_ message: String) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: DesignTokens.Spacing.x2) {
            Image(systemName: "exclamationmark.triangle.fill")
                .foregroundStyle(DesignTokens.Colors.statusAttention)
                .accessibilityHidden(true)
            Text(message)
                .font(DesignTokens.TypeSize.metadataFont)
                .foregroundStyle(DesignTokens.Colors.textSecondary)
                .fixedSize(horizontal: false, vertical: true)
        }
        .accessibilityElement(children: .combine)
    }


    private func remainingBatchNote(_ count: Int) -> some View {
        Text(
            String(
                localized: "仍有 \(SweepFormat.count(count)) 个勾选文件可在后续批次继续处理。",
                locale: SweepFormat.pluralLocale())
        )
        .font(DesignTokens.TypeSize.metadataFont)
        .foregroundStyle(DesignTokens.Colors.textSecondary)
        .fixedSize(horizontal: false, vertical: true)
    }

    private var stoppedCard: some View {
        DesignCard(hoverable: false) {
            CardHeaderRow(String(localized: "已停止查找"), symbol: "pause.circle")
        } content: {
            VStack(alignment: .leading, spacing: DesignTokens.Spacing.x3) {
                Text(String(localized: "本次查找已取消，尚未生成完整结果。"))
                    .font(DesignTokens.TypeSize.bodyFont)
                    .foregroundStyle(DesignTokens.Colors.textSecondary)
                minimumSizeControl
                retryButton
            }
        }
    }

    private func failureCard(_ message: String) -> some View {
        DesignCard(hoverable: false) {
            CardHeaderRow(String(localized: "无法查找重复内容"), symbol: "exclamationmark.triangle")
        } content: {
            VStack(alignment: .leading, spacing: DesignTokens.Spacing.x3) {
                Text(message)
                    .font(DesignTokens.TypeSize.bodyFont)
                    .foregroundStyle(DesignTokens.Colors.textSecondary)
                    .fixedSize(horizontal: false, vertical: true)
                minimumSizeControl
                retryButton
            }
        }
    }

    private var retryButton: some View {
        Button(String(localized: "重新查找")) {
            features.startDuplicateScan(result: result)
        }
        .buttonStyle(PrimaryButtonStyle())
        .disabled(model.isBusy)
        .fixedSize()
    }

    private var cleaningCard: some View {
        DesignCard(hoverable: false) {
            CardHeaderRow(String(localized: "正在移入废纸篓"), symbol: "trash") {
                Button(String(localized: "停止")) {
                    model.cancelBatch()
                }
                .buttonStyle(QuietButtonStyle())
                .disabled(!model.canCancelBatch)
            }
        } content: {
            VStack(alignment: .leading, spacing: DesignTokens.Spacing.x3) {
                if let progress = model.batchProgress, progress.total > 0 {
                    Text(
                        String(
                            localized:
                                "正在处理 \(SweepFormat.count(progress.completed)) / \(SweepFormat.count(progress.total)) 项",
                            locale: SweepFormat.pluralLocale())
                    )
                    .font(DesignTokens.TypeSize.bodyFont.monospacedDigit())
                    .foregroundStyle(DesignTokens.Colors.textPrimary)
                    LoadIntensityBar(
                        fraction: Double(progress.completed) / Double(progress.total),
                        tint: DesignTokens.Colors.accentFill
                    )
                    .accessibilityElement()
                    .accessibilityLabel(Text(String(localized: "清理进度")))
                    .accessibilityValue(
                        Text(
                            String(
                                localized:
                                    "\(SweepFormat.count(progress.completed)) / \(SweepFormat.count(progress.total))"
                            )))
                } else {
                    HStack(spacing: DesignTokens.Spacing.x2) {
                        BusyIndicator(label: String(localized: "正在移入废纸篓"))
                        Text(String(localized: "正在处理重复文件…"))
                            .font(DesignTokens.TypeSize.bodyFont)
                            .foregroundStyle(DesignTokens.Colors.textSecondary)
                    }
                }
            }
        }
    }

    private func outcomeCard(_ outcome: SweepWorkspaceOutcome) -> some View {
        let canUndo = features.canUndo(outcome, model: model)
        return DesignCard(hoverable: false) {
            CardHeaderRow(String(localized: "重复内容清理结果"), symbol: "checkmark.circle")
        } content: {
            VStack(alignment: .leading, spacing: DesignTokens.Spacing.x2) {
                Text(
                    String(
                        localized: "已移入废纸篓 \(outcome.trashedCount) 项",
                        locale: SweepFormat.pluralLocale())
                )
                .font(DesignTokens.TypeSize.bodyFont)
                .foregroundStyle(DesignTokens.Colors.textPrimary)
                Text(String(localized: "已移入项目的分配大小约 \(SweepFormat.bytes(outcome.reclaimedBytes))"))
                    .font(DesignTokens.TypeSize.metadataFont.monospacedDigit())
                    .foregroundStyle(DesignTokens.Colors.textSecondary)

                if outcome.failedCount > 0 {
                    Text(
                        String(
                            localized: "失败 \(SweepFormat.count(outcome.failedCount)) 项",
                            locale: SweepFormat.pluralLocale())
                    )
                    .font(DesignTokens.TypeSize.metadataFont)
                    .foregroundStyle(DesignTokens.Colors.statusAttention)
                }
                if outcome.skippedCount > 0 {
                    Text(
                        String(
                            localized: "跳过 \(SweepFormat.count(outcome.skippedCount)) 项",
                            locale: SweepFormat.pluralLocale())
                    )
                    .font(DesignTokens.TypeSize.metadataFont)
                    .foregroundStyle(DesignTokens.Colors.textSecondary)
                }
                if outcome.failedCount > 0, outcome.errorMessage != nil {
                    Text(String(localized: "失败原因"))
                        .font(DesignTokens.TypeSize.metadataFont)
                        .foregroundStyle(DesignTokens.Colors.textSecondary)
                }
                if let errorMessage = outcome.errorMessage {
                    Text(errorMessage)
                        .font(DesignTokens.TypeSize.metadataFont)
                        .foregroundStyle(DesignTokens.Colors.statusAttention)
                        .fixedSize(horizontal: false, vertical: true)
                }

                SweepTrashRecoveryGuide(
                    locations: outcome.trashAccessDeniedLocations,
                    canRetryUndo: outcome.trashAccessDeniedLocations.isEmpty
                        ? nil
                        : { features.canUndo(outcome, model: model) },
                    onRetryUndo: outcome.trashAccessDeniedLocations.isEmpty
                        ? nil
                        : { Task { await features.undoDuplicateCleanup(model: model, service: service) } })

                if outcome.trashAccessDeniedLocations.isEmpty, canUndo {
                    Button(String(localized: "撤销")) {
                        Task { await features.undoDuplicateCleanup(model: model, service: service) }
                    }
                    .buttonStyle(SoftButtonStyle())
                    .disabled(model.isBusy)
                    .fixedSize()
                }
            }
        }
    }

    private func stageTitle(for stage: SweepDuplicateStage) -> String {
        switch stage {
        case .enumerating: String(localized: "阶段 1/3 · 收集文件")
        case .sampling: String(localized: "阶段 2/3 · 比较片段")
        case .hashing: String(localized: "阶段 3/3 · 校验内容")
        }
    }
}
struct SweepDuplicatesActionBar: View {
    let model: SweepViewModel

    var body: some View {
        SweepDuplicatesActionBarContent(model: model, features: model.features)
    }
}

private struct SweepDuplicatesActionBarContent: View {
    @ObservedObject var model: SweepViewModel
    @ObservedObject var features: SweepFeaturesModel
    @Environment(\.sweepService) private var service

    var body: some View {
        if case .finished = features.duplicatePhase,
           let batch = features.duplicateRemovalBatch(model: model),
           batch.fileCount > 0
        {
            HStack(alignment: .center, spacing: DesignTokens.Spacing.x3) {
                VStack(alignment: .leading, spacing: DesignTokens.Spacing.x1) {
                    HStack(alignment: .firstTextBaseline, spacing: DesignTokens.Spacing.x2) {
                        Text(String(localized: "本批分配大小"))
                            .font(DesignTokens.TypeSize.metadataFont)
                            .foregroundStyle(DesignTokens.Colors.textSecondary)
                        Text(SweepFormat.bytes(batch.allocatedBytes))
                            .font(DesignTokens.TypeSize.bodyFont.monospacedDigit().weight(.semibold))
                            .foregroundStyle(DesignTokens.Colors.textPrimary)
                    }
                    HStack(spacing: DesignTokens.Spacing.x1) {
                        Text(String(localized: "本批文件数"))
                            .font(DesignTokens.TypeSize.metadataFont)
                            .foregroundStyle(DesignTokens.Colors.textTertiary)
                        Text(SweepFormat.count(batch.fileCount))
                            .font(DesignTokens.TypeSize.metadataFont.monospacedDigit())
                            .foregroundStyle(DesignTokens.Colors.textSecondary)
                    }
                }

                Spacer(minLength: DesignTokens.Spacing.x2)

                Button(String(localized: "移入废纸篓")) {
                    model.startDuplicateCleanup(using: service)
                }
                .buttonStyle(PrimaryButtonStyle())
                .keyboardShortcut(.delete, modifiers: .command)
                .disabled(model.isBusy)
                .help(String(localized: "移入废纸篓（⌘⌫）"))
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
}
