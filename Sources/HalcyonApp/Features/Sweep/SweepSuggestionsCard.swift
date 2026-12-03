import Darwin
import Foundation
import HalcyonCore
import HalcyonPlatform
import HalcyonUI
import SwiftUI

struct SweepSuggestionsCard: View {
    @ObservedObject private var model: SweepViewModel
    @Environment(\.colorSchemeContrast) private var contrast
    @State private var suggestions: [SweepCleanupSuggestion] = []

    private struct TaskID: Equatable {
        let resultID: UUID
        let revision: Int
    }

    init(model: SweepViewModel) {
        self.model = model
    }

    private var metadataColor: Color {
        contrast == .increased ? DesignTokens.Colors.textSecondary : DesignTokens.Colors.textTertiary
    }

    private var taskID: TaskID? {
        guard let result = model.scanResult else { return nil }
        return TaskID(resultID: result.id, revision: model.resultTreeRevision)
    }

    var body: some View {
        Group {
            if model.scanResult != nil, !suggestions.isEmpty {
                DesignCard(hoverable: false) {
                    CardHeaderRow(String(localized: "清理建议"), symbol: "sparkles")
                } content: {
                    VStack(alignment: .leading, spacing: DesignTokens.Spacing.x3) {
                        VStack(spacing: 0) {
                            ForEach(suggestions.indices, id: \.self) { index in
                                if index > 0 { HairlineDivider() }
                                SweepSuggestionRow(suggestion: suggestions[index], model: model)
                            }
                        }

                        Button(action: addAllRebuildable) {
                            Label(
                                String(localized: "加入全部可放心清理项"),
                                systemImage: "plus.circle")
                                .font(DesignTokens.TypeSize.metadataFont)
                                .foregroundStyle(DesignTokens.Colors.accentText)
                                .padding(.horizontal, DesignTokens.Spacing.x3)
                                .padding(.vertical, DesignTokens.Spacing.x2)
                                .background(
                                    DesignTokens.Colors.accentSurface,
                                    in: RoundedRectangle(cornerRadius: DesignTokens.Corner.control))
                        }
                        .buttonStyle(.plain)
                        .disabled(!hasSelectableRebuildableNodes || model.isBusy)
                        .accessibilityHint(String(localized: "只加入会自动重建的建议，不会立即清理文件。"))

                        Text(String(localized: "按分配大小计。移入废纸篓的项目要在清倒废纸篓后才释放空间；APFS 快照或共享数据可能使实际释放更少。"))
                            .font(DesignTokens.TypeSize.metadataFont)
                            .foregroundStyle(metadataColor)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                }
            }
        }
        .task(id: taskID) {
            suggestions = []
            guard let result = model.scanResult, let currentID = taskID else { return }
            let root = result.root
            let home = FileManager.default.homeDirectoryForCurrentUser
            let now = Date()
            let worker = Task.detached(priority: .utility) {
                SweepCleanupAdvisor.suggestions(
                    in: root,
                    home: home,
                    now: now,
                    fileDates: { url in Self.modificationDate(at: url) },
                    isCancelled: { Task.isCancelled })
            }
            let computed = await withTaskCancellationHandler {
                await worker.value
            } onCancel: {
                worker.cancel()
            }
            guard !Task.isCancelled, currentID == taskID else { return }
            suggestions = computed
        }
    }

    private var hasSelectableRebuildableNodes: Bool {
        suggestions.contains { suggestion in
            guard suggestion.risk == .automaticallyRecreated else { return false }
            return suggestion.nodes.contains { model.selectionState(for: $0) == .selectable }
        }
    }

    private func addAllRebuildable() {
        var selectableNodes: [SweepNode] = []
        for suggestion in suggestions where suggestion.risk == .automaticallyRecreated {
            for node in suggestion.nodes where model.selectionState(for: node) == .selectable {
                selectableNodes.append(node)
            }
        }
        model.setSelected(true, nodes: selectableNodes)
    }

    nonisolated private static func modificationDate(at url: URL) -> Date? {
        var information = stat()
        let status = url.withUnsafeFileSystemRepresentation { path -> Int32 in
            guard let path else { return -1 }
            return lstat(path, &information)
        }
        guard status == 0 else { return nil }
        return Date(
            timeIntervalSince1970: TimeInterval(information.st_mtimespec.tv_sec)
                + TimeInterval(information.st_mtimespec.tv_nsec) / 1_000_000_000)
    }
}

private struct SweepSuggestionRow: View {
    let suggestion: SweepCleanupSuggestion
    @ObservedObject var model: SweepViewModel
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var isHovered = false
    @State private var isExpanded = false

    var body: some View {
        VStack(alignment: .leading, spacing: DesignTokens.Spacing.x2) {
            HStack(alignment: .center, spacing: DesignTokens.Spacing.x2) {
                Button(action: toggleExpanded) {
                    HStack(spacing: DesignTokens.Spacing.x1) {
                        Image(systemName: isExpanded ? "chevron.down" : "chevron.right")
                            .font(DesignTokens.TypeSize.metadataFont)
                            .foregroundStyle(DesignTokens.Colors.textTertiary)
                        Text(suggestion.category.title)
                            .font(DesignTokens.TypeSize.cardTitleFont)
                            .foregroundStyle(DesignTokens.Colors.textPrimary)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel(
                    isExpanded
                        ? String(localized: "收起建议详情")
                        : String(localized: "展开建议详情"))
                .accessibilityHint(String(localized: "查看建议包含的路径"))

                Spacer(minLength: DesignTokens.Spacing.x2)

                VStack(alignment: .trailing, spacing: DesignTokens.Spacing.x1) {
                    Text(String(localized: "当前占用"))
                        .font(DesignTokens.TypeSize.metadataFont)
                        .foregroundStyle(DesignTokens.Colors.textSecondary)
                    Text(currentUsageLabel)
                        .font(DesignTokens.TypeSize.cardReadoutFont.monospacedDigit())
                        .foregroundStyle(DesignTokens.Colors.textPrimary)
                        .fixedSize(horizontal: true, vertical: false)
                }

                riskBadge
                addButton
            }

            Text(suggestion.reason)
                .font(DesignTokens.TypeSize.bodyFont)
                .foregroundStyle(DesignTokens.Colors.textSecondary)
                .fixedSize(horizontal: false, vertical: true)

            if isExpanded {
                VStack(alignment: .leading, spacing: DesignTokens.Spacing.x2) {
                    ForEach(suggestion.nodes) { node in
                        if let url = node.url {
                            HStack(alignment: .firstTextBaseline, spacing: DesignTokens.Spacing.x2) {
                                Text(SweepFormat.displayPath(url))
                                    .font(DesignTokens.TypeSize.metadataFont)
                                    .foregroundStyle(DesignTokens.Colors.textSecondary)
                                    .textSelection(.enabled)
                                    .fixedSize(horizontal: false, vertical: true)
                                Spacer(minLength: DesignTokens.Spacing.x2)
                                Text(node.usage.map { SweepFormat.bytes($0.allocated) } ?? "—")
                                    .font(DesignTokens.TypeSize.metadataFont.monospacedDigit())
                                    .foregroundStyle(DesignTokens.Colors.textTertiary)
                                    .fixedSize(horizontal: true, vertical: false)
                            }
                        }
                    }
                }
                .padding(.leading, DesignTokens.Spacing.x4)
                .transition(.opacity)
            }
        }
        .padding(.vertical, DesignTokens.Spacing.x3)
        .padding(.horizontal, DesignTokens.Spacing.x2)
        .background {
            RoundedRectangle(cornerRadius: DesignTokens.Corner.control)
                .fill(isHovered ? DesignTokens.Colors.hoverFill : Color.clear)
        }
        .onHover { isHovered = $0 }
        .animation(
            DesignTokens.Motion.animation(
                for: isHovered ? .hoverIn : .hoverOut, reduceMotion: reduceMotion),
            value: isHovered)
        .animation(
            DesignTokens.Motion.animation(for: .standard, reduceMotion: reduceMotion),
            value: isExpanded)
    }

    private var currentUsageLabel: String {
        var total: Int64 = 0
        var hasRemainingNodes = false
        for node in suggestion.nodes {
            guard model.selectionState(for: node) != .removed else { continue }
            hasRemainingNodes = true
            guard let allocated = node.usage?.allocated else { return "—" }
            let (sum, overflow) = total.addingReportingOverflow(allocated)
            total = overflow ? .max : sum
        }
        guard hasRemainingNodes else { return "—" }
        return SweepFormat.bytes(total)
    }

    private var riskBadge: some View {
        HStack(spacing: DesignTokens.Spacing.x1) {
            Image(systemName: riskSymbol)
            Text(suggestion.risk.title)
                .fixedSize(horizontal: false, vertical: true)
        }
        .font(DesignTokens.TypeSize.metadataFont)
        .foregroundStyle(suggestion.risk == .confirmFirst
            ? DesignTokens.Colors.statusAttention : DesignTokens.Colors.textSecondary)
        .accessibilityElement(children: .combine)
    }

    private var riskSymbol: String {
        switch suggestion.risk {
        case .automaticallyRecreated: "checkmark.circle"
        case .redownloadOrRecompile: "arrow.clockwise.circle"
        case .confirmFirst: "questionmark.circle"
        }
    }

    private var hasSelectableNodes: Bool {
        suggestion.nodes.contains { model.selectionState(for: $0) == .selectable }
    }

    private var hasIncludedNodes: Bool {
        suggestion.nodes.contains { node in
            let state = model.selectionState(for: node)
            return state == .selected || state == .coveredByAncestor
        }
    }

    private var allNodesIncluded: Bool {
        !suggestion.nodes.isEmpty && suggestion.nodes.allSatisfy { node in
            let state = model.selectionState(for: node)
            return state == .selected || state == .coveredByAncestor
        }
    }

    private var actionTitle: String {
        if allNodesIncluded { return String(localized: "已加入") }
        if hasSelectableNodes {
            return hasIncludedNodes
                ? String(localized: "加入剩余项")
                : String(localized: "加入清理篮")
        }
        if suggestion.nodes.contains(where: { model.selectionState(for: $0) == .removed }) {
            return String(localized: "已移除")
        }
        if suggestion.nodes.contains(where: { model.selectionState(for: $0) == .limitReached }) {
            return String(localized: "清理篮已满")
        }
        return String(localized: "暂不可加入")
    }

    private var addButton: some View {
        Button(action: addSelectableNodes) {
            Text(actionTitle)
                .font(DesignTokens.TypeSize.metadataFont)
                .foregroundStyle(hasSelectableNodes
                    ? DesignTokens.Colors.accentText : DesignTokens.Colors.textSecondary)
                .padding(.horizontal, DesignTokens.Spacing.x2)
                .padding(.vertical, DesignTokens.Spacing.x1)
                .background(
                    hasSelectableNodes ? DesignTokens.Colors.accentSurface : DesignTokens.Colors.hoverFill,
                    in: RoundedRectangle(cornerRadius: DesignTokens.Corner.control))
        }
        .buttonStyle(.plain)
        .disabled(!hasSelectableNodes || model.isBusy)
    }

    private func toggleExpanded() {
        withAnimation(DesignTokens.Motion.animation(for: .standard, reduceMotion: reduceMotion)) {
            isExpanded.toggle()
        }
    }

    private func addSelectableNodes() {
        for node in suggestion.nodes where model.selectionState(for: node) == .selectable {
            model.setSelected(true, node: node)
        }
    }
}
