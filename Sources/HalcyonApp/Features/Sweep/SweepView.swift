import HalcyonCore
import HalcyonUI
import SwiftUI
import UniformTypeIdentifiers

@MainActor
final class SweepViewModel: ObservableObject {
    enum Phase {
        case idle
        case scanning
        case finished(SweepScanResult)
        case cancelled
        case failed(String)
    }

    struct DirectDeletionPrompt {
        let selection: SweepSelection
        let confirmation: SweepConfirmation

        var count: Int { selection.count }
        var allocatedBytes: Int64 { selection.usage.allocated }
    }

    @Published private(set) var phase: Phase = .idle
    @Published private(set) var scanProgress: SweepScanProgress?
    @Published private(set) var selectedPaths: Set<URL> = []
    @Published private(set) var actionError: String?
    @Published private(set) var batchProgress: SweepBatchProgress?
    @Published private(set) var batchResult: SweepBatchResult?
    @Published private(set) var undoReceipt: SweepUndoReceipt?
    @Published private(set) var pendingDirectDeletion: DirectDeletionPrompt?
    @Published private(set) var isOperating = false

    private var scanTask: Task<Void, Never>?
    private var requestID: UUID?
    private var activeBatch: SweepBatch?

    var isScanning: Bool {
        if case .scanning = phase { return true }
        return false
    }

    var scanResult: SweepScanResult? {
        guard case .finished(let result) = phase else { return nil }
        return result
    }

    var isBusy: Bool {
        isScanning || isOperating || pendingDirectDeletion != nil
    }

    var canStartScan: Bool { !isOperating && pendingDirectDeletion == nil }
    var canCleanSelection: Bool {
        !isBusy && scanResult != nil && !selectedPaths.isEmpty
    }
    var canCancelBatch: Bool { activeBatch != nil }

    @discardableResult
    func start(_ scope: SweepScope, service: any SweepService) -> Task<Void, Never> {
        guard !isOperating, pendingDirectDeletion == nil else { return Task {} }
        cancelScan()
        let id = UUID()
        requestID = id
        scanProgress = nil
        selectedPaths = []
        actionError = nil
        batchProgress = nil
        batchResult = nil
        phase = .scanning

        let work = Task { [weak self] in
            guard let self else { return }
            defer {
                if requestID == id {
                    scanTask = nil
                    requestID = nil
                }
            }
            do {
                try Task.checkCancellation()
                guard service.availability == .ready else {
                    phase = .failed(service.availability.statusDetail)
                    return
                }
                for try await event in service.scan(scope) {
                    try Task.checkCancellation()
                    guard requestID == id else { return }
                    switch event {
                    case .progress(let progress):
                        scanProgress = progress
                    case .finished(let result):
                        phase = .finished(result)
                        return
                    }
                }
                try Task.checkCancellation()
                if requestID == id {
                    phase = .failed(SweepFailure.scanEndedWithoutResult.userMessage)
                }
            } catch {
                guard requestID == id else { return }
                phase = Task.isCancelled || error is CancellationError
                    ? .cancelled : .failed(userMessage(for: error))
            }
        }
        scanTask = work
        return work
    }

    func cancelScan() {
        let wasScanning = isScanning
        requestID = nil
        scanTask?.cancel()
        scanTask = nil
        if wasScanning { phase = .cancelled }
    }

    func setSelected(_ selected: Bool, node: SweepNode) {
        guard !isBusy, node.canClean, let url = node.url else { return }
        if selected {
            selectedPaths.insert(url)
        } else {
            selectedPaths.remove(url)
        }
    }

    func moveSelectionToTrash(using service: any SweepService) async {
        guard canCleanSelection, let result = scanResult else { return }
        let paths = selectedPaths
        isOperating = true
        actionError = nil
        batchResult = nil
        defer { isOperating = false }
        do {
            let selection = try await service.prepareSelection(scanID: result.id, paths: paths)
            guard scanResult?.id == result.id else { return }
            await execute(try service.clean(selection, using: .trash))
        } catch {
            actionError = userMessage(for: error)
        }
    }

    func requestDirectDeletion(using service: any SweepService) async {
        guard canCleanSelection, let result = scanResult else { return }
        let paths = selectedPaths
        isOperating = true
        actionError = nil
        defer { isOperating = false }
        do {
            let selection = try await service.prepareSelection(scanID: result.id, paths: paths)
            guard scanResult?.id == result.id else { return }
            let confirmation = try await service.prepareDirectDeletion(selection)
            guard scanResult?.id == result.id else { return }
            pendingDirectDeletion = DirectDeletionPrompt(
                selection: selection, confirmation: confirmation)
        } catch {
            actionError = userMessage(for: error)
        }
    }

    func dismissDirectDeletion() {
        pendingDirectDeletion = nil
    }

    @discardableResult
    func confirmDirectDeletion(using service: any SweepService) -> Task<Void, Never>? {
        guard !isOperating, let pending = pendingDirectDeletion else { return nil }
        pendingDirectDeletion = nil
        guard scanResult?.id == pending.selection.scanID else {
            actionError = SweepFailure.notScanned.userMessage
            return nil
        }
        isOperating = true
        actionError = nil
        batchResult = nil
        return Task { [weak self] in
            guard let self else { return }
            defer { isOperating = false }
            do {
                let batch = try service.clean(
                    pending.selection, using: .direct(pending.confirmation))
                await execute(batch)
            } catch {
                actionError = userMessage(for: error)
            }
        }
    }

    func undo(using service: any SweepService) async {
        guard !isBusy, let receipt = undoReceipt else { return }
        isOperating = true
        actionError = nil
        batchResult = nil
        defer { isOperating = false }
        do {
            await execute(try service.undo(receipt), restoring: true)
        } catch {
            actionError = userMessage(for: error)
        }
    }

    func cancelBatch() {
        activeBatch?.cancel()
    }

    private func execute(_ batch: SweepBatch, restoring: Bool = false) async {
        activeBatch = batch
        batchProgress = nil
        let progressStream = batch.progress
        let progressTask = Task { [weak self] in
            for await progress in progressStream {
                guard let self else { return }
                batchProgress = progress
            }
        }
        defer {
            progressTask.cancel()
            activeBatch = nil
        }
        do {
            let result = try await batch.result()
            batchResult = result
            if let receipt = result.undoReceipt {
                undoReceipt = receipt
            } else if restoring {
                undoReceipt = nil
            }
            selectedPaths = []
        } catch {
            actionError = userMessage(for: error)
        }
    }

    private func userMessage(for error: Error) -> String {
        (error as? SweepFailure)?.userMessage ?? error.localizedDescription
    }

    deinit { scanTask?.cancel() }
}

struct SweepView: View {
    @Environment(\.sweepService) private var service
    @StateObject private var model: SweepViewModel
    @State private var availability: ModuleBackendAvailability?
    @State private var target: ScanTarget = .startupVolume
    @State private var folder: URL?
    @State private var choosingFolder = false
    @State private var folderError: String?

    private enum ScanTarget: String, CaseIterable { case startupVolume, folder }

    init(model: SweepViewModel = SweepViewModel()) {
        _model = StateObject(wrappedValue: model)
    }

    private var capability: ModuleBackendAvailability { availability ?? service.availability }

    var body: some View {
        ScrollView {
            PageScaffold(
                title: String(localized: "拂尘"),
                subtitle: String(localized: "从真实的文件大小出发，看清空间用在何处。")
            ) {
                DesignCard(hoverable: false) {
                    CardHeaderRow(String(localized: "扫描能力"), symbol: "internaldrive") {
                        StatusCapsule(title: capability.statusTitle, color: capability.statusColor)
                    }
                } content: {
                    VStack(alignment: .leading, spacing: 12) {
                        Text(capability.statusDetail)
                        Text("扫描只会覆盖已授权可读的项目；系统保护目录只读。")
                            .foregroundStyle(DesignTokens.Colors.textSecondary)
                        HStack {
                            Button("刷新状态") { availability = service.availability }
                                .buttonStyle(SoftButtonStyle())
                            Spacer(minLength: 0)
                        }
                    }
                    .font(DesignTokens.TypeSize.bodyFont)
                    .fixedSize(horizontal: false, vertical: true)
                }

                DesignCard(hoverable: false) {
                    CardHeaderRow(String(localized: "扫描范围"), symbol: "folder")
                } content: {
                    VStack(alignment: .leading, spacing: 12) {
                        HStack(spacing: 12) {
                            Picker("扫描范围", selection: $target) {
                                Text("启动卷").tag(ScanTarget.startupVolume)
                                Text("指定文件夹").tag(ScanTarget.folder)
                            }
                            .frame(maxWidth: 240)
                            .disabled(model.isBusy)
                            Spacer(minLength: 0)
                            if model.isScanning {
                                Button("取消扫描") { model.cancelScan() }
                                    .buttonStyle(SoftButtonStyle())
                            } else {
                                Button("开始扫描") { startScan() }
                                    .buttonStyle(PrimaryButtonStyle())
                                    .disabled(
                                        !model.canStartScan || capability != .ready
                                            || (target == .folder && folder == nil))
                            }
                        }
                        if target == .folder {
                            HStack(alignment: .top, spacing: 12) {
                                Text(folder?.path ?? String(localized: "尚未选择文件夹"))
                                    .font(DesignTokens.TypeSize.bodyFont)
                                    .foregroundStyle(DesignTokens.Colors.textSecondary)
                                    .textSelection(.enabled)
                                    .frame(maxWidth: .infinity, alignment: .leading)
                                Button("选择文件夹…") { choosingFolder = true }
                                    .buttonStyle(SoftButtonStyle())
                                    .disabled(model.isBusy)
                            }
                        }
                        if capability != .ready {
                            Text(capability.statusDetail)
                                .font(DesignTokens.TypeSize.metadataFont)
                                .foregroundStyle(DesignTokens.Colors.textSecondary)
                        }
                        if let folderError {
                            Text(folderError)
                                .font(DesignTokens.TypeSize.bodyFont)
                                .foregroundStyle(DesignTokens.Colors.statusAttention)
                        }
                    }
                }

                results
            }
        }
        .background(DesignTokens.Colors.canvas)
        .onAppear { availability = service.availability }
        .onDisappear { model.cancelScan() }
        .fileImporter(isPresented: $choosingFolder, allowedContentTypes: [.folder]) { result in
            switch result {
            case .success(let url):
                folder = url
                folderError = nil
            case .failure(let error): folderError = error.localizedDescription
            }
        }
        .confirmationDialog(
            String(localized: "直接删除（不可撤销）"),
            isPresented: Binding(
                get: { model.pendingDirectDeletion != nil },
                set: { if !$0 { model.dismissDirectDeletion() } }),
            titleVisibility: .visible
        ) {
            Button("永久删除", role: .destructive) {
                _ = model.confirmDirectDeletion(using: service)
            }
            Button("取消", role: .cancel) { model.dismissDirectDeletion() }
        } message: {
            if let pending = model.pendingDirectDeletion {
                Text(String(localized:
                    "将永久删除 \(pending.count) 项，分配大小 \(Self.size(pending.allocatedBytes))。此操作不可撤销。"))
            }
        }
    }

    @ViewBuilder private var results: some View {
        switch model.phase {
        case .idle:
            EmptyStateView(
                symbol: "square.stack.3d.up", title: String(localized: "尚无扫描结果"),
                message: String(localized: "选择范围并开始扫描后，这里会显示真实目录大小；不会在后台自动扫描。"))
        case .scanning:
            DesignCard(hoverable: false) {
                HStack(spacing: 12) {
                    ProgressView().controlSize(.small)
                    VStack(alignment: .leading, spacing: 4) {
                        Text("正在扫描")
                            .font(DesignTokens.TypeSize.cardTitleFont)
                        if let progress = model.scanProgress {
                            Text(String(localized:
                                "已扫描 \(progress.items) 项 · \(Self.size(progress.usage.allocated))"))
                                .font(DesignTokens.TypeSize.bodyFont.monospacedDigit())
                                .foregroundStyle(DesignTokens.Colors.textSecondary)
                        }
                    }
                    Spacer()
                }
            }
        case .cancelled:
            EmptyStateView(
                symbol: "stop.circle", title: String(localized: "扫描已取消"),
                message: String(localized: "未完成的扫描不会作为结果显示。你可以重新选择范围并扫描。"))
        case .failed(let message):
            EmptyStateView(
                symbol: "exclamationmark.triangle", title: String(localized: "扫描失败"),
                message: message)
        case .finished(let result):
            SweepResultsView(result: result, model: model, service: service)
        }
    }

    private func startScan() {
        folderError = nil
        availability = service.availability
        guard service.availability == .ready else { return }
        switch target {
        case .startupVolume: model.start(.startupVolume, service: service)
        case .folder:
            if let folder { model.start(.folder(folder), service: service) }
        }
    }

    fileprivate static func size(_ bytes: Int64) -> String {
        ByteCountFormatter.string(fromByteCount: bytes, countStyle: .file)
    }
}

private struct SweepResultsView: View {
    let result: SweepScanResult
    @ObservedObject var model: SweepViewModel
    let service: any SweepService

    var body: some View {
        DesignCard(hoverable: false) {
            CardHeaderRow(String(localized: "扫描结果"), symbol: "list.bullet.indent") {
                Text("分配大小")
                    .font(DesignTokens.TypeSize.metadataFont)
                    .foregroundStyle(DesignTokens.Colors.textSecondary)
            }
        } content: {
            VStack(alignment: .leading, spacing: 8) {
                SweepResultRow(node: result.root, model: model)
                OutlineGroup(result.root.children, children: \.outlineChildren) { node in
                    SweepResultRow(node: node, model: model)
                }
                coverage
                Text("未知大小显示 —；不完整计量为下界。")
                    .font(DesignTokens.TypeSize.metadataFont)
                    .foregroundStyle(DesignTokens.Colors.textSecondary)
                Divider().overlay(DesignTokens.Colors.hairline)
                HStack(spacing: 12) {
                    Text(String(localized: "已选择 \(model.selectedPaths.count) 项"))
                        .font(DesignTokens.TypeSize.bodyFont.monospacedDigit())
                        .foregroundStyle(DesignTokens.Colors.textSecondary)
                    Spacer(minLength: 0)
                    Button("移至废纸篓") {
                        Task { await model.moveSelectionToTrash(using: service) }
                    }
                    .buttonStyle(PrimaryButtonStyle())
                    .disabled(!model.canCleanSelection)
                    Button("直接删除…") {
                        Task { await model.requestDirectDeletion(using: service) }
                    }
                    .buttonStyle(SoftButtonStyle())
                    .disabled(!model.canCleanSelection)
                }
                if model.isOperating, let progress = model.batchProgress {
                    HStack(spacing: 8) {
                        ProgressView().controlSize(.small)
                        Text(String(localized: "正在处理 \(progress.completed) / \(progress.total) 项"))
                            .font(DesignTokens.TypeSize.metadataFont.monospacedDigit())
                            .foregroundStyle(DesignTokens.Colors.textSecondary)
                        Spacer()
                        if model.canCancelBatch {
                            Button("取消当前操作") { model.cancelBatch() }
                                .buttonStyle(SoftButtonStyle())
                        }
                    }
                } else if model.isOperating {
                    HStack(spacing: 8) {
                        ProgressView().controlSize(.small)
                        Text("正在处理")
                            .font(DesignTokens.TypeSize.metadataFont)
                            .foregroundStyle(DesignTokens.Colors.textSecondary)
                        Spacer()
                        if model.canCancelBatch {
                            Button("取消当前操作") { model.cancelBatch() }
                                .buttonStyle(SoftButtonStyle())
                        }
                    }
                }
                if let actionError = model.actionError {
                    Text(actionError)
                        .font(DesignTokens.TypeSize.bodyFont)
                        .foregroundStyle(DesignTokens.Colors.statusAttention)
                }
                if let batchResult = model.batchResult {
                    ForEach(Array(batchResult.items.enumerated()), id: \.offset) { _, item in
                        HStack {
                            Text(item.url.lastPathComponent)
                                .frame(maxWidth: .infinity, alignment: .leading)
                            Text(Self.outcomeTitle(item.outcome))
                                .foregroundStyle(DesignTokens.Colors.textSecondary)
                        }
                        .font(DesignTokens.TypeSize.metadataFont)
                    }
                }
                if model.undoReceipt != nil {
                    HStack {
                        Spacer()
                        Button("撤销") {
                            Task { await model.undo(using: service) }
                        }
                        .buttonStyle(SoftButtonStyle())
                        .disabled(model.isBusy)
                    }
                }
            }
        }
    }

    @ViewBuilder private var coverage: some View {
        let coverage = result.coverage
        if coverage.permissionDenied == 0, coverage.otherUnreadable == 0, coverage.skippedMounts == 0 {
            Text("扫描覆盖完整")
                .font(DesignTokens.TypeSize.metadataFont)
                .foregroundStyle(DesignTokens.Colors.textSecondary)
        } else {
            Text(String(localized:
                "扫描覆盖不完整：权限拒绝 \(coverage.permissionDenied) 项、其他不可读 \(coverage.otherUnreadable) 项、跳过挂载点 \(coverage.skippedMounts) 个。"))
                .font(DesignTokens.TypeSize.metadataFont)
                .foregroundStyle(DesignTokens.Colors.statusAttention)
            if !coverage.unreadableExamples.isEmpty {
                DisclosureGroup("无法读取的位置") {
                    ForEach(Array(coverage.unreadableExamples.enumerated()), id: \.offset) { _, url in
                        Text(url.path)
                            .font(DesignTokens.TypeSize.metadataFont)
                            .foregroundStyle(DesignTokens.Colors.textSecondary)
                            .textSelection(.enabled)
                            .frame(maxWidth: .infinity, alignment: .leading)
                    }
                }
            }
        }
    }

    private static func outcomeTitle(_ outcome: SweepItemOutcome) -> String {
        switch outcome {
        case .trashed: String(localized: "已移至废纸篓")
        case .deleted: String(localized: "已直接删除")
        case .restored: String(localized: "已恢复")
        case .failed(let failure): failure.userMessage
        case .notStarted: String(localized: "未执行")
        }
    }
}

private struct SweepResultRow: View {
    let node: SweepNode
    @ObservedObject var model: SweepViewModel

    private var displayName: String {
        guard node.name.isEmpty else { return node.name }
        if case .aggregate = node.kind { return String(localized: "其余项目") }
        return String(localized: "未命名项目")
    }

    private var size: String {
        guard let usage = node.usage else { return "—" }
        let allocated = SweepView.size(usage.allocated)
        return node.isComplete ? allocated : String(localized: "至少 \(allocated)")
    }

    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: 12) {
            if let url = node.url, node.canClean {
                Toggle(
                    "",
                    isOn: Binding(
                        get: { model.selectedPaths.contains(url) },
                        set: { model.setSelected($0, node: node) }))
                    .labelsHidden()
                    .toggleStyle(.checkbox)
                    .accessibilityLabel(Text(String(localized: "选择 \(displayName)")))
                    .disabled(model.isBusy)
            } else if node.url == nil {
                Image(systemName: "folder.fill")
                    .foregroundStyle(DesignTokens.Colors.textTertiary)
                    .accessibilityLabel(Text("汇总项目"))
            } else {
                Image(systemName: "lock.fill")
                    .foregroundStyle(DesignTokens.Colors.textSecondary)
                    .accessibilityLabel(Text("不可清理"))
            }
            Text(displayName)
                .font(DesignTokens.TypeSize.bodyFont)
                .foregroundStyle(DesignTokens.Colors.textPrimary)
                .fixedSize(horizontal: false, vertical: true)
                .help(node.url?.path ?? String(localized: "聚合项目没有可选路径"))
                .frame(maxWidth: .infinity, alignment: .leading)
            if case .protectedReadOnly = node.safety {
                Label("受保护", systemImage: "lock")
                    .font(DesignTokens.TypeSize.metadataFont)
                    .foregroundStyle(DesignTokens.Colors.textSecondary)
            }
            Text(size)
                .font(DesignTokens.TypeSize.bodyFont.monospacedDigit())
                .foregroundStyle(node.usage == nil ? DesignTokens.Colors.textTertiary : DesignTokens.Colors.textPrimary)
                .fixedSize()
        }
        .padding(.vertical, 4)
    }
}

private extension SweepNode {
    var outlineChildren: [SweepNode]? { children.isEmpty ? nil : children }
}
