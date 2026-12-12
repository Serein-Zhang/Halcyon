import Foundation
import AppKit
import HalcyonCore
import HalcyonUI
import SwiftUI

struct ExtensionReview: Identifiable {
    let id: UUID
    var definition: ExtensionDefinition
    let isChange: Bool
    var isApproving: Bool
    var errorMessage: String?
    var isOutdated: Bool
}

private struct PendingExtensionAction: Identifiable {
    let id = UUID()
    let source: URL
    let name: String
    let action: ExtensionOutputAction
}

struct ExtensionsView: View {
    @EnvironmentObject private var extensionsModel: ExtensionsModel
    @Environment(\.appActions) private var actions

    @State private var busy: Set<URL> = []
    @State private var messages: [URL: String] = [:]
    @State private var pageMessage: String?
    @State private var reviewState: ExtensionReview?
    @State private var pendingAction: PendingExtensionAction?
    @State private var isReloading = false
    @State private var isCreatingExample = false
    @State private var filter: ExtensionFilter = .all
    @State private var query = ""

    var body: some View {
        let overview = ExtensionOverview(records: extensionsModel.extensions)
        let visibleRecords = ExtensionPresentation.visibleRecords(
            extensionsModel.extensions, filter: filter, query: query)

        ScrollView {
            PageScaffold(
                title: String(localized: "扩展"),
                subtitle: String(localized: "运行你自己编写的程序，把它们的读数和动作放进清晏。"),
                actions: { pageActions }
            ) {
                VStack(alignment: .leading, spacing: DesignTokens.Spacing.cardGap) {
                    if let scanError = extensionsModel.scanError {
                        SettingsMessage(
                            String(localized: "无法读取扩展文件夹：\(scanError)"),
                            tint: DesignTokens.Colors.statusCritical)
                    }

                    if let monitorError = extensionsModel.monitorError {
                        SettingsMessage(
                            String(localized: "无法自动发现扩展文件夹里的变化，改动后请点「重新载入」。\(monitorError)"),
                            tint: DesignTokens.Colors.statusAttention,
                            symbol: "exclamationmark.circle.fill")
                    }

                    if let pageMessage {
                        SettingsMessage(pageMessage, tint: DesignTokens.Colors.statusAttention) {
                            Button {
                                self.pageMessage = nil
                            } label: {
                                Image(systemName: "xmark")
                                    .frame(width: 30, height: 30)
                            }
                            .buttonStyle(QuietButtonStyle())
                            .help(String(localized: "关闭"))
                            .accessibilityLabel(String(localized: "关闭"))
                        }
                    }

                    if !extensionsModel.isActive {
                        inactiveCard
                    } else if extensionsModel.extensions.isEmpty {
                        if extensionsModel.scanError == nil {
                            emptyCard
                        }
                    } else {
                        if overview.attention > 0 && filter != .attention {
                            SettingsMessage(
                                ExtensionPresentation.attentionText(count: overview.attention),
                                tint: DesignTokens.Colors.statusAttention,
                                symbol: "exclamationmark.circle.fill"
                            ) {
                                Button {
                                    filter = .attention
                                } label: {
                                    Text(String(localized: "只看需要处理的"))
                                }
                                .controlSize(.small)
                                .buttonStyle(SoftButtonStyle())
                                .fixedSize()
                            }
                        }

                        ExtensionBrowserControls(
                            overview: overview, filter: $filter, query: $query)

                        if visibleRecords.isEmpty {
                            noResultsCard(query: query)
                        } else {
                            LazyVStack(spacing: DesignTokens.Spacing.cardGap) {
                                ForEach(visibleRecords) { record in
                                    extensionCard(for: record)
                                        .equatable()
                                }
                            }
                        }
                    }
                }
            }
        }
        .background(DesignTokens.Colors.canvas)
        .task {
            do {
                _ = try await extensionsModel.prepareExtensionsFolder()
            } catch is CancellationError {
            } catch {
                pageMessage = String(localized: "无法准备扩展文件夹：\(error.localizedDescription)")
            }
        }
        .sheet(item: $reviewState) { review in
            ExtensionTrustSheet(
                definition: review.definition,
                isChange: review.isChange,
                isApproving: review.isApproving,
                errorMessage: review.errorMessage,
                isOutdated: review.isOutdated,
                onConfirm: { approve(review) },
                onRecheck: { recheck(review) },
                onCancel: {
                    if reviewState?.isApproving != true {
                        reviewState = nil
                    }
                })
        }
        .alert(item: $pendingAction) { pending in
            let message = pending.action.confirm ?? String(
                localized: "这个动作由「\(pending.name)」执行，结果可能无法撤销。")
            let title = String(localized: "运行「\(pending.action.title)」？")
            let actionButton: Alert.Button
            if pending.action.destructive == true {
                actionButton = .destructive(Text(verbatim: pending.action.title)) {
                    runAction(pending.action, at: pending.source)
                }
            } else {
                actionButton = .default(Text(verbatim: pending.action.title)) {
                    runAction(pending.action, at: pending.source)
                }
            }
            return Alert(
                title: Text(verbatim: title),
                message: Text(verbatim: message),
                primaryButton: actionButton,
                secondaryButton: .cancel(Text(String(localized: "取消"))))
        }
    }

    private var pageActions: some View {
        HStack(spacing: DesignTokens.Spacing.x2) {
            Button(action: createExampleExtension) {
                Label(String(localized: "新建示例扩展"), systemImage: "plus")
                    .frame(height: 22)
            }
            .controlSize(.small)
            .buttonStyle(SoftButtonStyle())
            .frame(height: 30)
            .disabled(isCreatingExample)

            Button(action: openExtensionsFolder) {
                Label(String(localized: "打开扩展文件夹"), systemImage: "folder")
                    .frame(height: 22)
            }
            .controlSize(.small)
            .buttonStyle(SoftButtonStyle())
            .frame(height: 30)

            Button(action: reloadExtensions) {
                HStack(spacing: DesignTokens.Spacing.x1) {
                    if isReloading {
                        BusyIndicator(size: 10, label: String(localized: "正在重新载入"))
                    } else {
                        Image(systemName: "arrow.clockwise")
                            .font(.system(size: 13, weight: .medium))
                    }
                    Text(String(localized: "重新载入"))
                }
                .frame(height: 22)
            }
            .controlSize(.small)
            .buttonStyle(SoftButtonStyle())
            .frame(height: 30)
            .help(String(localized: "重新载入"))
            .accessibilityLabel(String(localized: "重新载入"))
            .disabled(!extensionsModel.isActive || isReloading)

            Button(action: openGuide) {
                Label(String(localized: "制作指南"), systemImage: "book")
                    .frame(height: 22)
            }
            .controlSize(.small)
            .buttonStyle(QuietButtonStyle(isLink: true))
            .frame(height: 30)
        }
        .fixedSize()
    }

    private var inactiveCard: some View {
        DesignCard(selected: false, hoverable: false) {
            CardHeaderRow(String(localized: "扩展"), symbol: "puzzlepiece.extension")
        } content: {
            VStack(spacing: DesignTokens.Spacing.x3) {
                EmptyStateView(
                    symbol: "puzzlepiece.extension",
                    title: String(localized: "扩展已关闭"),
                    message: String(
                        localized: "「扩展」模块关闭时不会扫描或运行任何扩展；信任、启用与菜单栏显示的选择都会保留。"))
                Button {
                    actions.showMainWindow(.settings)
                } label: {
                    Text(String(localized: "打开设置"))
                        .frame(height: 22)
                }
                .controlSize(.small)
                .buttonStyle(PrimaryButtonStyle())
                .fixedSize()
            }
        }
    }

    private var emptyCard: some View {
        DesignCard(selected: false, hoverable: false) {
            CardHeaderRow(String(localized: "扩展"), symbol: "puzzlepiece.extension")
        } content: {
            VStack(spacing: DesignTokens.Spacing.x3) {
                EmptyStateView(
                    symbol: "puzzlepiece.extension",
                    title: String(localized: "还没有扩展"),
                    message: String(
                        localized: "扩展是你自己编写的小程序，用什么语言都可以。清晏以你的用户权限定时运行它，读取它输出的 JSON，再用清晏的卡片显示结果。"))
                HStack(spacing: DesignTokens.Spacing.x2) {
                    Button(action: createExampleExtension) {
                        Text(String(localized: "新建示例扩展"))
                            .frame(height: 22)
                    }
                    .controlSize(.small)
                    .buttonStyle(PrimaryButtonStyle())
                    .fixedSize()
                    .disabled(isCreatingExample)

                    Button(action: openGuide) {
                        Text(String(localized: "制作指南"))
                            .frame(height: 22)
                    }
                    .controlSize(.small)
                    .buttonStyle(SoftButtonStyle())
                    .fixedSize()
                }
                .frame(maxWidth: .infinity)
            }
        }
    }

    private func noResultsCard(query searchQuery: String) -> some View {
        let searchTerm = searchQuery.trimmingCharacters(in: .whitespacesAndNewlines)
        let message = searchTerm.isEmpty
            ? String(localized: "当前筛选下没有扩展。")
            : String(localized: "没有扩展的名称、id、文件夹或作者包含「\(searchTerm)」。")

        return DesignCard(selected: false, hoverable: false) {
            CardHeaderRow(String(localized: "扩展"), symbol: "magnifyingglass")
        } content: {
            VStack(spacing: DesignTokens.Spacing.x3) {
                EmptyStateView(
                    symbol: "magnifyingglass",
                    title: String(localized: "没有符合条件的扩展"),
                    message: message)
                Button {
                    query = ""
                    filter = .all
                } label: {
                    Text(String(localized: "清除搜索和筛选"))
                        .frame(height: 22)
                }
                .controlSize(.small)
                .buttonStyle(SoftButtonStyle())
                .fixedSize()
            }
        }
    }

    private func extensionCard(for record: ExtensionRecord) -> ExtensionCard {
        ExtensionCard(
            record: record,
            isBusy: busy.contains(record.id),
            message: messages[record.id],
            actions: ExtensionCardActions(
                review: { review(record) },
                setEnabled: { setEnabled($0, for: record) },
                runNow: { runNow(record) },
                setInPanel: { setInPanel($0, for: record) },
                revealInFinder: {
                    NSWorkspace.shared.activateFileViewerSelecting([record.candidate.directory])
                },
                performAction: { performAction($0, for: record) },
                dismissMessage: { messages[record.id] = nil }))
    }

    private func review(_ record: ExtensionRecord) {
        let isChange: Bool
        switch record.state {
        case .untrusted:
            isChange = false
        case .changed:
            isChange = true
        default:
            return
        }
        guard let definition = record.candidate.definition else { return }

        reviewState = ExtensionReview(
            id: UUID(), definition: definition, isChange: isChange,
            isApproving: false, errorMessage: nil, isOutdated: false)
    }

    private func approve(_ presented: ExtensionReview) {
        guard var current = reviewState,
              current.id == presented.id,
              !current.isApproving
        else { return }

        current.isApproving = true
        current.errorMessage = nil
        reviewState = current

        Task { @MainActor in
            do {
                try await extensionsModel.approve(presented.definition)
                if reviewState?.id == presented.id {
                    reviewState = nil
                }
            } catch is CancellationError {
                updateReview(presented.id) { $0.isApproving = false }
            } catch {
                updateReview(presented.id) {
                    $0.isApproving = false
                    $0.errorMessage = error.localizedDescription
                    if let modelError = error as? ExtensionsModelError,
                       case .confirmationOutdated = modelError
                    {
                        $0.isOutdated = true
                    }
                }
            }
        }
    }

    private func recheck(_ presented: ExtensionReview) {
        guard let record = extensionsModel.extensions.first(where: {
            $0.candidate.source.standardizedFileURL.path
                == presented.definition.source.standardizedFileURL.path
        }) else {
            updateReview(presented.id) {
                $0.errorMessage = String(
                    localized: "这个扩展现在不需要确认或无法载入，请关闭后查看卡片。")
            }
            return
        }

        let isChange: Bool
        switch record.state {
        case .untrusted:
            isChange = false
        case .changed:
            isChange = true
        default:
            updateReview(presented.id) {
                $0.errorMessage = String(
                    localized: "这个扩展现在不需要确认或无法载入，请关闭后查看卡片。")
            }
            return
        }

        guard let definition = record.candidate.definition else {
            updateReview(presented.id) {
                $0.errorMessage = String(
                    localized: "这个扩展现在不需要确认或无法载入，请关闭后查看卡片。")
            }
            return
        }

        guard let current = reviewState, current.id == presented.id else { return }
        reviewState = ExtensionReview(
            id: current.id, definition: definition, isChange: isChange,
            isApproving: false, errorMessage: nil, isOutdated: false)
    }

    private func updateReview(_ id: UUID, _ update: (inout ExtensionReview) -> Void) {
        guard var current = reviewState, current.id == id else { return }
        update(&current)
        reviewState = current
    }

    private func setEnabled(_ value: Bool, for record: ExtensionRecord) {
        switch (record.state, value) {
        case (.disabled, true), (.enabled(_), false):
            break
        default:
            return
        }

        let source = record.candidate.source
        performCardOperation(at: source) {
            try await extensionsModel.setEnabled(value, at: source)
        }
    }

    private func runNow(_ record: ExtensionRecord) {
        let source = record.candidate.source
        performCardOperation(at: source) {
            _ = try await extensionsModel.runNow(at: source)
        }
    }

    private func setInPanel(_ value: Bool, for record: ExtensionRecord) {
        do {
            try extensionsModel.setIncludedInPanel(value, at: record.candidate.source)
            messages[record.id] = nil
        } catch {
            messages[record.id] = error.localizedDescription
        }
    }

    private func performAction(_ action: ExtensionOutputAction, for record: ExtensionRecord) {
        let source = record.candidate.source
        guard action.confirm != nil || action.destructive == true else {
            runAction(action, at: source)
            return
        }

        pendingAction = PendingExtensionAction(
            source: source,
            name: ExtensionPresentation.displayName(of: record.candidate),
            action: action)
    }

    private func runAction(_ action: ExtensionOutputAction, at source: URL) {
        performCardOperation(at: source) {
            _ = try await extensionsModel.runAction(action, at: source)
        }
    }

    private func performCardOperation(
        at source: URL,
        operation: @escaping @MainActor () async throws -> Void
    ) {
        guard !busy.contains(source) else { return }
        Task { @MainActor in
            busy.insert(source)
            defer { busy.remove(source) }
            do {
                try await operation()
                messages[source] = nil
            } catch is CancellationError {
            } catch {
                messages[source] = error.localizedDescription
            }
        }
    }

    private func reloadExtensions() {
        guard extensionsModel.isActive, !isReloading else { return }
        isReloading = true
        Task { @MainActor in
            defer { isReloading = false }
            await extensionsModel.reload()
        }
    }

    private func createExampleExtension() {
        guard !isCreatingExample else { return }
        isCreatingExample = true
        Task { @MainActor in
            defer { isCreatingExample = false }
            do {
                _ = try await extensionsModel.createExampleExtension()
                pageMessage = nil
            } catch is CancellationError {
            } catch {
                pageMessage = error.localizedDescription
            }
        }
    }

    private func openExtensionsFolder() {
        Task { @MainActor in
            do {
                let url = try await extensionsModel.prepareExtensionsFolder()
                guard NSWorkspace.shared.open(url) else {
                    pageMessage = String(localized: "无法打开扩展文件夹。")
                    return
                }
                pageMessage = nil
            } catch is CancellationError {
            } catch {
                pageMessage = String(localized: "无法打开扩展文件夹：\(error.localizedDescription)")
            }
        }
    }

    private func openGuide() {
        guard NSWorkspace.shared.open(ExtensionPresentation.guideURL) else {
            pageMessage = String(localized: "无法打开扩展制作指南。")
            return
        }
        pageMessage = nil
    }
}

private struct ExtensionBrowserControls: View {
    let overview: ExtensionOverview
    @Binding var filter: ExtensionFilter
    @Binding var query: String

    var body: some View {
        let options = ExtensionFilter.allCases.map {
            SegmentedControl<ExtensionFilter>.Option(
                ExtensionPresentation.filterTitle($0, count: overview.count(for: $0)),
                value: $0)
        }
        let filters = SegmentedControl(
            String(localized: "按状态筛选"), options: options, selection: $filter)
            .fixedSize(horizontal: true, vertical: false)

        VStack(alignment: .leading, spacing: DesignTokens.Spacing.x2) {
            ViewThatFits(in: .horizontal) {
                HStack(spacing: DesignTokens.Spacing.x2) {
                    filters
                    Spacer(minLength: DesignTokens.Spacing.x2)
                    ExtensionSearchField(query: $query)
                }
                VStack(alignment: .leading, spacing: DesignTokens.Spacing.x2) {
                    filters
                    ExtensionSearchField(query: $query)
                }
            }

            if let text = ExtensionPresentation.overviewText(overview) {
                Text(verbatim: text)
                    .font(DesignTokens.TypeSize.metadataFont)
                    .foregroundStyle(DesignTokens.Colors.textTertiary)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
    }
}

private struct ExtensionSearchField: View {
    @Binding var query: String

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: DesignTokens.Corner.control, style: .continuous)
        HStack(spacing: DesignTokens.Spacing.x2) {
            Image(systemName: "magnifyingglass")
                .font(DesignTokens.TypeSize.metadataFont)
                .foregroundStyle(DesignTokens.Colors.textTertiary)
                .accessibilityHidden(true)
            TextField("", text: $query, prompt: Text("搜索名称、id 或作者"))
                .textFieldStyle(.plain)
                .accessibilityLabel(String(localized: "搜索扩展"))
            if !query.isEmpty {
                Button {
                    query = ""
                } label: {
                    Image(systemName: "xmark.circle.fill")
                        .foregroundStyle(DesignTokens.Colors.textTertiary)
                }
                .buttonStyle(.plain)
                .help(String(localized: "清除搜索"))
                .accessibilityLabel(String(localized: "清除搜索"))
            }
        }
        .padding(.horizontal, DesignTokens.Spacing.x3)
        .frame(width: 220, height: 30)
        .background(shape.fill(DesignTokens.Colors.hoverFill))
        .overlay(shape.strokeBorder(DesignTokens.Colors.hairline, lineWidth: 1).allowsHitTesting(false))
    }
}
