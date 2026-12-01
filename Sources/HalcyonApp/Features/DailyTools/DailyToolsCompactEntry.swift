import HalcyonCore
import HalcyonUI
import SwiftUI

struct DailyToolsCompactPresentation {
    let status: DailyToolsCompactStatus
    let pending: Bool
    let requestError: String?
    let submit: @MainActor (DailyToolsCompactAction) -> Void
}

/// Both surfaces listen only to temporary-tool readback, never to instant-action availability.
struct DailyToolsCompactObserver<Content: View>: View {
    @Environment(\.dailyToolsService) private var service
    @Environment(\.surfaceIsActive) private var surfaceIsActive
    @StateObject private var model: DailyToolsCompactModel

    let isModuleEnabled: Bool
    let onlyActive: Bool
    let content: @MainActor (DailyToolsCompactPresentation) -> Content

    init(
        isModuleEnabled: Bool, onlyActive: Bool = false,
        initialStates: [DailyTool: DailyToolState]? = nil,
        @ViewBuilder content: @escaping @MainActor (DailyToolsCompactPresentation) -> Content
    ) {
        self.isModuleEnabled = isModuleEnabled
        self.onlyActive = onlyActive
        self.content = content
        _model = StateObject(wrappedValue: DailyToolsCompactModel(initialStates: initialStates))
    }

    var body: some View {
        let observing = isModuleEnabled && surfaceIsActive
        let subscription = observing ? ObjectIdentifier(service) : nil
        let presentation = DailyToolsCompactPresentation(
            status: model.status(isModuleEnabled: isModuleEnabled, availability: service.availability,
                                 onlyActive: onlyActive),
            pending: model.pending, requestError: model.requestError,
            submit: { action in
                guard observing else { return }
                Task {
                    await model.request(action, isModuleEnabled: isModuleEnabled, service: service,
                                        onlyActive: onlyActive)
                }
            })
        content(presentation)
            .task(id: subscription) {
                guard subscription != nil, !Task.isCancelled else { return }
                await model.observe(service)
            }
            .onChange(of: observing) { active in
                if !active { model.pauseObservation() }
            }
    }
}

struct DailyToolsCompactEntry: View {
    @Environment(\.appActions) private var actions

    let isModuleEnabled: Bool
    var initialStates: [DailyTool: DailyToolState]?

    var body: some View {
        DailyToolsCompactObserver(isModuleEnabled: isModuleEnabled, initialStates: initialStates) { entry in
            VStack(spacing: DesignTokens.Spacing.x1) {
                if entry.status != .hidden {
                    HairlineDivider()
                    row(entry)
                }
            }
            .frame(height: 40)
        }
    }

    private func row(_ entry: DailyToolsCompactPresentation) -> some View {
        HStack(spacing: DesignTokens.Spacing.x2) {
            DailyToolsCompactReadout(status: entry.status, pending: entry.pending)
            Spacer(minLength: 0)
            if let issue = entry.requestError {
                Image(systemName: "exclamationmark.circle")
                    .foregroundStyle(DesignTokens.Colors.statusAttention)
                    .help(String(localized: "操作失败：\(issue)"))
                    .accessibilityLabel(String(localized: "操作失败：\(issue)"))
            }
            if entry.status.action == .enableKeepAwake {
                Toggle(isOn: Binding(get: { false }, set: { if $0 { entry.submit(.enableKeepAwake) } })) {
                    Text(DailyTool.keepAwake.title)
                }
                .labelsHidden()
                .toggleStyle(.switch)
                .disabled(entry.pending)
                .accessibilityHint(KeepAwakeDuration.oneHour.title)
            } else if let action = entry.status.action {
                DailyToolsCompactActionButton(action: action, entry: entry)
            }
            Button {
                actions.showMainWindow(.dailyTools)
            } label: {
                Image(systemName: "chevron.right")
                    .font(DesignTokens.TypeSize.metadataFont)
                    .frame(width: 20, height: 20)
            }
            .foregroundStyle(DesignTokens.Colors.textSecondary)
            .buttonStyle(QuietButtonStyle())
            .help(String(localized: "打开日常工具"))
            .accessibilityLabel("打开日常工具")
        }
        .controlSize(.mini)
    }
}

struct DailyToolsCompactActionButton: View {
    let action: DailyToolsCompactAction
    let entry: DailyToolsCompactPresentation

    var body: some View {
        Button(action.title) { entry.submit(action) }
            .buttonStyle(SoftButtonStyle())
            .disabled(entry.pending)
            .accessibilityLabel(action.accessibilityTitle)
    }
}

struct DailyToolsCompactReadout: View {
    let status: DailyToolsCompactStatus
    let pending: Bool

    private var tool: DailyTool? {
        switch status {
        case .active(let tool, _, _), .failed(let tool, _, _): tool
        case .ready, .unavailable: .keepAwake
        default: nil
        }
    }

    private var tone: Color {
        switch status {
        case .active: DesignTokens.Colors.accentText
        case .failed, .unknown: DesignTokens.Colors.statusAttention
        default: DesignTokens.Colors.textSecondary
        }
    }

    var body: some View {
        HStack(spacing: DesignTokens.Spacing.x2) {
            Image(systemName: tool?.symbol ?? "wrench.and.screwdriver")
                .foregroundStyle(tone)
                .frame(width: 16)
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 0) {
                HStack(spacing: DesignTokens.Spacing.x1) {
                    Text(tool?.title ?? String(localized: "日常工具"))
                        .font(DesignTokens.TypeSize.cardTitleFont)
                        .foregroundStyle(DesignTokens.Colors.textPrimary)
                        .layoutPriority(1)
                    if case .active(_, _, let additional) = status, additional > 0 {
                        Text(String(localized: "另有 \(additional) 项"))
                    }
                }
                if pending {
                    Text("处理中…")
                } else {
                    detail
                }
            }
            .font(DesignTokens.TypeSize.metadataFont)
            .foregroundStyle(DesignTokens.Colors.textSecondary)
            .lineLimit(1)
            .accessibilityElement(children: .combine)
        }
    }

    @ViewBuilder
    private var detail: some View {
        switch status {
        case .hidden:
            EmptyView()
        case .reading:
            Text("正在读取状态")
        case .unknown(let reason):
            issue(String(localized: "状态未知"), reason: reason)
        case .unavailable(let reason):
            issue(String(localized: "不可用"), reason: reason)
        case .ready:
            Text(KeepAwakeDuration.oneHour.title)
        case .active(let tool, let deadline, _):
            if let deadline {
                DailyToolsCompactCountdown(deadline: deadline)
            } else {
                Text(tool == .cleanKeyboard ? String(localized: "剩余时间未知") : String(localized: "直到我关闭"))
            }
        case .failed(_, let reason, _):
            issue(String(localized: "操作失败"), reason: reason)
        }
    }

    private func issue(_ title: String, reason: String) -> some View {
        Text(title)
            .foregroundStyle(tone)
            .help(reason)
            .accessibilityLabel(Text(verbatim: "\(title) · \(reason)"))
    }
}

private struct DailyToolsCompactCountdown: View {
    @Environment(\.surfaceIsActive) private var surfaceIsActive
    let deadline: Date

    var body: some View {
        if surfaceIsActive {
            TimelineView(CountdownSchedule(deadline: deadline)) { context in
                label(at: context.date)
            }
            .id(deadline)
        } else {
            label(at: .now)
        }
    }

    private func label(at date: Date) -> some View {
        let remaining = ceil(deadline.timeIntervalSince(date))
        let title: String
        if !remaining.isFinite {
            title = String(localized: "剩余时间未知")
        } else if remaining <= 0 {
            // The deadline passing is not confirmation that the backend actually restored it.
            title = String(localized: "正在确认恢复")
        } else {
            let time = Duration.seconds(remaining).formatted(
                .time(pattern: remaining >= 3600 ? .hourMinuteSecond : .minuteSecond))
            title = String(localized: "剩余 \(time)")
        }
        return Text(title).monospacedDigit()
    }

    private struct CountdownSchedule: TimelineSchedule {
        let deadline: Date

        func entries(from startDate: Date, mode: Mode) -> some Sequence<Date> {
            let interval: TimeInterval = mode == .lowFrequency ? 60 : 1
            return sequence(first: startDate) { date in
                guard date < deadline, deadline.timeIntervalSince(date).isFinite else { return nil }
                return min(date.addingTimeInterval(interval), deadline)
            }
        }
    }
}
