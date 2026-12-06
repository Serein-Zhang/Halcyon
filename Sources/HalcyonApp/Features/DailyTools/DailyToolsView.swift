import HalcyonCore
import HalcyonPlatform
import HalcyonUI
import SwiftUI

extension DailyTool {
    var title: String {
        switch self {
        case .keepAwake: String(localized: "保持唤醒")
        case .hideDesktopIcons: String(localized: "隐藏桌面图标")
        case .cleanKeyboard: String(localized: "键盘清洁")
        }
    }

    var detail: String {
        switch self {
        case .keepAwake:
            String(localized: "仅防止因闲置导致的睡眠；合盖、从菜单选择睡眠或电量过低时仍可能睡眠。显示器模式不会点亮已熄灭的屏幕。")
        case .hideDesktopIcons:
            String(localized: "临时关闭系统设置里的「在桌面上显示项目」，动态和视频壁纸照常播放；不移动文件，也不重启访达。结束、到时或退出清晏时恢复原设置；清晏意外退出时，下次打开会自动恢复。")
        case .cleanKeyboard:
            String(localized: "暂时屏蔽键盘按键，时长可选 10 秒到 10 分钟；鼠标仍可操作，随时可点「停止」。到时自动解除，退出清晏时立即结束。")
        }
    }
    var compactHint: String {
        switch self {
        case .keepAwake:
            String(localized: "合盖、从菜单选择睡眠或电量过低时仍可能睡眠。")
        case .hideDesktopIcons:
            String(localized: "只隐藏桌面项目，不移动文件；停止、到时或退出清晏时恢复原设置。")
        case .cleanKeyboard:
            String(localized: "暂时屏蔽键盘按键；鼠标仍可用，点「停止」可提前结束，到时或退出清晏时自动解除。")
        }
    }

    var symbol: String {
        switch self {
        case .keepAwake: "cup.and.saucer"
        case .hideDesktopIcons: "desktopcomputer"
        case .cleanKeyboard: "keyboard"
        }
    }
    var deactivationTitle: String {
        switch self {
        case .keepAwake: String(localized: "关闭保持唤醒")
        case .hideDesktopIcons: String(localized: "显示桌面图标")
        case .cleanKeyboard: String(localized: "停止")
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
        case .oneHour: String(localized: "60 分钟")
        case .untilQuit: String(localized: "直到我关闭")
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
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.dailyToolsService) private var service
    @ObservedObject var model: DailyToolsViewModel
    let now: () -> Date

    @State private var awakeMode: KeepAwakeMode = .system
    @State private var awakeDuration: KeepAwakeDuration = .oneHour
    @State private var desktopDuration: KeepAwakeDuration = .oneHour
    @State private var confirmation: DailyToolsConfirmation?
    @AppStorage(DailyToolsPreferences.keyboardCleaningSecondsKey)
    private var keyboardCleaningSeconds = KeyboardCleaningDuration.standard
    @FocusState private var focusedTool: DailyTool?

    init(model: DailyToolsViewModel, now: @escaping () -> Date = Date.init) {
        _model = ObservedObject(wrappedValue: model)
        self.now = now
    }

    private var orderedTools: [DailyTool] {
        let active = DailyTool.allCases.filter(isObservedActive)
        return active + DailyTool.allCases.filter { !isObservedActive($0) }
    }

    private var hasActiveTools: Bool {
        DailyTool.allCases.contains(where: isObservedActive)
    }

    private var repeatedUnavailableReasons: [String] {
        var reasons: [String] = []
        if model.observationError == nil {
            reasons.append(contentsOf: DailyTool.allCases.compactMap { tool in
                guard case .unavailable(let reason, nil)? = model.states[tool] else { return nil }
                return reason
            })
        }
        for action in DailyToolsActionGroup.allCases.flatMap(\.actions) {
            if case .unavailable(let reason, nil) = actionAvailability(action) {
                reasons.append(reason)
            }
        }
        var counts: [String: Int] = [:]
        for reason in reasons { counts[reason, default: 0] += 1 }
        var seen = Set<String>()
        return reasons.filter { counts[$0, default: 0] > 1 && seen.insert($0).inserted }
    }

    private var pageStatusWarnings: [String] {
        var warnings: [String] = []
        if let observationError = model.observationError {
            warnings.append(observationError)
        } else if model.states.isEmpty, service.availability != .ready {
            warnings.append(service.availability.statusDetail)
        }
        for reason in repeatedUnavailableReasons where !warnings.contains(reason) {
            warnings.append(reason)
        }
        return warnings
    }


    var body: some View {
        ScrollView {
            PageScaffold(
                title: String(localized: "日常工具"),
                subtitle: String(localized: "持续工具在停止、到时或退出清晏时恢复原状；即时操作不会自动撤销，剪贴板改动可在 2 分钟内撤销。")
            ) {
                VStack(alignment: .leading, spacing: DesignTokens.Spacing.cardGap) {
                    ForEach(pageStatusWarnings, id: \.self) { warning in
                        Label(warning, systemImage: "exclamationmark.triangle")
                            .font(DesignTokens.TypeSize.bodyFont)
                            .foregroundStyle(DesignTokens.Colors.statusAttention)
                            .fixedSize(horizontal: false, vertical: true)
                    }

                    sectionHeading(
                        hasActiveTools ? String(localized: "正在生效") : String(localized: "持续工具"))
                    ForEach(orderedTools, id: \.self) { tool in
                        if hasActiveTools,
                            tool == orderedTools.first(where: { !isObservedActive($0) })
                        {
                            sectionHeading(String(localized: "其他工具"))
                        }
                        toolCard(tool)
                    }

                    sectionHeading(String(localized: "即时操作"))
                        .padding(.top, DesignTokens.Spacing.x2)
                    ForEach(DailyToolsActionGroup.allCases) { group in
                        actionSection(group)
                    }
                }
                .frame(maxWidth: DesignTokens.Layout.formMaxWidth, alignment: .leading)
            }
        }
        .background(DesignTokens.Colors.canvas)
        .sheet(item: $confirmation) { presented in
            switch presented {
            case .eject:
                DailyToolsEjectConfirmation(
                    canConfirm: isActionAvailable(.ejectExternalDisks) && model.pendingAction == nil,
                    confirm: {
                        confirmation = nil
                        model.perform(
                            DailyToolActionRequest(.ejectExternalDisks), service: service)
                    },
                    cancel: { confirmation = nil })
            case .quitApplications(let applications):
                DailyToolsQuitConfirmation(
                    applications: applications,
                    canConfirm: !applications.isEmpty
                        && isActionAvailable(.quitApplications) && model.pendingAction == nil,
                    confirm: {
                        confirmation = nil
                        model.perform(
                            DailyToolActionRequest(
                                .quitApplications, confirmedApplications: applications),
                            service: service)
                    },
                    cancel: { confirmation = nil })
            }
        }
    }

    private func sectionHeading(_ title: String) -> some View {
        Text(title)
            .font(DesignTokens.TypeSize.cardTitleFont)
            .foregroundStyle(DesignTokens.Colors.textSecondary)
            .accessibilityAddTraits(.isHeader)
    }

    private func toolCard(_ tool: DailyTool) -> some View {
        DesignCard(hoverable: false) {
            CardHeaderRow(tool.title, symbol: tool.symbol) {
                StatusCapsule(title: statusTitle(tool), color: statusColor(tool))
                    .accessibilityElement(children: .ignore)
                    .accessibilityLabel(statusTitle(tool))
            }
            .help(tool.detail)
        } content: {
            VStack(alignment: .leading, spacing: DesignTokens.Spacing.x2) {
                if isObservedActive(tool),
                    case .active(let effect, let until)? = model.states[tool]
                {
                    activeReadout(tool, effect: effect, until: until)
                }
                Text(tool.compactHint)
                    .font(DesignTokens.TypeSize.metadataFont)
                    .foregroundStyle(DesignTokens.Colors.textSecondary)
                    .fixedSize(horizontal: false, vertical: true)

                if let detail = stateDetail(tool) {
                    Label(detail, systemImage: "exclamationmark.circle")
                        .font(DesignTokens.TypeSize.bodyFont)
                        .foregroundStyle(DesignTokens.Colors.statusAttention)
                        .fixedSize(horizontal: false, vertical: true)
                }
                if case .unavailable(_, let permission?)? = model.states[tool] {
                    permissionLink(permission)
                }
                if let error = model.errors[tool] {
                    Label(error, systemImage: "exclamationmark.triangle")
                        .font(DesignTokens.TypeSize.bodyFont)
                        .foregroundStyle(DesignTokens.Colors.statusAttention)
                        .fixedSize(horizontal: false, vertical: true)
                }

                if !canRestore(tool) {
                    toolOptions(tool)
                        .disabled(!canRequest(tool) || model.pendingTools.contains(tool))
                }

                HStack {
                    Spacer(minLength: 0)
                    Button {
                        guard !model.pendingTools.contains(tool), canRequest(tool) else { return }
                        let restoring = canRestore(tool)
                        let deadline: Date?
                        switch tool {
                        case .keepAwake: deadline = awakeDuration.deadline(from: now())
                        case .hideDesktopIcons: deadline = desktopDuration.deadline(from: now())
                        case .cleanKeyboard:
                            deadline = now().addingTimeInterval(
                                KeyboardCleaningDuration.clamped(keyboardCleaningSeconds))
                        }
                        model.change(
                            tool, active: !restoring, until: restoring ? nil : deadline,
                            service: service, mode: awakeMode)
                    } label: {
                        Text(toolButtonTitle(tool))
                    }
                    .buttonStyle(SoftButtonStyle())
                    .disabled(!canRequest(tool))
                    .focused($focusedTool, equals: tool)
                    .accessibilityLabel(toolButtonAccessibilityLabel(tool))
                    .accessibilityValue(statusTitle(tool))
                    .accessibilityHint(
                        model.pendingTools.contains(tool)
                            ? String(localized: "请求正在处理，请等待实际回读。") + " " + tool.detail
                            : tool.detail)
                }
            }
        }
    }

    @ViewBuilder
    private func activeReadout(
        _ tool: DailyTool, effect: DailyToolEffect, until: Date?
    ) -> some View {
        VStack(alignment: .leading, spacing: DesignTokens.Spacing.x1) {
            if case .keepAwake(let mode) = effect {
                Text(mode == .system ? String(localized: "仅系统") : String(localized: "系统与显示器"))
                    .font(DesignTokens.TypeSize.bodyFont)
                    .foregroundStyle(DesignTokens.Colors.textSecondary)
            }
            if let until {
                DailyToolsCountdown(deadline: until, now: now)
            } else {
                Text(
                    tool == .cleanKeyboard
                        ? String(localized: "剩余时间未知")
                        : String(localized: "直到我关闭"))
                    .font(DesignTokens.TypeSize.cardReadoutFont)
                    .foregroundStyle(DesignTokens.Colors.textPrimary)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
    }

    @ViewBuilder
    private func toolOptions(_ tool: DailyTool) -> some View {
        switch tool {
        case .keepAwake:
            VStack(alignment: .leading, spacing: DesignTokens.Spacing.x2) {
                Text(String(localized: "唤醒范围"))
                    .font(DesignTokens.TypeSize.metadataFont)
                    .foregroundStyle(DesignTokens.Colors.textSecondary)
                SegmentedControl(
                    String(localized: "唤醒范围"),
                    options: [
                        .init(String(localized: "仅系统"), value: .system),
                        .init(String(localized: "系统与显示器"), value: .display),
                    ],
                    selection: $awakeMode)
                    .frame(maxWidth: 320)
                durationOption(String(localized: "唤醒时长"), selection: $awakeDuration)
            }
        case .hideDesktopIcons:
            durationOption(String(localized: "隐藏时长"), selection: $desktopDuration)
        case .cleanKeyboard:
            KeyboardCleaningDurationPicker(seconds: $keyboardCleaningSeconds)
        }
    }

    private func durationOption(
        _ title: String, selection: Binding<KeepAwakeDuration>
    ) -> some View {
        HStack(spacing: DesignTokens.Spacing.x2) {
            Text(title)
                .font(DesignTokens.TypeSize.metadataFont)
                .foregroundStyle(DesignTokens.Colors.textSecondary)
                .accessibilityHidden(true)
            SelectMenu(
                title, selection: selection,
                options: KeepAwakeDuration.allCases.map { .init($0.title, value: $0) })
                .controlSize(.small)
                .frame(maxWidth: 180)
        }
    }

    private func isObservedActive(_ tool: DailyTool) -> Bool {
        guard model.observationError == nil else { return false }
        if case .active? = model.states[tool] { return true }
        return false
    }

    private func canRestore(_ tool: DailyTool) -> Bool {
        model.states[tool]?.canRestore == true
    }

    private func canRequest(_ tool: DailyTool) -> Bool {
        if canRestore(tool) { return true }
        guard service.availability == .ready, model.observationError == nil,
            let state = model.states[tool]
        else { return false }
        switch state {
        case .inactive, .failed: return true
        case .active, .unavailable: return false
        }
    }

    private func statusTitle(_ tool: DailyTool) -> String {
        if model.observationError != nil { return String(localized: "状态未知") }
        guard let state = model.states[tool] else { return String(localized: "正在读取") }
        switch state {
        case .active: return String(localized: "生效中")
        case .inactive: return String(localized: "未启用")
        case .unavailable: return String(localized: "不可用")
        case .failed: return String(localized: "状态未知")
        }
    }

    private func statusColor(_ tool: DailyTool) -> Color {
        if model.observationError != nil { return DesignTokens.Colors.statusAttention }
        switch model.states[tool] {
        case .active?: return DesignTokens.Colors.accentText
        case .failed?: return DesignTokens.Colors.statusAttention
        case .unavailable(_, .some)?: return DesignTokens.Colors.statusAttention
        default: return DesignTokens.Colors.textSecondary
        }
    }

    private func stateDetail(_ tool: DailyTool) -> String? {
        if model.observationError != nil { return nil }
        guard let state = model.states[tool] else {
            guard service.availability != .ready else { return nil }
            let reason = service.availability.statusDetail
            return pageStatusWarnings.contains(reason) ? nil : reason
        }
        switch state {
        case .unavailable(let reason, let permission):
            return permission == nil && pageStatusWarnings.contains(reason) ? nil : reason
        case .failed(let message, _): return String(localized: "操作失败：\(message)")
        case .inactive, .active: return nil
        }
    }

    private func toolButtonTitle(_ tool: DailyTool) -> String {
        if model.pendingTools.contains(tool) { return String(localized: "处理中…") }
        if canRestore(tool) { return tool.deactivationTitle }
        if case .failed? = model.states[tool] { return String(localized: "重试启用") }
        return String(localized: "启用")
    }

    private func toolButtonAccessibilityLabel(_ tool: DailyTool) -> String {
        let action = toolButtonTitle(tool)
        if canRestore(tool), !model.pendingTools.contains(tool), tool != .cleanKeyboard {
            return action
        }
        return String(localized: "\(action) \(tool.title)")
    }

    private func actionSection(_ group: DailyToolsActionGroup) -> some View {
        VStack(alignment: .leading, spacing: DesignTokens.Spacing.x2) {
            sectionHeading(group.title)
            DesignCard(hoverable: false) {
                VStack(alignment: .leading, spacing: 0) {
                    ForEach(Array(group.actions.enumerated()), id: \.element) { index, action in
                        if index > 0 { HairlineDivider() }
                        actionRow(action)
                            .padding(.vertical, DesignTokens.Spacing.x3)
                    }
                }
            }
        }
    }

    private func actionRow(_ action: DailyToolAction) -> some View {
        VStack(alignment: .leading, spacing: DesignTokens.Spacing.x2) {
            HStack(alignment: .top, spacing: DesignTokens.Spacing.x3) {
                Image(systemName: action.symbol)
                    .foregroundStyle(DesignTokens.Colors.textSecondary)
                    .frame(width: 18, height: 20)
                    .accessibilityHidden(true)
                VStack(alignment: .leading, spacing: DesignTokens.Spacing.x1) {
                    Text(action.title)
                        .font(DesignTokens.TypeSize.bodyFont.weight(.medium))
                        .foregroundStyle(DesignTokens.Colors.textPrimary)
                    Text(action.detail)
                        .font(DesignTokens.TypeSize.bodyFont)
                        .foregroundStyle(DesignTokens.Colors.textSecondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                Button {
                    if action.needsConfirmation {
                        switch action {
                        case .ejectExternalDisks:
                            confirmation = .eject
                        case .quitApplications:
                            confirmation = .quitApplications(DailyQuittableApplications.current())
                        default:
                            break
                        }
                    } else {
                        model.perform(DailyToolActionRequest(action), service: service)
                    }
                } label: {
                    Text(model.pendingAction == action ? String(localized: "处理中…") : String(localized: "执行"))
                }
                .buttonStyle(SoftButtonStyle())
                .disabled(!isActionAvailable(action) || model.pendingAction != nil)
                .accessibilityLabel(String(localized: "执行\(action.title)"))
                .accessibilityValue(
                    model.pendingAction == action ? String(localized: "正在处理") : actionStatus(action))
            }
            actionFeedback(action)
                .padding(.leading, 30)
                .animation(actionFeedbackAnimation, value: model.pendingAction)
                .animation(actionFeedbackAnimation, value: model.actionErrors[action])
                .animation(actionFeedbackAnimation, value: model.actionResults[action])
                .animation(actionFeedbackAnimation, value: model.actionResults[.undoClipboardChange])
                .animation(actionFeedbackAnimation, value: actionAvailability(.undoClipboardChange))
                .animation(actionFeedbackAnimation, value: model.lastClipboardAction)
        }
    }

    private func actionAvailability(_ action: DailyToolAction) -> DailyToolActionAvailability {
        model.actionAvailabilities[action] ?? service.actionAvailability(action)
    }

    private func isActionAvailable(_ action: DailyToolAction) -> Bool {
        actionAvailability(action) == .ready
    }

    private func actionStatus(_ action: DailyToolAction) -> String {
        switch actionAvailability(action) {
        case .ready: return String(localized: "可用")
        case .unavailable(let reason, _): return reason
        }
    }

    @ViewBuilder
    private func actionFeedback(_ action: DailyToolAction) -> some View {
        if case .unavailable(let reason, let permission) = actionAvailability(action) {
            if permission != nil || !pageStatusWarnings.contains(reason) {
                Label(reason, systemImage: "exclamationmark.circle")
                    .font(DesignTokens.TypeSize.bodyFont)
                    .foregroundStyle(DesignTokens.Colors.statusAttention)
                    .fixedSize(horizontal: false, vertical: true)
            }
            if let permission, action != .lockScreen || permission == .accessibility {
                permissionLink(permission)
            }
        }
        if model.pendingAction == action
            || (action == model.lastClipboardAction && model.pendingAction == .undoClipboardChange)
        {
            Text(String(localized: "正在处理，请等待结果。"))
                .font(DesignTokens.TypeSize.metadataFont)
                .foregroundStyle(DesignTokens.Colors.textSecondary)
        } else if let error = model.actionErrors[action] {
            Label(error, systemImage: "exclamationmark.triangle")
                .font(DesignTokens.TypeSize.bodyFont)
                .foregroundStyle(DesignTokens.Colors.statusAttention)
                .fixedSize(horizontal: false, vertical: true)
        } else if let result = actionResultForDisplay(action) {
            if canUndoClipboardChange(for: action, result: result) {
                HStack(alignment: .center, spacing: DesignTokens.Spacing.x2) {
                    actionResult(result, for: action)
                        .transition(.opacity.combined(with: .offset(y: -4)))
                    Spacer(minLength: 0)
                    Button {
                        model.perform(
                            DailyToolActionRequest(.undoClipboardChange), service: service)
                    } label: {
                        Text(String(localized: "撤销"))
                    }
                    .buttonStyle(QuietButtonStyle(isLink: true))
                    .disabled(model.pendingAction != nil)
                    .accessibilityLabel(String(localized: "撤销剪贴板改动"))
                    .accessibilityValue(
                        model.pendingAction == .undoClipboardChange
                            ? String(localized: "正在处理") : actionStatus(.undoClipboardChange))
                    .accessibilityHint(String(localized: "恢复上一次剪贴板操作之前的内容。"))
                    .transition(.opacity.combined(with: .offset(y: -4)))
                }
                .transition(.opacity.combined(with: .offset(y: -4)))
            } else {
                actionResult(result, for: action)
                    .transition(.opacity.combined(with: .offset(y: -4)))
            }
        }
    }

    private var actionFeedbackAnimation: Animation {
        DesignTokens.Motion.animation(for: .standard, reduceMotion: reduceMotion)
    }

    private func actionResultForDisplay(_ action: DailyToolAction) -> DailyToolActionResult? {
        if action == model.lastClipboardAction,
            action == model.restoredClipboardAction,
            let actionResult = model.actionResults[action],
            case .clipboard(_) = actionResult,
            let undoResult = model.actionResults[.undoClipboardChange],
            case .clipboardRestored = undoResult
        {
            return .clipboardRestored
        }
        return model.actionResults[action]
    }

    private func canUndoClipboardChange(
        for action: DailyToolAction, result: DailyToolActionResult
    ) -> Bool {
        guard action == model.lastClipboardAction,
            actionAvailability(.undoClipboardChange) == .ready
        else { return false }
        if case .clipboard(.clearedWithoutBackup) = result { return false }
        if case .clipboard = result { return true }
        return false
    }

    @ViewBuilder
    private func actionResult(_ result: DailyToolActionResult, for action: DailyToolAction) -> some View {
        switch result {
        case .completed where action == .sleepDisplay || action == .startScreenSaver:
            Text(String(localized: "已请求"))
                .font(DesignTokens.TypeSize.metadataFont)
                .foregroundStyle(DesignTokens.Colors.textSecondary)
        case .completed:
            Text(String(localized: "请求已完成。"))
                .font(DesignTokens.TypeSize.metadataFont)
                .foregroundStyle(DesignTokens.Colors.textSecondary)
        case .cancelled:
            Text(String(localized: "已取消，未改动剪贴板。"))
                .font(DesignTokens.TypeSize.bodyFont)
                .foregroundStyle(DesignTokens.Colors.textSecondary)
        case .ejectedExternalDisks(let disks):
            if disks.isEmpty {
                Text(String(localized: "没有可推出的外置磁盘或磁盘映像。"))
                    .font(DesignTokens.TypeSize.bodyFont)
                    .foregroundStyle(DesignTokens.Colors.textSecondary)
            } else {
                ForEach(disks) { disk in
                    switch disk.outcome {
                    case .ejected:
                        Label(String(localized: "\(disk.name)：已推出"), systemImage: "checkmark")
                            .foregroundStyle(DesignTokens.Colors.textSecondary)
                    case .failed(let reason):
                        Label(String(localized: "\(disk.name)：未推出，\(reason)"), systemImage: "exclamationmark.circle")
                            .foregroundStyle(DesignTokens.Colors.statusAttention)
                    }
                }
                .font(DesignTokens.TypeSize.bodyFont)
                .fixedSize(horizontal: false, vertical: true)
            }
        case .clipboard(let change):
            switch change {
            case .pickedColor(let hex):
                HStack(spacing: DesignTokens.Spacing.x1) {
                    RoundedRectangle(cornerRadius: 3)
                        .fill(color(forHex: hex))
                        .frame(width: 14, height: 14)
                        .accessibilityHidden(true)
                    Text(hex)
                        .font(DesignTokens.TypeSize.bodyFont.monospaced())
                        .foregroundStyle(DesignTokens.Colors.textPrimary)
                    Text(String(localized: "已复制"))
                        .font(DesignTokens.TypeSize.bodyFont)
                        .foregroundStyle(DesignTokens.Colors.textSecondary)
                }
                .accessibilityElement(children: .combine)
                .accessibilityLabel(String(localized: "色值 \(hex)，已复制"))
            case .plainText(let characters):
                Text(String(localized: "已转为纯文本，共 \(characters) 个字符。"))
                    .font(DesignTokens.TypeSize.bodyFont)
                    .foregroundStyle(DesignTokens.Colors.textSecondary)
            case .recognizedText(let characters):
                Text(String(localized: "已识别并复制 \(characters) 个字符。"))
                    .font(DesignTokens.TypeSize.bodyFont)
                    .foregroundStyle(DesignTokens.Colors.textSecondary)
            case .cleared:
                Text(String(localized: "剪贴板已清空。"))
                    .font(DesignTokens.TypeSize.bodyFont)
                    .foregroundStyle(DesignTokens.Colors.textSecondary)
            case .clearedWithoutBackup:
                Text(
                    model.actionFeedbacks[action]
                        ?? String(localized: "已清空；敏感内容不保留备份，无法撤销。"))
                    .font(DesignTokens.TypeSize.bodyFont)
                    .foregroundStyle(DesignTokens.Colors.textSecondary)
            }
        case .clipboardRestored:
            Text(String(localized: "已恢复之前的剪贴板内容。"))
                .font(DesignTokens.TypeSize.bodyFont)
                .foregroundStyle(DesignTokens.Colors.textSecondary)
        case .quitApplications(let applications):
            if applications.isEmpty {
                Text(String(localized: "没有需要退出的应用。"))
                    .font(DesignTokens.TypeSize.bodyFont)
                    .foregroundStyle(DesignTokens.Colors.textSecondary)
            } else {
                ForEach(applications) { application in
                    switch application.outcome {
                    case .quit:
                        Label(
                            String(localized: "\(application.name)：已退出"),
                            systemImage: "checkmark")
                            .foregroundStyle(DesignTokens.Colors.textSecondary)
                    case .stillRunning:
                        Label(
                            String(localized: "\(application.name)：仍在运行，可能在等你保存"),
                            systemImage: "exclamationmark.circle")
                            .foregroundStyle(DesignTokens.Colors.statusAttention)
                    case .refused:
                        Label(
                            String(localized: "\(application.name)：系统未送达退出请求"),
                            systemImage: "exclamationmark.circle")
                            .foregroundStyle(DesignTokens.Colors.statusAttention)
                    }
                }
                .font(DesignTokens.TypeSize.bodyFont)
                .fixedSize(horizontal: false, vertical: true)
            }
        }
    }

    private func color(forHex hex: String) -> Color {
        let digits = hex.hasPrefix("#") ? String(hex.dropFirst()) : hex
        guard digits.count == 6, let value = UInt32(digits, radix: 16) else { return .clear }
        return Color(
            red: Double((value >> 16) & 0xFF) / 255,
            green: Double((value >> 8) & 0xFF) / 255,
            blue: Double(value & 0xFF) / 255)
    }

    private func permissionLink(_ permission: DailyToolsPermission) -> some View {
        let title =
            switch permission {
            case .accessibility: String(localized: "打开辅助功能设置")
            case .inputMonitoring: String(localized: "打开输入监控设置")
            }
        return Button {
            SystemPermission(permission).openSettings()
        } label: {
            Label(title, systemImage: "arrow.up.forward.square")
        }
        .buttonStyle(QuietButtonStyle(isLink: true))
        .accessibilityHint(String(localized: "打开系统设置，不会自动请求权限。"))
    }
}
enum DailyToolsConfirmation: Identifiable {
    case eject
    case quitApplications([DailyQuittableApplication])

    var id: String {
        switch self {
        case .eject: return "eject"
        case .quitApplications: return "quitApplications"
        }
    }
}

private struct DailyToolsCountdown: View {
    let deadline: Date
    let now: () -> Date
    @Environment(\.surfaceIsActive) private var surfaceIsActive

    var body: some View {
        TimelineView(.animation(minimumInterval: 1, paused: !surfaceIsActive)) { _ in
            let seconds = Int(ceil(deadline.timeIntervalSince(now())))
            Text(DailyToolsCountdownFormatter.label(seconds: seconds))
                .font(
                    seconds > 0
                        ? DesignTokens.TypeSize.cardReadoutFont.monospacedDigit()
                        : DesignTokens.TypeSize.bodyFont)
                .foregroundStyle(
                    seconds > 0
                        ? DesignTokens.Colors.textPrimary : DesignTokens.Colors.textSecondary)
                .fixedSize(horizontal: false, vertical: true)
        }
    }
}

private struct DailyToolsEjectConfirmation: View {
    let canConfirm: Bool
    let confirm: () -> Void
    let cancel: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: DesignTokens.Spacing.x4) {
            Text(String(localized: "推出磁盘？"))
                .font(DesignTokens.TypeSize.cardTitleFont)
                .foregroundStyle(DesignTokens.Colors.textPrimary)
                .accessibilityAddTraits(.isHeader)
            Text(String(localized: "将逐个尝试正常推出外置磁盘和 /Volumes 下已挂载的磁盘映像；不会强制推出，也不会推出网络共享。正在使用的磁盘可能无法推出，结果会逐盘显示。"))
                .font(DesignTokens.TypeSize.bodyFont)
                .foregroundStyle(DesignTokens.Colors.textSecondary)
                .fixedSize(horizontal: false, vertical: true)
            HStack(spacing: DesignTokens.Spacing.x2) {
                Spacer(minLength: 0)
                Button(String(localized: "取消"), action: cancel)
                    .buttonStyle(SoftButtonStyle())
                    .keyboardShortcut(.defaultAction)
                Button(String(localized: "推出磁盘"), action: confirm)
                    .buttonStyle(PrimaryButtonStyle())
                    .disabled(!canConfirm)
            }
        }
        .padding(DesignTokens.Spacing.cardPadding)
        .frame(width: 440, alignment: .leading)
        .fixedSize(horizontal: false, vertical: true)
        .background(DesignTokens.Colors.surface)
        .onExitCommand(perform: cancel)
    }
}

private struct DailyToolsQuitConfirmation: View {
    let applications: [DailyQuittableApplication]
    let canConfirm: Bool
    let confirm: () -> Void
    let cancel: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: DesignTokens.Spacing.x4) {
            Text(String(localized: "退出全部应用？"))
                .font(DesignTokens.TypeSize.cardTitleFont)
                .foregroundStyle(DesignTokens.Colors.textPrimary)
                .accessibilityAddTraits(.isHeader)
            Text(String(localized: "请求确认列表中的应用正常退出；是否提示保存未保存内容取决于应用，不会强制退出。"))
                .font(DesignTokens.TypeSize.bodyFont)
                .foregroundStyle(DesignTokens.Colors.textSecondary)
                .fixedSize(horizontal: false, vertical: true)
            if applications.isEmpty {
                Text(String(localized: "现在没有需要退出的应用。"))
                    .font(DesignTokens.TypeSize.bodyFont)
                    .foregroundStyle(DesignTokens.Colors.textSecondary)
            } else {
                ScrollView {
                    VStack(alignment: .leading, spacing: DesignTokens.Spacing.x1) {
                        ForEach(applications) { application in
                            Label(application.name, systemImage: "app")
                                .font(DesignTokens.TypeSize.bodyFont)
                                .foregroundStyle(DesignTokens.Colors.textSecondary)
                        }
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                }
                .frame(maxHeight: 240)
            }
            HStack(spacing: DesignTokens.Spacing.x2) {
                Spacer(minLength: 0)
                Button(String(localized: "取消"), action: cancel)
                    .buttonStyle(SoftButtonStyle())
                    .keyboardShortcut(.defaultAction)
                Button(String(localized: "请求退出 \(applications.count) 个应用"), action: confirm)
                    .buttonStyle(PrimaryButtonStyle())
                    .disabled(!canConfirm)
            }
        }
        .padding(DesignTokens.Spacing.cardPadding)
        .frame(width: 440, alignment: .leading)
        .fixedSize(horizontal: false, vertical: true)
        .background(DesignTokens.Colors.surface)
        .onExitCommand(perform: cancel)
    }
}
