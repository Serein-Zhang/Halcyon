import AppKit
import HalcyonCore
import HalcyonPlatform
import HalcyonUI
import SwiftUI

struct SweepExplorer: View {
    @ObservedObject var model: SweepViewModel
    let root: SweepNode

    var body: some View {
        DesignCard(hoverable: false) {
            CardHeaderRow(String(localized: "浏览"), symbol: "square.grid.2x2") {
                SweepExplorerModeControl(model: model)
            }
        } content: {
            VStack(alignment: .leading, spacing: DesignTokens.Spacing.x3) {
                switch model.explorerMode {
                case .space:
                    SweepSpaceExplorer(root: root, model: model)
                case .owner:
                    SweepGroupingExplorer(root: root, model: model, byOwner: true)
                case .category:
                    SweepGroupingExplorer(root: root, model: model, byOwner: false)
                }
            }
        }
    }
}

/// What the scan has measured so far, or what an earlier scan measured. Read-only: the map shows
/// sizes and explains items, but nothing can be selected until the scan finishes.
struct SweepScanPreviewCard: View {
    let preview: SweepViewModel.ScanPreview
    @ObservedObject var model: SweepViewModel
    @Environment(\.colorSchemeContrast) private var contrast

    var body: some View {
        DesignCard(hoverable: false) {
            CardHeaderRow(title, symbol: "square.grid.2x2") {
                StatusCapsule(
                    title: String(localized: "只读预览"),
                    color: DesignTokens.Colors.textSecondary)
            }
        } content: {
            VStack(alignment: .leading, spacing: DesignTokens.Spacing.x3) {
                Text(note)
                    .font(DesignTokens.TypeSize.metadataFont)
                    .foregroundStyle(contrast == .increased
                        ? DesignTokens.Colors.textSecondary : DesignTokens.Colors.textTertiary)
                    .fixedSize(horizontal: false, vertical: true)
                SweepSpaceExplorer(root: preview.root, model: model, isPreview: true)
            }
        }
    }

    private var title: String {
        preview.cachedAt == nil ? String(localized: "已扫描的部分") : String(localized: "上次扫描的结果")
    }

    private var note: String {
        guard let cachedAt = preview.cachedAt else {
            return String(localized: "随扫描进行更新，只供查看；扫描完成后才能选择和清理。")
        }
        let date = cachedAt.formatted(
            date: Calendar.current.isDateInToday(cachedAt) ? .omitted : .abbreviated, time: .shortened)
        return String(localized: "上次扫描于 \(date)。这些大小可能已经过时，只供查看；本次扫描完成后才能选择和清理。")
    }
}

private struct SweepExplorerModeControl: View {
    @ObservedObject var model: SweepViewModel

    var body: some View {
        SegmentedControl(
            String(localized: "浏览方式"),
            options: [
                .init(String(localized: "空间分布"), value: .space),
                .init(String(localized: "按应用"), value: .owner),
                .init(String(localized: "按类别"), value: .category)
            ],
            selection: $model.explorerMode)
            .fixedSize()
    }
}

private struct SweepBreadcrumbs: View {
    let root: SweepNode
    let mapSize: CGSize
    @ObservedObject var model: SweepViewModel
    @Binding var pointer: SweepMapPointer?
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        HStack(spacing: DesignTokens.Spacing.x2) {
            Button {
                let fromKeyboard = NSApp.currentEvent?.type == .keyDown
                withAnimation(DesignTokens.Motion.animation(for: .standard, reduceMotion: reduceMotion)) {
                    let left = model.goBack()
                    pointer = fromKeyboard ? keyboardPointer(for: left) : nil
                }
            } label: {
                Label(String(localized: "返回"), systemImage: "chevron.left")
                    .font(DesignTokens.TypeSize.metadataFont)
            }
            .buttonStyle(QuietButtonStyle())
            .disabled(model.path.isEmpty || model.isBusy)
            .help(String(localized: "返回上一级（esc）"))
            .accessibilityLabel(String(localized: "返回上一级"))

            ScrollViewReader { proxy in
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: DesignTokens.Spacing.x1) {
                        breadcrumbButton(root.displayName, depth: -1, isCurrent: model.path.isEmpty)
                        ForEach(Array(model.path.enumerated()), id: \.offset) { entry in
                            Image(systemName: "chevron.right")
                                .font(.system(size: 9, weight: .medium))
                                .foregroundStyle(DesignTokens.Colors.textTertiary)
                                .accessibilityHidden(true)
                            breadcrumbButton(
                                entry.element.displayName, depth: entry.offset,
                                isCurrent: entry.offset == model.path.count - 1)
                        }
                        Color.clear.frame(width: 1, height: 1).id("breadcrumbEnd")
                    }
                    .fixedSize(horizontal: true, vertical: false)
                }
                .onAppear { proxy.scrollTo("breadcrumbEnd", anchor: .trailing) }
                .onChange(of: model.path.map(\.id)) { _ in
                    proxy.scrollTo("breadcrumbEnd", anchor: .trailing)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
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
                let fromKeyboard = NSApp.currentEvent?.type == .keyDown
                withAnimation(DesignTokens.Motion.animation(for: .standard, reduceMotion: reduceMotion)) {
                    let left = model.go(toDepth: depth)
                    pointer = fromKeyboard ? keyboardPointer(for: left) : nil
                }
            } label: {
                Text(title)
                    .font(DesignTokens.TypeSize.metadataFont)
                    .foregroundStyle(DesignTokens.Colors.textSecondary)
                    .fixedSize(horizontal: true, vertical: false)
            }
            .buttonStyle(QuietButtonStyle())
            .disabled(model.isBusy)
            .accessibilityLabel(title)
        }
    }

    private func keyboardPointer(for id: SweepNode.ID?) -> SweepMapPointer? {
        guard let id else { return nil }
        let layout = SweepMapCompaction.layout(for: model.currentNode ?? root, in: mapSize)
        if let rest = layout.rest, rest.children.contains(where: { $0.id == id }) {
            return SweepMapPointer(node: rest.id, child: id, source: .keyboard)
        }
        return SweepMapPointer(node: id, source: .keyboard)
    }
}

private struct SweepSpaceExplorer: View {
    let root: SweepNode
    @ObservedObject var model: SweepViewModel
    var isPreview = false
    @State private var width: CGFloat = 0
    @State private var mapSize: CGSize = .zero
    @State private var pointer: SweepMapPointer?
    @State private var revealRestRequest = 0

    private var node: SweepNode { isPreview ? root : model.currentNode ?? root }
    private var isWide: Bool { width >= 720 }
    private var mapHeight: CGFloat { isWide ? 400 : 300 }
    private var listWidth: CGFloat { min(340, max(300, width * 0.34)) }

    var body: some View {
        let level = node
        let layout = SweepMapCompaction.layout(for: level, in: mapSize)
        let hues = SweepMapPalette.hueIndices(
            for: level.children, startingAt: SweepMapPalette.offset(root: root, path: model.path))
        VStack(alignment: .leading, spacing: DesignTokens.Spacing.x2) {
            if !isPreview {
                SweepBreadcrumbs(root: root, mapSize: mapSize, model: model, pointer: $pointer)
            }
            SweepLevelSummary(level: level, showsKeyboardHelp: isWide, isPreview: isPreview)

            if isWide {
                HStack(alignment: .top, spacing: DesignTokens.Spacing.x3) {
                    map
                    SweepLevelList(
                        level: level, layout: layout, model: model, hues: hues,
                        pointer: $pointer, revealRestRequest: revealRestRequest, isCompact: true)
                        .frame(width: listWidth, height: mapHeight)
                }
            } else {
                VStack(alignment: .leading, spacing: DesignTokens.Spacing.x2) {
                    map
                    SweepLevelList(
                        level: level, layout: layout, model: model, hues: hues,
                        pointer: $pointer, revealRestRequest: revealRestRequest, isCompact: false)
                }
            }
            SweepCategoryLegend(level: level)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .background {
            GeometryReader { geometry in
                Color.clear
                    .onAppear { width = geometry.size.width }
                    .onChange(of: geometry.size.width) { width = $0 }
            }
        }
    }

    private var map: some View {
        SweepTreemapView(root: root, model: model, pointer: $pointer) {
            revealRestRequest += 1
        }
        .frame(maxWidth: .infinity)
        .frame(height: mapHeight)
        .background {
            GeometryReader { geometry in
                Color.clear
                    .onAppear { mapSize = geometry.size }
                    .onChange(of: geometry.size) { mapSize = $0 }
            }
        }
    }
}

private struct SweepLevelSummary: View {
    let level: SweepNode
    let showsKeyboardHelp: Bool
    var isPreview = false

    var body: some View {
        let size = SweepFormat.size(level.usage, isComplete: level.isComplete)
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
            Text("·").accessibilityHidden(true)
            Text(String(localized: "\(level.children.count) 项", locale: SweepFormat.pluralLocale()))
                .monospacedDigit()
                .fixedSize()
        }
    }
    private var help: some View {
        Text(isPreview
            ? String(localized: "悬停或用方向键查看各项大小")
            : showsKeyboardHelp
            ? String(localized: "点按文件夹进入 · 点按圆标加入清理 · 方向键移动 · ↩ 进入 · 空格 选择 · esc 返回")
            : String(localized: "点按文件夹进入 · 点按圆标加入清理"))
            .fixedSize(horizontal: false, vertical: true)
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

