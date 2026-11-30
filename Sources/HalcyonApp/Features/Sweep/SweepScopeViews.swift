import AppKit
import HalcyonCore
import HalcyonUI
import SwiftUI


enum SweepScanTarget: String, CaseIterable {
    case startupVolume
    case folder
}

struct SweepIdleScopeCard: View {
    let target: SweepScanTarget
    let folder: URL?
    let availability: ModuleBackendAvailability
    let folderError: String?

    var body: some View {
        DesignCard(hoverable: false) {
            CardHeaderRow(String(localized: "扫描范围"), symbol: "externaldrive") {
                StatusCapsule(title: availability.statusTitle, color: availability.statusColor)
                    .help(availability.statusDetail)
                    .accessibilityLabel(availability.statusTitle)
                    .accessibilityValue(availability.statusDetail)
            }
        } content: {
            VStack(alignment: .leading, spacing: DesignTokens.Spacing.x3) {
                scopeDescription

                VStack(alignment: .leading, spacing: DesignTokens.Spacing.x2) {
                    notice("lock.fill", text: String(localized: "系统保护目录只展示，不可清理。"))
                    notice("trash", text: String(localized: "清理默认移入废纸篓，可撤销。"))
                    notice("hand.raised.fill", text: String(localized: "完全磁盘访问只扩大可读范围；无权读取的位置会如实标出，不会当作空。"))
                }

                SweepFullDiskAccessLink()

                if availability != .ready {
                    Label(availability.statusDetail, systemImage: "exclamationmark.triangle")
                        .font(DesignTokens.TypeSize.bodyFont)
                        .foregroundStyle(availability.statusColor)
                        .fixedSize(horizontal: false, vertical: true)
                }

                if let folderError {
                    Text(folderError)
                        .font(DesignTokens.TypeSize.bodyFont)
                        .foregroundStyle(DesignTokens.Colors.statusAttention)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
        }
    }

    @ViewBuilder
    private var scopeDescription: some View {
        switch target {
        case .startupVolume:
            VStack(alignment: .leading, spacing: DesignTokens.Spacing.x1) {
                Text(String(localized: "启动卷 · /System/Volumes/Data"))
                    .font(DesignTokens.TypeSize.cardTitleFont)
                    .foregroundStyle(DesignTokens.Colors.textPrimary)
                Text(String(localized: "只统计这一卷，不含系统只读快照和其他磁盘。分配大小不等于 APFS 去重后的实际占用。"))
                    .font(DesignTokens.TypeSize.bodyFont)
                    .foregroundStyle(DesignTokens.Colors.textSecondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
        case .folder:
            VStack(alignment: .leading, spacing: DesignTokens.Spacing.x1) {
                Text(String(localized: "文件夹"))
                    .font(DesignTokens.TypeSize.cardTitleFont)
                    .foregroundStyle(DesignTokens.Colors.textPrimary)
                Text(folder?.path ?? String(localized: "尚未选择文件夹"))
                    .font(DesignTokens.TypeSize.bodyFont.monospaced())
                    .foregroundStyle(DesignTokens.Colors.textSecondary)
                    .textSelection(.enabled)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
    }

    private func notice(_ symbol: String, text: String) -> some View {
        HStack(alignment: .top, spacing: DesignTokens.Spacing.x2) {
            Image(systemName: symbol)
                .font(.system(size: 12, weight: .medium))
                .foregroundStyle(DesignTokens.Colors.textTertiary)
                .frame(width: 16)
                .accessibilityHidden(true)
            Text(text)
                .font(DesignTokens.TypeSize.bodyFont)
                .foregroundStyle(DesignTokens.Colors.textSecondary)
                .fixedSize(horizontal: false, vertical: true)
        }
    }
}

struct SweepScanningCard: View {
    let progress: SweepScanProgress?

    var body: some View {
        DesignCard(hoverable: false) {
            CardHeaderRow(String(localized: "正在扫描"), symbol: "magnifyingglass")
        } content: {
            VStack(alignment: .leading, spacing: DesignTokens.Spacing.x3) {
                SweepIndeterminateProgressBar()
                    .accessibilityLabel(String(localized: "扫描进行中"))

                HStack(alignment: .top, spacing: DesignTokens.Spacing.x3) {
                    metric(
                        title: String(localized: "已发现项目"),
                        value: progress.map { SweepFormat.count($0.items) } ?? "—",
                        numericValue: Double(progress?.items ?? 0))
                    metric(
                        title: String(localized: "已计量分配大小"),
                        value: progress.map { SweepFormat.bytes($0.usage.allocated) } ?? "—",
                        numericValue: Double(progress?.usage.allocated ?? 0))
                    metric(
                        title: String(localized: "逻辑大小"),
                        value: progress.map { SweepFormat.bytes($0.usage.logical) } ?? "—",
                        numericValue: Double(progress?.usage.logical ?? 0))
                }

                Text(String(localized: "完成前不能清理；取消后不保留任何部分结果。"))
                    .font(DesignTokens.TypeSize.metadataFont)
                    .foregroundStyle(DesignTokens.Colors.textTertiary)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
    }

    private func metric(title: String, value: String, numericValue: Double) -> some View {
        VStack(alignment: .leading, spacing: DesignTokens.Spacing.x1) {
            Text(title)
                .font(DesignTokens.TypeSize.metadataFont)
                .foregroundStyle(DesignTokens.Colors.textTertiary)
                .fixedSize(horizontal: false, vertical: true)
            Group {
                if #available(macOS 14.0, *) {
                    Text(verbatim: value).contentTransition(.numericText(value: numericValue))
                } else {
                    Text(verbatim: value)
                }
            }
            .font(DesignTokens.TypeSize.cardReadoutFont.monospacedDigit())
            .foregroundStyle(value == "—" ? DesignTokens.Colors.textTertiary : DesignTokens.Colors.textPrimary)
            .lineLimit(1)
            .minimumScaleFactor(0.85)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}

struct SweepIndeterminateProgressBar: View {
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var isAnimating = false

    var body: some View {
        GeometryReader { geometry in
            let segmentWidth = max(geometry.size.width * 0.3, 28)
            ZStack(alignment: .leading) {
                Capsule().fill(DesignTokens.Colors.hoverFill)
                if reduceMotion {
                    Capsule()
                        .fill(DesignTokens.Colors.accentFill)
                        .opacity(isAnimating ? 0.5 : 1)
                } else {
                    Capsule()
                        .fill(DesignTokens.Colors.accentFill)
                        .frame(width: segmentWidth)
                        .offset(x: isAnimating ? geometry.size.width - segmentWidth : -segmentWidth)
                }
            }
            .clipShape(Capsule())
        }
        .frame(height: 4)
        .onAppear(perform: beginAnimation)
        .onChange(of: reduceMotion) { _ in beginAnimation() }
    }

    private func beginAnimation() {
        isAnimating = false
        let animation = reduceMotion
            ? Animation.easeInOut(duration: 1.2).repeatForever(autoreverses: true)
            : Animation.linear(duration: 1.35).repeatForever(autoreverses: false)
        withAnimation(animation) { isAnimating = true }
    }
}

struct SweepFailureCard: View {
    let message: String
    let canRetry: Bool
    let onRetry: () -> Void

    var body: some View {
        DesignCard(hoverable: false) {
            CardHeaderRow(
                String(localized: "扫描失败"), symbol: "exclamationmark.triangle.fill",
                tint: DesignTokens.Colors.statusAttention)
        } content: {
            VStack(alignment: .leading, spacing: DesignTokens.Spacing.x3) {
                Text(message)
                    .font(DesignTokens.TypeSize.bodyFont)
                    .foregroundStyle(DesignTokens.Colors.textPrimary)
                    .fixedSize(horizontal: false, vertical: true)
                Button(String(localized: "重试"), action: onRetry)
                    .buttonStyle(SoftButtonStyle())
                    .frame(height: 30)
                    .disabled(!canRetry)
            }
        }
    }
}

struct SweepCancelledCard: View {
    let canRetry: Bool
    let onRetry: () -> Void

    var body: some View {
        DesignCard(hoverable: false) {
            CardHeaderRow(String(localized: "扫描已取消"), symbol: "stop.circle")
        } content: {
            VStack(alignment: .leading, spacing: DesignTokens.Spacing.x3) {
                Text(String(localized: "未完成的扫描不会保留为结果。"))
                    .font(DesignTokens.TypeSize.bodyFont)
                    .foregroundStyle(DesignTokens.Colors.textSecondary)
                Button(String(localized: "重新扫描"), action: onRetry)
                    .buttonStyle(SoftButtonStyle())
                    .frame(height: 30)
                    .disabled(!canRetry)
            }
        }
    }
}

struct SweepEmptyResultCard: View {
    let coverage: SweepScanCoverage

    var body: some View {
        DesignCard(hoverable: false) {
            CardHeaderRow(String(localized: "没有可展示项目"), symbol: "folder")
        } content: {
            VStack(alignment: .leading, spacing: DesignTokens.Spacing.x3) {
                Text(String(localized: "扫描根目录没有可展示的子项。"))
                    .font(DesignTokens.TypeSize.bodyFont)
                    .foregroundStyle(DesignTokens.Colors.textSecondary)
                if coverage.permissionDenied > 0 || coverage.otherUnreadable > 0 || coverage.skippedMounts > 0 {
                    Text(coverage.summary)
                        .font(DesignTokens.TypeSize.bodyFont.monospacedDigit())
                        .foregroundStyle(DesignTokens.Colors.statusAttention)
                        .fixedSize(horizontal: false, vertical: true)
                }
                if coverage.isPermissionLimited {
                    Text(String(localized: "结果可能受读取权限限制。"))
                        .font(DesignTokens.TypeSize.bodyFont)
                        .foregroundStyle(DesignTokens.Colors.textSecondary)
                    SweepFullDiskAccessLink()
                }
            }
        }
    }
}

struct SweepFullDiskAccessLink: View {
    var body: some View {
        Button {
            guard let url = URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_AllFiles")
            else { return }
            NSWorkspace.shared.open(url)
        } label: {
            Label(String(localized: "打开完全磁盘访问设置"), systemImage: "arrow.up.forward.square")
        }
        .buttonStyle(QuietButtonStyle(isLink: true))
    }
}
