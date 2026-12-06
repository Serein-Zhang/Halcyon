import HalcyonCore
import HalcyonPlatform
import HalcyonUI
import SwiftUI

struct SweepScanProgressPanel: View {
    let items: Int?
    let allocated: Int64?
    let logical: Int64?
    let startedAt: Date?
    let currentPath: String?
    let stage: SweepScanStage
    let focusedDirectory: URL?
    let cachedAt: Date?

    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.colorSchemeContrast) private var contrast
    @Environment(\.surfaceIsActive) private var surfaceIsActive

    private var metadataColor: Color {
        contrast == .increased ? DesignTokens.Colors.textSecondary : DesignTokens.Colors.textTertiary
    }

    private var stageDescription: String {
        switch stage {
        case .shallow:
            String(localized: "正在读取文件夹结构…")
        case .deep:
            String(localized: "文件夹结构已读好，可以先浏览；正在计算项目大小…")
        }
    }
    private var stageIndicatorAccessibilityLabel: String {
        switch stage {
        case .shallow:
            String(localized: "当前阶段：① 读取文件夹结构")
        case .deep:
            String(localized: "当前阶段：② 计算项目大小")
        }
    }

    private var stageIndicator: some View {
        HStack(spacing: DesignTokens.Spacing.x6) {
            stageStep(
                title: String(localized: "① 读取文件夹结构"),
                isCurrent: stage == .shallow,
                isComplete: stage == .deep)
            stageStep(
                title: String(localized: "② 计算项目大小"),
                isCurrent: stage == .deep,
                isComplete: false)
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(stageIndicatorAccessibilityLabel)
        .animation(
            DesignTokens.Motion.animation(for: .standard, reduceMotion: reduceMotion),
            value: stage)
    }

    private func stageStep(title: String, isCurrent: Bool, isComplete: Bool) -> some View {
        let color = isCurrent
            ? DesignTokens.Colors.textPrimary
            : isComplete ? DesignTokens.Colors.textSecondary : DesignTokens.Colors.textTertiary
        return HStack(spacing: DesignTokens.Spacing.x1) {
            ZStack {
                Circle()
                    .fill(DesignTokens.Colors.textPrimary)
                    .frame(width: 4, height: 4)
                    .opacity(isCurrent ? 1 : 0)
                Image(systemName: "checkmark")
                    .font(.system(size: 9, weight: .semibold))
                    .foregroundStyle(DesignTokens.Colors.textSecondary)
                    .opacity(isComplete ? 1 : 0)
            }
            .frame(width: 10, height: 10)
            .accessibilityHidden(true)
            Text(title)
                .foregroundStyle(color)
        }
        .font(DesignTokens.TypeSize.metadataFont)
        .fixedSize(horizontal: true, vertical: false)
    }

    var body: some View {
        DesignCard(hoverable: false) {
            CardHeaderRow(String(localized: "正在扫描"), symbol: "magnifyingglass") {
                if cachedAt != nil {
                    StatusCapsule(
                        title: String(localized: "上次扫描结果"),
                        color: DesignTokens.Colors.textSecondary)
                }
            }
        } content: {
            VStack(alignment: .leading, spacing: DesignTokens.Spacing.x4) {
                SweepIndeterminateProgressBar()
                    .accessibilityLabel(String(localized: "扫描进行中"))

                stageIndicator

                Text(stageDescription)
                    .font(DesignTokens.TypeSize.metadataFont)
                    .foregroundStyle(metadataColor)
                    .fixedSize(horizontal: false, vertical: true)

                ViewThatFits(in: .horizontal) {
                    HStack(alignment: .top, spacing: DesignTokens.Spacing.x6) {
                        readings
                    }
                    .fixedSize(horizontal: true, vertical: false)
                    VStack(alignment: .leading, spacing: DesignTokens.Spacing.x3) {
                        readings
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)

                VStack(alignment: .leading, spacing: DesignTokens.Spacing.x2) {
                    elapsedTime
                    if let focusedDirectory {
                        Text(String(localized: "正在优先扫描：\(SweepFormat.displayPath(focusedDirectory))"))
                            .font(DesignTokens.TypeSize.metadataFont)
                            .foregroundStyle(metadataColor)
                    }
                    if let currentPath {
                        Text(currentPath)
                            .font(DesignTokens.TypeSize.metadataFont.monospaced())
                            .foregroundStyle(metadataColor)
                            .lineLimit(1)
                            .truncationMode(.middle)
                            .accessibilityLabel(String(localized: "正在扫描：\(currentPath)"))
                    }
                    if let cachedAt {
                        Text(cachedNote(cachedAt))
                            .font(DesignTokens.TypeSize.metadataFont)
                            .foregroundStyle(metadataColor)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                    Text(String(localized: "扫描完成后才能清理；中途取消不会保留这次扫描的部分结果。"))
                        .font(DesignTokens.TypeSize.metadataFont)
                        .foregroundStyle(metadataColor)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
        }
    }

    @ViewBuilder
    private var readings: some View {
        metric(title: String(localized: "已发现项目"), value: items.map(SweepFormat.count))
        metric(title: String(localized: "已计量分配大小"), value: allocated.map(SweepFormat.bytes))
        metric(title: String(localized: "逻辑大小"), value: logical.map(SweepFormat.bytes))
    }

    /// Figures update in place; rolling digits would redraw every frame.
    private func metric(title: String, value: String?) -> some View {
        VStack(alignment: .leading, spacing: DesignTokens.Spacing.x1) {
            Text(title)
                .font(DesignTokens.TypeSize.metadataFont)
                .foregroundStyle(metadataColor)
                .fixedSize(horizontal: false, vertical: true)
            Text(verbatim: value ?? "—")
                .font(DesignTokens.TypeSize.cardReadoutFont.monospacedDigit())
                .foregroundStyle(value == nil ? metadataColor : DesignTokens.Colors.textPrimary)
                .fixedSize(horizontal: true, vertical: false)
        }
        .accessibilityElement(children: .combine)
    }

    private func cachedNote(_ cachedAt: Date) -> String {
        let date = cachedAt.formatted(
            date: Calendar.current.isDateInToday(cachedAt) ? .omitted : .abbreviated,
            time: .shortened)
        return String(localized: "当前显示的是上次扫描结果（\(date)）；大小可能已有变化。扫描完成前只能查看，不能选择或清理。")
    }

    @ViewBuilder
    private var elapsedTime: some View {
        if let startedAt {
            if surfaceIsActive {
                TimelineView(.periodic(from: .now, by: 1)) { context in
                    elapsedLabel(since: startedAt, now: context.date)
                }
            } else {
                elapsedLabel(since: startedAt, now: Date())
            }
        } else {
            Text(String(localized: "已用时 —"))
                .font(DesignTokens.TypeSize.metadataFont)
                .foregroundStyle(metadataColor)
        }
    }

    private func elapsedLabel(since start: Date, now: Date) -> some View {
        let seconds = max(0, Int(now.timeIntervalSince(start)))
        let value = seconds >= 3600
            ? String(format: "%d:%02d:%02d", seconds / 3600, seconds / 60 % 60, seconds % 60)
            : String(format: "%d:%02d", seconds / 60, seconds % 60)
        let spoken = seconds >= 3600
            ? String(localized: "已用时 \(seconds / 3600) 小时 \(seconds / 60 % 60) 分 \(seconds % 60) 秒")
            : String(localized: "已用时 \(seconds / 60) 分 \(seconds % 60) 秒")
        return Text(String(localized: "已用时 \(value)"))
            .font(DesignTokens.TypeSize.metadataFont.monospacedDigit())
            .foregroundStyle(metadataColor)
            .accessibilityLabel(spoken)
    }
}

private struct SweepIndeterminateProgressBar: View {
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.surfaceIsActive) private var surfaceIsActive
    @Environment(\.colorSchemeContrast) private var contrast

    var body: some View {
        GeometryReader { geometry in
            ZStack(alignment: .leading) {
                Capsule()
                    .fill(contrast == .increased
                        ? DesignTokens.Colors.textSecondary.opacity(0.35) : DesignTokens.Colors.hoverFill)
                if surfaceIsActive {
                    SweepProgressMotion(width: geometry.size.width, reduceMotion: reduceMotion)
                        .id(reduceMotion)
                } else {
                    Capsule()
                        .fill(DesignTokens.Colors.accentFill)
                        .frame(width: geometry.size.width * 0.3)
                }
            }
            .clipShape(Capsule())
        }
        .frame(height: 4)
    }
}

private struct SweepProgressMotion: View {
    let width: CGFloat
    let reduceMotion: Bool
    @State private var isAnimating = false

    var body: some View {
        Capsule()
            .fill(DesignTokens.Colors.accentFill)
            .frame(width: reduceMotion ? width : max(0, width * 0.3))
            .opacity(reduceMotion && isAnimating ? 0.45 : 1)
            .offset(x: reduceMotion ? 0 : (isAnimating ? max(0, width * 0.7) : 0))
            .onAppear {
                let animation = DesignTokens.Motion.animation(for: .ambient, reduceMotion: reduceMotion)
                withAnimation((reduceMotion ? animation.speed(0.15) : animation).repeatForever(autoreverses: true)) {
                    isAnimating = true
                }
            }
    }
}
