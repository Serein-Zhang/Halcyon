import SwiftUI
import HalcyonUI

/// 三个扫描入口共用的构图：左侧（或窄窗时顶部）扫描块阵，右侧内容列。
struct SweepScanDeck<Content: View>: View {
    @Environment(\.colorSchemeContrast) private var colorSchemeContrast

    private let activity: SweepScanActivity
    private let motion: SweepScanMotion
    private let content: Content

    init(
        activity: SweepScanActivity,
        motion: SweepScanMotion = .automatic,
        @ViewBuilder content: () -> Content
    ) {
        self.activity = activity
        self.motion = motion
        self.content = content()
    }

    var body: some View {
        SweepScanDeckLayout(
            wideFieldHeight: 116,
            narrowFieldHeight: 56,
            panelInset: DesignTokens.Spacing.x3,
            horizontalSpacing: DesignTokens.Spacing.x6,
            verticalSpacing: DesignTokens.Spacing.x4
        ) {
            SweepScanField(activity: activity, motion: motion)
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .padding(DesignTokens.Spacing.x3)
                .background(
                    DesignTokens.Colors.hoverFill,
                    in: RoundedRectangle(cornerRadius: DesignTokens.Corner.control, style: .continuous)
                )
                .overlay {
                    if colorSchemeContrast == .increased {
                        RoundedRectangle(cornerRadius: DesignTokens.Corner.control, style: .continuous)
                            .stroke(DesignTokens.Colors.hairline, lineWidth: 1)
                    }
                }
                .accessibilityHidden(true)
            content
        }
        .accessibilityElement(children: .contain)
    }
}

private struct SweepScanDeckLayout: Layout {
    let wideFieldHeight: CGFloat
    let narrowFieldHeight: CGFloat
    let panelInset: CGFloat
    let horizontalSpacing: CGFloat
    let verticalSpacing: CGFloat

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        guard subviews.count == 2 else { return .zero }

        let width = resolvedWidth(proposal.width)
        if width >= 600 {
            let panelWidth = panelWidth(for: width)
            let contentWidth = max(0, width - panelWidth - horizontalSpacing)
            let panelHeight = wideFieldHeight + panelInset * 2
            let contentSize = subviews[1].sizeThatFits(ProposedViewSize(width: contentWidth, height: nil))
            return CGSize(width: width, height: max(panelHeight, contentSize.height))
        }

        let panelHeight = narrowFieldHeight + panelInset * 2
        let contentSize = subviews[1].sizeThatFits(ProposedViewSize(width: width, height: nil))
        return CGSize(width: width, height: panelHeight + verticalSpacing + contentSize.height)
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        guard subviews.count == 2 else { return }

        if bounds.width >= 600 {
            let panelWidth = panelWidth(for: bounds.width)
            let contentWidth = max(0, bounds.width - panelWidth - horizontalSpacing)
            // 块阵与右列等高，长内容时不在左下留空。
            let panelHeight = max(wideFieldHeight + panelInset * 2, bounds.height)
            subviews[0].place(
                at: CGPoint(x: bounds.minX, y: bounds.minY),
                anchor: .topLeading,
                proposal: ProposedViewSize(width: panelWidth, height: panelHeight)
            )
            subviews[1].place(
                at: CGPoint(x: bounds.minX + panelWidth + horizontalSpacing, y: bounds.minY),
                anchor: .topLeading,
                proposal: ProposedViewSize(width: contentWidth, height: nil)
            )
        } else {
            let panelHeight = narrowFieldHeight + panelInset * 2
            subviews[0].place(
                at: CGPoint(x: bounds.minX, y: bounds.minY),
                anchor: .topLeading,
                proposal: ProposedViewSize(width: bounds.width, height: panelHeight)
            )
            subviews[1].place(
                at: CGPoint(x: bounds.minX, y: bounds.minY + panelHeight + verticalSpacing),
                anchor: .topLeading,
                proposal: ProposedViewSize(width: bounds.width, height: nil)
            )
        }
    }

    /// 未指定或无限宽时按窄版的最小宽度测量，测量与放置共用同一断点。
    private func resolvedWidth(_ width: CGFloat?) -> CGFloat {
        guard let width, width.isFinite else { return 480 }
        return max(0, width)
    }

    private func panelWidth(for width: CGFloat) -> CGFloat {
        min(max(width * 0.34, 220), 340) + panelInset * 2
    }
}

struct SweepScanReadout: Identifiable, Equatable {
    let id: String
    let title: String
    let value: String?
    var spokenValue: String? = nil
}

struct SweepScanReadoutStrip: View {
    @Environment(\.colorSchemeContrast) private var colorSchemeContrast
    let readouts: [SweepScanReadout]

    init(_ readouts: [SweepScanReadout]) {
        self.readouts = readouts
    }

    var body: some View {
        ViewThatFits(in: .horizontal) {
            HStack(alignment: .top, spacing: DesignTokens.Spacing.x6) {
                ForEach(readouts) { readout in
                    readoutCell(readout)
                }
            }
            .fixedSize(horizontal: true, vertical: false)

            Grid(alignment: .leading, horizontalSpacing: DesignTokens.Spacing.x6, verticalSpacing: DesignTokens.Spacing.x3) {
                ForEach(0..<((readouts.count + 1) / 2), id: \.self) { row in
                    GridRow {
                        readoutCell(readouts[row * 2])
                        if row * 2 + 1 < readouts.count {
                            readoutCell(readouts[row * 2 + 1])
                        }
                    }
                }
            }

            VStack(alignment: .leading, spacing: DesignTokens.Spacing.x3) {
                ForEach(readouts) { readout in
                    readoutCell(readout)
                }
            }
        }
    }

    private func readoutCell(_ readout: SweepScanReadout) -> some View {
        let missing = readout.value == nil
        let displayedValue = readout.value ?? String(localized: "—")
        let titleColor = colorSchemeContrast == .increased
            ? DesignTokens.Colors.textSecondary
            : DesignTokens.Colors.textTertiary

        return VStack(alignment: .leading, spacing: DesignTokens.Spacing.x1) {
            Text(readout.title)
                .font(DesignTokens.TypeSize.metadataFont)
                .foregroundStyle(titleColor)
            Text(displayedValue)
                .font(DesignTokens.TypeSize.cardReadoutFont.monospacedDigit())
                .foregroundStyle(missing ? DesignTokens.Colors.textTertiary : DesignTokens.Colors.textPrimary)
                .fixedSize()
        }
        .frame(minWidth: 88, alignment: .leading)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(readout.title)
        .accessibilityValue(readout.spokenValue ?? readout.value ?? String(localized: "未知"))
        .transaction { $0.animation = nil }
    }
}

struct SweepScanStageTrack: View {
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    let steps: [String]
    let current: Int

    init(steps: [String], current: Int) {
        self.steps = steps
        self.current = current
    }

    private var boundedCurrent: Int {
        guard !steps.isEmpty else { return 0 }
        return min(max(current, 0), steps.count - 1)
    }

    var body: some View {
        ViewThatFits(in: .horizontal) {
            HStack(spacing: 0) {
                ForEach(steps.indices, id: \.self) { index in
                    if index > 0 {
                        Rectangle()
                            .fill(DesignTokens.Colors.hairline)
                            .frame(width: 12, height: 1)
                            .padding(.horizontal, DesignTokens.Spacing.x1)
                            .accessibilityHidden(true)
                    }
                    stageStep(at: index)
                }
            }
            .fixedSize(horizontal: true, vertical: false)

            VStack(alignment: .leading, spacing: 0) {
                ForEach(steps.indices, id: \.self) { index in
                    if index > 0 {
                        Rectangle()
                            .fill(DesignTokens.Colors.hairline)
                            .frame(width: 1, height: 12)
                            .padding(.leading, 4)
                            .accessibilityHidden(true)
                    }
                    stageStep(at: index)
                }
            }
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(stageLabel)
        .accessibilityValue(stageValue)
    }

    private var stageLabel: String {
        guard steps.indices.contains(boundedCurrent) else {
            return String(localized: "当前阶段：未知")
        }
        return String(localized: "当前阶段：\(steps[boundedCurrent])")
    }

    private var stageValue: String {
        guard !steps.isEmpty else { return String(localized: "第 0 步，共 0 步") }
        return String(localized: "第 \(boundedCurrent + 1) 步，共 \(steps.count) 步")
    }

    private func stageStep(at index: Int) -> some View {
        let isComplete = index < boundedCurrent
        let isCurrent = index == boundedCurrent
        let foreground = isCurrent
            ? DesignTokens.Colors.textPrimary
            : (isComplete ? DesignTokens.Colors.textSecondary : DesignTokens.Colors.textTertiary)

        return HStack(spacing: DesignTokens.Spacing.x1) {
            Group {
                if isComplete {
                    Image(systemName: "checkmark")
                        .font(.system(size: 9, weight: .medium))
                        .foregroundStyle(DesignTokens.Colors.textSecondary)
                } else if isCurrent {
                    Circle()
                        .fill(DesignTokens.Colors.accentFill)
                        .frame(width: 4, height: 4)
                } else {
                    Color.clear
                }
            }
            .frame(width: 9, height: 9)
            .opacity(isCurrent || isComplete ? 1 : 0)

            Text(steps[index])
                .font(DesignTokens.TypeSize.metadataFont.weight(isCurrent ? .medium : .regular))
                .foregroundStyle(foreground)
                .fixedSize()
        }
        .animation(
            DesignTokens.Motion.animation(for: .standard, reduceMotion: reduceMotion),
            value: boundedCurrent
        )
        .accessibilityHidden(true)
    }
}

struct SweepScanPathLine: View {
    let label: String
    let path: String

    init(label: String, path: String) {
        self.label = label
        self.path = path
    }

    var body: some View {
        HStack(spacing: DesignTokens.Spacing.x1) {
            Text(label)
                .font(DesignTokens.TypeSize.metadataFont)
                .foregroundStyle(DesignTokens.Colors.textTertiary)
                .fixedSize(horizontal: true, vertical: false)
            Text(path)
                .font(DesignTokens.TypeSize.metadataFont.monospaced())
                .foregroundStyle(DesignTokens.Colors.textSecondary)
                .lineLimit(1)
                .truncationMode(.middle)
                .help(path)
                .frame(maxWidth: .infinity, alignment: .leading)
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(String(localized: "\(label)：\(path)"))
        .accessibilityAddTraits(.updatesFrequently)
        .transaction { $0.animation = nil }
    }
}
