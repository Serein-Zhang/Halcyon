import AppKit
import HalcyonCore
import HalcyonPlatform
import HalcyonUI
import SwiftUI

struct SweepDuplicateGroupRow: View {
    let group: SweepDuplicateGroup
    @ObservedObject var model: SweepViewModel
    @ObservedObject var features: SweepFeaturesModel
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var isExpanded = true

    init(group: SweepDuplicateGroup, model: SweepViewModel, features: SweepFeaturesModel) {
        self.group = group
        self.model = model
        self.features = features
    }

    var body: some View {
        DesignCard(hoverable: false) {
            header
        } content: {
            if isExpanded {
                VStack(alignment: .leading, spacing: 0) {
                    HairlineDivider()
                    LazyVStack(alignment: .leading, spacing: 0) {
                        ForEach(group.files) { file in
                            fileRow(file)
                            if file.id != group.files.last?.id {
                                HairlineDivider()
                            }
                        }
                    }
                }
                .transition(.opacity)
            }
        }
    }

    private var header: some View {
        HStack(alignment: .top, spacing: DesignTokens.Spacing.x2) {
            Image(nsImage: SweepDuplicateFileIconCache.icon(
                forExtension: keeperURL.pathExtension))
                .resizable()
                .aspectRatio(contentMode: .fit)
                .frame(width: 28, height: 28)
                .accessibilityHidden(true)

            VStack(alignment: .leading, spacing: DesignTokens.Spacing.x1) {
                HStack(alignment: .firstTextBaseline, spacing: DesignTokens.Spacing.x2) {
                    Text(keeperURL.lastPathComponent)
                        .font(DesignTokens.TypeSize.cardTitleFont)
                        .foregroundStyle(DesignTokens.Colors.textPrimary)
                        .fixedSize(horizontal: false, vertical: true)
                }

                HStack(spacing: DesignTokens.Spacing.x2) {
                    Text(String(localized: "\(SweepFormat.count(group.files.count)) 份 · 每份 \(SweepFormat.bytes(group.size))", locale: SweepFormat.pluralLocale()))
                        .font(DesignTokens.TypeSize.metadataFont)
                        .foregroundStyle(DesignTokens.Colors.textTertiary)
                        .fixedSize(horizontal: false, vertical: true)

                    if group.mayShareStorage {
                        HStack(spacing: DesignTokens.Spacing.x1) {
                            Image(systemName: "exclamationmark.circle.fill")
                                .accessibilityHidden(true)
                            Text(String(localized: "可能共享存储"))
                        }
                        .font(DesignTokens.TypeSize.metadataFont)
                        .foregroundStyle(DesignTokens.Colors.statusAttention)
                        .fixedSize(horizontal: true, vertical: false)
                        .help(String(localized: "可能共享存储，删除后未必释放空间"))
                        .accessibilityElement(children: .ignore)
                        .accessibilityLabel(String(localized: "可能共享存储，删除后未必释放空间"))
                    }
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .accessibilityElement(children: .combine)

            VStack(alignment: .trailing, spacing: DesignTokens.Spacing.x1) {
                Text(String(localized: "本组可回收"))
                    .font(DesignTokens.TypeSize.metadataFont)
                    .foregroundStyle(DesignTokens.Colors.textTertiary)
                Text(SweepFormat.bytes(markedReclaimableBytes))
                    .font(DesignTokens.TypeSize.bodyFont.monospacedDigit().weight(.semibold))
                    .foregroundStyle(DesignTokens.Colors.textPrimary)
                    .lineLimit(1)
                    .fixedSize()
                    .accessibilityLabel(String(localized: "本组可回收大小"))
            }
            .accessibilityElement(children: .combine)

            Button {
                withAnimation(DesignTokens.Motion.animation(for: .standard, reduceMotion: reduceMotion)) {
                    isExpanded.toggle()
                }
            } label: {
                Image(systemName: isExpanded ? "chevron.down" : "chevron.right")
                    .font(.system(size: 11, weight: .semibold))
                    .foregroundStyle(DesignTokens.Colors.textSecondary)
                    .frame(width: 24, height: 24)
                    .contentShape(Rectangle())
            }
            .buttonStyle(QuietButtonStyle())
            .disabled(model.isBusy)
            .accessibilityLabel(
                isExpanded
                    ? String(localized: "收起重复内容")
                    : String(localized: "展开重复内容"))
        }
    }

    private var recommendationMark: some View {
        Text(String(localized: "推荐"))
            .font(DesignTokens.TypeSize.metadataFont)
            .foregroundStyle(DesignTokens.Colors.accentText)
            .fixedSize(horizontal: true, vertical: false)
            .accessibilityLabel(String(localized: "推荐保留项"))
    }
    private var gitRepositoryMark: some View {
        Text(String(localized: "Git 仓库"))
            .font(DesignTokens.TypeSize.metadataFont)
            .foregroundStyle(DesignTokens.Colors.textTertiary)
            .fixedSize(horizontal: true, vertical: false)
            .accessibilityLabel(String(localized: "位于 Git 仓库"))
    }
    private func fileRow(_ file: SweepDuplicateFile) -> some View {
        let fileName = file.url.lastPathComponent
        let isKeeper = keeperURL == file.url
        let isRecommended = group.recommendedKeeper.url == file.url
        let isMarked = features.duplicateSelection?.isMarkedForRemoval(file.url, in: group.id) ?? false
        let isRemoved = model.isRemoved(file.url)
        let modifiedDate = file.modified.formatted(Self.shortDateFormat)
        let displayPath = SweepFormat.displayPath(file.url)

        return HStack(alignment: .top, spacing: DesignTokens.Spacing.x2) {
            Button {
                features.setDuplicateKeeper(file.url, in: group.id)
            } label: {
                Image(systemName: isKeeper ? "largecircle.fill.circle" : "circle")
                    .font(.system(size: 14, weight: .medium))
                    .foregroundStyle(isKeeper ? DesignTokens.Colors.accentText : DesignTokens.Colors.textSecondary)
                    .frame(width: 24, height: 24)
                    .contentShape(Rectangle())
            }
            .buttonStyle(QuietButtonStyle(isLink: !isKeeper))
            .disabled(model.isBusy || isRemoved || features.duplicateSelection == nil)
            .help(
                isKeeper
                    ? String(localized: "当前保留项")
                    : String(localized: "设为保留项"))
            .accessibilityLabel(String(localized: "设为保留项 \(fileName)"))
            .accessibilityValue(
                isRemoved
                    ? String(localized: "已移入废纸篓")
                    : isKeeper
                        ? String(localized: "当前保留项")
                        : String(localized: "未选为保留项"))
            .accessibilityHint(
                String(localized: "设为保留项后，本文件不再移除；原保留项仅在不位于 Git 仓库时会自动标记为移除。"))

            VStack(alignment: .leading, spacing: DesignTokens.Spacing.x1) {
                HStack(alignment: .firstTextBaseline, spacing: DesignTokens.Spacing.x2) {
                    Text(fileName)
                        .font(DesignTokens.TypeSize.bodyFont)
                        .foregroundStyle(isRemoved ? DesignTokens.Colors.textTertiary : DesignTokens.Colors.textPrimary)
                        .strikethrough(isRemoved)
                        .fixedSize(horizontal: false, vertical: true)

                    if file.isInGitWorkTree {
                        gitRepositoryMark
                    }

                    if isRecommended {
                        recommendationMark
                    }
                }

                HStack(alignment: .firstTextBaseline, spacing: DesignTokens.Spacing.x2) {
                    Text(displayPath)
                        .font(DesignTokens.TypeSize.metadataFont)
                        .foregroundStyle(DesignTokens.Colors.textSecondary)
                        .fixedSize(horizontal: false, vertical: true)
                        .layoutPriority(1)
                        .textSelection(.enabled)
                        .accessibilityLabel(String(localized: "完整路径"))
                        .accessibilityValue(displayPath)

                    Spacer(minLength: DesignTokens.Spacing.x2)

                    Text(modifiedDate)
                        .font(DesignTokens.TypeSize.metadataFont)
                        .foregroundStyle(DesignTokens.Colors.textTertiary)
                        .fixedSize(horizontal: true, vertical: false)
                        .accessibilityLabel(String(localized: "修改日期"))
                        .accessibilityValue(modifiedDate)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)

            if isRemoved {
                Text(String(localized: "已移入废纸篓"))
                    .font(DesignTokens.TypeSize.metadataFont)
                    .foregroundStyle(DesignTokens.Colors.textTertiary)
                    .fixedSize(horizontal: true, vertical: false)
                    .accessibilityLabel(String(localized: "已移入废纸篓 \(fileName)"))
            } else if isKeeper {
                StatusCapsule(
                    title: String(localized: "保留"),
                    color: DesignTokens.Colors.textSecondary)
                    .accessibilityHidden(true)
            } else {
                Button {
                    features.setDuplicateMarkedForRemoval(!isMarked, url: file.url, in: group.id)
                } label: {
                    HStack(spacing: DesignTokens.Spacing.x1) {
                        Image(systemName: isMarked ? "checkmark.square.fill" : "square")
                            .accessibilityHidden(true)
                        Text(isMarked
                            ? String(localized: "移入废纸篓")
                            : String(localized: "不移除"))
                    }
                    .font(DesignTokens.TypeSize.metadataFont)
                    .foregroundStyle(isMarked ? DesignTokens.Colors.accentText : DesignTokens.Colors.textSecondary)
                    .contentShape(Rectangle())
                }
                .buttonStyle(QuietButtonStyle(isLink: true))
                .disabled(model.isBusy || features.duplicateSelection == nil)
                .accessibilityLabel(removalAccessibilityLabel(fileName: fileName, isMarked: isMarked))
                .accessibilityValue(
                    isMarked
                        ? String(localized: "已勾选移除")
                        : String(localized: "未勾选移除"))
                .accessibilityHint(String(localized: "点击切换该文件是否移入废纸篓"))
            }
        }
        .padding(.vertical, DesignTokens.Spacing.x2)
        .contentShape(Rectangle())
        .contextMenu {
            Button {
                NSWorkspace.shared.activateFileViewerSelecting([file.url])
            } label: {
                Label(String(localized: "在访达中显示"), systemImage: "arrow.up.forward.app")
            }
            .disabled(model.isBusy)
        }
    }

    private var keeperURL: URL {
        features.duplicateSelection?.keeper(in: group.id) ?? group.recommendedKeeper.url
    }

    private var markedReclaimableBytes: Int64 {
        guard let selection = features.duplicateSelection else { return 0 }
        var total: Int64 = 0
        for file in group.files where
            file.url != keeperURL && selection.isMarkedForRemoval(file.url, in: group.id)
                && !model.isRemoved(file.url)
        {
            let (sum, overflow) = total.addingReportingOverflow(file.allocated)
            total = overflow ? .max : sum
        }
        return total
    }

    private func removalAccessibilityLabel(fileName: String, isMarked: Bool) -> String {
        isMarked
            ? String(localized: "移入废纸篓 \(fileName)")
            : String(localized: "不移除 \(fileName)")
    }

    private static let shortDateFormat = Date.FormatStyle(date: .numeric, time: .omitted)
}

@MainActor
private enum SweepDuplicateFileIconCache {
    private static var icons: [String: NSImage] = [:]

    static func icon(forExtension pathExtension: String) -> NSImage {
        let fileType = pathExtension.isEmpty ? "public.data" : pathExtension.lowercased()
        if let cached = icons[fileType] { return cached }
        let image = NSWorkspace.shared.icon(forFileType: fileType)
        icons[fileType] = image
        return image
    }
}

