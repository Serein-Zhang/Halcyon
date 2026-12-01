import HalcyonCore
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
            String(localized: "按屏覆盖原静态壁纸，不移动文件、不更改访达或偏好；不支持动态或视频壁纸。遮罩仅改变视觉，并非隐私保护，鼠标可穿透并操作桌面。")
        case .cleanKeyboard:
            String(localized: "只暂时屏蔽键盘按键，固定 30 秒；鼠标仍可操作并可点击停止。退出清晏时结束，系统停用拦截后不会自动重连。")
        }
    }

    var symbol: String {
        switch self {
        case .keepAwake: "cup.and.saucer"
        case .hideDesktopIcons: "desktopcomputer"
        case .cleanKeyboard: "keyboard"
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

private extension DailyToolAction {
    var title: String {
        switch self {
        case .sleepDisplay: String(localized: "显示器睡眠")
        case .lockScreen: String(localized: "锁定屏幕")
        case .startScreenSaver: String(localized: "启动屏幕保护程序")
        case .ejectExternalDisks: String(localized: "推出全部外置磁盘")
        }
    }

    var detail: String {
        switch self {
        case .sleepDisplay: String(localized: "让显示器进入睡眠。")
        case .lockScreen: String(localized: "立即锁定屏幕。")
        case .startScreenSaver: String(localized: "立即启动屏幕保护程序。")
        case .ejectExternalDisks: String(localized: "正常推出外置物理磁盘，不强制推出。")
        }
    }

    var symbol: String {
        switch self {
        case .sleepDisplay: "display"
        case .lockScreen: "lock"
        case .startScreenSaver: "sparkles.tv"
        case .ejectExternalDisks: "eject"
        }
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
    @Environment(\.openURL) private var openURL
    @ObservedObject var model: DailyToolsViewModel
    let now: () -> Date

    @State private var awakeMode: KeepAwakeMode = .system
    @State private var awakeDuration: KeepAwakeDuration = .oneHour
    @State private var desktopDuration: KeepAwakeDuration = .oneHour
    @State private var confirmingEject = false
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

    var body: some View {
        ScrollView {
            PageScaffold(
                title: String(localized: "日常工具"),
                subtitle: String(localized: "临时调整，以实际回读为准。")
            ) {
                VStack(alignment: .leading, spacing: DesignTokens.Spacing.cardGap) {
                    if let error = model.observationError {
                        Label(error, systemImage: "exclamationmark.triangle")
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
                    actionsCard
                    Text(String(localized: "持续工具在退出清晏时结束；即时操作不会自动撤销。"))
                        .font(DesignTokens.TypeSize.metadataFont)
                        .foregroundStyle(DesignTokens.Colors.textSecondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
                .frame(maxWidth: DesignTokens.Layout.formMaxWidth, alignment: .leading)
            }
        }
        .background(DesignTokens.Colors.canvas)
        .sheet(isPresented: $confirmingEject) {
            DailyToolsEjectConfirmation(
                canConfirm: isActionAvailable(.ejectExternalDisks) && model.pendingAction == nil,
                confirm: {
                    confirmingEject = false
                    model.perform(.ejectExternalDisks, service: service)
                },
                cancel: { confirmingEject = false })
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
        } content: {
            VStack(alignment: .leading, spacing: DesignTokens.Spacing.x3) {
                if isObservedActive(tool),
                    case .active(let effect, let until)? = model.states[tool]
                {
                    activeReadout(tool, effect: effect, until: until)
                }

                Text(tool.detail)
                    .font(DesignTokens.TypeSize.bodyFont)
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
                        case .cleanKeyboard: deadline = nil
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
                            ? String(localized: "请求正在处理，请等待实际回读。") : "")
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
            Text(String(localized: "固定时长：30 秒"))
                .font(DesignTokens.TypeSize.metadataFont.monospacedDigit())
                .foregroundStyle(DesignTokens.Colors.textSecondary)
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
        if model.observationError != nil {
            return String(localized: "回读已中断，当前状态未知。")
        }
        guard let state = model.states[tool] else {
            return service.availability == .ready ? nil : service.availability.statusDetail
        }
        switch state {
        case .unavailable(let reason, _): return reason
        case .failed(let message, _): return String(localized: "操作失败：\(message)")
        case .inactive, .active: return nil
        }
    }

    private func toolButtonTitle(_ tool: DailyTool) -> String {
        if model.pendingTools.contains(tool) { return String(localized: "处理中…") }
        if case .failed(_, true)? = model.states[tool] { return String(localized: "尝试恢复") }
        if canRestore(tool) {
            return tool == .cleanKeyboard ? String(localized: "停止") : String(localized: "恢复")
        }
        if case .failed? = model.states[tool] { return String(localized: "重试启用") }
        return String(localized: "启用")
    }

    private func toolButtonAccessibilityLabel(_ tool: DailyTool) -> String {
        let action = toolButtonTitle(tool)
        return String(localized: "\(action) \(tool.title)")
    }

    private var actionsCard: some View {
        DesignCard(hoverable: false) {
            CardHeaderRow(String(localized: "一次性动作"), symbol: "bolt")
        } content: {
            VStack(alignment: .leading, spacing: 0) {
                ForEach(Array(DailyToolAction.allCases.enumerated()), id: \.element) { index, action in
                    if index > 0 { HairlineDivider() }
                    actionRow(action)
                        .padding(.vertical, DesignTokens.Spacing.x3)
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
                    if action == .ejectExternalDisks {
                        confirmingEject = true
                    } else {
                        model.perform(action, service: service)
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
            Label(reason, systemImage: "exclamationmark.circle")
                .font(DesignTokens.TypeSize.bodyFont)
                .foregroundStyle(DesignTokens.Colors.statusAttention)
                .fixedSize(horizontal: false, vertical: true)
            if let permission, action != .lockScreen || permission == .accessibility {
                permissionLink(permission)
            }
        }
        if model.pendingAction == action {
            Text(String(localized: "正在处理，请等待结果。"))
                .font(DesignTokens.TypeSize.metadataFont)
                .foregroundStyle(DesignTokens.Colors.textSecondary)
        } else if let error = model.actionErrors[action] {
            Label(error, systemImage: "exclamationmark.triangle")
                .font(DesignTokens.TypeSize.bodyFont)
                .foregroundStyle(DesignTokens.Colors.statusAttention)
                .fixedSize(horizontal: false, vertical: true)
        } else if let result = model.actionResults[action] {
            actionResult(result)
        }
    }

    @ViewBuilder
    private func actionResult(_ result: DailyToolActionResult) -> some View {
        switch result {
        case .completed:
            Text(String(localized: "请求已完成。"))
                .font(DesignTokens.TypeSize.metadataFont)
                .foregroundStyle(DesignTokens.Colors.textSecondary)
        case .ejectedExternalDisks(let disks):
            if disks.isEmpty {
                Text(String(localized: "没有可推出的外置磁盘。"))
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
        }
    }

    private func permissionLink(_ permission: DailyToolsPermission) -> some View {
        let title: String
        let destination: String
        switch permission {
        case .accessibility:
            title = String(localized: "打开辅助功能设置")
            destination = "x-apple.systempreferences:com.apple.preference.security?Privacy_Accessibility"
        case .inputMonitoring:
            title = String(localized: "打开输入监控设置")
            destination = "x-apple.systempreferences:com.apple.preference.security?Privacy_ListenEvent"
        }
        return Button {
            if let url = URL(string: destination) { openURL(url) }
        } label: {
            Label(title, systemImage: "arrow.up.forward.square")
        }
        .buttonStyle(QuietButtonStyle(isLink: true))
        .accessibilityHint(String(localized: "打开系统设置，不会自动请求权限。"))
    }
}

private struct DailyToolsCountdown: View {
    let deadline: Date
    let now: () -> Date
    @Environment(\.surfaceIsActive) private var surfaceIsActive

    var body: some View {
        TimelineView(.animation(minimumInterval: 1, paused: !surfaceIsActive)) { _ in
            let remaining = deadline.timeIntervalSince(now())
            if remaining <= 0 {
                Text(String(localized: "正在确认恢复"))
                    .font(DesignTokens.TypeSize.bodyFont)
                    .foregroundStyle(DesignTokens.Colors.textSecondary)
            } else {
                Text(remainingLabel(seconds: Int(ceil(remaining))))
                    .font(DesignTokens.TypeSize.cardReadoutFont.monospacedDigit())
                    .foregroundStyle(DesignTokens.Colors.textPrimary)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
    }

    private func remainingLabel(seconds: Int) -> String {
        let hours = seconds / 3_600
        let minutes = seconds % 3_600 / 60
        let remainder = seconds % 60
        if hours > 0 {
            return String(localized: "剩余 \(hours) 小时 \(minutes) 分 \(remainder) 秒")
        }
        if minutes > 0 {
            return String(localized: "剩余 \(minutes) 分 \(remainder) 秒")
        }
        return String(localized: "剩余 \(remainder) 秒")
    }
}

private struct DailyToolsEjectConfirmation: View {
    let canConfirm: Bool
    let confirm: () -> Void
    let cancel: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: DesignTokens.Spacing.x4) {
            Text(String(localized: "推出全部外置磁盘？"))
                .font(.system(size: 15, weight: .semibold))
                .foregroundStyle(DesignTokens.Colors.textPrimary)
                .accessibilityAddTraits(.isHeader)
            Text(String(localized: "将逐个尝试正常推出外置物理磁盘，不会强制推出。正在使用的磁盘可能无法推出，结果会逐盘显示。"))
                .font(DesignTokens.TypeSize.bodyFont)
                .foregroundStyle(DesignTokens.Colors.textSecondary)
                .fixedSize(horizontal: false, vertical: true)
            HStack(spacing: DesignTokens.Spacing.x2) {
                Spacer(minLength: 0)
                Button(String(localized: "取消"), action: cancel)
                    .buttonStyle(SoftButtonStyle())
                    .keyboardShortcut(.defaultAction)
                Button(String(localized: "推出外置磁盘"), action: confirm)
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
