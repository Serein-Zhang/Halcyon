import Accessibility
import AppKit
import HalcyonCore
import HalcyonUI
import SwiftUI

struct SweepBasketBar: View {
    @ObservedObject var model: SweepViewModel
    let service: any SweepService

    @State private var isExpanded = false
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.colorSchemeContrast) private var contrast

    private struct SelectionTotals: Equatable {
        let count: Int
        let allocated: Int64?
        let isLowerBound: Bool

        var size: SweepSizeLabel {
            guard let allocated else { return SweepFormat.size(nil, isComplete: false) }
            let value = SweepFormat.bytes(allocated)
            return SweepSizeLabel(
                text: isLowerBound ? "≥ \(value)" : value,
                accessibilityText: isLowerBound ? String(localized: "至少 \(value)") : value,
                isUnknown: false,
                isLowerBound: isLowerBound)
        }
    }

    var body: some View {
        let summary = model.selectionSummary
        let totals = SelectionTotals(
            count: summary.count,
            allocated: model.selectedItems.contains { $0.usage != nil } ? summary.allocated : nil,
            isLowerBound: summary.isLowerBound)

        VStack(spacing: 0) {
            if model.selectedItems.isEmpty && !model.isOperating && model.actionError == nil {
                EmptyView()
            } else {
                VStack(alignment: .leading, spacing: DesignTokens.Spacing.x3) {
                    if model.isOperating {
                        operationProgress
                    } else if !model.selectedItems.isEmpty {
                        selectionContent(totals: totals, resetsStateCount: summary.resetsStateCount)
                    }
                    if let actionError = model.actionError {
                        errorMessage(actionError)
                    }
                }
                .padding(.horizontal, DesignTokens.Spacing.pagePadding)
                .padding(.vertical, DesignTokens.Spacing.x3)
                .frame(maxWidth: DesignTokens.Layout.pageMaxWidth, alignment: .leading)
                .frame(maxWidth: .infinity)
                .background {
                    DesignTokens.Colors.floatingSurface
                        .overlay(alignment: .top) {
                            Rectangle().fill(DesignTokens.Colors.hairline).frame(height: 1)
                        }
                        .shadow(color: DesignTokens.Colors.floatingShadow, radius: 14, x: 0, y: -4)
                        .ignoresSafeArea(edges: .bottom)
                }
            }
        }
        .onChange(of: totals) { announceSelection($0) }
    }

    private func selectionContent(totals: SelectionTotals, resetsStateCount: Int) -> some View {
        let selection = selectionReadout(totals: totals, resetsStateCount: resetsStateCount)
        return VStack(alignment: .leading, spacing: DesignTokens.Spacing.x2) {
            ViewThatFits(in: .horizontal) {
                HStack(alignment: .center, spacing: DesignTokens.Spacing.x3) {
                    selection
                    Spacer(minLength: DesignTokens.Spacing.x2)
                    fullActionRow
                }
                VStack(alignment: .leading, spacing: DesignTokens.Spacing.x2) {
                    selection
                    ViewThatFits(in: .horizontal) {
                        fullActionRow
                        VStack(alignment: .trailing, spacing: DesignTokens.Spacing.x2) {
                            selectionActions
                            cleaningActions
                        }
                    }
                    .frame(maxWidth: .infinity, alignment: .trailing)
                }
            }
            let trashNote = Text(String(localized: "移入废纸篓：可撤销"))
                .foregroundStyle(DesignTokens.Colors.textSecondary)
            let trashOnlyCount = model.selectionSummary.trashOnlyCount
            let directNote = trashOnlyCount > 0
                ? Text(String(localized: "其中 \(trashOnlyCount) 项是应用数据，只能移入废纸篓，所以不能直接删除", locale: SweepFormat.pluralLocale()))
                    .foregroundStyle(DesignTokens.Colors.statusAttention)
                : Text(String(localized: "直接删除：不可撤销"))
                    .foregroundStyle(DesignTokens.Colors.statusCritical)
            ViewThatFits(in: .horizontal) {
                HStack(spacing: DesignTokens.Spacing.x1) {
                    trashNote
                    Text(verbatim: "·")
                        .foregroundStyle(DesignTokens.Colors.textTertiary)
                        .accessibilityHidden(true)
                    directNote
                }
                .fixedSize(horizontal: true, vertical: false)
                VStack(alignment: .trailing, spacing: DesignTokens.Spacing.x1) {
                    trashNote
                    directNote
                }
                .fixedSize(horizontal: false, vertical: true)
            }
            .font(DesignTokens.TypeSize.metadataFont)
            .multilineTextAlignment(.trailing)
            .frame(maxWidth: .infinity, alignment: .trailing)

            if isExpanded {
                ScrollView {
                    LazyVStack(spacing: 0) {
                        ForEach(model.selectedItems) { item in
                            SweepBasketItemRow(item: item) {
                                model.deselect(item.id)
                            }
                            if item.id != model.selectedItems.last?.id {
                                Rectangle()
                                    .fill(DesignTokens.Colors.hairline)
                                    .frame(height: 1)
                                    .padding(.leading, DesignTokens.Spacing.x3)
                            }
                        }
                    }
                }
                .frame(maxHeight: 220)
                .clipShape(RoundedRectangle(cornerRadius: DesignTokens.Corner.control))
                .overlay {
                    RoundedRectangle(cornerRadius: DesignTokens.Corner.control)
                        .stroke(DesignTokens.Colors.hairline, lineWidth: 1)
                }
                .transition(.opacity)
                .accessibilityLabel("已选项目")
            }
        }
        .background {
            if model.canCleanSelection {
                Button {
                    Task { await model.moveSelectionToTrash(using: service) }
                } label: {
                    Text(String(localized: "移入废纸篓"))
                }
                .keyboardShortcut(.delete, modifiers: .command)
                .frame(width: 0, height: 0)
                .opacity(0)
                .accessibilityHidden(true)
                .allowsHitTesting(false)
            }
        }
    }

    private func selectionReadout(totals: SelectionTotals, resetsStateCount: Int) -> some View {
        let size = totals.size
        let countReadout = readoutText(
            String(localized: "已选 \(totals.count) 项", locale: SweepFormat.pluralLocale()))
            .font(DesignTokens.TypeSize.metadataFont.monospacedDigit())
            .foregroundStyle(DesignTokens.Colors.textSecondary)
        let sizeReadout = readoutText(size.text)
            .font(.system(size: 20, weight: .semibold).monospacedDigit())
            .foregroundStyle(size.isUnknown ? DesignTokens.Colors.textTertiary : DesignTokens.Colors.textPrimary)
        return VStack(alignment: .leading, spacing: DesignTokens.Spacing.x1) {
            ViewThatFits(in: .horizontal) {
                HStack(alignment: .firstTextBaseline, spacing: DesignTokens.Spacing.x2) {
                    countReadout
                    Text(verbatim: "·")
                        .foregroundStyle(DesignTokens.Colors.textTertiary)
                        .accessibilityHidden(true)
                    sizeReadout
                }
                .fixedSize(horizontal: true, vertical: false)
                VStack(alignment: .leading, spacing: DesignTokens.Spacing.x1) {
                    countReadout
                    sizeReadout
                }
                .fixedSize(horizontal: true, vertical: false)
            }
            .accessibilityElement(children: .ignore)
            .accessibilityLabel(selectionAnnouncement(for: totals, size: size))

            if resetsStateCount > 0 {
                Label {
                    readoutText(
                        String(localized: "其中 \(resetsStateCount) 项会重置应用状态", locale: SweepFormat.pluralLocale()))
                } icon: {
                    Image(systemName: "exclamationmark.circle.fill")
                        .accessibilityHidden(true)
                }
                .font(DesignTokens.TypeSize.metadataFont.monospacedDigit())
                .foregroundStyle(DesignTokens.Colors.statusAttention)
                .fixedSize(horizontal: false, vertical: true)
            }
        }
    }

    private var fullActionRow: some View {
        HStack(spacing: DesignTokens.Spacing.x3) {
            selectionActions
            cleaningActions
        }
        .fixedSize(horizontal: true, vertical: false)
    }

    private var selectionActions: some View {
        HStack(spacing: DesignTokens.Spacing.x2) {
            Button {
                withAnimation(DesignTokens.Motion.animation(for: .standard, reduceMotion: reduceMotion)) {
                    isExpanded.toggle()
                }
            } label: {
                Label(isExpanded ? String(localized: "收起") : String(localized: "查看"), systemImage: isExpanded ? "chevron.up" : "chevron.down")
            }
            .buttonStyle(QuietButtonStyle())
            .frame(minHeight: 28)
            .accessibilityHint(isExpanded ? String(localized: "收起已选项目列表") : String(localized: "展开已选项目列表"))

            Button("清空") {
                model.clearSelection()
                isExpanded = false
            }
            .buttonStyle(QuietButtonStyle())
            .frame(minHeight: 28)
            .disabled(!model.canCleanSelection)
        }
        .fixedSize(horizontal: true, vertical: false)
    }

    private var cleaningActions: some View {
        HStack(spacing: DesignTokens.Spacing.x2) {
            Button("直接删除…") {
                Task { await model.requestDirectDeletion(using: service) }
            }
            .buttonStyle(SoftButtonStyle(tint: DesignTokens.Colors.statusCritical))
            .disabled(!model.canDeleteDirectly)
            .help(model.selectionSummary.trashOnlyCount > 0
                ? String(localized: "所选项目含只能移入废纸篓的应用数据")
                : String(localized: "不经过废纸篓，不可撤销"))

            Button("移入废纸篓") {
                Task { await model.moveSelectionToTrash(using: service) }
            }
            .buttonStyle(PrimaryButtonStyle())
            .help(String(localized: "移入废纸篓（⌘⌫）"))
        }
        .fixedSize(horizontal: true, vertical: false)
        .disabled(!model.canCleanSelection)
    }

    private func readoutText(_ label: String) -> some View {
        Text(verbatim: label)
            .contentTransition(.identity)
            .transaction { $0.animation = nil }
    }

    private func selectionAnnouncement(for totals: SelectionTotals, size: SweepSizeLabel) -> String {
        let count = totals.count
        if totals.count == 0 {
            return String(localized: "已选 \(count) 项，共 —", locale: SweepFormat.pluralLocale())
        }
        return String(localized: "已选 \(count) 项，共 \(size.accessibilityText)", locale: SweepFormat.pluralLocale())
    }

    private func announceSelection(_ totals: SelectionTotals) {
        let announcement = selectionAnnouncement(for: totals, size: totals.size)
        if #available(macOS 14.0, *) {
            AccessibilityNotification.Announcement(announcement).post()
        } else if let app = NSApp {
            NSAccessibility.post(
                element: app,
                notification: .announcementRequested,
                userInfo: [.announcement: announcement, .priority: NSAccessibilityPriorityLevel.medium.rawValue])
        }
    }

    @ViewBuilder
    private var operationProgress: some View {
        VStack(alignment: .leading, spacing: DesignTokens.Spacing.x2) {
            HStack(spacing: DesignTokens.Spacing.x2) {
                Text(operationTitle)
                    .font(DesignTokens.TypeSize.bodyFont)
                    .foregroundStyle(DesignTokens.Colors.textPrimary)
                Spacer()
                Button("停止后续项目") {
                    model.cancelBatch()
                }
                .buttonStyle(QuietButtonStyle())
                .disabled(!model.canCancelBatch)
                .help("当前项目会完成；只停止后续项目。")
            }
            if let progress = model.batchProgress, progress.total > 0 {
                GeometryReader { geometry in
                    let fraction = min(max(CGFloat(progress.completed) / CGFloat(progress.total), 0), 1)
                    ZStack(alignment: .leading) {
                        Capsule().fill(DesignTokens.Colors.hoverFill)
                        Capsule().fill(DesignTokens.Colors.accentFill)
                            .frame(width: geometry.size.width * fraction)
                    }
                }
                .frame(height: 4)
                .accessibilityElement()
                .accessibilityLabel("操作进度")
                .accessibilityValue("\(progress.completed) / \(progress.total)")
            } else {
                SweepIndeterminateBar()
                    .frame(height: 4)
                    .accessibilityLabel("操作进行中")
            }
        }
    }

    private var operationTitle: String {
        let label: String
        switch model.lastBatchKind {
        case .some(.trash): label = String(localized: "正在移入废纸篓")
        case .some(.direct): label = String(localized: "正在直接删除")
        case .some(.undo): label = String(localized: "正在恢复")
        case .none: label = String(localized: "正在处理")
        }
        guard let progress = model.batchProgress, progress.total > 0 else {
            return String(localized: "\(label)…")
        }
        return String(localized: "\(label) \(progress.completed) / \(progress.total)")
    }

    private func errorMessage(_ message: String) -> some View {
        HStack(alignment: .top, spacing: DesignTokens.Spacing.x2) {
            Image(systemName: "exclamationmark.triangle.fill")
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: DesignTokens.Spacing.x1) {
                Text(message)
                if message == SweepFailure.trashUnavailable.userMessage {
                    Text("不会自动改为直接删除。")
                }
            }
            Spacer(minLength: DesignTokens.Spacing.x2)
            Button {
                model.dismissActionError()
            } label: {
                Image(systemName: "xmark")
                    .font(.system(size: 11, weight: .semibold))
                    .frame(width: 26, height: 26)
                    .contentShape(Rectangle())
            }
            .buttonStyle(QuietButtonStyle())
            .accessibilityLabel(String(localized: "关闭操作结果"))
        }
        .font(DesignTokens.TypeSize.metadataFont)
        .foregroundStyle(DesignTokens.Colors.statusAttention)
        .fixedSize(horizontal: false, vertical: true)
    }
}

private struct SweepBasketItemRow: View {
    let item: SweepViewModel.SelectedItem
    let onRemove: () -> Void

    @State private var isHovering = false

    var body: some View {
        HStack(spacing: DesignTokens.Spacing.x2) {
            Circle()
                .fill(item.category.color)
                .frame(width: 7, height: 7)
                .accessibilityHidden(true)
            Text(item.name)
                .font(DesignTokens.TypeSize.bodyFont)
                .foregroundStyle(DesignTokens.Colors.textPrimary)
                .lineLimit(1)
                .truncationMode(.middle)
                .frame(maxWidth: .infinity, alignment: .leading)
            if item.isTrashOnly {
                Label(String(localized: "仅废纸篓"), systemImage: "trash")
                    .font(DesignTokens.TypeSize.metadataFont)
                    .foregroundStyle(DesignTokens.Colors.textSecondary)
                    .fixedSize()
                    .help(String(localized: "只能移入废纸篓，不能直接删除"))
                    .accessibilityLabel(String(localized: "只能移入废纸篓，不能直接删除"))
            }
            Text(SweepFormat.size(item.usage, isComplete: item.isComplete).text)
                .font(SweepRowMetrics.sizeFont)
                .foregroundStyle(DesignTokens.Colors.textSecondary)
                .lineLimit(1)
                .frame(width: SweepRowMetrics.sizeColumnWidth, alignment: .trailing)
            Button(action: onRemove) {
                Image(systemName: "xmark")
                    .font(.system(size: 10, weight: .semibold))
                    .foregroundStyle(isHovering ? DesignTokens.Colors.statusCritical : DesignTokens.Colors.textTertiary)
                    .frame(width: 24, height: 24)
                    .background {
                        Circle()
                            .fill(isHovering ? DesignTokens.Colors.statusCritical.opacity(0.12) : .clear)
                    }
                    .contentShape(Circle())
            }
            .buttonStyle(.plain)
            .opacity(isHovering ? 1 : 0)
            .accessibilityLabel("从选择中移除 \(item.name)")
            .accessibilityHint("只从选择中移除，不会删除项目。")
            .accessibilityHidden(false)
        }
        .padding(.horizontal, DesignTokens.Spacing.x2)
        .padding(.vertical, DesignTokens.Spacing.x1)
        .contentShape(Rectangle())
        .onHover { isHovering = $0 }
        .contextMenu {
            Button("从选择中移除") { onRemove() }
        }
        .accessibilityAction(named: Text("从选择中移除")) {
            onRemove()
        }
    }
}

private struct SweepIndeterminateBar: View {
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        GeometryReader { geometry in
            TimelineView(.animation(minimumInterval: 1 / 30)) { context in
                let phase = context.date.timeIntervalSinceReferenceDate
                    .truncatingRemainder(dividingBy: 1.2) / 1.2
                if reduceMotion {
                    let breathing = 0.55 + 0.45 * (phase < 0.5 ? phase * 2 : (1 - phase) * 2)
                    Capsule()
                        .fill(DesignTokens.Colors.accentFill)
                        .opacity(breathing)
                } else {
                    let segmentWidth = max(geometry.size.width * 0.26, 24)
                    Capsule()
                        .fill(DesignTokens.Colors.accentFill)
                        .frame(width: segmentWidth)
                        .offset(x: (geometry.size.width + segmentWidth) * phase - segmentWidth)
                }
            }
        }
        .background(Capsule().fill(DesignTokens.Colors.hoverFill))
        .clipShape(Capsule())
    }
}
