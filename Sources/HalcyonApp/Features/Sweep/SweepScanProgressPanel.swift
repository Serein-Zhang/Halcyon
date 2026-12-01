import HalcyonUI
import SwiftUI

struct SweepScanProgressPanel: View {
    let items: Int?
    let allocated: Int64?
    let logical: Int64?
    let startedAt: Date?
    let currentPath: String?

    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.colorSchemeContrast) private var contrast
    @Environment(\.surfaceIsActive) private var surfaceIsActive

    private var metadataColor: Color {
        contrast == .increased ? DesignTokens.Colors.textSecondary : DesignTokens.Colors.textTertiary
    }

    var body: some View {
        DesignCard(hoverable: false) {
            CardHeaderRow(String(localized: "正在扫描"), symbol: "magnifyingglass")
        } content: {
            VStack(alignment: .leading, spacing: DesignTokens.Spacing.x4) {
                SweepIndeterminateProgressBar()
                    .accessibilityLabel(String(localized: "扫描进行中"))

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
                    if let currentPath {
                        Text(currentPath)
                            .font(DesignTokens.TypeSize.metadataFont.monospaced())
                            .foregroundStyle(metadataColor)
                            .lineLimit(1)
                            .truncationMode(.middle)
                            .accessibilityLabel(String(localized: "正在扫描：\(currentPath)"))
                    }
                    Text(String(localized: "完成前不能清理；取消扫描不会保留部分结果。"))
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

    /// Figures update in place: a scan reports many times a second, and rolling digits would
    /// redraw every frame.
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
