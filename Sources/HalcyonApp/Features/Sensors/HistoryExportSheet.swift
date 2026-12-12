import AppKit
import HalcyonCore
import HalcyonUI
import SwiftUI
import UniformTypeIdentifiers

@MainActor
struct HistoryExportSheet: View {
    @EnvironmentObject private var model: AppModel
    @EnvironmentObject private var state: PanelState
    @Environment(\.dismiss) private var dismiss

    @State private var selectedScope: TelemetryHistoryExport.Scope = .allAvailable
    @State private var status: ExportStatus = .ready
    @State private var activeOperationID: UUID?
    @State private var operationTask: Task<Void, Never>?

    var body: some View {
        VStack(spacing: 0) {
            header

            ScrollView {
                VStack(alignment: .leading, spacing: DesignTokens.Spacing.sectionGap) {
                    scopeSection
                    dataNotes
                    statusPanel
                }
                .padding(DesignTokens.Spacing.pagePadding)
                .frame(maxWidth: .infinity, alignment: .leading)
            }

            Rectangle()
                .fill(DesignTokens.Colors.hairline)
                .frame(height: 1)
                .accessibilityHidden(true)

            footer
        }
        .frame(
            minWidth: 520, idealWidth: 620, maxWidth: 720,
            minHeight: 420, idealHeight: 480, maxHeight: 540)
        .background(DesignTokens.Colors.canvas)
        .interactiveDismissDisabled(isChoosingOrSaving)
        .onDisappear(perform: cancelPendingWork)
    }

    private var header: some View {
        VStack(alignment: .leading, spacing: DesignTokens.Spacing.x2) {
            Text("导出历史记录")
                .font(.title2.weight(.semibold))
                .foregroundStyle(DesignTokens.Colors.textPrimary)
            Text("选择数据范围，然后将记录保存为 CSV。")
                .font(DesignTokens.TypeSize.bodyFont)
                .foregroundStyle(DesignTokens.Colors.textSecondary)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(.horizontal, DesignTokens.Spacing.pagePadding)
        .padding(.top, DesignTokens.Spacing.pagePadding)
        .padding(.bottom, DesignTokens.Spacing.x2)
    }

    private var scopeSection: some View {
        VStack(alignment: .leading, spacing: DesignTokens.Spacing.x3) {
            Text("导出范围")
                .font(DesignTokens.TypeSize.cardTitleFont)
                .foregroundStyle(DesignTokens.Colors.textPrimary)

            SelectMenu(
                String(localized: "导出范围"), selection: scopeSelection, options: scopeOptions)
                .frame(maxWidth: 420, alignment: .leading)
                .disabled(isWorking)

            Text(scopeDescription)
                .font(DesignTokens.TypeSize.bodyFont)
                .foregroundStyle(DesignTokens.Colors.textSecondary)
                .fixedSize(horizontal: false, vertical: true)
        }
    }

    private var dataNotes: some View {
        VStack(alignment: .leading, spacing: DesignTokens.Spacing.x2) {
            Text("数据说明")
                .font(DesignTokens.TypeSize.cardTitleFont)
                .foregroundStyle(DesignTokens.Colors.textPrimary)
            Text(
                "时间戳为 UTC。实时数据是原始采样，归档数据为 1 分钟或 1 小时平均；单位固定并注明在 CSV 列标题中（温度 °C、风扇转速 RPM）。缺失读数留空，不以 0 代替。"
            )
            .font(DesignTokens.TypeSize.bodyFont)
            .foregroundStyle(DesignTokens.Colors.textSecondary)
            .fixedSize(horizontal: false, vertical: true)
        }
    }

    private var statusPanel: some View {
        statusContent
            .padding(DesignTokens.Spacing.x4)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(DesignTokens.Colors.surface)
            .clipShape(RoundedRectangle(cornerRadius: DesignTokens.Corner.control, style: .continuous))
            .overlay {
                RoundedRectangle(cornerRadius: DesignTokens.Corner.control, style: .continuous)
                    .strokeBorder(DesignTokens.Colors.hairline, lineWidth: 1)
            }
            .accessibilityElement(children: .combine)
    }

    @ViewBuilder
    private var statusContent: some View {
        switch status {
        case .ready:
            Label("准备就绪", systemImage: "info.circle")
                .foregroundStyle(DesignTokens.Colors.textSecondary)
        case .preparing:
            HStack(spacing: DesignTokens.Spacing.x3) {
                BusyIndicator().accessibilityHidden(true)
                Text("正在准备历史数据…")
                    .foregroundStyle(DesignTokens.Colors.textPrimary)
            }
        case .choosingDestination:
            Label("数据已准备，请在保存面板中选择位置。", systemImage: "folder")
                .foregroundStyle(DesignTokens.Colors.textPrimary)
        case .saving:
            HStack(spacing: DesignTokens.Spacing.x3) {
                BusyIndicator().accessibilityHidden(true)
                Text("正在保存 CSV 文件…")
                    .foregroundStyle(DesignTokens.Colors.textPrimary)
            }
        case .noSamples:
            Label("所选范围没有可导出的样本。", systemImage: "tray")
                .foregroundStyle(DesignTokens.Colors.textSecondary)
        case .failed(let message):
            VStack(alignment: .leading, spacing: DesignTokens.Spacing.x2) {
                Label("导出失败", systemImage: "exclamationmark.triangle.fill")
                    .foregroundStyle(DesignTokens.Colors.statusCritical)
                Text(message)
                    .font(DesignTokens.TypeSize.bodyFont)
                    .foregroundStyle(DesignTokens.Colors.textSecondary)
                    .textSelection(.enabled)
                    .fixedSize(horizontal: false, vertical: true)
            }
        case .cancelled:
            Label("导出已取消，未创建文件。", systemImage: "xmark.circle")
                .foregroundStyle(DesignTokens.Colors.textSecondary)
        case .completed(let rowCount, let fileName):
            VStack(alignment: .leading, spacing: DesignTokens.Spacing.x2) {
                Label("导出完成", systemImage: "checkmark.circle.fill")
                    .foregroundStyle(DesignTokens.Colors.statusNormal)
                Text("已保存 \(rowCount) 条记录：\(fileName)")
                    .font(DesignTokens.TypeSize.bodyFont)
                    .foregroundStyle(DesignTokens.Colors.textSecondary)
                    .textSelection(.enabled)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
    }

    private var footer: some View {
        HStack(spacing: DesignTokens.Spacing.x3) {
            Button(cancelButtonTitle, action: cancelOrDismiss)
                .buttonStyle(SoftButtonStyle())
                .keyboardShortcut(.cancelAction)
                .disabled(isChoosingOrSaving)

            Spacer(minLength: DesignTokens.Spacing.x3)

            if !isWorking {
                Button("导出 CSV", action: startExport)
                    .buttonStyle(PrimaryButtonStyle())
                    .keyboardShortcut(.defaultAction)
            }
        }
        .padding(.horizontal, DesignTokens.Spacing.pagePadding)
        .padding(.vertical, DesignTokens.Spacing.x4)
    }

    private var scopeSelection: Binding<TelemetryHistoryExport.Scope> {
        Binding(
            get: { selectedScope },
            set: { scope in
                guard !isWorking, scope != selectedScope else { return }
                selectedScope = scope
                status = .ready
            })
    }

    private var scopeOptions: [SelectMenu<TelemetryHistoryExport.Scope>.Option] {
        [
            .init(String(localized: "全部可用"), value: .allAvailable),
            .init(String(localized: "最近一小时"), value: .lastHour),
            .init(String(localized: "最近一天"), value: .lastDay),
            .init(String(localized: "仅归档"), value: .archiveOnly),
        ]
    }

    private var scopeDescription: String {
        switch selectedScope {
        case .allAvailable:
            String(localized: "导出当前内存中的实时采样，以及仍在保留期内的长期归档。")
        case .lastHour:
            String(localized: "只包含本次导出开始时刻向前一小时内可用的数据，不加入窗口外记录。")
        case .lastDay:
            String(localized: "只包含本次导出开始时刻向前一天内可用的数据，不加入窗口外记录。")
        case .archiveOnly:
            String(localized: "只包含已经写入长期归档的数据，不含内存中的实时样本；较早记录可能已过保留期。")
        }
    }

    private var isWorking: Bool {
        switch status {
        case .preparing, .choosingDestination, .saving: true
        case .ready, .noSamples, .failed, .cancelled, .completed: false
        }
    }

    private var isChoosingOrSaving: Bool {
        switch status {
        case .choosingDestination, .saving: true
        default: false
        }
    }

    private var cancelButtonTitle: String {
        if case .preparing = status { return String(localized: "取消导出") }
        return String(localized: "关闭")
    }

    private func startExport() {
        guard activeOperationID == nil else { return }

        let operationID = UUID()
        let range = selectedScope
        let capturedFanIDs = state.snapshot?.fanList.map(\.id) ?? []
        let model = model
        activeOperationID = operationID
        status = .preparing
        operationTask = Task { @MainActor in
            await performExport(
                id: operationID, range: range, model: model, fanIDs: capturedFanIDs)
        }
    }

    private func performExport(
        id: UUID, range: TelemetryHistoryExport.Scope, model: AppModel, fanIDs: [Int]
    ) async {
        defer {
            if activeOperationID == id {
                activeOperationID = nil
                operationTask = nil
            }
        }
        do {
            let prepared = try await HistoryExportOperation.prepare(
                range: range, model: model, fanIDs: fanIDs)
            guard activeOperationID == id else { return }
            try Task.checkCancellation()
            guard let prepared else {
                status = .noSamples
                return
            }

            status = .choosingDestination
            let panel = NSSavePanel()
            panel.allowedContentTypes = [.commaSeparatedText]
            panel.nameFieldStringValue = String(localized: "清晏-历史.csv")
            panel.prompt = String(localized: "保存")
            let response = panel.runModal()
            guard activeOperationID == id else { return }
            try Task.checkCancellation()
            guard response == .OK else {
                status = .cancelled
                return
            }
            guard let url = panel.url else {
                status = .failed(String(localized: "没有取得有效的保存位置。"))
                return
            }

            status = .saving
            try await HistoryExportOperation.save(prepared, to: url, model: model)
            guard activeOperationID == id else { return }
            status = .completed(rowCount: prepared.rowCount, fileName: url.lastPathComponent)
        } catch {
            guard activeOperationID == id else { return }
            status = error is CancellationError ? .cancelled : .failed(error.localizedDescription)
        }
    }

    private func cancelOrDismiss() {
        guard !isChoosingOrSaving else { return }
        if case .preparing = status {
            cancelPendingWork()
            status = .cancelled
        } else {
            dismiss()
        }
    }

    private func cancelPendingWork() {
        guard activeOperationID != nil else { return }
        activeOperationID = nil
        // The writer checks cancellation immediately before its atomic write; once that write starts,
        // Data.write completes synchronously rather than being interrupted midway.
        operationTask?.cancel()
        operationTask = nil
    }

    private enum ExportStatus {
        case ready
        case preparing
        case choosingDestination
        case saving
        case noSamples
        case failed(String)
        case cancelled
        case completed(rowCount: Int, fileName: String)
    }
}
