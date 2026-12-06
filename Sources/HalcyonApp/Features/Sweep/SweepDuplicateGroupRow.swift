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
                        columnHeadings
                            .padding(.top, DesignTokens.Spacing.x2)
                            .padding(.bottom, DesignTokens.Spacing.x1)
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
            if let keeperURL {
                Image(nsImage: SweepDuplicateFileIconCache.icon(
                    forExtension: keeperURL.pathExtension))
                    .resizable()
                    .aspectRatio(contentMode: .fit)
                    .frame(width: 28, height: 28)
                    .accessibilityHidden(true)
            } else {
                Image(systemName: "questionmark.circle")
                    .font(.system(size: 20, weight: .medium))
                    .foregroundStyle(DesignTokens.Colors.textSecondary)
                    .frame(width: 28, height: 28)
                    .accessibilityHidden(true)
            }

            VStack(alignment: .leading, spacing: DesignTokens.Spacing.x1) {
                HStack(alignment: .firstTextBaseline, spacing: DesignTokens.Spacing.x2) {
                    Text(keeperURL?.lastPathComponent ?? String(localized: "未选择保留项"))
                        .font(DesignTokens.TypeSize.cardTitleFont)
                        .foregroundStyle(DesignTokens.Colors.textPrimary)
                        .fixedSize(horizontal: false, vertical: true)
                }

                if keeperURL == nil, recommendationReason == .uncertain {
                    Text(recommendationText(for: .uncertain))
                        .font(DesignTokens.TypeSize.metadataFont)
                        .foregroundStyle(DesignTokens.Colors.textTertiary)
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
                Text(String(localized: "本组已选"))
                    .font(DesignTokens.TypeSize.metadataFont)
                    .foregroundStyle(DesignTokens.Colors.textTertiary)
                Text(SweepFormat.bytes(markedReclaimableBytes))
                    .font(DesignTokens.TypeSize.bodyFont.monospacedDigit().weight(.semibold))
                    .foregroundStyle(DesignTokens.Colors.textPrimary)
                    .lineLimit(1)
                    .fixedSize()
                    .accessibilityLabel(String(localized: "本组已选分配大小"))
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
    private var columnHeadings: some View {
        HStack(alignment: .firstTextBaseline, spacing: DesignTokens.Spacing.x2) {
            Text(String(localized: "保留"))
                .fixedSize(horizontal: true, vertical: false)
                .frame(width: Self.keeperColumnWidth, alignment: .center)
                .frame(width: Self.keeperColumnWidth, alignment: .center)
            Text(String(localized: "位置"))
                .frame(maxWidth: .infinity, alignment: .leading)
            Text(String(localized: "修改日期"))
                .frame(width: Self.dateColumnWidth, alignment: .trailing)
            Text(String(localized: "清理"))
                .frame(width: Self.cleanupColumnWidth, alignment: .trailing)
        }
        .font(DesignTokens.TypeSize.metadataFont)
        .foregroundStyle(DesignTokens.Colors.textTertiary)
        .accessibilityElement(children: .combine)
    }

    private var recommendationMark: some View {
        Text(String(localized: "推荐保留"))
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
        let recommendationReason = features.duplicateSelection?.recommendationReason(in: group.id)
        let isRecommended = group.recommendedKeeper.url == file.url
            && (recommendationReason.map { $0 != .uncertain } ?? false)
        let isMarked = features.duplicateSelection?.isMarkedForRemoval(file.url, in: group.id) ?? false
        let isRemoved = model.isRemoved(file.url)
        let modifiedDate = file.modified.formatted(.dateTime.year().month().day())
        let displayPath = SweepFormat.displayPath(file.url)

        return HStack(alignment: .top, spacing: DesignTokens.Spacing.x2) {
            Button {
                features.setDuplicateKeeper(file.url, in: group.id)
            } label: {
                Image(systemName: isKeeper ? "largecircle.fill.circle" : "circle")
                    .font(.system(size: 14, weight: .medium))
                    .foregroundStyle(isKeeper ? DesignTokens.Colors.accentText : DesignTokens.Colors.textSecondary)
                    .frame(width: Self.keeperColumnWidth, height: 24)
                    .contentShape(Rectangle())
            }
            .buttonStyle(QuietButtonStyle(isLink: !isKeeper))
            .disabled(model.isBusy || isRemoved || features.duplicateSelection == nil)
            .help(String(localized: "保留这份"))
            .accessibilityLabel(String(localized: "保留这份 \(fileName)"))
            .accessibilityValue(
                isRemoved
                    ? String(localized: "已移入废纸篓")
                    : isKeeper
                        ? String(localized: "当前保留项")
                        : String(localized: "未选为保留项"))
            .accessibilityHint(
                String(localized: "选择保留这份后，此文件不会加入清理；原保留项仅在不位于 Git 仓库时会自动加入清理。"))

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

                if let recommendationReason,
                   isRecommended || (isKeeper && recommendationReason == .uncertain) {
                    Text(recommendationText(for: recommendationReason))
                        .font(DesignTokens.TypeSize.metadataFont)
                        .foregroundStyle(DesignTokens.Colors.textTertiary)
                        .fixedSize(horizontal: false, vertical: true)
                }

                HStack(alignment: .firstTextBaseline, spacing: DesignTokens.Spacing.x2) {
                    Text(displayPath)
                        .font(DesignTokens.TypeSize.metadataFont)
                        .foregroundStyle(DesignTokens.Colors.textSecondary)
                        .lineLimit(1)
                        .truncationMode(.middle)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .textSelection(.enabled)
                        .help(file.url.path)
                        .accessibilityLabel(String(localized: "完整路径"))
                        .accessibilityValue(file.url.path)

                    Text(modifiedDate)
                        .font(DesignTokens.TypeSize.metadataFont.monospacedDigit())
                        .foregroundStyle(DesignTokens.Colors.textTertiary)
                        .lineLimit(1)
                        .fixedSize(horizontal: true, vertical: false)
                        .frame(width: Self.dateColumnWidth, alignment: .trailing)
                        .accessibilityLabel(String(localized: "修改日期"))
                        .accessibilityValue(modifiedDate)

                    Group {
                        if isRemoved {
                            Text(String(localized: "已移入废纸篓"))
                                .font(DesignTokens.TypeSize.metadataFont)
                                .foregroundStyle(DesignTokens.Colors.textTertiary)
                                .accessibilityLabel(String(localized: "已移入废纸篓 \(fileName)"))
                        } else if isKeeper {
                            Text(String(localized: "保留"))
                                .font(DesignTokens.TypeSize.metadataFont)
                                .foregroundStyle(DesignTokens.Colors.textSecondary)
                                .accessibilityHidden(true)
                        } else {
                            Button {
                                features.setDuplicateMarkedForRemoval(
                                    !isMarked, url: file.url, in: group.id)
                            } label: {
                                HStack(spacing: DesignTokens.Spacing.x1) {
                                    SweepSelectionMark(isSelected: isMarked)
                                    Text(String(localized: "加入清理"))
                                }
                                .font(DesignTokens.TypeSize.metadataFont)
                                .foregroundStyle(
                                    isMarked
                                        ? DesignTokens.Colors.accentText
                                        : DesignTokens.Colors.textSecondary)
                                .contentShape(Rectangle())
                            }
                            .buttonStyle(QuietButtonStyle(isLink: true))
                            .disabled(model.isBusy || features.duplicateSelection == nil)
                            .accessibilityLabel(String(localized: "加入清理 \(fileName)"))
                            .accessibilityValue(
                                isMarked
                                    ? String(localized: "已勾选加入清理")
                                    : String(localized: "未勾选加入清理"))
                            .accessibilityHint(String(localized: "点击切换该文件是否加入清理"))
                        }
                    }
                    .frame(width: Self.cleanupColumnWidth, alignment: .trailing)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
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

    private var keeperURL: URL? {
        features.duplicateSelection?.keeper(in: group.id)
    }

    private var recommendationReason: SweepDuplicateRecommendationReason? {
        features.duplicateSelection?.recommendationReason(in: group.id)
    }

    private func recommendationText(for reason: SweepDuplicateRecommendationReason) -> String {
        switch reason {
        case .copyName:
            return String(localized: "其余是副本命名")
        case .betterLocation:
            return String(localized: "此位置更适合保留")
        case .uncertain:
            return String(localized: "未自动勾选：无法判断哪份是原件")
        }
    }

    private var markedReclaimableBytes: Int64 {
        features.duplicateSelection?.markedReclaimableBytes(in: group.id, isRemoved: model.isRemoved) ?? 0
    }

    private static var keeperColumnWidth: CGFloat {
        let title = String(localized: "保留") as NSString
        let font = NSFont.systemFont(ofSize: DesignTokens.TypeSize.metadata, weight: .medium)
        return max(24, ceil(title.size(withAttributes: [.font: font]).width))
    }
    private static let dateColumnWidth: CGFloat = 112
    private static let cleanupColumnWidth: CGFloat = 120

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

