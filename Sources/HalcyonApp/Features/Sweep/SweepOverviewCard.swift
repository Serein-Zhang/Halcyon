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
    private var coverageStatusColor: Color {
        coverageIsComplete && result.root.isComplete
            ? DesignTokens.Colors.statusNormal
            : DesignTokens.Colors.statusAttention
    }

    private var coverageStatusBadge: some View {
        HStack(spacing: DesignTokens.Spacing.x1) {
            Circle()
                .fill(coverageStatusColor)
                .frame(width: 4, height: 4)
                .accessibilityHidden(true)
            Text(coverageTitle)
                .font(.system(size: 10, weight: .medium))
                .foregroundStyle(coverageStatusColor)
        }
        .padding(.horizontal, DesignTokens.Spacing.x1)
        .padding(.vertical, 2)
        .background(DesignTokens.Colors.hoverFill, in: Capsule())
        .fixedSize(horizontal: true, vertical: false)
    }

    var body: some View {
        DesignCard(hoverable: false) {
            VStack(alignment: .leading, spacing: DesignTokens.Spacing.x2) {
                heroHeader

                if case .some(.startupVolume) = scope, let volumeCapacity {
                    SweepVolumeCapacity(measurement: volumeCapacity, selection: selection)
                }

                HStack(alignment: .firstTextBaseline, spacing: DesignTokens.Spacing.x1) {
                    coverageStatusBadge
                    Text(coverageFootnotes)
                        .font(DesignTokens.TypeSize.metadataFont)
                        .foregroundStyle(metadataColor)
                        .fixedSize(horizontal: false, vertical: true)
                }

                if !coverageIsComplete && !result.coverage.unreadableExamples.isEmpty {
                    unreadableExamplesDisclosure
                }

                if result.coverage.isPermissionLimited && showsPermissionGuide {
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

    private var heroHeader: some View {
        ViewThatFits(in: .horizontal) {
            HStack(alignment: .center, spacing: DesignTokens.Spacing.x3) {
                identityColumn
                Spacer(minLength: DesignTokens.Spacing.x3)
                allocationReadout
            }

            VStack(alignment: .leading, spacing: DesignTokens.Spacing.x1) {
                HStack(alignment: .center, spacing: DesignTokens.Spacing.x3) {
                    volumeIcon
                    Text(result.root.displayName)
                        .font(.system(size: 15, weight: .semibold))
                        .foregroundStyle(DesignTokens.Colors.textPrimary)
                        .lineLimit(2)
                        .fixedSize(horizontal: false, vertical: true)
                    Spacer(minLength: DesignTokens.Spacing.x2)
                    allocationReadout
                }

                metadataText
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
    }

    private var identityColumn: some View {
        HStack(alignment: .center, spacing: DesignTokens.Spacing.x3) {
            volumeIcon
            VStack(alignment: .leading, spacing: DesignTokens.Spacing.x1) {
                Text(result.root.displayName)
                    .font(.system(size: 15, weight: .semibold))
                    .foregroundStyle(DesignTokens.Colors.textPrimary)
                    .lineLimit(2)
                    .fixedSize(horizontal: false, vertical: true)
                metadataText
                    .lineLimit(1)
                    .fixedSize(horizontal: true, vertical: false)
            }
        }
    }

    private var volumeIcon: some View {
        Image(systemName: volumeSymbol)
            .font(.system(size: 28, weight: .regular))
            .foregroundStyle(metadataColor)
            .frame(width: 32, height: 32)
            .accessibilityHidden(true)
    }

    private var volumeSymbol: String {
        if case .some(.folder) = scope { return "folder" }
        return "externaldrive"
    }

    private var allocationReadout: some View {
        VStack(alignment: .trailing, spacing: DesignTokens.Spacing.x1) {
            Text(String(localized: "分配大小"))
                .font(DesignTokens.TypeSize.metadataFont)
                .foregroundStyle(metadataColor)
            Text(allocationSize.text)
                .font(DesignTokens.TypeSize.cardReadoutFont.monospacedDigit())
                .foregroundStyle(
                    allocationSize.isUnknown ? metadataColor : DesignTokens.Colors.textPrimary)
                .fixedSize(horizontal: true, vertical: false)
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(String(localized: "分配大小"))
        .accessibilityValue(allocationSize.accessibilityText)
    }

    private var allocationSize: SweepSizeLabel {
        SweepFormat.size(result.root.usage, isComplete: result.root.isComplete)
    }

    private var metadataText: some View {
        Text(metadata)
            .font(DesignTokens.TypeSize.metadataFont.monospacedDigit())
            .foregroundStyle(metadataColor)
            .textSelection(.enabled)
    }

    private var metadata: String {
        var parts = [scopeDescription]
        if let resultDate {
            let time = resultDate.formatted(
                date: Calendar.current.isDateInToday(resultDate) ? .omitted : .abbreviated,
                time: .shortened)
            parts.append(String(localized: "扫描于 \(time)"))
        }
        let itemCount = result.root.itemCount > 0 ? result.root.itemCount - 1 : 0
        parts.append(String(localized: "\(SweepFormat.count(itemCount)) 项"))
        parts.append("\(String(localized: "逻辑大小")) \(logicalSizeLabel)")
        return parts.joined(separator: " · ")
    }

    private var unreadableExamplesDisclosure: some View {
        VStack(alignment: .leading, spacing: DesignTokens.Spacing.x2) {
            Button {
                withAnimation(DesignTokens.Motion.animation(for: .standard, reduceMotion: reduceMotion)) {
                    showsUnreadableExamples.toggle()
                }
            } label: {
                HStack(spacing: DesignTokens.Spacing.x1) {
                    Image(systemName: showsUnreadableExamples ? "chevron.down" : "chevron.right")
                    Text(String(
                        localized: "不可读路径示例（\(result.coverage.unreadableExamples.count)）",
                        locale: SweepFormat.pluralLocale()))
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

    private var coverageFootnotes: String {
        var sentences: [String] = []
        if !coverageIsComplete {
            sentences.append(String(localized: "未能完整扫描：\(coverageSummary)。"))
        }
        if !result.root.isComplete {
            sentences.append(String(localized: "部分项目只读到一部分，大小写作「≥」。"))
        }
        if case .some(.startupVolume) = scope {
            sentences.append(String(localized: "移入废纸篓的项目在清倒废纸篓前仍占用空间。"))
        }
        return sentences.joined(separator: " ")
    }

    private var coverageSummary: String {
        var parts: [String] = []
        if result.coverage.permissionDenied > 0 {
            parts.append(String(localized: "权限拒绝 \(result.coverage.permissionDenied) 处", locale: SweepFormat.pluralLocale()))
        }
        if result.coverage.otherUnreadable > 0 {
            parts.append(String(localized: "其他不可读 \(result.coverage.otherUnreadable) 处", locale: SweepFormat.pluralLocale()))
        }
        if result.coverage.skippedMounts > 0 {
            parts.append(String(localized: "跳过挂载点 \(result.coverage.skippedMounts) 处", locale: SweepFormat.pluralLocale()))
        }
        return parts.joined(separator: ", ")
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
}
