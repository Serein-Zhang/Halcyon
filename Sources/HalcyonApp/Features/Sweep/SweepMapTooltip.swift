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
    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.accessibilityReduceTransparency) private var reduceTransparency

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
        VStack(
            alignment: .leading,
            spacing: level == .compact ? DesignTokens.Spacing.x1 : DesignTokens.Spacing.x2
        ) {
            header(showAggregateDetails: level != .compact)
            readout(showBar: level != .compact)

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

            status

            if level != .compact {
                if let reason {
                    explanationNote(reason.detail)
                } else if node.safety == .resetsApplicationState {
                    explanationNote(String(localized: "删除后相关应用可能丢失本地设置或缓存。"))
                }
            }

            if level == .full {
                hintSection
            }
        }
        .padding(level == .compact ? DesignTokens.Spacing.x2 : DesignTokens.Spacing.x3)
        .frame(maxWidth: 280, alignment: .leading)
        .fixedSize(horizontal: false, vertical: true)
        .background(
            reduceTransparency ? DesignTokens.Colors.surfaceRaised : DesignTokens.Colors.floatingSurface,
            in: shape)
        .overlay { shape.strokeBorder(borderColor, lineWidth: 1) }
        .overlay(alignment: .top) {
            if !reduceTransparency && colorScheme == .dark {
                shape.strokeBorder(DesignTokens.Colors.edgeHighlight, lineWidth: 1)
                    .mask(alignment: .top) { Rectangle().frame(height: 1) }
            }
        }
        .compositingGroup()
        .shadow(
            color: reduceTransparency ? .clear : DesignTokens.Colors.floatingShadow,
            radius: reduceTransparency ? 0 : 8,
            x: 0,
            y: reduceTransparency ? 0 : 3)
    }

    private func explanationNote(_ detail: String) -> some View {
        HStack(alignment: .top, spacing: DesignTokens.Spacing.x2) {
            RoundedRectangle(cornerRadius: 1)
                .fill(contrast == .increased ? DesignTokens.Colors.textPrimary : DesignTokens.Colors.statusAttention)
                .frame(width: 2)
            Text(detail)
                .font(DesignTokens.TypeSize.metadataFont)
                .foregroundStyle(secondary)
                .fixedSize(horizontal: false, vertical: true)
        }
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
            ForEach(statusRows.indices, id: \.self) { index in
                let row = statusRows[index]
                statusRow(symbol: row.symbol, key: row.key)
            }
            if node.isTrashOnly && node.canClean && !isPreview {
                attributeRow(
                    symbol: "trash",
                    text: String(localized: "只能移入废纸篓，不能直接删除"))
            }
        }
    }

    private func statusRow(symbol: String, key: String) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: DesignTokens.Spacing.x1) {
            Image(systemName: symbol)
                .font(.system(size: DesignTokens.TypeSize.metadata, weight: .semibold))
                .foregroundStyle(statusTint)
            Text(verbatim: key)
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

    private func hintLine(_ hint: SweepMapTooltipOperationHint) -> some View {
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
    private var borderColor: Color {
        contrast == .increased
            ? DesignTokens.Colors.textSecondary.opacity(0.55)
            : DesignTokens.Colors.hairline
    }

    private var statusRows: [SweepMapTooltipStatusLine] {
        SweepMapTooltipStatus.rows(
            for: node, state: selectionState, isPreview: isPreview, explanation: explanation)
    }

    private var sizeText: some View {
        Text(SweepFormat.size(node.usage, isComplete: node.isComplete).text)
            .font(.system(size: 18, weight: .medium).monospacedDigit())
            .foregroundStyle(secondary)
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

    private var hint: SweepMapTooltipOperationHint? {
        SweepMapTooltipStatus.operationHint(
            for: node, state: selectionState, isPreview: isPreview, reason: reason)
    }
}

struct SweepMapTooltipStatusLine: Equatable {
    let key: String
    let symbol: String
}

struct SweepMapTooltipOperationHint: Equatable {
    let action: String
    var key: String? = nil
    var keyAction: String? = nil
}

enum SweepMapTooltipStatus {
    static func rows(
        for node: SweepNode,
        state: SweepViewModel.NodeSelectionState,
        isPreview: Bool,
        explanation: SweepSelectionExplanation? = nil
    ) -> [SweepMapTooltipStatusLine] {
        if isPreview || state == .unavailable(.preview) {
            return [line(String(localized: "只读预览"), symbol: "hourglass")]
        }
        if let reason = explanation ?? SweepSelectionExplanation.reason(for: node, state: state) {
            return [reasonLine(reason)]
        }
        if node.kind == .aggregate {
            return [line(String(localized: "地图聚合 · 不可选"), symbol: "square.grid.2x2")]
        }
        if !node.isComplete {
            return [line(String(localized: "内容不完整"), symbol: "circle.dashed")]
        }
        if node.safety == .protectedReadOnly {
            guard let reason = SweepSelectionExplanation.reason(
                for: node, state: .unavailable(.protected))
            else { return [line(String(localized: "受保护 · 只读"), symbol: "lock.fill")] }
            return [reasonLine(reason)]
        }

        switch state {
        case .selectable:
            return [safetyLine(node.safety)]
        case .selected:
            return [
                safetyLine(node.safety),
                line(String(localized: "已选"), symbol: "checkmark.circle.fill"),
            ]
        case .coveredByAncestor:
            return [line(String(localized: "已包含在上级选择中"), symbol: "checkmark.circle.fill")]
        case .removed:
            return [line(String(localized: "已移除"), symbol: "checkmark.circle")]
        case .limitReached:
            return [line(String(localized: "已达选择上限"), symbol: "exclamationmark.circle")]
        case .unavailable(.aggregate):
            return [line(String(localized: "扫描器汇总 · 不可选"), symbol: "square.grid.2x2")]
        case .unavailable(.incomplete):
            return [line(String(localized: "内容不完整"), symbol: "circle.dashed")]
        case .unavailable(.protected):
            return [line(String(localized: "受保护 · 只读"), symbol: "lock.fill")]
        case .unavailable(.preview):
            return [line(String(localized: "只读预览"), symbol: "hourglass")]
        }
    }

    static func operationHint(
        for node: SweepNode,
        state: SweepViewModel.NodeSelectionState,
        isPreview: Bool,
        reason: SweepSelectionExplanation?
    ) -> SweepMapTooltipOperationHint? {
        if isPreview || state == .unavailable(.preview) {
            if node.kind == .aggregate && !node.children.isEmpty {
                return SweepMapTooltipOperationHint(action: String(localized: "点按在列表中展开"))
            }
            guard node.isDrillable else { return nil }
            return SweepMapTooltipOperationHint(action: String(localized: "点按进入文件夹"))
        }
        if node.kind == .aggregate && !node.children.isEmpty {
            return SweepMapTooltipOperationHint(action: String(localized: "点按在列表中展开"))
        }
        guard reason == nil, node.canClean else { return nil }
        if node.isDrillable {
            if #available(macOS 14.0, *) {
                return SweepMapTooltipOperationHint(
                    action: String(localized: "点按进入"),
                    key: String(localized: "空格"),
                    keyAction: state == .selected
                        ? String(localized: "移出清理") : String(localized: "加入清理"))
            }
            return SweepMapTooltipOperationHint(action: String(localized: "点按进入"))
        }
        if #available(macOS 14.0, *) {
            return SweepMapTooltipOperationHint(
                action: String(localized: "点按"),
                key: String(localized: "空格"),
                keyAction: state == .selected
                    ? String(localized: "移出清理") : String(localized: "加入清理"))
        }
        return SweepMapTooltipOperationHint(
            action: state == .selected
                ? String(localized: "点按移出清理") : String(localized: "点按加入清理"))
    }

    private static func reasonLine(_ reason: SweepSelectionExplanation) -> SweepMapTooltipStatusLine {
        line(localizedTitle(for: reason.kind), symbol: symbol(for: reason.kind))
    }

    private static func localizedTitle(for kind: SweepSelectionExplanation.Kind) -> String {
        switch kind {
        case .runningApplication: String(localized: "正在使用 · 只读")
        case .systemLocation: String(localized: "系统目录 · 只读")
        case .personalData: String(localized: "个人数据 · 只读")
        case .containerFolder: String(localized: "上级目录 · 只读")
        case .application: String(localized: "应用程序 · 只读")
        case .specialFolder: String(localized: "系统维护目录 · 只读")
        case .protectedLocation: String(localized: "受保护 · 只读")
        case .incomplete: String(localized: "内容不完整")
        case .scannerAggregate: String(localized: "扫描器汇总 · 不可选")
        case .foldedRest: String(localized: "地图聚合 · 不可选")
        case .removed: String(localized: "已移除")
        case .limitReached: String(localized: "已达选择上限")
        case .coveredByAncestor: String(localized: "已包含在上级选择中")
        case .scanPreview: String(localized: "只读预览")
        }
    }

    private static func symbol(for kind: SweepSelectionExplanation.Kind) -> String {
        switch kind {
        case .runningApplication, .systemLocation, .personalData, .containerFolder, .application,
            .specialFolder, .protectedLocation:
            "lock.fill"
        case .incomplete: "circle.dashed"
        case .scannerAggregate, .foldedRest: "square.grid.2x2"
        case .removed: "checkmark.circle"
        case .limitReached: "exclamationmark.circle"
        case .coveredByAncestor: "checkmark.circle.fill"
        case .scanPreview: "hourglass"
        }
    }

    private static func safetyLine(_ safety: SweepSafety) -> SweepMapTooltipStatusLine {
        switch safety {
        case .safe: line(String(localized: "可清理"), symbol: "checkmark.circle")
        case .resetsApplicationState:
            line(String(localized: "会重置应用状态"), symbol: "exclamationmark.circle")
        case .protectedReadOnly: line(String(localized: "受保护 · 只读"), symbol: "lock.fill")
        }
    }

    private static func line(_ key: String, symbol: String) -> SweepMapTooltipStatusLine {
        SweepMapTooltipStatusLine(key: key, symbol: symbol)
    }
}
