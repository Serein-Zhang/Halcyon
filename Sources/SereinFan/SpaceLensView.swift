import HalcyonCore
import HalcyonUI
import SwiftUI
import UniformTypeIdentifiers

@MainActor
final class SpaceLensViewModel: ObservableObject {
    enum Phase: Equatable {
        case idle
        case scanning(bytes: Int64?, items: Int?)
        case finished(root: SpaceLensNode, unreadable: [URL])
        case cancelled
        case failed(String)
    }

    @Published private(set) var phase: Phase
    private var task: Task<Void, Never>?
    private var requestID: UUID?

    init(phase: Phase = .idle) { self.phase = phase }

    var isScanning: Bool {
        if case .scanning = phase { return true }
        return false
    }

    @discardableResult
    func start(_ scope: SpaceLensScope, service: any SpaceLensService) -> Task<Void, Never> {
        cancel()
        let id = UUID()
        requestID = id
        phase = .scanning(bytes: nil, items: nil)
        let work = Task { [weak self] in
            guard let self else { return }
            defer {
                if requestID == id {
                    task = nil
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
                    case .progress(let bytes, let items):
                        phase = .scanning(bytes: bytes, items: items)
                    case .finished(let root, let unreadable):
                        phase = .finished(root: root.sortedBySize(), unreadable: unreadable)
                        return
                    }
                }
                try Task.checkCancellation()
                if requestID == id {
                    phase = .failed(ModuleServiceError.scanEndedWithoutResult.localizedDescription)
                }
            } catch {
                guard requestID == id else { return }
                phase = Task.isCancelled || error is CancellationError
                    ? .cancelled : .failed(error.localizedDescription)
            }
        }
        task = work
        return work
    }

    func cancel() {
        requestID = nil
        task?.cancel()
        task = nil
        if isScanning { phase = .cancelled }
    }

    deinit { task?.cancel() }
}

struct SpaceLensView: View {
    @Environment(\.spaceLensService) private var service
    @StateObject private var model: SpaceLensViewModel
    @State private var availability: ModuleBackendAvailability?
    @State private var target: ScanTarget = .startupVolume
    @State private var folder: URL?
    @State private var choosingFolder = false
    @State private var folderError: String?

    private enum ScanTarget: String, CaseIterable { case startupVolume, folder }

    init(model: SpaceLensViewModel = SpaceLensViewModel()) {
        _model = StateObject(wrappedValue: model)
    }

    private var capability: ModuleBackendAvailability { availability ?? service.availability }

    var body: some View {
        ScrollView {
            PageScaffold(
                title: String(localized: "空间透镜"),
                subtitle: String(localized: "从真实的文件大小出发，看清空间用在何处。")
            ) {
                DesignCard(hoverable: false) {
                    CardHeaderRow(String(localized: "扫描能力"), symbol: "internaldrive") {
                        StatusCapsule(title: capability.statusTitle, color: capability.statusColor)
                    }
                } content: {
                    VStack(alignment: .leading, spacing: 12) {
                        Text(capability.statusDetail)
                        Text("用户目录无需额外授权即可扫描；授予完全磁盘访问权限后可覆盖更多目录。系统保护目录始终只读。")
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
                                Text("启动宗卷").tag(ScanTarget.startupVolume)
                                Text("指定文件夹").tag(ScanTarget.folder)
                            }
                            .frame(maxWidth: 240)
                            .disabled(model.isScanning)
                            Spacer(minLength: 0)
                            if model.isScanning {
                                Button("取消扫描") { model.cancel() }
                                    .buttonStyle(SoftButtonStyle())
                            } else {
                                Button("开始扫描") { startScan() }
                                    .buttonStyle(PrimaryButtonStyle())
                                    .disabled(capability != .ready || (target == .folder && folder == nil))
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
                                    .disabled(model.isScanning)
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
        .onDisappear { model.cancel() }
        .fileImporter(isPresented: $choosingFolder, allowedContentTypes: [.folder]) { result in
            switch result {
            case .success(let url):
                folder = url
                folderError = nil
            case .failure(let error): folderError = error.localizedDescription
            }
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

    @ViewBuilder private var results: some View {
        switch model.phase {
        case .idle:
            EmptyStateView(
                symbol: "square.stack.3d.up", title: String(localized: "尚无扫描结果"),
                message: String(localized: "选择范围并开始扫描后，这里会显示真实目录大小；不会在后台自动扫描。"))
        case .scanning(let bytes, let items):
            DesignCard(hoverable: false) {
                HStack(spacing: 12) {
                    ProgressView().controlSize(.small)
                    VStack(alignment: .leading, spacing: 4) {
                        Text("正在扫描")
                            .font(DesignTokens.TypeSize.cardTitleFont)
                        if let bytes, let items {
                            Text(String(localized: "已扫描 \(items) 项 · \(ByteCountFormatter.string(fromByteCount: bytes, countStyle: .file))"))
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
            EmptyStateView(symbol: "exclamationmark.triangle", title: String(localized: "扫描失败"), message: message)
        case .finished(let root, let unreadable):
            SpaceLensResults(root: root, unreadable: unreadable)
        }
    }
}

private struct SpaceLensResults: View {
    let root: SpaceLensNode
    let unreadable: [URL]

    var body: some View {
        DesignCard(hoverable: false) {
            CardHeaderRow(String(localized: "扫描结果"), symbol: "list.bullet.indent") {
                Text("按大小排序")
                    .font(DesignTokens.TypeSize.metadataFont)
                    .foregroundStyle(DesignTokens.Colors.textSecondary)
            }
        } content: {
            VStack(alignment: .leading, spacing: 8) {
                SpaceLensResultRow(node: root, unreadable: unreadable.contains(root.id))
                OutlineGroup(root.children, children: \.outlineChildren) { node in
                    SpaceLensResultRow(node: node, unreadable: unreadable.contains(node.id))
                }
                if !unreadable.isEmpty {
                    Divider().overlay(DesignTokens.Colors.hairline)
                    Text(String(localized: "\(unreadable.count) 个位置无法读取，结果可能不完整。"))
                        .font(DesignTokens.TypeSize.bodyFont)
                        .foregroundStyle(DesignTokens.Colors.statusAttention)
                    DisclosureGroup("无法读取的位置") {
                        ForEach(Array(unreadable.enumerated()), id: \.offset) { _, url in
                            Text(url.path)
                                .font(DesignTokens.TypeSize.metadataFont)
                                .foregroundStyle(DesignTokens.Colors.textSecondary)
                                .textSelection(.enabled)
                                .frame(maxWidth: .infinity, alignment: .leading)
                        }
                    }
                }
                Text("大小未知时显示 —；受保护目录仅供浏览。本页不会删除或更改文件。")
                    .font(DesignTokens.TypeSize.metadataFont)
                    .foregroundStyle(DesignTokens.Colors.textSecondary)
            }
        }
    }
}

private extension SpaceLensNode {
    var outlineChildren: [SpaceLensNode]? { children.isEmpty ? nil : children }
}

private struct SpaceLensResultRow: View {
    let node: SpaceLensNode
    let unreadable: Bool

    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: 12) {
            Text(node.name)
                .font(DesignTokens.TypeSize.bodyFont)
                .foregroundStyle(DesignTokens.Colors.textPrimary)
                .fixedSize(horizontal: false, vertical: true)
                .help(node.id.path)
                .frame(maxWidth: .infinity, alignment: .leading)
            if node.isProtected {
                Label("受保护", systemImage: "lock")
                    .font(DesignTokens.TypeSize.metadataFont)
                    .foregroundStyle(DesignTokens.Colors.textSecondary)
            }
            if unreadable {
                Text("不可读")
                    .font(DesignTokens.TypeSize.metadataFont)
                    .foregroundStyle(DesignTokens.Colors.statusAttention)
            }
            Text(node.size.map { ByteCountFormatter.string(fromByteCount: $0, countStyle: .file) } ?? "—")
                .font(DesignTokens.TypeSize.bodyFont.monospacedDigit())
                .foregroundStyle(node.size == nil ? DesignTokens.Colors.textTertiary : DesignTokens.Colors.textPrimary)
                .fixedSize()
        }
        .padding(.vertical, 4)
        .accessibilityElement(children: .combine)
    }
}
