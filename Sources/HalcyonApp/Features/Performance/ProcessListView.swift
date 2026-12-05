import AppKit
import HalcyonUI
import SwiftUI

/// A process panel whose observation follows the visibility of its containing page and window.
struct ProcessListView: View {
    @Environment(\.surfaceIsActive) private var surfaceIsActive
    @StateObject private var model = ProcessListModel()
    @State private var query = ""
    @State private var sorting = ProcessListSort.initial
    @State private var feedbackMessage: String?
    @State private var feedbackSymbol = "info.circle"
    @State private var feedbackIsProblem = false
    @State private var quitConfirmation: ProcessQuitConfirmation?

    var body: some View {
        ProcessListPanelContent(
            rows: model.rows,
            status: model.status,
            query: $query,
            sorting: $sorting,
            icon: { model.icon(for: $0) },
            canPerformActions: { model.canPerformActions(for: $0) },
            reveal: revealInFinder,
            viewInActivityMonitor: openInActivityMonitor,
            prepareQuit: prepareNormalQuit,
            feedbackMessage: feedbackMessage,
            feedbackSymbol: feedbackSymbol,
            feedbackIsProblem: feedbackIsProblem,
            clearFeedback: { feedbackMessage = nil })
            .task(id: surfaceIsActive) {
                await model.observe(whileActive: surfaceIsActive)
            }
            .alert(
                quitConfirmation.map {
                    String(localized: "正常退出「\($0.name)」？")
                } ?? String(localized: "正常退出进程？"),
                isPresented: Binding(
                    get: { quitConfirmation != nil },
                    set: { isPresented in
                        if !isPresented { quitConfirmation = nil }
                    }),
                presenting: quitConfirmation
            ) { confirmation in
                Button("取消", role: .cancel) {
                    quitConfirmation = nil
                }
                .keyboardShortcut(.defaultAction)

                Button("正常退出", role: .destructive) {
                    requestNormalQuit(confirmation)
                }
            } message: { confirmation in
                Text("将向 \(confirmation.name) 请求正常退出；如果无法正常退出，不会强制结束它。")
            }
    }

    private func revealInFinder(_ row: ProcessListRow) {
        clearFeedback()
        if ProcessListActions.reveal(row.sample) {
            showFeedback(
                String(localized: "已在访达显示 \(row.name) 所在位置。"),
                symbol: "checkmark.circle",
                isProblem: false)
        } else {
            showFeedback(
                String(localized: "无法在访达中显示此进程对应的应用。"),
                symbol: "exclamationmark.circle",
                isProblem: true)
        }
    }

    private func openInActivityMonitor(_ row: ProcessListRow) {
        clearFeedback()
        Task { @MainActor in
            let didOpen = await ProcessListActions.showActivityMonitor(for: row.sample)
            if didOpen {
                showFeedback(
                    String(localized: "已打开活动监视器。搜索 \(row.name) 后，可用 PID \(String(row.sample.pid)) 核对。"),
                    symbol: "checkmark.circle",
                    isProblem: false)
            } else {
                showFeedback(
                    String(localized: "无法打开活动监视器或进程已变化。"),
                    symbol: "exclamationmark.circle",
                    isProblem: true)
            }
        }
    }

    private func prepareNormalQuit(_ row: ProcessListRow) {
        clearFeedback()
        guard let confirmation = ProcessListActions.confirmation(for: row.sample) else {
            showFeedback(
                String(localized: "无法确认该进程的身份或正常退出资格，未发送退出请求。"),
                symbol: "exclamationmark.circle",
                isProblem: true)
            return
        }
        quitConfirmation = confirmation
    }

    private func requestNormalQuit(_ confirmation: ProcessQuitConfirmation) {
        quitConfirmation = nil
        Task { @MainActor in
            let result = await ProcessListActions.requestQuit(confirmation)
            showFeedback(result, symbol: "info.circle", isProblem: false)
        }
    }

    private func clearFeedback() {
        feedbackMessage = nil
        feedbackSymbol = "info.circle"
        feedbackIsProblem = false
    }

    private func showFeedback(_ message: String, symbol: String, isProblem: Bool) {
        feedbackMessage = message
        feedbackSymbol = symbol
        feedbackIsProblem = isProblem
    }
}

/// The rendering layer can be driven with fixed samples in UI tests without starting a sampler.
struct ProcessListPanelContent: View {
    let rows: [ProcessListRow]
    let status: ProcessListStatus
    @Binding var query: String
    @Binding var sorting: ProcessListSort
    let icon: (ProcessListRow) -> NSImage?
    let canPerformActions: (ProcessListRow) -> Bool
    let reveal: (ProcessListRow) -> Void
    let viewInActivityMonitor: (ProcessListRow) -> Void
    let prepareQuit: (ProcessListRow) -> Void
    let feedbackMessage: String?
    let feedbackSymbol: String
    let feedbackIsProblem: Bool
    let clearFeedback: () -> Void

    var body: some View {
        let visibleRows = sorting.rows(rows, matching: query)
        DesignCard {
            CardHeaderRow(String(localized: "进程列表"), symbol: "list.bullet.rectangle") {
                ProcessListSearchField(query: $query)
            }
        } content: {
            VStack(alignment: .leading, spacing: DesignTokens.Spacing.x3) {
                if let feedbackMessage {
                    feedback(message: feedbackMessage)
                }
                listContent(for: visibleRows)
            }
        } footer: {
            VStack(alignment: .leading, spacing: DesignTokens.Spacing.x1) {
                Text("CPU 以单个逻辑核心为 100% 计；多核进程的读数可以超过 100%。")
                    .monitoringFootnote()
                Text("内存显示物理内存占用（physical footprint）。")
                    .monitoringFootnote()
                Text("macOS 没有公开的逐进程 GPU 使用量读数。")
                    .monitoringFootnote()
            }
        }
    }

    @ViewBuilder
    private func listContent(for visibleRows: [ProcessListRow]) -> some View {
        switch status {
        case .loading:
            HStack(spacing: DesignTokens.Spacing.x2) {
                BusyIndicator(size: 14, label: String(localized: "正在读取进程列表"))
                    .accessibilityHidden(true)
                Text("正在读取进程列表…")
                    .font(DesignTokens.TypeSize.bodyFont)
                    .foregroundStyle(DesignTokens.Colors.textSecondary)
            }
            .frame(maxWidth: .infinity, minHeight: 120)
            .accessibilityElement(children: .combine)
        case .unavailable:
            EmptyStateView(
                symbol: "exclamationmark.magnifyingglass",
                title: String(localized: "无法读取进程信息"),
                message: String(localized: "系统当前无法读取进程列表。不可用读数不会显示为 0。"))
        case .ready where visibleRows.isEmpty && query
            .trimmingCharacters(in: .whitespacesAndNewlines).isEmpty:
            EmptyStateView(
                symbol: "list.bullet",
                title: String(localized: "暂无可显示的进程"),
                message: String(localized: "当前没有可显示的进程。"))
        case .ready where visibleRows.isEmpty:
            EmptyStateView(
                symbol: "magnifyingglass",
                title: String(localized: "没有找到匹配的进程"),
                message: String(localized: "尝试使用其他名称或 PID 搜索。"))
        case .ready:
            ProcessListTable(
                rows: visibleRows,
                sorting: $sorting,
                icon: icon,
                canPerformActions: canPerformActions,
                reveal: reveal,
                viewInActivityMonitor: viewInActivityMonitor,
                prepareQuit: prepareQuit)
        }
    }

    private func feedback(message: String) -> some View {
        HStack(alignment: .top, spacing: DesignTokens.Spacing.x2) {
            Image(systemName: feedbackSymbol)
                .foregroundStyle(
                    feedbackIsProblem
                        ? DesignTokens.Colors.statusAttention
                        : DesignTokens.Colors.textSecondary)
                .accessibilityHidden(true)
            Text(message)
                .font(DesignTokens.TypeSize.bodyFont)
                .foregroundStyle(DesignTokens.Colors.textSecondary)
                .fixedSize(horizontal: false, vertical: true)
                .frame(maxWidth: .infinity, alignment: .leading)
            Button(action: clearFeedback) {
                Image(systemName: "xmark")
                    .font(.system(size: 10, weight: .semibold))
                    .foregroundStyle(DesignTokens.Colors.textTertiary)
                    .frame(width: 20, height: 20)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .help("清除操作消息")
            .accessibilityLabel("清除操作消息")
        }
        .accessibilityElement(children: .contain)
    }
}

private struct ProcessListSearchField: View {
    @Binding var query: String
    @FocusState private var isFocused: Bool

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: DesignTokens.Corner.control, style: .continuous)
        HStack(spacing: DesignTokens.Spacing.x1) {
            Image(systemName: "magnifyingglass")
                .font(.system(size: 12, weight: .medium))
                .foregroundStyle(DesignTokens.Colors.textTertiary)
                .accessibilityHidden(true)
            TextField("", text: $query, prompt: Text("搜索名称或 PID"))
                .textFieldStyle(.plain)
                .focused($isFocused)
                .accessibilityLabel("按名称或 PID 搜索进程")
            if !query.isEmpty {
                Button {
                    query = ""
                } label: {
                    Image(systemName: "xmark.circle.fill")
                        .foregroundStyle(DesignTokens.Colors.textTertiary)
                }
                .buttonStyle(.plain)
                .help("清除搜索")
                .accessibilityLabel("清除搜索")
            }
        }
        .padding(.horizontal, DesignTokens.Spacing.x2)
        .frame(width: 220, height: 30)
        .background(DesignTokens.Colors.surfaceRaised, in: shape)
        .overlay {
            shape.strokeBorder(
                DesignTokens.Colors.accentFill.opacity(isFocused ? 0.7 : 0),
                lineWidth: DesignTokens.Focus.ringWidth)
        }
    }
}
