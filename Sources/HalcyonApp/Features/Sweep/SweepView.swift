import HalcyonCore
import HalcyonUI
import SwiftUI
import UniformTypeIdentifiers

struct SweepView: View {
    @Environment(\.sweepService) private var service
    @StateObject private var model: SweepViewModel
    @State private var availability: ModuleBackendAvailability?
    @State private var target: SweepScanTarget = .startupVolume
    @State private var folder: URL?
    @State private var choosingFolder = false
    @State private var folderError: String?

    init(model: SweepViewModel = SweepViewModel()) {
        _model = StateObject(wrappedValue: model)
    }

    private var capability: ModuleBackendAvailability { availability ?? service.availability }

    private var canBeginScan: Bool {
        capability == .ready && model.canStartScan && (target != .folder || folder != nil)
    }

    var body: some View {
        ScrollView {
            PageScaffold(
                title: String(localized: "拂尘"),
                subtitle: String(localized: "看清空间用在哪里、由谁堆起，再安全地清理。"),
                actions: { pageActions }
            ) {
                VStack(alignment: .leading, spacing: DesignTokens.Spacing.cardGap) {
                    pageContent
                }
            }
        }
        .background(DesignTokens.Colors.canvas)
        .safeAreaInset(edge: .bottom) {
            if model.scanResult != nil {
                SweepBasketBar(model: model, service: service)
            }
        }
        .onAppear { availability = service.availability }
        .onDisappear { model.cancelScan() }
        .fileImporter(isPresented: $choosingFolder, allowedContentTypes: [.folder]) { result in
            switch result {
            case .success(let url):
                folder = url
                folderError = nil
            case .failure(let error):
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
    }

    private var pageActions: some View {
        HStack(spacing: DesignTokens.Spacing.x2) {
            SegmentedControl(
                String(localized: "扫描范围"),
                options: [
                    .init(String(localized: "启动卷"), value: .startupVolume),
                    .init(String(localized: "文件夹"), value: .folder)
                ],
                selection: $target)
                .frame(height: 30)
                .disabled(model.isBusy)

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
                .disabled(model.isBusy)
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
                        systemImage: model.scanScope == nil ? "play.fill" : "arrow.clockwise")
                        .frame(height: 22)
                }
                .controlSize(.small)
                .buttonStyle(PrimaryButtonStyle())
                .disabled(!canBeginScan)
            }
        }
        .fixedSize()
    }

    @ViewBuilder
    private var pageContent: some View {
        switch model.phase {
        case .idle:
            SweepIdleScopeCard(
                target: target, folder: folder,
                availability: capability, folderError: folderError)
        case .scanning:
            SweepScanningCard(progress: model.scanProgress)
        case .cancelled:
            SweepCancelledCard(canRetry: canBeginScan, onRetry: startScan)
        case .failed(let message):
            SweepFailureCard(message: message, canRetry: canBeginScan, onRetry: startScan)
        case .finished(let result):
            SweepOperationPanel(model: model, service: service)
            if result.root.children.isEmpty {
                SweepEmptyResultCard(coverage: result.coverage)
            } else {
                SweepOverviewCard(result: result, scope: model.scanScope)
                SweepExplorer(model: model, root: result.root)
            }
        }
    }

    private var scanButtonTitle: String {
        model.scanScope == nil
            ? String(localized: "开始扫描")
            : String(localized: "重新扫描")
    }

    private func startScan() {
        folderError = nil
        availability = service.availability
        guard service.availability == .ready, model.canStartScan else { return }
        switch target {
        case .startupVolume:
            model.start(.startupVolume, service: service)
        case .folder:
            guard let folder else { return }
            model.start(.folder(folder), service: service)
        }
    }
}
