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
    @State private var volumeCapacity: SweepVolumeCapacity.Measurement?

    @Environment(\.colorSchemeContrast) private var contrast

    private var detailColor: Color {
        contrast == .increased ? DesignTokens.Colors.textPrimary : DesignTokens.Colors.textSecondary
    }

    var body: some View {
        DesignCard(hoverable: false) {
            CardHeaderRow(String(localized: "扫描范围"), symbol: "externaldrive") {
                StatusCapsule(title: availability.statusTitle, color: availability.statusColor)
                    .help(availability.statusDetail)
                    .accessibilityLabel(availability.statusTitle)
                    .accessibilityValue(availability.statusDetail)
            }
        } content: {
            VStack(alignment: .leading, spacing: DesignTokens.Spacing.x4) {
                scopeDescription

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

                HairlineDivider()

                VStack(alignment: .leading, spacing: DesignTokens.Spacing.x3) {
                    Text(String(localized: "扫描与清理的边界"))
                        .font(DesignTokens.TypeSize.cardTitleFont)
                        .foregroundStyle(DesignTokens.Colors.textPrimary)
                    ViewThatFits(in: .horizontal) {
                        HStack(alignment: .top, spacing: DesignTokens.Spacing.x6) {
                            promises
                        }
                        .fixedSize(horizontal: true, vertical: false)
                        VStack(alignment: .leading, spacing: DesignTokens.Spacing.x3) {
                            promises
                        }
                    }
                }

                HairlineDivider()

                if case .needsPermission = availability {
                    SweepPermissionGuide()
                } else {
                    SweepPermissionGuide(isCompact: true)
                }
            }
        }
        .task(id: target) {
            guard target == .startupVolume else {
                volumeCapacity = nil
                return
            }
            let value = await SweepVolumeCapacity.load()
            guard !Task.isCancelled else { return }
            volumeCapacity = value
        }
    }

    @ViewBuilder
    private var scopeDescription: some View {
        VStack(alignment: .leading, spacing: DesignTokens.Spacing.x2) {
            Text(String(localized: "所选范围"))
                .font(DesignTokens.TypeSize.metadataFont)
                .foregroundStyle(detailColor)

            switch target {
            case .startupVolume:
                if let volumeCapacity {
                    SweepVolumeCapacity(measurement: volumeCapacity)
                }
            case .folder:
                Text(String(localized: "文件夹"))
                    .font(DesignTokens.TypeSize.cardTitleFont)
                    .foregroundStyle(DesignTokens.Colors.textPrimary)
                Text(folder?.path ?? String(localized: "尚未选择文件夹"))
                    .font(DesignTokens.TypeSize.bodyFont.monospaced())
                    .foregroundStyle(detailColor)
                    .textSelection(.enabled)
                    .fixedSize(horizontal: false, vertical: true)
            }

            Text(target == .startupVolume
                ? String(localized: "只统计启动卷，不含系统只读快照和其他挂载点。分配大小不等于 APFS 去重后的实际占用。")
                : String(localized: "只统计文件夹内与其同卷的项目，不含其他挂载点。分配大小不等于 APFS 去重后的实际占用。"))
                .font(DesignTokens.TypeSize.bodyFont)
                .foregroundStyle(detailColor)
                .fixedSize(horizontal: false, vertical: true)
        }
    }

    @ViewBuilder
    private var promises: some View {
        promise(
            "lock.fill",
            title: String(localized: "受保护位置只读"),
            detail: String(localized: "展示占用，不允许清理。"))
        promise(
            "trash",
            title: String(localized: "默认移入废纸篓"),
            detail: String(localized: "可以恢复；直接删除不可撤销。"))
        promise(
            "eye.slash",
            title: String(localized: "读不到会如实标出"),
            detail: String(localized: "不会把不可读位置当成空。"))
    }

    private func promise(_ symbol: String, title: String, detail: String) -> some View {
        HStack(alignment: .top, spacing: DesignTokens.Spacing.x2) {
            Image(systemName: symbol)
                .font(.system(size: 13, weight: .medium))
                .foregroundStyle(detailColor)
                .frame(width: 18)
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: DesignTokens.Spacing.x1) {
                Text(title)
                    .font(DesignTokens.TypeSize.cardTitleFont)
                    .foregroundStyle(DesignTokens.Colors.textPrimary)
                Text(detail)
                    .font(DesignTokens.TypeSize.metadataFont)
                    .foregroundStyle(detailColor)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
        .accessibilityElement(children: .combine)
    }
}

struct SweepFailureCard: View {
    let message: String
    let canRetry: Bool
    let onRetry: () -> Void

    var body: some View {
        DesignCard(hoverable: false) {
            CardHeaderRow(
                String(localized: "扫描结果"), symbol: "exclamationmark.triangle",
                tint: DesignTokens.Colors.statusAttention)
        } content: {
            VStack(spacing: DesignTokens.Spacing.x3) {
                EmptyStateView(
                    symbol: "exclamationmark.triangle",
                    title: String(localized: "扫描失败"),
                    message: message)
                Button(String(localized: "重试扫描"), action: onRetry)
                    .buttonStyle(SoftButtonStyle())
                    .disabled(!canRetry)
            }
            .frame(maxWidth: .infinity)
        }
    }
}

struct SweepCancelledCard: View {
    let canRetry: Bool
    let onRetry: () -> Void

    var body: some View {
        DesignCard(hoverable: false) {
            CardHeaderRow(String(localized: "扫描结果"), symbol: "stop.circle")
        } content: {
            VStack(spacing: DesignTokens.Spacing.x3) {
                EmptyStateView(
                    symbol: "stop.circle",
                    title: String(localized: "扫描已取消"),
                    message: String(localized: "未完成的扫描不会保留为结果。"))
                Button(String(localized: "重新扫描"), action: onRetry)
                    .buttonStyle(SoftButtonStyle())
                    .disabled(!canRetry)
            }
            .frame(maxWidth: .infinity)
        }
    }
}

struct SweepEmptyResultCard: View {
    let coverage: SweepScanCoverage
    let isRootComplete: Bool
    let canRetry: Bool
    let onRetry: () -> Void

    private var isComplete: Bool {
        isRootComplete && coverage.permissionDenied == 0
            && coverage.otherUnreadable == 0 && coverage.skippedMounts == 0
    }

    private var message: String {
        if coverage.isPermissionLimited {
            return String(localized: "读取权限受限，无法判断这里是否为空。")
        }
        if !isComplete {
            return String(localized: "部分位置未读取或已跳过，无法判断这里是否为空。")
        }
        return String(localized: "这个位置没有可展示的子项目。")
    }

    var body: some View {
        DesignCard(hoverable: false) {
            CardHeaderRow(String(localized: "扫描结果"), symbol: "folder")
        } content: {
            VStack(alignment: .leading, spacing: DesignTokens.Spacing.x3) {
                VStack(spacing: DesignTokens.Spacing.x3) {
                    EmptyStateView(
                        symbol: isComplete ? "folder" : "questionmark.folder",
                        title: isComplete ? String(localized: "这里是空的")
                            : (coverage.isPermissionLimited
                                ? String(localized: "部分内容无法读取") : String(localized: "内容未完全扫描")),
                        message: message)
                    Button(String(localized: "重新扫描"), action: onRetry)
                        .buttonStyle(SoftButtonStyle())
                        .disabled(!canRetry)
                }
                .frame(maxWidth: .infinity)

                if coverage.isPermissionLimited {
                    HairlineDivider()
                    SweepPermissionGuide()
                }
            }
        }
    }
}
