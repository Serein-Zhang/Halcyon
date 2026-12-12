import AppKit
import Darwin
import HalcyonCore
import HalcyonPlatform
import HalcyonUI
import SwiftUI

struct SweepExplorer: View {
    @ObservedObject var model: SweepViewModel
    @ObservedObject private var selection: SweepViewModel.ExplorerSelection
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.colorSchemeContrast) private var contrast
    @State private var pointer: SweepMapPointer?
    let root: SweepNode
    private var displayedRoot: SweepNode { model.scanResult?.root ?? root }

    init(model: SweepViewModel, root: SweepNode) {
        self.model = model
        self.root = root
        _selection = ObservedObject(wrappedValue: model.explorerSelection)
    }

    var body: some View {
        let scanning = model.isScanning
        DesignCard(hoverable: false) {
            SweepExplorerHeader(
                mode: $selection.mode, isScanning: scanning,
                root: displayedRoot, model: model, pointer: $pointer)
        } content: {
            VStack(alignment: .leading, spacing: DesignTokens.Spacing.x3) {
                if scanning {
                    Text(String(localized: "带「≥」的大小是目前已计量的下限，会随扫描增长。进入文件夹会优先扫描它；扫描完成后才能选择和清理。"))
                        .font(DesignTokens.TypeSize.metadataFont)
                        .foregroundStyle(contrast == .increased
                            ? DesignTokens.Colors.textSecondary : DesignTokens.Colors.textTertiary)
                        .fixedSize(horizontal: false, vertical: true)
                }
                Group {
                    switch selection.mode {
                    case .space:
                        SweepSpaceExplorer(root: displayedRoot, model: model, pointer: $pointer)
                    case .owner:
                        SweepGroupingExplorer(root: displayedRoot, model: model, byOwner: true)
                    case .category:
                        SweepGroupingExplorer(root: displayedRoot, model: model, byOwner: false)
                    }
                }
                .id(selection.mode)
                .transition(.opacity)
            }
            .animation(DesignTokens.Motion.animation(for: .standard, reduceMotion: reduceMotion), value: selection.mode)
        }
        .onChange(of: selection.mode) { _ in pointer = nil }
    }
}


private struct SweepExplorerModeControl: View {
    @Binding var mode: SweepViewModel.ExplorerMode

    var body: some View {
        SegmentedControl(
            String(localized: "浏览方式"),
            options: [
                .init(String(localized: "空间分布"), value: .space),
                .init(String(localized: "按应用"), value: .owner),
                .init(String(localized: "按类别"), value: .category)
            ],
            selection: $mode)
            .fixedSize()
    }
}


private struct SweepExplorerHeader: View {
    @Binding var mode: SweepViewModel.ExplorerMode
    let isScanning: Bool
    let root: SweepNode
    @ObservedObject var model: SweepViewModel
    @Binding var pointer: SweepMapPointer?

    var body: some View {
        ViewThatFits(in: .horizontal) {
            HStack(alignment: .center, spacing: DesignTokens.Spacing.x3) {
                leadingContent
                    .frame(minWidth: 180, maxWidth: .infinity, alignment: .leading)
                trailingContent
            }

            VStack(alignment: .leading, spacing: DesignTokens.Spacing.x2) {
                trailingContent
                    .frame(maxWidth: .infinity, alignment: .leading)
                leadingContent
                    .frame(maxWidth: .infinity, alignment: .leading)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    @ViewBuilder
    private var leadingContent: some View {
        switch mode {
        case .space:
            SweepBreadcrumbs(root: root, model: model, pointer: $pointer)
        case .owner:
            Text(String(localized: "按应用归属"))
                .font(.system(size: 13, weight: .semibold))
                .foregroundStyle(DesignTokens.Colors.textPrimary)
                .accessibilityAddTraits(.isHeader)
        case .category:
            Text(String(localized: "按类别"))
                .font(.system(size: 13, weight: .semibold))
                .foregroundStyle(DesignTokens.Colors.textPrimary)
                .accessibilityAddTraits(.isHeader)
        }
    }

    @ViewBuilder
    private var trailingContent: some View {
        if isScanning {
            StatusCapsule(
                title: model.scanRootCachedAt == nil
                    ? String(localized: "扫描中 · 只读") : String(localized: "上次结果 · 只读"),
                color: DesignTokens.Colors.textSecondary)
        } else {
            SweepExplorerModeControl(mode: $mode)
        }
    }
}


private struct SweepBreadcrumbs: View {
    let root: SweepNode
    @ObservedObject var model: SweepViewModel
    @Binding var pointer: SweepMapPointer?
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var hoveredDepth: Int?

    var body: some View {
        ScrollViewReader { proxy in
            HStack(spacing: DesignTokens.Spacing.x2) {
                if model.canGoBack {
                    Button(action: navigateBack) {
                        Image(systemName: "chevron.left")
                            .font(.system(size: 11, weight: .semibold))
                            .foregroundStyle(DesignTokens.Colors.textSecondary)
                            .frame(width: 24, height: 24)
                            .background(
                                DesignTokens.Colors.hoverFill,
                                in: RoundedRectangle(
                                    cornerRadius: DesignTokens.Corner.control, style: .continuous))
                    }
                    .buttonStyle(.plain)
                    .disabled(!model.canNavigate)
                    .help(String(localized: "返回上一级（esc）"))
                    .accessibilityLabel(String(localized: "返回上一级"))
                    .transition(reduceMotion ? .opacity : .opacity.combined(with: .move(edge: .leading)))
                }

                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: DesignTokens.Spacing.x1) {
                        breadcrumbButton(
                            root.displayName, depth: -1, isCurrent: model.path.isEmpty,
                            symbol: root.kind == .folder ? "folder" : "internaldrive")
                        ForEach(Array(model.path.enumerated()), id: \.offset) { entry in
                            HStack(spacing: DesignTokens.Spacing.x1) {
                                Image(systemName: "chevron.right")
                                    .font(.system(size: 9, weight: .medium))
                                    .foregroundStyle(DesignTokens.Colors.textTertiary)
                                    .accessibilityHidden(true)
                                breadcrumbButton(
                                    entry.element.displayName, depth: entry.offset,
                                    isCurrent: entry.offset == model.path.count - 1)
                            }
                            .transition(reduceMotion ? .opacity : .opacity.combined(with: .offset(x: -6)))
                        }
                        Color.clear.frame(width: 1, height: 1).id("breadcrumbEnd")
                    }
                }
                .onAppear { proxy.scrollTo("breadcrumbEnd", anchor: .trailing) }
                .onChange(of: model.path.map(\.id)) { _ in
                    proxy.scrollTo("breadcrumbEnd", anchor: .trailing)
                }
                .frame(maxWidth: .infinity, alignment: .leading)
            }
            .animation(
                DesignTokens.Motion.animation(for: .standard, reduceMotion: reduceMotion),
                value: model.path.map(\.id))
        }
    }

    @ViewBuilder
    private func breadcrumbButton(
        _ title: String, depth: Int, isCurrent: Bool, symbol: String? = nil
    ) -> some View {
        if isCurrent {
            breadcrumbLabel(
                title, symbol: symbol, color: DesignTokens.Colors.textPrimary, weight: .semibold)
                .accessibilityAddTraits(.isHeader)
        } else {
            Button {
                navigate(toDepth: depth)
            } label: {
                breadcrumbLabel(
                    title, symbol: symbol,
                    color: hoveredDepth == depth
                        ? DesignTokens.Colors.textPrimary : DesignTokens.Colors.textSecondary,
                    weight: .regular)
                    .padding(.horizontal, DesignTokens.Spacing.x1)
                    .padding(.vertical, DesignTokens.Spacing.x1)
                    .background(
                        hoveredDepth == depth ? DesignTokens.Colors.hoverFill : Color.clear,
                        in: RoundedRectangle(
                            cornerRadius: DesignTokens.Corner.control, style: .continuous))
                    .contentShape(RoundedRectangle(
                        cornerRadius: DesignTokens.Corner.control, style: .continuous))
            }
            .buttonStyle(.plain)
            .onHover { hoveredDepth = $0 ? depth : nil }
            .disabled(!model.canNavigate)
            .accessibilityLabel(title)
        }
    }

    private func breadcrumbLabel(
        _ title: String, symbol: String?, color: Color, weight: Font.Weight
    ) -> some View {
        HStack(spacing: DesignTokens.Spacing.x1) {
            if let symbol {
                Image(systemName: symbol)
                    .font(.system(size: 12, weight: .medium))
                    .accessibilityHidden(true)
            }
            Text(title)
        }
        .font(.system(size: 12, weight: weight))
        .foregroundStyle(color)
        .fixedSize(horizontal: true, vertical: false)
    }

    private func navigateBack() {
        navigate { model.goBack() }
    }

    private func navigate(toDepth depth: Int) {
        navigate { model.go(toDepth: depth) }
    }

    private func navigate(_ action: () -> SweepNode.ID?) {
        let fromKeyboard = NSApp.currentEvent?.type == .keyDown
        withAnimation(DesignTokens.Motion.animation(for: .standard, reduceMotion: reduceMotion)) {
            pointer = action().map {
                SweepMapPointer(node: $0, source: fromKeyboard ? .keyboard : .pointer)
            }
        }
    }
}


private enum SweepExpansionFailurePresentation: Equatable {
    case permissionDenied
    case missingLocation
    case changedSinceScan
    case notInCurrentScan
    case unsupported
    case unknown

    static func from(
        failure: SweepFailure?, kind: SweepViewModel.ExpansionErrorKind?
    ) -> Self {
        if kind == .unsupported { return .unsupported }
        if kind == .unknown { return .unknown }
        guard let failure else { return .unknown }

        switch failure {
        case .permissionDenied:
            return .permissionDenied
        case .changedSinceScan:
            return .changedSinceScan
        case .notScanned:
            return .notInCurrentScan
        case .fileSystem(let code) where code == EACCES || code == EPERM:
            return .permissionDenied
        case .fileSystem(let code) where code == ENOENT || code == ENOTDIR:
            return .missingLocation
        default:
            return .unknown
        }
    }

    var reason: String {
        switch self {
        case .permissionDenied:
            String(localized: "当前没有权限读取这个文件夹。")
        case .missingLocation:
            String(localized: "此位置已不存在或已不再是文件夹。")
        case .changedSinceScan:
            String(localized: "此位置自扫描后已发生变化。")
        case .notInCurrentScan:
            String(localized: "此位置不在当前扫描结果中。")
        case .unsupported:
            String(localized: "当前扫描服务不支持展开此文件夹。")
        case .unknown:
            String(localized: "未能读取这个文件夹。")
        }
    }

    var nextStep: String {
        switch self {
        case .permissionDenied:
            String(localized: "在完全磁盘访问设置中允许清晏后重新扫描。")
        case .missingLocation, .changedSinceScan, .notInCurrentScan:
            String(localized: "请重新扫描此位置后再试。")
        case .unsupported:
            String(localized: "请返回上层，或改用支持展开的扫描服务。")
        case .unknown:
            String(localized: "可以重试展开，或返回上层。")
        }
    }
}


private final class SweepMapSnapshotBuild {
    let key: SweepMapSnapshot.Key
    let task: Task<SweepMapSnapshot?, Never>

    init(key: SweepMapSnapshot.Key, root: SweepNode, level: SweepNode, path: [SweepNode]) {
        self.key = key
        let size = key.size
        let source = key.source
        task = Task.detached(priority: .userInitiated) {
            guard !Task.isCancelled else { return nil }
            let snapshot = SweepMapSnapshot.make(
                root: root, level: level, size: size, path: path, source: source)
            return Task.isCancelled ? nil : snapshot
        }
    }

    func canReuse(for requestedKey: SweepMapSnapshot.Key) -> Bool {
        guard key.rootID == requestedKey.rootID,
              key.levelID == requestedKey.levelID,
              key.path == requestedKey.path,
              key.size == requestedKey.size
        else { return false }
        return switch (key.source, requestedKey.source) {
        case (.preview, .preview):
            true
        case (.result(let installedRevision), .result(let requestedRevision)):
            installedRevision == requestedRevision
        case (.standalone, .standalone):
            true
        default:
            false
        }
    }
}

private struct SweepSpaceExplorer: View {
    let root: SweepNode
    @ObservedObject var model: SweepViewModel
    @Binding var pointer: SweepMapPointer?
    /// A scan in progress streams a read-only tree: folders open, nothing can be selected.
    private var isPreview: Bool { model.isScanning }
    @Environment(\.sweepService) private var service
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    private static let minimumMapWidth: CGFloat = 360
    private static let maximumMapWidth: CGFloat = 720
    /// Leaves room for a useful title column alongside the fixed size and share columns.
    private static let minimumListWidth: CGFloat = 440
    @State private var width: CGFloat = 0
    @State private var mapSize: CGSize = .zero
    @State private var revealRestRequest = 0
    @State private var mapSnapshot: SweepMapSnapshot?
    @State private var snapshotCache = SweepMapSnapshotCache()
    @State private var snapshotCacheScanID: UUID?
    @State private var snapshotBuild: SweepMapSnapshotBuild?

    private var node: SweepNode { model.currentNode ?? root }
    private var isWide: Bool {
        width >= Self.minimumMapWidth + Self.minimumListWidth + DesignTokens.Spacing.x4
    }
    private var mapHeight: CGFloat { isWide ? 420 : 320 }
    private var mapWidth: CGFloat {
        let availableWidth = width - DesignTokens.Spacing.x4
        let proportionalWidth = availableWidth * 0.52
        return min(
            Self.maximumMapWidth,
            max(
                Self.minimumMapWidth,
                min(proportionalWidth, availableWidth - Self.minimumListWidth)))
    }
    private var listWidth: CGFloat {
        width - mapWidth - DesignTokens.Spacing.x4
    }
    private var showsContents: Bool {
        !model.isExpandingDirectory && model.expansionError == nil
    }
    private var showsPendingFolderContents: Bool {
        isPreview && node.kind == .folder && node.children.isEmpty && node.itemCount > 1
    }
    private var snapshotSource: SweepMapSnapshot.Source {
        isPreview ? .preview(model.resultTreeRevision) : .result(model.resultTreeRevision)
    }
    private var snapshotKey: SweepMapSnapshot.Key? {
        guard mapSize.width > 0, mapSize.height > 0 else { return nil }
        return SweepMapSnapshot.Key(
            rootID: root.id, levelID: node.id, path: model.path.map(\.id),
            size: mapSize, source: snapshotSource)
    }
    private var preparedSnapshot: SweepMapSnapshot? {
        guard let snapshotKey, let mapSnapshot else { return nil }
        if mapSnapshot.key == snapshotKey { return mapSnapshot }
        // Retain the last layout while its replacement is prepared, but never cross scan/result sources.
        guard mapSnapshot.key.rootID == snapshotKey.rootID,
              mapSnapshot.key.size == snapshotKey.size,
              hasSameSourceKind(mapSnapshot.key.source, snapshotKey.source) else { return nil }
        return mapSnapshot
    }
    private func hasSameSourceKind(
        _ lhs: SweepMapSnapshot.Source, _ rhs: SweepMapSnapshot.Source
    ) -> Bool {
        switch (lhs, rhs) {
        case (.preview, .preview), (.result, .result), (.standalone, .standalone):
            true
        default:
            false
        }
    }

    var body: some View {
        let level = node
        let snapshot = preparedSnapshot
        VStack(alignment: .leading, spacing: DesignTokens.Spacing.x3) {
            SweepLevelSummary(
                level: level, isPreview: isPreview, showsItems: showsContents,
                showsPendingFolderContents: showsPendingFolderContents)
            if !showsContents {
                expansionStatus
            }

            if isWide {
                HStack(alignment: .top, spacing: DesignTokens.Spacing.x4) {
                    map(snapshot: snapshot)
                    if showsContents {
                        list(level: level, snapshot: snapshot, isCompact: true)
                            .frame(width: listWidth, height: mapHeight)
                    }
                }
            } else {
                VStack(alignment: .leading, spacing: DesignTokens.Spacing.x2) {
                    map(snapshot: snapshot)
                    if showsContents { list(level: level, snapshot: snapshot, isCompact: false) }
                }
            }
            if showsContents, let snapshot,
               snapshot.key.levelID == level.id,
               snapshot.key.path == model.path.map(\.id) {
                SweepCategoryLegend(categoryBreakdown: snapshot.categoryBreakdown)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .background {
            GeometryReader { geometry in
                Color.clear
                    .onAppear { width = geometry.size.width }
                    .onChange(of: geometry.size.width) { width = $0 }
            }
        }
        .task(id: snapshotKey) {
            guard showsContents, let key = snapshotKey else { return }
            resetSnapshotCacheIfNeeded()
            await prepareSnapshot(for: key)
        }
        .onAppear { resetSnapshotCacheIfNeeded() }
        .onChange(of: model.scanResult?.id) { _ in resetSnapshotCacheIfNeeded() }
        .onDisappear { cancelSnapshotBuild() }
    }

    private func resetSnapshotCacheIfNeeded() {
        let scanID = model.scanResult?.id
        guard snapshotCacheScanID != scanID else { return }
        snapshotCache.removeAll()
        snapshotCacheScanID = scanID
        cancelSnapshotBuild()
    }

    private func cancelSnapshotBuild() {
        snapshotBuild?.task.cancel()
        snapshotBuild = nil
    }

    private func prepareSnapshot(
        for key: SweepMapSnapshot.Key, allowsFollowUpBuild: Bool = true
    ) async {
        if case .result = key.source,
           let cached = snapshotCache.snapshot(for: key)
        {
            installSnapshot(cached, whileWanting: key)
            return
        }

        let build: SweepMapSnapshotBuild
        if let activeBuild = snapshotBuild, activeBuild.canReuse(for: key) {
            build = activeBuild
        } else {
            cancelSnapshotBuild()
            build = SweepMapSnapshotBuild(
                key: key, root: root, level: node, path: model.path)
            snapshotBuild = build
        }

        let candidate = await build.task.value
        guard !Task.isCancelled else { return }
        if snapshotBuild === build {
            snapshotBuild = nil
        }
        guard let candidate, let current = snapshotKey,
              SweepMapSnapshotOrdering.accepts(
                candidate.key, installed: mapSnapshot?.key, current: current)
        else { return }

        if case .result = candidate.key.source {
            snapshotCache.insert(candidate)
        }
        installSnapshot(candidate, whileWanting: current)

        guard allowsFollowUpBuild, !Task.isCancelled,
              let latestKey = snapshotKey, candidate.key != latestKey
        else { return }
        await prepareSnapshot(for: latestKey, allowsFollowUpBuild: false)
    }

    private func installSnapshot(
        _ snapshot: SweepMapSnapshot, whileWanting current: SweepMapSnapshot.Key
    ) {
        guard SweepMapSnapshotOrdering.accepts(
            snapshot.key, installed: mapSnapshot?.key, current: current)
        else { return }
        withAnimation(
            reduceMotion
                ? nil
                : DesignTokens.Motion.animation(for: .standard, reduceMotion: false)
        ) {
            mapSnapshot = snapshot
        }
    }

    @ViewBuilder
    private func list(level: SweepNode, snapshot: SweepMapSnapshot?, isCompact: Bool) -> some View {
        if let snapshot, snapshot.key.levelID == level.id, snapshot.key.path == model.path.map(\.id) {
            SweepLevelList(
                level: level, layout: snapshot.levelLayout, model: model, hues: snapshot.hues,
                largestShare: snapshot.largestVisibleShare, snapshotKey: snapshot.key,
                pointer: $pointer, revealRestRequest: revealRestRequest, isCompact: isCompact,
                isPreview: isPreview, allowsNavigation: true,
                // Rows from an older tree revision stay visible but cannot change the basket.
                allowsSelection: !isPreview && snapshot.key == snapshotKey)
        } else {
            SweepMapLayoutPlaceholder()
                .frame(height: mapHeight)
        }
    }

    @ViewBuilder
    private var expansionStatus: some View {
        if model.isExpandingDirectory {
            HStack(spacing: DesignTokens.Spacing.x2) {
                BusyIndicator(label: String(localized: "正在展开文件夹"))
                Text(String(localized: "正在展开 \(node.displayName)…"))
                    .font(DesignTokens.TypeSize.metadataFont)
                    .foregroundStyle(DesignTokens.Colors.textSecondary)
                Spacer(minLength: DesignTokens.Spacing.x2)
                Button(String(localized: "取消展开")) {
                    model.cancelDirectoryExpansion()
                }
                .buttonStyle(QuietButtonStyle())
                .controlSize(.small)
            }
        } else if model.expansionError != nil {
            let failure = SweepExpansionFailurePresentation.from(
                failure: model.expansionFailure, kind: model.expansionErrorKind)
            HStack(alignment: .top, spacing: DesignTokens.Spacing.x2) {
                Image(systemName: "exclamationmark.triangle")
                    .foregroundStyle(DesignTokens.Colors.statusAttention)
                    .accessibilityHidden(true)
                VStack(alignment: .leading, spacing: DesignTokens.Spacing.x1) {
                    Text(String(localized: "无法展开此文件夹"))
                        .font(DesignTokens.TypeSize.metadataFont)
                        .foregroundStyle(DesignTokens.Colors.textPrimary)
                    Text(failure.reason)
                        .font(DesignTokens.TypeSize.bodyFont)
                        .foregroundStyle(DesignTokens.Colors.textSecondary)
                        .fixedSize(horizontal: false, vertical: true)
                    Text(failure.nextStep)
                        .font(DesignTokens.TypeSize.metadataFont)
                        .foregroundStyle(DesignTokens.Colors.textSecondary)
                        .fixedSize(horizontal: false, vertical: true)
                    HStack(spacing: DesignTokens.Spacing.x3) {
                        Button(String(localized: "重试展开")) {
                            _ = model.retryDirectoryExpansion(using: service)
                        }
                        .buttonStyle(QuietButtonStyle(isLink: true))
                        .frame(minHeight: 28)
                        if model.canGoBack {
                            Button(String(localized: "返回上层")) {
                                let fromKeyboard = NSApp.currentEvent?.type == .keyDown
                                withAnimation(DesignTokens.Motion.animation(
                                    for: .standard, reduceMotion: reduceMotion))
                                {
                                    pointer = model.goBack().map {
                                        SweepMapPointer(
                                            node: $0,
                                            source: fromKeyboard ? .keyboard : .pointer)
                                    }
                                }
                            }
                            .buttonStyle(QuietButtonStyle(isLink: true))
                            .frame(minHeight: 28)
                        }
                    }
                    .padding(.top, DesignTokens.Spacing.x1)
                    if failure == .permissionDenied {
                        Button {
                            SystemPermission.fullDiskAccess.openSettings()
                        } label: {
                            Label(
                                String(localized: "打开完全磁盘访问设置"),
                                systemImage: "arrow.up.forward.square")
                        }
                        .buttonStyle(QuietButtonStyle(isLink: true))
                        .frame(minHeight: 28)
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
            }
        }
    }

    private func map(snapshot: SweepMapSnapshot?) -> some View {
        SweepTreemapView(
            root: root, model: model, pointer: $pointer,
            onRevealRest: { revealRestRequest += 1 },
            snapshot: snapshot, isPreview: isPreview, usesDeferredSnapshot: true,
            allowsNavigation: true, allowsSelection: !isPreview)
            .frame(maxWidth: .infinity)
            // Keep the map responder in place so Escape and the keyboard pointer survive
            // directory expansion, without drawing a second (misleading) loading state.
            .frame(height: showsContents ? mapHeight : 1)
            .opacity(showsContents ? 1 : 0)
            .accessibilityHidden(!showsContents)
            .background {
                GeometryReader { geometry in
                    Color.clear
                        .onAppear { mapSize = geometry.size }
                        .onChange(of: geometry.size) { mapSize = $0 }
                }
            }
    }
}

private struct SweepMapLayoutPlaceholder: View {
    var body: some View {
        RoundedRectangle(cornerRadius: DesignTokens.Corner.control, style: .continuous)
            .fill(DesignTokens.Colors.hoverFill)
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .accessibilityHidden(true)
    }
}


private struct SweepLevelSummary: View {
    let level: SweepNode
    var isPreview = false
    var showsItems = true
    var showsPendingFolderContents = false

    var body: some View {
        let size = SweepFormat.size(level.usage, isComplete: level.isComplete)
        Group {
            if showsPendingFolderContents {
                Text(String(localized: "这个文件夹的内容会在扫描完成后展开。"))
                    .fixedSize(horizontal: false, vertical: true)
            } else {
                ViewThatFits(in: .horizontal) {
                    HStack(alignment: .firstTextBaseline, spacing: DesignTokens.Spacing.x3) {
                        summary(size)
                        Spacer(minLength: DesignTokens.Spacing.x2)
                        help
                    }
                    VStack(alignment: .leading, spacing: DesignTokens.Spacing.x1) {
                        summary(size)
                        HStack {
                            Spacer(minLength: DesignTokens.Spacing.x2)
                            help
                        }
                    }
                }
            }
        }
        .foregroundStyle(DesignTokens.Colors.textSecondary)
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private func summary(_ size: SweepSizeLabel) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: DesignTokens.Spacing.x2) {
            Text(level.displayName)
                .font(.system(size: 13, weight: .semibold))
                .foregroundStyle(DesignTokens.Colors.textSecondary)
                .lineLimit(1)
                .truncationMode(.middle)
            Text("·")
                .font(.system(size: 12))
                .foregroundStyle(DesignTokens.Colors.textTertiary)
                .accessibilityHidden(true)
            Text(size.text)
                .font(.system(size: 22, weight: .semibold))
                .foregroundStyle(DesignTokens.Colors.textPrimary)
                .monospacedDigit()
                .fixedSize()
                .accessibilityLabel(size.accessibilityText)
            if showsItems {
                Text("·")
                    .font(.system(size: 12))
                    .foregroundStyle(DesignTokens.Colors.textTertiary)
                    .accessibilityHidden(true)
                Text(String(localized: "\(level.children.count) 项", locale: SweepFormat.pluralLocale()))
                    .font(.system(size: 11, weight: .medium))
                    .foregroundStyle(DesignTokens.Colors.textTertiary)
                    .monospacedDigit()
                    .fixedSize()
            }
        }
    }

    @ViewBuilder
    private var help: some View {
        if showsItems {
            InfoPopoverButton(label: String(localized: "浏览操作说明")) {
                SweepExplorerHelpPopover(isPreview: isPreview)
            }
            .font(.system(size: 13))
            .foregroundStyle(DesignTokens.Colors.textSecondary)
        }
    }
}


private struct SweepExplorerHelpPopover: View {
    let isPreview: Bool

    private var instructions: [(key: String, description: String)] {
        if isPreview {
            return [
                (String(localized: "点按文件夹"), String(localized: "优先扫描此文件夹")),
                (String(localized: "方向键"), String(localized: "移动焦点")),
                (String(localized: "↩"), String(localized: "进入并优先扫描")),
                (String(localized: "esc"), String(localized: "返回上一级"))
            ]
        }
        return [
            (String(localized: "点按文件夹"), String(localized: "进入文件夹")),
            (String(localized: "点按圆标"), String(localized: "加入清理篮")),
            (String(localized: "方向键"), String(localized: "移动焦点")),
            (String(localized: "↩"), String(localized: "进入文件夹")),
            (String(localized: "空格"), String(localized: "选择或取消选择")),
            (String(localized: "esc"), String(localized: "返回上一级"))
        ]
    }

    var body: some View {
        VStack(alignment: .leading, spacing: DesignTokens.Spacing.x2) {
            Text(String(localized: "浏览操作说明"))
                .font(.system(size: 13, weight: .semibold))
                .foregroundStyle(DesignTokens.Colors.textPrimary)
            VStack(alignment: .leading, spacing: DesignTokens.Spacing.x1) {
                ForEach(Array(instructions.enumerated()), id: \.offset) { item in
                    HStack(spacing: DesignTokens.Spacing.x3) {
                        Text(item.element.key)
                            .font(.system(size: 11, weight: .medium, design: .monospaced))
                            .foregroundStyle(DesignTokens.Colors.textPrimary)
                            .frame(width: 88)
                            .padding(.vertical, DesignTokens.Spacing.x1)
                            .background(
                                DesignTokens.Colors.hoverFill,
                                in: RoundedRectangle(cornerRadius: 4, style: .continuous))
                        Text(item.element.description)
                            .font(DesignTokens.TypeSize.metadataFont)
                            .foregroundStyle(DesignTokens.Colors.textSecondary)
                            .frame(maxWidth: .infinity, alignment: .leading)
                    }
                }
            }
        }
    }
}



/// Categories are named only where the scanner recognised one, as quiet chips with glyphs rather
/// than colours so they never compete with the map hues.
private struct SweepCategoryLegend: View {
    let categoryBreakdown: [SweepMapSnapshot.CategorySummary]

    var body: some View {
        let categories = categoryBreakdown.filter { $0.category != .other }
        if !categories.isEmpty {
            SweepFlowLayout(spacing: DesignTokens.Spacing.x1, lineSpacing: DesignTokens.Spacing.x1) {
                Text(String(localized: "已识别"))
                    .font(DesignTokens.TypeSize.metadataFont)
                    .foregroundStyle(DesignTokens.Colors.textTertiary)
                    .padding(.trailing, DesignTokens.Spacing.x1)
                    .frame(height: 22)
                    .fixedSize()
                ForEach(categories.indices, id: \.self) { index in
                    let item = categories[index]
                    let isUnknown = item.allocated == nil
                    let size = item.allocated.map { SweepFormat.bytes($0) } ?? "—"
                    HStack(spacing: DesignTokens.Spacing.x1) {
                        Image(systemName: item.category.symbol)
                            .font(.system(size: 10, weight: .semibold))
                            .foregroundStyle(DesignTokens.Colors.textSecondary)
                        Text(item.category.title)
                            .foregroundStyle(DesignTokens.Colors.textSecondary)
                        Text(!isUnknown && item.isLowerBound ? "≥ \(size)" : size)
                            .monospacedDigit()
                            .fontWeight(.medium)
                            .foregroundStyle(isUnknown ? DesignTokens.Colors.textTertiary : DesignTokens.Colors.textPrimary)
                            .accessibilityLabel(isUnknown ? String(localized: "未知大小")
                                : (item.isLowerBound ? String(localized: "至少 \(size)") : size))
                    }
                    .font(DesignTokens.TypeSize.metadataFont)
                    .padding(.horizontal, DesignTokens.Spacing.x2)
                    .frame(height: 22)
                    .background(DesignTokens.Colors.hoverFill, in: Capsule(style: .continuous))
                    .fixedSize()
                    .accessibilityElement(children: .combine)
                }
            }
        }
    }
}
