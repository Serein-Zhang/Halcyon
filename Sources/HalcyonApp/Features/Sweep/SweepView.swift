import Foundation
import HalcyonCore
import HalcyonUI
import SwiftUI
import UniformTypeIdentifiers

struct SweepView: View {
    @Environment(\.sweepService) private var service
    @Environment(\.scenePhase) private var scenePhase
    @ObservedObject private var model: SweepViewModel
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var availability: ModuleBackendAvailability?
    @State private var target: SweepScanTarget = .startupVolume
    @State private var folder: URL?
    @State private var choosingFolder = false
    @State private var folderError: String?
    @State private var confirmingIndexClear = false
    @State private var isClearingIndex = false
    @State private var indexMessage: IndexMessage?

    private struct IndexMessage: Identifiable {
        let id = UUID()
        let title: String
        let detail: String?
    }

    init(model: SweepViewModel = SweepViewModel()) {
        _model = ObservedObject(wrappedValue: model)
    }

    private var capability: ModuleBackendAvailability { availability ?? service.availability }

    private var canBeginScan: Bool {
        capability == .ready && model.canStartScan && (target != .folder || folder != nil)
    }

    private var isRescan: Bool {
        switch (target, model.scanScope) {
        case (.startupVolume, .some(.startupVolume)):
            return true
        case (.folder, .some(.folder(let scannedFolder))):
            guard let folder else { return false }
            return folder.standardizedFileURL.path == scannedFolder.standardizedFileURL.path
        default:
            return false
        }
    }

    var body: some View {
        ScrollView {
            PageScaffold(
                title: String(localized: "拂尘"),
                subtitle: String(localized: "看清空间用在哪里、由谁堆起，再安全地清理。"),
                actions: {
                    if activeWorkspace.usesScanResult {
                        pageActions
                    } else if activeWorkspace == .boost {
                        SweepBoostPageActions(boost: model.features.boost)
                    }
                }
            ) {
                VStack(alignment: .leading, spacing: DesignTokens.Spacing.cardGap) {
                    SweepWorkspaceSwitcher(workspace: $model.workspace)
                    if activeWorkspace.usesScanResult {
                        folderErrorBanner
                    }
                    pageContent
                }
                .animation(
                    DesignTokens.Motion.animation(for: .standard, reduceMotion: reduceMotion),
                    value: model.workspace)
            }
        }
        .background(DesignTokens.Colors.canvas)
        .safeAreaInset(edge: .bottom) {
            bottomBar
        }
        .onAppear {
            availability = service.availability
            switch model.scanScope {
            case .some(.startupVolume):
                target = .startupVolume
                folder = nil
            case .some(.folder(let url)):
                target = .folder
                folder = url
            case .none:
                break
            }
        }
        .onChange(of: scenePhase) { phase in
            if phase == .active { availability = service.availability }
        }
        .fileImporter(isPresented: $choosingFolder, allowedContentTypes: [.folder]) { result in
            switch result {
            case .success(let url):
                folder = url
                folderError = nil
            case .failure(let error):
                if error is CancellationError || (error as NSError).code == NSUserCancelledError {
                    return
                }
                folderError = error.localizedDescription
            }
        }
        .sheet(
            isPresented: Binding(
                get: { model.pendingDirectDeletion != nil },
                set: { if !$0 { model.dismissDirectDeletion() } })
        ) {
            if let prompt = model.pendingDirectDeletion {
                SweepDeletionSheet(
                    prompt: prompt,
                    onConfirm: { _ = model.confirmDirectDeletion(using: service) },
                    onCancel: { model.dismissDirectDeletion() })
            }
        }
        .confirmationDialog(
            String(localized: "清除本地索引？"),
            isPresented: $confirmingIndexClear
        ) {
            Button(String(localized: "清除索引"), role: .destructive, action: clearIndex)
            Button(String(localized: "取消"), role: .cancel) {}
        } message: {
            Text(
                String(
                    localized: "索引只记录各文件夹的大小与目录结构，不含任何文件内容，用来在下次扫描时先显示上次的结果。清除后不影响你的文件，下次扫描会从头计量。"))
        }
        .alert(item: $indexMessage) { message in
            Alert(
                title: Text(message.title),
                message: message.detail.map(Text.init),
                dismissButton: .default(Text(String(localized: "好"))))
        }
    }
    @ViewBuilder
    private var folderErrorBanner: some View {
        if let folderError {
            SweepNoticeBanner(message: folderError) { self.folderError = nil }
        }
    }

    private var pageActions: some View {
        HStack(spacing: DesignTokens.Spacing.x2) {
            SegmentedControl(
                String(localized: "扫描范围"),
                options: [
                    .init(String(localized: "启动卷"), value: .startupVolume),
                    .init(String(localized: "文件夹"), value: .folder),
                ],
                selection: $target
            )
            .frame(height: 30)
            .disabled(model.isBusy || model.isScanning)

            if target == .folder {
                Button {
                    choosingFolder = true
                    folderError = nil
                } label: {
                    HStack(spacing: DesignTokens.Spacing.x1) {
                        Image(systemName: "folder")
                            .accessibilityHidden(true)
                        Text(folder?.lastPathComponent ?? String(localized: "选择文件夹…"))
                            .lineLimit(1)
                            .truncationMode(.middle)
                    }
                    .frame(maxWidth: 180)
                    .frame(height: 24)
                }
                .buttonStyle(QuietButtonStyle())
                .disabled(model.isBusy || model.isScanning)
                .help(folder?.path ?? String(localized: "选择要扫描的文件夹"))
            }

            if model.isScanning {
                Button {
                    model.cancelScan()
                } label: {
                    Label(String(localized: "取消扫描"), systemImage: "xmark")
                        .frame(height: 22)
                }
                .controlSize(.small)
                .buttonStyle(SoftButtonStyle())
            } else {
                Button(action: startScan) {
                    Label(
                        scanButtonTitle,
                        systemImage: isRescan ? "arrow.clockwise" : "play.fill"
                    )
                    .frame(height: 22)
                }
                .controlSize(.small)
                .buttonStyle(PrimaryButtonStyle())
                .disabled(!canBeginScan)
            }

            if service.supportsScanIndex {
                Menu {
                    Button(String(localized: "清除本地索引…")) { confirmingIndexClear = true }
                        .disabled(model.isBusy || model.isScanning || isClearingIndex)
                } label: {
                    Image(systemName: "ellipsis")
                        .font(.system(size: 13, weight: .semibold))
                }
                .menuStyle(.borderlessButton)
                .menuIndicator(.hidden)
                .tint(DesignTokens.Colors.textSecondary)
                .frame(width: 30, height: 30)
                .background(
                    DesignTokens.Colors.hoverFill,
                    in: RoundedRectangle(
                        cornerRadius: DesignTokens.Corner.control, style: .continuous)
                )
                .overlay {
                    RoundedRectangle(cornerRadius: DesignTokens.Corner.control, style: .continuous)
                        .strokeBorder(DesignTokens.Colors.hairline, lineWidth: 1)
                        .allowsHitTesting(false)
                }
                .contentShape(Rectangle())
                .help(String(localized: "更多…"))
                .accessibilityLabel(String(localized: "更多…"))
            }
        }
        .fixedSize()
    }

    @ViewBuilder
    private var pageContent: some View {
        switch activeWorkspace {
        case .junk:
            SweepJunkWorkspace(junk: model.features.junk, service: service)
        case .browse:
            SweepOperationPanel(model: model, service: service)
            scanPhaseContent
            if let root = explorerRoot {
                SweepExplorer(model: model, root: root)
                    .transition(.opacity)
            }
        case .duplicates:
            if let result = model.scanResult {
                scanPhaseContent
                SweepDuplicatesWorkspace(model: model, result: result)
                    .transition(.opacity)
            } else {
                VStack(alignment: .center, spacing: DesignTokens.Spacing.x3) {
                    EmptyStateView(
                        symbol: "doc.on.doc",
                        title: String(localized: "副本比对"),
                        message: String(localized: "先在「磁盘图谱」里扫描一个位置，再比对其中的副本"))
                    Button(String(localized: "前往磁盘图谱")) {
                        model.workspace = .browse
                    }
                    .buttonStyle(PrimaryButtonStyle())
                    .fixedSize()
                }
                .frame(maxWidth: .infinity)
                .transition(.opacity)
            }
        case .boost:
            SweepBoostWorkspace(boost: model.features.boost).transition(.opacity)
        }
    }

    @ViewBuilder
    private var scanPhaseContent: some View {
        switch model.phase {
        case .idle:
            SweepIdleScopeCard(
                target: target, folder: folder,
                availability: capability)
        case .scanning:
            SweepScanProgressPanel(
                items: model.scanProgress?.items,
                allocated: model.scanProgress?.usage.allocated,
                logical: model.scanProgress?.usage.logical,
                startedAt: model.scanStartedAt,
                currentPath: model.scanProgress?.currentPath,
                stage: model.scanProgress?.stage ?? .shallow,
                focusedDirectory: model.scanFocusURL,
                cachedAt: model.scanRootCachedAt)
        case .cancelled:
            SweepCancelledCard(canRetry: canBeginScan, onRetry: startScan)
        case .failed(let message):
            SweepFailureCard(
                message: message,
                canRetry: canBeginScan,
                showsPermissionGuide: message == SweepFailure.permissionDenied.userMessage,
                onRetry: startScan)
        case .finished(let result):
            SweepOverviewCard(
                result: result,
                scope: model.scanScope,
                selection: model.selectionSummary,
                resultDate: model.resultDate,
                showsPermissionGuide: !result.root.children.isEmpty)
            if result.root.children.isEmpty {
                SweepEmptyResultCard(
                    coverage: result.coverage,
                    isRootComplete: result.root.isComplete,
                    canRetry: canBeginScan,
                    onRetry: startScan)
            }
        }
    }

    private var explorerRoot: SweepNode? {
        switch model.phase {
        case .scanning:
            model.scanRoot
        case .finished(let result):
            result.root.children.isEmpty ? nil : result.root
        case .idle, .cancelled, .failed:
            nil
        }
    }

    @ViewBuilder
    private var bottomBar: some View {
        switch activeWorkspace {
        case .junk:
            SweepJunkActionBar(junk: model.features.junk, service: service)
        case .browse:
            if model.isOperating || model.actionError != nil || model.scanResult != nil {
                SweepBasketBar(model: model, service: service)
            }
        case .duplicates:
            if model.isOperating || model.actionError != nil {
                SweepBasketBar(model: model, service: service)
            } else if model.scanResult != nil {
                SweepDuplicatesActionBar(model: model)
            }
        case .boost:
            SweepBoostActionBar(boost: model.features.boost)
        }
    }

    private var activeWorkspace: SweepWorkspace {
        model.workspace
    }

    private var scanButtonTitle: String {
        isRescan ? String(localized: "重新扫描") : String(localized: "开始扫描")
    }

    private func startScan() {
        availability = service.availability
        guard service.availability == .ready, model.canStartScan else { return }
        switch target {
        case .startupVolume:
            folderError = nil
            model.start(.startupVolume, service: service)
        case .folder:
            guard let folder else { return }
            folderError = nil
            model.start(.folder(folder), service: service)
        }
    }

    private func clearIndex() {
        isClearingIndex = true
        Task {
            defer { isClearingIndex = false }
            do {
                try await service.clearScanIndex()
                indexMessage = IndexMessage(
                    title: String(localized: "已清除本地索引"),
                    detail: String(localized: "下次扫描会从头计量。"))
            } catch {
                indexMessage = IndexMessage(
                    title: String(localized: "未能清除本地索引"),
                    detail: (error as? SweepFailure)?.userMessage ?? error.localizedDescription)
            }
        }
    }
}

/// 页面级注意条：标题区下方，写一句结果与原因，可关闭。
struct SweepNoticeBanner: View {
    let message: String
    let onDismiss: () -> Void

    var body: some View {
        DesignCard(hoverable: false) {
            HStack(alignment: .top, spacing: DesignTokens.Spacing.x3) {
                Image(systemName: "exclamationmark.triangle.fill")
                    .foregroundStyle(DesignTokens.Colors.statusAttention)
                    .frame(width: 18)
                    .accessibilityHidden(true)
                Text(message)
                    .font(DesignTokens.TypeSize.bodyFont)
                    .foregroundStyle(DesignTokens.Colors.textPrimary)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .fixedSize(horizontal: false, vertical: true)
                Button(action: onDismiss) {
                    Image(systemName: "xmark")
                        .font(.system(size: 12, weight: .semibold))
                        .foregroundStyle(DesignTokens.Colors.textSecondary)
                        .frame(width: 22, height: 22)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel(String(localized: "关闭提示"))
            }
        }
    }
}
