import HalcyonCore
import HalcyonUI
import SwiftUI

@MainActor
final class DailyToolsViewModel: ObservableObject {
    @Published private(set) var states: [DailyTool: DailyToolState]
    @Published private(set) var pendingTools: Set<DailyTool> = []
    @Published private(set) var errors: [DailyTool: String] = [:]
    @Published private(set) var observationError: String?
    private var observationID: UUID?
    private var operations: [DailyTool: Task<Void, Never>] = [:]
    private var operationIDs: [DailyTool: UUID] = [:]

    /// Initial states, when supplied by a host, must be actual backend readback snapshots.
    init(states: [DailyTool: DailyToolState] = [:]) { self.states = states }

    func observe(_ service: any DailyToolsService) async {
        let id = UUID()
        observationID = id
        states = [:]
        observationError = nil
        for await snapshot in service.states {
            guard !Task.isCancelled, observationID == id else { return }
            states = snapshot
        }
        guard !Task.isCancelled, observationID == id else { return }
        // A terminal unavailable snapshot is a valid default backend, not a dead connection.
        let unavailableOnly = DailyTool.allCases.allSatisfy {
            if case .unavailable? = states[$0] { true } else { false }
        }
        if !unavailableOnly {
            observationError = String(localized: "工具状态更新已中断，请重新进入本页后再试。")
        }
    }

    @discardableResult
    func change(
        _ tool: DailyTool, active: Bool, until: Date?, service: any DailyToolsService
    ) -> Task<Void, Never>? {
        guard service.availability == .ready, observationError == nil,
            !pendingTools.contains(tool), let state = states[tool]
        else { return nil }
        if case .unavailable = state { return nil }
        let id = UUID()
        operationIDs[tool] = id
        pendingTools.insert(tool)
        errors[tool] = nil
        let work = Task { [weak self] in
            guard let self else { return }
            defer {
                if operationIDs[tool] == id {
                    operations[tool] = nil
                    operationIDs[tool] = nil
                    pendingTools.remove(tool)
                }
            }
            do {
                try Task.checkCancellation()
                if active {
                    try await service.activate(tool, until: until)
                } else {
                    try await service.deactivate(tool)
                }
                // No optimistic mutation: only the observed service stream changes `states`.
            } catch {
                guard !Task.isCancelled, operationIDs[tool] == id else { return }
                errors[tool] = error.localizedDescription
            }
        }
        operations[tool] = work
        return work
    }

    func stop() {
        observationID = nil
        for task in operations.values { task.cancel() }
        operations.removeAll()
        operationIDs.removeAll()
        pendingTools.removeAll()
    }

    deinit { for task in operations.values { task.cancel() } }
}

extension DailyTool {
    var title: String {
        switch self {
        case .keepAwake: String(localized: "保持唤醒")
        case .hideDesktopIcons: String(localized: "隐藏桌面图标")
        case .showHiddenFiles: String(localized: "显示隐藏文件")
        }
    }

    var detail: String {
        switch self {
        case .keepAwake: String(localized: "在所选时长内阻止系统因闲置而睡眠，不改变合盖行为。")
        case .hideDesktopIcons: String(localized: "暂时隐藏桌面文件图标，不移动或删除文件。")
        case .showHiddenFiles: String(localized: "在访达中显示隐藏文件，不更改文件属性。")
        }
    }

    var symbol: String {
        switch self {
        case .keepAwake: "cup.and.saucer"
        case .hideDesktopIcons: "desktopcomputer"
        case .showHiddenFiles: "eye"
        }
    }
}

enum KeepAwakeDuration: Int, CaseIterable, Identifiable {
    case fifteenMinutes = 15, thirtyMinutes = 30, oneHour = 60, untilQuit = 0
    var id: Self { self }

    var title: String {
        switch self {
        case .fifteenMinutes: String(localized: "15 分钟")
        case .thirtyMinutes: String(localized: "30 分钟")
        case .oneHour: String(localized: "1 小时")
        case .untilQuit: String(localized: "直到退出清晏")
        }
    }

    func deadline(from date: Date) -> Date? {
        self == .untilQuit ? nil : date.addingTimeInterval(Double(rawValue) * 60)
    }
}

struct DailyToolsView: View {
    @Environment(\.dailyToolsService) private var service
    @StateObject private var model: DailyToolsViewModel

    init(model: DailyToolsViewModel = DailyToolsViewModel()) {
        _model = StateObject(wrappedValue: model)
    }

    var body: some View {
        DailyToolsContent(model: model)
            .task { await model.observe(service) }
            .onDisappear { model.stop() }
    }
}

/// Shared presentation; the page owns observation and hosts can supply completed readback.
struct DailyToolsContent: View {
    @Environment(\.dailyToolsService) private var service
    @ObservedObject var model: DailyToolsViewModel
    @State private var duration: KeepAwakeDuration = .oneHour

    var body: some View {
        ScrollView {
            PageScaffold(
                title: String(localized: "日常工具"),
                subtitle: String(localized: "临时调整，只以系统实际回读的状态为准。")
            ) {
                VStack(alignment: .leading, spacing: DesignTokens.Spacing.cardGap) {
                    DesignCard(hoverable: false) {
                        CardHeaderRow(String(localized: "系统小工具"), symbol: "wrench.and.screwdriver") {
                            StatusCapsule(title: service.availability.statusTitle, color: service.availability.statusColor)
                        }
                    } content: {
                        VStack(alignment: .leading, spacing: 0) {
                            ForEach(Array(DailyTool.allCases.enumerated()), id: \.element) { index, tool in
                                if index > 0 { Divider().overlay(DesignTokens.Colors.hairline) }
                                toolRow(tool)
                            }
                        }
                    }
                    if let error = model.observationError {
                        Label(error, systemImage: "exclamationmark.triangle")
                            .font(DesignTokens.TypeSize.bodyFont)
                            .foregroundStyle(DesignTokens.Colors.statusAttention)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                    Text("清晏退出时恢复本应用做过的更改，不覆盖其他应用或你自行做出的后续更改。")
                        .font(DesignTokens.TypeSize.bodyFont)
                        .foregroundStyle(DesignTokens.Colors.textSecondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
                .frame(maxWidth: DesignTokens.Layout.formMaxWidth, alignment: .leading)
            }
        }
        .background(DesignTokens.Colors.canvas)
    }

    private func toolRow(_ tool: DailyTool) -> some View {
        HStack(alignment: .top, spacing: 12) {
            Image(systemName: tool.symbol)
                .font(.system(size: 16))
                .foregroundStyle(DesignTokens.Colors.textSecondary)
                .frame(width: 28, height: 24)
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 8) {
                Text(tool.title)
                    .font(DesignTokens.TypeSize.cardTitleFont)
                    .foregroundStyle(DesignTokens.Colors.textPrimary)
                Text(tool.detail)
                    .font(DesignTokens.TypeSize.bodyFont)
                    .foregroundStyle(DesignTokens.Colors.textSecondary)
                Text(statusText(tool))
                    .font(DesignTokens.TypeSize.metadataFont.monospacedDigit())
                    .foregroundStyle(statusColor(tool))
                    .fixedSize(horizontal: false, vertical: true)
                if tool == .keepAwake {
                    HStack(spacing: 8) {
                        Text("唤醒时长")
                            .foregroundStyle(DesignTokens.Colors.textSecondary)
                            .accessibilityHidden(true)
                        SelectMenu(
                            String(localized: "唤醒时长"),
                            selection: $duration,
                            options: KeepAwakeDuration.allCases.map { .init($0.title, value: $0) })
                            .controlSize(.small)
                            .frame(maxWidth: .infinity, alignment: .leading)
                    }
                    .frame(maxWidth: 260, alignment: .leading)
                    .disabled(isDisabled(tool) || isActive(tool))
                    if isActive(tool) {
                        Text("关闭后可重新选择时长。")
                            .font(DesignTokens.TypeSize.metadataFont)
                            .foregroundStyle(DesignTokens.Colors.textSecondary)
                    }
                }
                if let error = model.errors[tool] {
                    Label(error, systemImage: "exclamationmark.triangle")
                        .font(DesignTokens.TypeSize.bodyFont)
                        .foregroundStyle(DesignTokens.Colors.statusAttention)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            VStack(spacing: 8) {
                Toggle(tool.title, isOn: Binding(
                    get: { isActive(tool) },
                    set: { active in
                        model.change(
                            tool, active: active,
                            until: tool == .keepAwake ? duration.deadline(from: Date()) : nil,
                            service: service)
                    }))
                    .toggleStyle(.switch)
                    .labelsHidden()
                    .disabled(isDisabled(tool))
                    .accessibilityValue(statusText(tool))
                    .help(statusText(tool))
                if model.pendingTools.contains(tool) {
                    ProgressView().controlSize(.small)
                        .accessibilityLabel("正在处理工具请求")
                }
            }
        }
        .padding(.vertical, 16)
    }

    private func isActive(_ tool: DailyTool) -> Bool {
        if case .active? = model.states[tool] { return true }
        return false
    }

    private func isDisabled(_ tool: DailyTool) -> Bool {
        guard service.availability == .ready, model.observationError == nil,
            !model.pendingTools.contains(tool), let state = model.states[tool]
        else { return true }
        if case .unavailable = state { return true }
        return false
    }

    private func statusText(_ tool: DailyTool) -> String {
        if service.availability != .ready { return service.availability.statusDetail }
        guard let state = model.states[tool] else {
            return String(localized: "正在读取状态")
        }
        switch state {
        case .unavailable(let reason): return reason
        case .inactive: return String(localized: "已关闭")
        case .active(let until):
            if let until {
                return String(localized: "已启用，至 \(until.formatted(date: .abbreviated, time: .shortened))")
            }
            return String(localized: "已启用，退出清晏时恢复")
        case .failed(let message): return String(localized: "操作失败：\(message)")
        }
    }

    private func statusColor(_ tool: DailyTool) -> Color {
        if case .failed? = model.states[tool] { return DesignTokens.Colors.statusAttention }
        return DesignTokens.Colors.textSecondary
    }
}
