import HalcyonUI
import SwiftUI

enum HelpLayout {
    static let readingWidth: CGFloat = 600
    static let outlineWidth: CGFloat = 176
    static let outlineGap: CGFloat = 48
    static let wideThreshold: CGFloat = 880
    static let groupSpacing: CGFloat = 32
}

enum HelpAnchor: Hashable {
    case top
    case section(HelpSection)
    case group(String)
    case question(String)

    static func questions(_ topic: HelpQuestion.Topic) -> Self {
        .group("questions-\(topic)")
    }

    static func shortcuts(_ group: HelpShortcut.Group) -> Self {
        .group("shortcuts-\(group)")
    }

    static let startSteps: Self = .group("start-steps")
    static let startTasks: Self = .group("start-tasks")
    static let startShortcuts: Self = .group("start-shortcuts")
    static let basicsStatus: Self = .group("basics-status")
    static let basicsReadings: Self = .group("basics-readings")
}

struct HelpTopicHeading: View {
    private let topic: HelpTopic

    init(_ topic: HelpTopic) {
        self.topic = topic
    }

    var body: some View {
        VStack(alignment: .leading, spacing: DesignTokens.Spacing.x1 + DesignTokens.Spacing.x2) {
            Text(topic.title)
                .font(.system(size: 20, weight: .semibold))
                .foregroundStyle(DesignTokens.Colors.textPrimary)
                .accessibilityAddTraits(.isHeader)
                .fixedSize(horizontal: false, vertical: true)

            Text(topic.lead)
                .font(DesignTokens.TypeSize.bodyFont)
                .foregroundStyle(DesignTokens.Colors.textSecondary)
                .fixedSize(horizontal: false, vertical: true)
        }
    }
}

struct HelpGroupHeading: View {
    private let title: String
    private let count: Int?

    init(_ title: String, count: Int? = nil) {
        self.title = title
        self.count = count
    }

    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: DesignTokens.Spacing.x2) {
            Text(title)
                .font(DesignTokens.TypeSize.cardTitleFont)
                .foregroundStyle(DesignTokens.Colors.textPrimary)
                .accessibilityAddTraits(.isHeader)
                .fixedSize(horizontal: false, vertical: true)

            Spacer(minLength: 0)

            if let count {
                Text(String(count))
                    .font(DesignTokens.TypeSize.metadataFont.monospacedDigit())
                    .foregroundStyle(DesignTokens.Colors.textTertiary)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}

extension View {
    /// Explanations: secondary body text with a generous line height, selectable.
    func helpProse() -> some View {
        helpProseLabel().textSelection(.enabled)
    }

    /// The same text inside a button label, where selection would swallow the click.
    func helpProseLabel() -> some View {
        self.font(DesignTokens.TypeSize.bodyFont)
            .foregroundStyle(DesignTokens.Colors.textSecondary)
            .lineSpacing(5)
            .multilineTextAlignment(.leading)
            .fixedSize(horizontal: false, vertical: true)
    }
}

struct HelpFlowLayout: Layout {
    let spacing: CGFloat
    let lineSpacing: CGFloat

    init(spacing: CGFloat = 8, lineSpacing: CGFloat = 6) {
        self.spacing = spacing
        self.lineSpacing = lineSpacing
    }

    func sizeThatFits(
        proposal: ProposedViewSize,
        subviews: Subviews,
        cache: inout ()
    ) -> CGSize {
        flowLayout(for: proposal.width, subviews: subviews).size
    }

    func placeSubviews(
        in bounds: CGRect,
        proposal: ProposedViewSize,
        subviews: Subviews,
        cache: inout ()
    ) {
        let result = flowLayout(for: bounds.width, subviews: subviews)
        for (index, subview) in subviews.enumerated() {
            subview.place(
                at: CGPoint(
                    x: bounds.minX + result.origins[index].x,
                    y: bounds.minY + result.origins[index].y
                ),
                anchor: .topLeading,
                proposal: ProposedViewSize(
                    width: result.sizes[index].width,
                    height: result.sizes[index].height
                )
            )
        }
    }

    private func flowLayout(for proposedWidth: CGFloat?, subviews: Subviews) -> FlowResult {
        let sizes = subviews.map { $0.sizeThatFits(.unspecified) }
        let widthLimit: CGFloat?
        if let proposedWidth, proposedWidth.isFinite {
            widthLimit = max(0, proposedWidth)
        } else {
            widthLimit = nil
        }

        var origins: [CGPoint] = []
        origins.reserveCapacity(sizes.count)

        var rowWidth: CGFloat = 0
        var rowHeight: CGFloat = 0
        var rowCount = 0
        var y: CGFloat = 0
        var contentWidth: CGFloat = 0

        for size in sizes {
            let x = rowCount == 0 ? 0 : rowWidth + spacing
            if rowCount > 0, let widthLimit, x + size.width > widthLimit {
                contentWidth = max(contentWidth, rowWidth)
                y += rowHeight + lineSpacing
                rowWidth = 0
                rowHeight = 0
                rowCount = 0
            }

            let itemX = rowCount == 0 ? 0 : rowWidth + spacing
            origins.append(CGPoint(x: itemX, y: y))
            rowWidth = itemX + size.width
            rowHeight = max(rowHeight, size.height)
            rowCount += 1
        }

        contentWidth = max(contentWidth, rowWidth)
        let contentHeight = sizes.isEmpty ? 0 : y + rowHeight
        return FlowResult(
            size: CGSize(width: widthLimit ?? contentWidth, height: contentHeight),
            sizes: sizes,
            origins: origins
        )
    }

    private struct FlowResult {
        let size: CGSize
        let sizes: [CGSize]
        let origins: [CGPoint]
    }
}

struct HelpFootnote: View {
    let text: String

    init(_ text: String) {
        self.text = text
    }

    var body: some View {
        VStack(alignment: .leading, spacing: DesignTokens.Spacing.x3) {
            HairlineDivider()
            HStack(alignment: .firstTextBaseline, spacing: DesignTokens.Spacing.x2) {
                Image(systemName: "info.circle")
                    .font(.system(size: 12))
                    .foregroundStyle(DesignTokens.Colors.textTertiary)
                    .accessibilityHidden(true)
                Text(text)
                    .font(.system(size: 12))
                    .foregroundStyle(DesignTokens.Colors.textSecondary)
                    .lineSpacing(3)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
        .padding(.top, DesignTokens.Spacing.x1)
    }
}
