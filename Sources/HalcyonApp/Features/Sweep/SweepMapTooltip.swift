import HalcyonCore
import HalcyonUI
import SwiftUI

/// A single, non-interactive description shared by mouse, list and keyboard pointing.
struct SweepMapTooltip: View {
    let node: SweepNode
    let color: Color
    let referenceAllocated: Int64?
    let selectionState: SweepViewModel.NodeSelectionState
    var explanation: SweepSelectionExplanation?
    var isPreview = false
    var maximumHeight: CGFloat? = nil
    @Environment(\.colorSchemeContrast) private var contrast

    private var reason: SweepSelectionExplanation? {
        explanation ?? SweepSelectionExplanation.reason(for: node, state: selectionState)
    }
    private var secondary: Color {
        contrast == .increased ? DesignTokens.Colors.textPrimary : DesignTokens.Colors.textSecondary
    }

    private enum DetailLevel {
        case full, reduced, compact
    }

    var body: some View {
        ViewThatFits(in: [.horizontal, .vertical]) {
            content(.full)
            content(.reduced)
            content(.compact)
            Color.clear.frame(width: 0, height: 0)
        }
        .frame(maxWidth: 280, maxHeight: maximumHeight, alignment: .topLeading)
    }

    private func content(_ level: DetailLevel) -> some View {
        VStack(alignment: .leading, spacing: level == .compact ? DesignTokens.Spacing.x1 : DesignTokens.Spacing.x2) {
            header(showAggregateDetails: level != .compact)
            readout(showBar: level != .compact)
            status

            if level == .full {
                if let url = node.url {
                    HStack(spacing: DesignTokens.Spacing.x1) {
                        if let scope = node.locationScopeLabel {
                            Text(scope)
                                .font(.system(size: 10, weight: .medium))
                                .foregroundStyle(secondary)
                                .padding(.horizontal, DesignTokens.Spacing.x1)
                                .padding(.vertical, 2)
                                .background(DesignTokens.Colors.hoverFill, in: Capsule())
                        }
                        Text(SweepFormat.displayPath(url))
                            .font(.system(size: DesignTokens.TypeSize.metadata, weight: .regular))
                            .foregroundStyle(tertiary)
                            .lineLimit(1)
                            .truncationMode(.middle)
                            .frame(maxWidth: .infinity, alignment: .leading)
                    }
                }
                if node.owner != nil || node.category != .other {
                    properties
                }
            }

            if level != .compact {
                if let reason {
                    Text(reason.detail)
                        .font(DesignTokens.TypeSize.metadataFont)
                        .foregroundStyle(secondary)
                        .fixedSize(horizontal: false, vertical: true)
                } else if node.safety == .resetsApplicationState {
                    Text(String(localized: "删除后相关应用可能丢失本地设置或缓存。"))
                        .font(DesignTokens.TypeSize.metadataFont)
                        .foregroundStyle(secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }

            if level == .full {
                hintSection
            }
        }
        .padding(level == .compact ? DesignTokens.Spacing.x2 : DesignTokens.Spacing.x3)
        .frame(maxWidth: 280, alignment: .leading)
        .fixedSize(horizontal: false, vertical: true)
        .background(DesignTokens.Colors.floatingSurface, in: shape)
        .overlay { shape.strokeBorder(DesignTokens.Colors.hairline, lineWidth: 1) }
        .shadow(color: DesignTokens.Colors.floatingShadow, radius: 12, x: 0, y: 5)
    }

    private func header(showAggregateDetails: Bool) -> some View {
        HStack(alignment: .top, spacing: DesignTokens.Spacing.x2) {
            Circle()
                .fill(color)
                .frame(width: 8, height: 8)
                .padding(.top, 4)
            VStack(alignment: .leading, spacing: 2) {
                Text(node.displayName)
                    .font(.system(size: DesignTokens.TypeSize.cardTitle, weight: .semibold))
                    .foregroundStyle(DesignTokens.Colors.textPrimary)
                    .lineLimit(2)
                    .truncationMode(.middle)
                    .fixedSize(horizontal: false, vertical: true)
                if showAggregateDetails, let aggregateContentsDescription = node.aggregateContentsDescription {
                    Text(aggregateContentsDescription)
                        .font(DesignTokens.TypeSize.metadataFont)
                        .foregroundStyle(secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
        }
    }

    private func readout(showBar: Bool) -> some View {
        VStack(alignment: .leading, spacing: DesignTokens.Spacing.x2) {
            ViewThatFits(in: .horizontal) {
                HStack(alignment: .firstTextBaseline, spacing: DesignTokens.Spacing.x2) {
                    sizeText
                    Spacer(minLength: DesignTokens.Spacing.x1)
                    shareText
                }
                .fixedSize()
                VStack(alignment: .leading, spacing: DesignTokens.Spacing.x1) {
                    sizeText
                    shareText
                }
                .fixedSize(horizontal: true, vertical: false)
            }
            .frame(maxWidth: .infinity, alignment: .leading)

            if showBar {
                shareBar
            }
        }
    }

    @ViewBuilder
    private var shareBar: some View {
        if let share {
            GeometryReader { geometry in
                ZStack(alignment: .leading) {
                    Capsule()
                        .fill(DesignTokens.Colors.hoverFill)
                    if share > 0 {
                        Capsule()
                            .fill(color)
                            .frame(width: geometry.size.width * share)
                    }
                }
            }
            .frame(height: 3)
            .accessibilityHidden(true)
        }
    }

    private var status: some View {
        VStack(alignment: .leading, spacing: DesignTokens.Spacing.x1) {
            if node.kind != .aggregate, reason == nil || node.safety != .safe {
                statusRow(symbol: node.safety.symbol, text: node.safety.title)
            }
            if let reason {
                statusRow(symbol: reason.symbol, text: reason.title)
            }
            if selectionState == .selected {
                attributeRow(symbol: "checkmark.circle.fill", text: String(localized: "已选"))
            }
            if node.isTrashOnly {
                attributeRow(
                    symbol: "trash",
                    text: String(localized: "只能移入废纸篓，不能直接删除"))
            }
        }
    }

    private func statusRow(symbol: String, text: String) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: DesignTokens.Spacing.x1) {
            Image(systemName: symbol)
                .font(.system(size: DesignTokens.TypeSize.metadata, weight: .semibold))
                .foregroundStyle(statusTint)
            Text(text)
                .font(DesignTokens.TypeSize.metadataFont)
                .foregroundStyle(secondary)
                .fixedSize(horizontal: false, vertical: true)
        }
    }

    private var properties: some View {
        VStack(alignment: .leading, spacing: DesignTokens.Spacing.x1) {
            if let owner = node.owner {
                attributeRow(symbol: "app.fill", text: owner.name)
            }
            if node.category != .other {
                attributeRow(symbol: node.category.symbol, text: node.category.title)
            }
        }
    }

    private func attributeRow(symbol: String, text: String) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: DesignTokens.Spacing.x1) {
            Image(systemName: symbol)
                .font(.system(size: DesignTokens.TypeSize.metadata, weight: .medium))
                .foregroundStyle(secondary)
            Text(text)
                .font(DesignTokens.TypeSize.metadataFont)
                .foregroundStyle(secondary)
                .fixedSize(horizontal: false, vertical: true)
        }
    }

    @ViewBuilder
    private var hintSection: some View {
        if let hint {
            VStack(alignment: .leading, spacing: DesignTokens.Spacing.x2) {
                Rectangle()
                    .fill(DesignTokens.Colors.hairline)
                    .frame(height: 1)

                ViewThatFits(in: .horizontal) {
                    hintLine(hint)
                        .fixedSize()
                    VStack(alignment: .leading, spacing: DesignTokens.Spacing.x1) {
                        Text(hint.action)
                        if let key = hint.key, let keyAction = hint.keyAction {
                            HStack(spacing: DesignTokens.Spacing.x1) {
                                keycap(key)
                                Text(keyAction)
                            }
                        }
                    }
                    .font(.system(size: DesignTokens.TypeSize.metadata, weight: .regular))
                    .foregroundStyle(tertiary)
                    .fixedSize(horizontal: true, vertical: false)
                }
            }
            .padding(.top, DesignTokens.Spacing.x1)
        }
    }

    private func hintLine(_ hint: OperationHint) -> some View {
        HStack(spacing: DesignTokens.Spacing.x1) {
            Text(hint.action)
            if let key = hint.key, let keyAction = hint.keyAction {
                keycap(key)
                Text(keyAction)
            }
        }
        .font(.system(size: DesignTokens.TypeSize.metadata, weight: .regular))
        .foregroundStyle(tertiary)
    }

    private func keycap(_ label: String) -> some View {
        Text(label)
            .font(.system(size: 10, weight: .medium))
            .foregroundStyle(secondary)
            .padding(.horizontal, DesignTokens.Spacing.x1)
            .padding(.vertical, 2)
            .background(DesignTokens.Colors.hoverFill, in: Capsule())
    }

    private var shape: RoundedRectangle {
        RoundedRectangle(cornerRadius: DesignTokens.Corner.control, style: .continuous)
    }

    private var sizeText: some View {
        Text(SweepFormat.size(node.usage, isComplete: node.isComplete).text)
            .font(.system(size: 20, weight: .semibold).monospacedDigit())
            .foregroundStyle(DesignTokens.Colors.textPrimary)
            .fixedSize()
    }

    private var share: Double? {
        SweepRowMetrics.share(of: node.allocated, in: referenceAllocated)
    }

    private var shareText: some View {
        let percentage = SweepRowMetrics.shareText(share) ?? "—"
        return Text(String(localized: "占本层 \(percentage)"))
            .font(.system(size: DesignTokens.TypeSize.metadata, weight: .regular).monospacedDigit())
            .foregroundStyle(secondary)
            .fixedSize()
    }

    private var statusTint: Color {
        if let reason, reason.isProtection {
            return contrast == .increased ? DesignTokens.Colors.textPrimary : node.safety.tint
        }
        if node.safety == .resetsApplicationState {
            return DesignTokens.Colors.statusAttention
        }
        if let reason {
            switch reason.kind {
            case .incomplete, .limitReached:
                return DesignTokens.Colors.statusAttention
            default:
                return contrast == .increased ? DesignTokens.Colors.textPrimary : secondary
            }
        }
        return contrast == .increased ? DesignTokens.Colors.textPrimary : node.safety.tint
    }

    private var tertiary: Color {
        contrast == .increased ? DesignTokens.Colors.textPrimary : DesignTokens.Colors.textTertiary
    }

    private var hint: OperationHint? {
        if isPreview {
            guard reason == nil else { return nil }
            if #available(macOS 14.0, *) {
                return OperationHint(
                    action: String(localized: "点按进入文件夹"),
                    key: String(localized: "空格"),
                    keyAction: selectionState == .selected
                        ? String(localized: "移出清理") : String(localized: "加入清理"))
            }
            return OperationHint(action: String(localized: "点按进入文件夹"))
        }
        if node.kind == .aggregate, !node.children.isEmpty {
            return OperationHint(action: String(localized: "点按在列表中展开"))
        }
        guard reason == nil else { return nil }
        if node.isDrillable {
            if #available(macOS 14.0, *) {
                return OperationHint(
                    action: String(localized: "点按进入"),
                    key: String(localized: "空格"),
                    keyAction: selectionState == .selected
                        ? String(localized: "移出清理") : String(localized: "加入清理"))
            }
            return OperationHint(action: String(localized: "点按进入"))
        }
        if #available(macOS 14.0, *) {
            return OperationHint(
                action: String(localized: "点按"),
                key: String(localized: "空格"),
                keyAction: selectionState == .selected
                    ? String(localized: "移出清理") : String(localized: "加入清理"))
        }
        return OperationHint(
            action: selectionState == .selected
                ? String(localized: "点按移出清理") : String(localized: "点按加入清理"))
    }
}

private struct OperationHint {
    let action: String
    var key: String? = nil
    var keyAction: String? = nil
}
