import AppKit
import HalcyonCore
import HalcyonPlatform
import HalcyonUI
import SwiftUI

struct SweepExplorer: View {
    @ObservedObject var model: SweepViewModel
    @ObservedObject private var selection: SweepViewModel.ExplorerSelection
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.colorSchemeContrast) private var contrast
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
            CardHeaderRow(String(localized: "浏览"), symbol: "square.grid.2x2") {
                if scanning {
                    StatusCapsule(
                        title: model.scanRootCachedAt == nil
                            ? String(localized: "扫描中 · 只读") : String(localized: "上次结果 · 只读"),
                        color: DesignTokens.Colors.textSecondary)
                } else {
                    SweepExplorerModeControl(mode: $selection.mode)
                }
            }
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
                        SweepSpaceExplorer(root: displayedRoot, model: model)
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

private struct SweepBreadcrumbs: View {
    let root: SweepNode
    @ObservedObject var model: SweepViewModel
    @Binding var pointer: SweepMapPointer?
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        ScrollViewReader { proxy in
            HStack(spacing: DesignTokens.Spacing.x2) {
                // The scan root has nowhere to go back to, so the button only exists below it.
                if model.canGoBack {
                    Button(action: navigateBack) {
                        Label(String(localized: "返回"), systemImage: "chevron.left")
                            .font(DesignTokens.TypeSize.metadataFont)
                    }
                    .buttonStyle(QuietButtonStyle())
                    .disabled(!model.canNavigate)
                    .help(String(localized: "返回上一级（esc）"))
                    .accessibilityLabel(String(localized: "返回上一级"))
                    .transition(reduceMotion ? .opacity : .opacity.combined(with: .move(edge: .leading)))
                }

                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: DesignTokens.Spacing.x1) {
                        breadcrumbButton(root.displayName, depth: -1, isCurrent: model.path.isEmpty)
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
                    .fixedSize(horizontal: true, vertical: false)
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .onAppear { proxy.scrollTo("breadcrumbEnd", anchor: .trailing) }
                .onChange(of: model.path.map(\.id)) { _ in
                    proxy.scrollTo("breadcrumbEnd", anchor: .trailing)
                }
            }
            .animation(
                DesignTokens.Motion.animation(for: .standard, reduceMotion: reduceMotion),
                value: model.path.map(\.id))
        }
    }

    @ViewBuilder
    private func breadcrumbButton(_ title: String, depth: Int, isCurrent: Bool) -> some View {
        if isCurrent {
            Text(title)
                .font(DesignTokens.TypeSize.metadataFont)
                .foregroundStyle(DesignTokens.Colors.textPrimary)
                .fixedSize(horizontal: true, vertical: false)
                .accessibilityAddTraits(.isHeader)
        } else {
            Button {
                navigate(toDepth: depth)
            } label: {
                Text(title)
                    .font(DesignTokens.TypeSize.metadataFont)
                    .foregroundStyle(DesignTokens.Colors.textSecondary)
                    .fixedSize(horizontal: true, vertical: false)
            }
            .buttonStyle(QuietButtonStyle())
            .disabled(!model.canNavigate)
            .accessibilityLabel(title)
        }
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

private struct SweepSpaceExplorer: View {
    let root: SweepNode
    @ObservedObject var model: SweepViewModel
    /// A scan in progress streams a read-only tree: folders open, nothing can be selected.
    private var isPreview: Bool { model.isScanning }
    @Environment(\.sweepService) private var service
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var width: CGFloat = 0
    @State private var mapSize: CGSize = .zero
    @State private var pointer: SweepMapPointer?
    @State private var revealRestRequest = 0
    @State private var mapSnapshot: SweepMapSnapshot?

    private var node: SweepNode { model.currentNode ?? root }
    private var isWide: Bool { width >= 720 }
    private var mapHeight: CGFloat { isWide ? 400 : 300 }
    private var listWidth: CGFloat { min(340, max(300, width * 0.34)) }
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
        VStack(alignment: .leading, spacing: DesignTokens.Spacing.x2) {
            SweepBreadcrumbs(root: root, model: model, pointer: $pointer)
            SweepLevelSummary(
                level: level, showsKeyboardHelp: isWide, isPreview: isPreview,
                showsItems: showsContents, showsPendingFolderContents: showsPendingFolderContents)
            if !showsContents {
                expansionStatus
            }

            if isWide {
                HStack(alignment: .top, spacing: DesignTokens.Spacing.x3) {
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
            if showsContents { SweepCategoryLegend(level: level) }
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
            let root = self.root
            let level = self.node
            let path = model.path
            let worker = Task<SweepMapSnapshot?, Never>.detached(priority: .userInitiated) {
                guard !Task.isCancelled else { return nil }
                let value = SweepMapSnapshot.make(
                    root: root, level: level, size: key.size, path: path, source: key.source)
                return Task.isCancelled ? nil : value
            }
            let value = await withTaskCancellationHandler {
                await worker.value
            } onCancel: {
                worker.cancel()
            }
            guard !Task.isCancelled, value?.key == key else { return }
            withAnimation(DesignTokens.Motion.animation(for: .standard, reduceMotion: reduceMotion)) {
                mapSnapshot = value
            }
        }
    }

    @ViewBuilder
    private func list(level: SweepNode, snapshot: SweepMapSnapshot?, isCompact: Bool) -> some View {
        if let snapshot, snapshot.key.levelID == level.id, snapshot.key.path == model.path.map(\.id) {
            SweepLevelList(
                level: level, layout: snapshot.levelLayout, model: model, hues: snapshot.hues,
                pointer: $pointer, revealRestRequest: revealRestRequest, isCompact: isCompact,
                isPreview: isPreview, allowsNavigation: true, allowsSelection: !isPreview)
        } else {
            SweepMapLayoutPlaceholder()
                .frame(height: isCompact ? mapHeight : 36)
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
        } else if let error = model.expansionError {
            HStack(alignment: .top, spacing: DesignTokens.Spacing.x2) {
                Image(systemName: "exclamationmark.triangle")
                    .foregroundStyle(DesignTokens.Colors.statusAttention)
                    .accessibilityHidden(true)
                VStack(alignment: .leading, spacing: DesignTokens.Spacing.x1) {
                    Text(String(localized: "无法展开此文件夹"))
                        .font(DesignTokens.TypeSize.metadataFont)
                        .foregroundStyle(DesignTokens.Colors.textPrimary)
                    Text(error)
                        .font(DesignTokens.TypeSize.metadataFont)
                        .foregroundStyle(DesignTokens.Colors.textSecondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
                Spacer(minLength: DesignTokens.Spacing.x2)
                Button(String(localized: "重试展开")) {
                    _ = model.retryDirectoryExpansion(using: service)
                }
                .buttonStyle(QuietButtonStyle())
                .controlSize(.small)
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
        Text(String(localized: "正在准备空间分布…"))
            .font(DesignTokens.TypeSize.metadataFont)
            .foregroundStyle(DesignTokens.Colors.textTertiary)
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .background(
                DesignTokens.Colors.hoverFill,
                in: RoundedRectangle(cornerRadius: DesignTokens.Corner.control, style: .continuous))
            .accessibilityHidden(true)
    }
}


private struct SweepLevelSummary: View {
    let level: SweepNode
    let showsKeyboardHelp: Bool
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
                            .fixedSize(horizontal: true, vertical: false)
                        Spacer(minLength: DesignTokens.Spacing.x2)
                        help
                            .fixedSize(horizontal: true, vertical: false)
                    }
                    VStack(alignment: .leading, spacing: DesignTokens.Spacing.x1) {
                        summary(size)
                        help
                    }
                }
            }
        }
        .font(DesignTokens.TypeSize.metadataFont)
        .foregroundStyle(DesignTokens.Colors.textSecondary)
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private func summary(_ size: SweepSizeLabel) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: DesignTokens.Spacing.x1) {
            Text(level.displayName)
                .foregroundStyle(DesignTokens.Colors.textPrimary)
                .fixedSize(horizontal: false, vertical: true)
            Text("·").accessibilityHidden(true)
            Text(size.text)
                .monospacedDigit()
                .fixedSize()
                .accessibilityLabel(size.accessibilityText)
            if showsItems {
                Text("·").accessibilityHidden(true)
                Text(String(localized: "\(level.children.count) 项", locale: SweepFormat.pluralLocale()))
                    .monospacedDigit()
                    .fixedSize()
            }
        }
    }
    @ViewBuilder
    private var help: some View {
        if showsItems {
            Text(isPreview
                ? (showsKeyboardHelp
                    ? String(localized: "点按文件夹进入并优先扫描 · 方向键移动 · ↩ 进入 · esc 返回")
                    : String(localized: "点按文件夹进入并优先扫描"))
                : showsKeyboardHelp
                ? String(localized: "点按文件夹进入 · 点按圆标加入清理 · 方向键移动 · ↩ 进入 · 空格 选择 · esc 返回")
                : String(localized: "点按文件夹进入 · 点按圆标加入清理"))
                .fixedSize(horizontal: false, vertical: true)
        }
    }
}

/// Categories are named only where the scanner recognised one, with glyphs rather than colours so
/// they never compete with the map hues.
private struct SweepCategoryLegend: View {
    let level: SweepNode

    var body: some View {
        let breakdown = SweepGrouping.categoryBreakdown(of: level).filter { $0.category != .other }
        if !breakdown.isEmpty {
            SweepFlowLayout(spacing: DesignTokens.Spacing.x3, lineSpacing: DesignTokens.Spacing.x1) {
                Text(String(localized: "已识别"))
                    .font(DesignTokens.TypeSize.metadataFont)
                    .foregroundStyle(DesignTokens.Colors.textTertiary)
                    .fixedSize()
                ForEach(breakdown.indices, id: \.self) { index in
                    let item = breakdown[index]
                    let hasUnknown = level.children.contains {
                        $0.kind != .aggregate && $0.category == item.category && $0.usage == nil
                    }
                    let lowerBound = hasUnknown || level.children.contains {
                        $0.kind != .aggregate && $0.category == item.category && !$0.isComplete
                    }
                    let isUnknown = item.allocated == 0 && hasUnknown
                    let size = isUnknown ? "—" : SweepFormat.bytes(item.allocated)
                    HStack(spacing: DesignTokens.Spacing.x1) {
                        Image(systemName: item.category.symbol)
                            .font(.system(size: 9, weight: .semibold))
                            .foregroundStyle(DesignTokens.Colors.textTertiary)
                        Text(item.category.title)
                            .foregroundStyle(DesignTokens.Colors.textSecondary)
                        Text(!isUnknown && lowerBound ? "≥ \(size)" : size)
                            .monospacedDigit()
                            .foregroundStyle(isUnknown ? DesignTokens.Colors.textTertiary : DesignTokens.Colors.textPrimary)
                            .accessibilityLabel(isUnknown ? String(localized: "未知大小")
                                : (lowerBound ? String(localized: "至少 \(size)") : size))
                    }
                    .font(DesignTokens.TypeSize.metadataFont)
                    .fixedSize()
                    .accessibilityElement(children: .combine)
                }
            }
        }
    }
}

