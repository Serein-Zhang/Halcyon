import HalcyonCore
import HalcyonUI
import SwiftUI

struct SweepOverviewCard: View {
    let result: SweepScanResult
    let scope: SweepScope?
    let selection: SweepViewModel.SelectionSummary
    let resultDate: Date?
    let showsPermissionGuide: Bool

    @State private var showsUnreadableExamples = false
    @State private var volumeCapacity: SweepVolumeCapacity.Measurement?
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.colorSchemeContrast) private var contrast

    private var coverageIsComplete: Bool {
        result.coverage.permissionDenied == 0
            && result.coverage.otherUnreadable == 0 && result.coverage.skippedMounts == 0
    }

    private var metadataColor: Color {
        contrast == .increased ? DesignTokens.Colors.textSecondary : DesignTokens.Colors.textTertiary
    }

    /// 「覆盖完整」 only when every location was read and every size is whole; sizes that are lower
    /// bounds without any unreadable location are named as such, not as complete coverage.
    private var coverageTitle: String {
        if !coverageIsComplete { return String(localized: "覆盖不完整") }
        return result.root.isComplete ? String(localized: "覆盖完整") : String(localized: "读数为下限")
    }

    var body: some View {
        DesignCard(hoverable: false) {
            CardHeaderRow(String(localized: "扫描概要"), symbol: "externaldrive") {
                StatusCapsule(title: coverageTitle, color: coverageIsComplete
                    ? DesignTokens.Colors.textSecondary : DesignTokens.Colors.statusAttention)
            }
        } content: {
            VStack(alignment: .leading, spacing: DesignTokens.Spacing.x4) {
                HStack(alignment: .top, spacing: DesignTokens.Spacing.x3) {
                    VStack(alignment: .leading, spacing: DesignTokens.Spacing.x1) {
                        Text(result.root.displayName)
                            .font(DesignTokens.TypeSize.cardTitleFont)
                            .foregroundStyle(DesignTokens.Colors.textPrimary)
                            .fixedSize(horizontal: false, vertical: true)
                        Text(scopeDescription)
                            .font(DesignTokens.TypeSize.metadataFont)
                            .foregroundStyle(metadataColor)
                            .textSelection(.enabled)
                            .fixedSize(horizontal: false, vertical: true)
                        if let resultDate {
                            SweepResultFreshness(scannedAt: resultDate, isFromIndex: false)
                        }
                    }
                    Spacer(minLength: DesignTokens.Spacing.x2)
                    VStack(alignment: .trailing, spacing: DesignTokens.Spacing.x1) {
                        Text(String(localized: "分配大小"))
                            .font(DesignTokens.TypeSize.metadataFont)
                            .foregroundStyle(metadataColor)
                        Text(SweepFormat.size(result.root.usage, isComplete: result.root.isComplete).text)
                            .font(DesignTokens.TypeSize.cardReadoutFont.monospacedDigit())
                            .foregroundStyle(
                                result.root.usage == nil ? metadataColor : DesignTokens.Colors.textPrimary)
                            .fixedSize(horizontal: true, vertical: false)
                            .accessibilityLabel(
                                SweepFormat.size(result.root.usage, isComplete: result.root.isComplete)
                                    .accessibilityText)
                    }
                }

                HStack(alignment: .top, spacing: DesignTokens.Spacing.x4) {
                    summaryMetric(
                        String(localized: "项目数"),
                        value: SweepFormat.count(result.root.itemCount > 0 ? result.root.itemCount - 1 : 0))
                    summaryMetric(
                        String(localized: "逻辑大小"),
                        value: logicalSizeLabel,
                        accessibilityValue: logicalSizeAccessibility)
                }

                if case .some(.startupVolume) = scope, let volumeCapacity {
                    HairlineDivider()
                    SweepVolumeCapacity(measurement: volumeCapacity, selection: selection)
                }

                if !coverageIsComplete || !result.root.isComplete {
                    HairlineDivider()
                    coverageDetails
                }

                if result.coverage.isPermissionLimited && showsPermissionGuide {
                    HairlineDivider()
                    SweepPermissionGuide()
                }
            }
        }
        .task(id: scope) {
            guard case .some(.startupVolume) = scope else {
                volumeCapacity = nil
                return
            }
            let value = await SweepVolumeCapacity.load()
            guard !Task.isCancelled else { return }
            volumeCapacity = value
        }
    }

    private var coverageDetails: some View {
        VStack(alignment: .leading, spacing: DesignTokens.Spacing.x2) {
            if !coverageIsComplete {
                Text(coverageSummary)
                    .font(DesignTokens.TypeSize.metadataFont.monospacedDigit())
                    .foregroundStyle(DesignTokens.Colors.statusAttention)
                    .fixedSize(horizontal: false, vertical: true)
            }
            if !result.root.isComplete {
                Text(String(localized: "部分项目只读到一部分，大小写作「≥」。"))
                    .font(DesignTokens.TypeSize.metadataFont)
                    .foregroundStyle(metadataColor)
                    .fixedSize(horizontal: false, vertical: true)
            }
            if !coverageIsComplete && !result.coverage.unreadableExamples.isEmpty {
                Button {
                    withAnimation(DesignTokens.Motion.animation(for: .standard, reduceMotion: reduceMotion)) {
                        showsUnreadableExamples.toggle()
                    }
                } label: {
                    HStack(spacing: DesignTokens.Spacing.x1) {
                        Image(systemName: showsUnreadableExamples ? "chevron.down" : "chevron.right")
                        Text(String(localized: "不可读路径示例（\(result.coverage.unreadableExamples.count)）"))
                    }
                }
                .buttonStyle(QuietButtonStyle(isLink: true))
                .accessibilityValue(showsUnreadableExamples
                    ? String(localized: "已展开") : String(localized: "已收起"))

                if showsUnreadableExamples {
                    VStack(alignment: .leading, spacing: DesignTokens.Spacing.x1) {
                        ForEach(result.coverage.unreadableExamples, id: \.absoluteString) { url in
                            Text(SweepFormat.displayPath(url))
                                .font(DesignTokens.TypeSize.metadataFont.monospaced())
                                .foregroundStyle(contrast == .increased
                                    ? DesignTokens.Colors.textPrimary : DesignTokens.Colors.textSecondary)
                                .textSelection(.enabled)
                                .fixedSize(horizontal: false, vertical: true)
                        }
                    }
                    .transition(.opacity)
                }
            }
        }
    }

    private var coverageSummary: String {
        var parts: [String] = []
        if result.coverage.permissionDenied > 0 {
            let count = SweepFormat.count(result.coverage.permissionDenied)
            parts.append(String(localized: "权限拒绝 \(count) 处"))
        }
        if result.coverage.otherUnreadable > 0 {
            let count = SweepFormat.count(result.coverage.otherUnreadable)
            parts.append(String(localized: "其他不可读 \(count) 处"))
        }
        if result.coverage.skippedMounts > 0 {
            let count = SweepFormat.count(result.coverage.skippedMounts)
            parts.append(String(localized: "跳过挂载点 \(count) 处"))
        }
        return parts.joined(separator: " · ")
    }

    private var scopeDescription: String {
        switch scope {
        case .some(.startupVolume): String(localized: "启动卷")
        case .some(.folder(let url)): String(localized: "文件夹 · \(url.path)")
        case .none: String(localized: "最近一次扫描")
        }
    }

    private var logicalSizeLabel: String {
        guard let logical = result.root.usage?.logical else { return "—" }
        let value = SweepFormat.bytes(logical)
        return result.root.isComplete ? value : "≥ \(value)"
    }

    private var logicalSizeAccessibility: String {
        guard let logical = result.root.usage?.logical else { return String(localized: "未知大小") }
        let value = SweepFormat.bytes(logical)
        return result.root.isComplete ? value : String(localized: "至少 \(value)")
    }

    private func summaryMetric(
        _ title: String, value: String, accessibilityValue: String? = nil
    ) -> some View {
        VStack(alignment: .leading, spacing: DesignTokens.Spacing.x1) {
            Text(title)
                .font(DesignTokens.TypeSize.metadataFont)
                .foregroundStyle(metadataColor)
            Text(value)
                .font(DesignTokens.TypeSize.cardTitleFont.monospacedDigit())
                .foregroundStyle(value == "—" ? metadataColor : DesignTokens.Colors.textPrimary)
                .fixedSize(horizontal: true, vertical: false)
                .accessibilityLabel(accessibilityValue ?? value)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .accessibilityElement(children: .combine)
    }
}
