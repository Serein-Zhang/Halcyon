import HalcyonCore
import HalcyonUI
import HalcyonPlatform
import SwiftUI


/// Rules that switch the fan mode on their own: the master switch, what is in effect now, and
/// the rules in priority order with add, edit, delete and reorder. Reads
/// `AutomationRulesController`, `PanelState` and `FanControlDraft` from the environment and
/// checks Pro access itself.
struct AutomationRulesSection: View {
    @EnvironmentObject private var rules: AutomationRulesController
    @EnvironmentObject private var state: PanelState
    @EnvironmentObject private var draft: FanControlDraft
    @EnvironmentObject private var access: ProAccess
    @AppStorage(SettingsKey.temperatureUnit) private var unit = AppSettings.standard.temperatureUnit
    @ObservedObject var snapshotUpdates: SampledValue<HardwareSnapshot?>
    /// The rule open in the editor, new or saved; nil while the editor is closed.
    @State private var editing: EditingRule?
    @State private var deleting: AutomationRule?
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        DesignCard(selected: isApplied, tint: DesignTokens.Colors.accent) {
            CardHeaderRow(
                String(localized: "自动规则"), symbol: "wand.and.stars"
            ) {
                Toggle(
                    "启用自动规则",
                    isOn: Binding(
                        get: { rules.configuration.isEnabled },
                        set: { _ = rules.setEnabled($0) })
                )
                .toggleStyle(.switch)
                .tint(DesignTokens.Colors.accentFill)
                .controlSize(.small)
                .labelsHidden()
                .disabled(!canEdit)
            }
        } content: {
            VStack(alignment: .leading, spacing: DesignTokens.Spacing.cardGap) {
                details
            }
        }
        .font(DesignTokens.TypeSize.bodyFont)
        .foregroundStyle(DesignTokens.Colors.textPrimary)
        .tint(DesignTokens.Colors.accentFill)
        .onAppear { rules.load() }
        .confirmationDialog(
            "删除这条规则？",
            isPresented: Binding(get: { deleting != nil }, set: { if !$0 { deleting = nil } }),
            titleVisibility: .visible, presenting: deleting
        ) { rule in
            Button("删除", role: .destructive) {
                if rules.delete(id: rule.id), editing?.rule.id == rule.id { editing = nil }
            }
        } message: { rule in
            Text(summary(rule))
        }
    }

    /// Pro gates editing as well as running, so nothing suggests a locked rule could act.
    private var canEdit: Bool { access.canControlFans && !rules.readFailed }

    private var isApplied: Bool {
        if case .applied = rules.status { return true }
        return false
    }

    @ViewBuilder private var details: some View {
        if !access.canControlFans {
            Label {
                Text("试用已结束，自动规则需要清晏 Pro。")
            } icon: {
                Image(systemName: "lock.fill")
            }
            .font(DesignTokens.TypeSize.bodyFont)
            .foregroundStyle(DesignTokens.Colors.textSecondary)
        }
        statusLines
        if rules.readFailed {
            problem(String(localized: "无法读取已保存的规则，未覆盖原有数据。"))
        } else if rules.writeFailed {
            problem(String(localized: "无法更新已保存的规则。"))
        }
        if !rules.configuration.rules.isEmpty {
            // Rule priority is a single list, not a stack of inset cards.
            VStack(spacing: 0) {
                ForEach(Array(rules.configuration.rules.enumerated()), id: \.element.id) {
                    index, rule in
                    if index > 0 {
                        HairlineDivider().padding(.leading, 36)
                    }
                    row(rule, index: index)
                }
            }
        } else if !rules.readFailed {
            Text("添加规则后，风扇模式可以按电源、CPU 负载或温度自动切换。")
                .font(DesignTokens.TypeSize.bodyFont)
                .foregroundStyle(DesignTokens.Colors.textSecondary)
                .fixedSize(horizontal: false, vertical: true)
        }
        if let editing, canEdit {
            AutomationRuleEditor(
                rule: editing.rule, isNew: editing.isNew,
                sensors: sensorChoices(including: editing.rule.condition.sensorID),
                presets: draft.presets, curves: state.curves,
                customTargets: draft.validatedTargets(for: snapshotUpdates.value?.fanList ?? []),
                unit: unit,
                save: { rule in
                    guard rules.save(rule) else { return false }
                    self.editing = nil
                    return true
                },
                cancel: { self.editing = nil }
            )
            .id(editing.rule.id)
        } else if canEdit {
            Button {
                editing = EditingRule(
                    rule: AutomationRule(
                        id: UUID(), isEnabled: true, condition: .cpu(percent: 80, seconds: 30),
                        action: .boost(.full)),
                    isNew: true)
            } label: {
                Label("添加规则", systemImage: "plus")
            }
            .buttonStyle(SoftButtonStyle())
        }
        footnote
    }

    // MARK: Status

    /// Execution state is text-first; signal color is reserved for an active rule or failure.
    private var statusLines: some View {
        let line = statusLine
        return AutomationRuleStatusView(
            text: line.text,
            color: line.color,
            symbol: statusSymbol,
            blockedReason: showsBlockedReason ? rules.blockedReason : nil,
            failure: rules.failure
        )
        .animation(
            DesignTokens.Motion.animation(
                for: .standard, reduceMotion: reduceMotion),
            value: rules.status)
    }

    private var statusSymbol: String {
        switch rules.status {
        case .off: "pause.circle"
        case .watching: rules.configuration.activeRules.isEmpty ? "tray" : "eye"
        case .applied: "bolt.circle.fill"
        case .pending: "hourglass"
        case .paused: "hand.raised"
        case .restoring: "arrow.uturn.backward.circle"
        }
    }

    /// Why rules cannot act matters whenever a rule could act or the user's mode waits to return.
    private var showsBlockedReason: Bool {
        switch rules.status {
        case .off: false
        case .watching: !rules.configuration.activeRules.isEmpty
        case .applied, .pending, .paused, .restoring: true
        }
    }

    private var statusLine: (text: String, color: Color) {
        switch rules.status {
        case .off:
            return (
                String(localized: "自动规则已关闭，风扇保持你选择的模式。"),
                DesignTokens.Colors.textSecondary)
        case .watching:
            if rules.configuration.activeRules.isEmpty {
                return (String(localized: "还没有启用的规则。"), DesignTokens.Colors.textSecondary)
            }
            return (String(localized: "正在监视，暂无规则满足条件。"), DesignTokens.Colors.textSecondary)
        case .applied(let id, let baseline):
            return (
                String(
                    localized:
                        "正在执行「\(summary(id))」，条件结束后恢复「\(restoredTitle(baseline))」。"),
                DesignTokens.Colors.accent
            )
        case .pending(let id):
            return (String(localized: "「\(summary(id))」已满足，尚未生效。"), DesignTokens.Colors.textPrimary)
        case .paused:
            return (
                String(localized: "你手动选择了模式，满足中的规则已暂停，条件结束后再生效。"),
                DesignTokens.Colors.textPrimary)
        case .restoring(let mode):
            return (
                String(localized: "规则已结束，正在恢复「\(restoredTitle(mode))」。"),
                DesignTokens.Colors.textPrimary)
        }
    }

    // MARK: Rows

    private func row(_ rule: AutomationRule, index: Int) -> some View {
        let count = rules.configuration.rules.count
        let holding: Bool = {
            if case .applied(let id, _) = rules.status { return id == rule.id }
            return false
        }()
        return AutomationRuleRow(
            rule: rule,
            index: index,
            count: count,
            conditionTitle: conditionTitle(rule.condition),
            actionTitle: actionTitle(rule.action),
            summary: summary(rule),
            detail: rule.isEnabled && rules.configuration.isEnabled ? detail(rule) : nil,
            badge: badge(for: rule),
            holding: holding,
            canEdit: canEdit,
            toggleEnabled: { _ = rules.setRuleEnabled(id: rule.id, $0) },
            moveUp: { _ = rules.move(id: rule.id, by: -1) },
            moveDown: { _ = rules.move(id: rule.id, by: 1) },
            edit: { editing = EditingRule(rule: rule, isNew: false) },
            delete: { deleting = rule }
        )
    }


    private func badge(for rule: AutomationRule) -> (title: String, color: Color)? {
        switch rules.status {
        case .applied(let id, _) where id == rule.id:
            return (String(localized: "生效中"), DesignTokens.Colors.accent)
        case .pending(let id) where id == rule.id:
            return (String(localized: "等待生效"), DesignTokens.Colors.textTertiary)
        default:
            break
        }
        if rules.pausedRules.contains(rule.id) {
            return (String(localized: "已暂停"), DesignTokens.Colors.textTertiary)
        }
        return nil
    }

    /// Live values and timing are subordinate to the separate condition and action lines.
    private func detail(_ rule: AutomationRule) -> String {
        var parts: [String] = []
        if rule.isEnabled, rules.configuration.isEnabled {
            parts.append(reading(rule.condition))
            if let progress = progress(rule) { parts.append(progress) }
        }
        return parts.joined(separator: " · ")
    }

    private func reading(_ condition: AutomationCondition) -> String {
        let snapshot = snapshotUpdates.value
        switch condition {
        case .externalPower, .battery:
            switch snapshot?.power.battery?.externalConnected {
            case true?: return String(localized: "当前接通电源")
            case false?: return String(localized: "当前使用电池")
            case nil: return String(localized: "读不到电源状态")
            }
        case .cpu:
            return String(localized: "当前 \(DisplayFormat.percent(snapshot?.cpuUsage))")
        case .temperature(let id, _, _):
            let celsius = FanCurve.reading(id, in: snapshot)
            return String(
                localized: "当前 \(DisplayFormat.temperature(celsius, unit: unit, fractionDigits: 0))")
        }
    }

    private func progress(_ rule: AutomationRule) -> String? {
        guard let condition = rules.conditions[rule.id], let now = snapshotUpdates.value?.sampledAt else {
            return nil
        }
        switch condition {
        case .idle:
            return nil
        case .holding:
            return String(localized: "条件成立")
        case .rising(let since):
            guard let duration = rule.condition.duration else { return nil }
            let elapsed = AutomationFormat.duration(now.timeIntervalSince(since))
            return String(localized: "已持续 \(elapsed) / \(AutomationFormat.duration(duration))")
        case .releasing(let since):
            let elapsed = AutomationFormat.duration(now.timeIntervalSince(since))
            let needed = AutomationFormat.duration(AutomationRuleTracker.releaseDuration)
            return String(localized: "低于解除线 \(elapsed) / \(needed)")
        }
    }

    // MARK: Text

    private func summary(_ rule: AutomationRule) -> String {
        "\(conditionTitle(rule.condition)) → \(actionTitle(rule.action))"
    }

    private func summary(_ id: UUID) -> String {
        rules.configuration.rules.first { $0.id == id }.map { summary($0) }
            ?? String(localized: "规则")
    }

    private func conditionTitle(_ condition: AutomationCondition) -> String {
        switch condition {
        case .externalPower:
            return String(localized: "接通电源时")
        case .battery:
            return String(localized: "使用电池时")
        case .cpu(let percent, let seconds):
            return String(
                localized:
                    "CPU 负载 ≥ \(AutomationFormat.percent(percent))，持续 \(AutomationFormat.duration(seconds))"
            )
        case .temperature(let id, let celsius, let seconds):
            let threshold = DisplayFormat.temperature(celsius, unit: unit, fractionDigits: 0)
            return String(
                localized:
                    "\(sensorName(id)) ≥ \(threshold)，持续 \(AutomationFormat.duration(seconds))")
        }
    }

    private func actionTitle(_ mode: FanMode) -> String {
        isSaved(mode) ? modeTitle(mode) : String(localized: "\(modeTitle(mode))（已删除）")
    }

    /// What returns once no rule holds: the user's mode, or the system's when that preset or
    /// curve has since been deleted, as the engine does.
    private func restoredTitle(_ mode: FanMode) -> String {
        modeTitle(isSaved(mode) ? mode : .automatic)
    }

    private func isSaved(_ mode: FanMode) -> Bool {
        AutomationRuleEditing.exists(
            mode, presetIDs: Set(draft.presets.map(\.id)), curveIDs: Set(state.curves.map(\.id)))
    }

    private func modeTitle(_ mode: FanMode) -> String {
        mode.title(presets: draft.presets, curves: state.curves)
    }

    private func sensorName(_ id: String) -> String {
        rules.sensors[id]?.name ?? FanCurve.sensorName(id, in: snapshotUpdates.value)
    }

    /// The chip maximum first, then every sensor seen since launch, by group and name; a chosen
    /// sensor that is missing stays listed.
    private func sensorChoices(including selected: String?) -> [SensorChoice] {
        var known = rules.sensors
        for sensor in snapshotUpdates.value?.sensors ?? [] where known[sensor.id] == nil {
            known[sensor.id] = AutomationSensor(
                id: sensor.id, name: sensor.name, source: sensor.source, group: sensor.group)
        }
        let groups = TemperatureSensorGroup.allCases
        let sorted = known.values.sorted { lhs, rhs in
            let left = groups.firstIndex(of: lhs.group) ?? groups.count
            let right = groups.firstIndex(of: rhs.group) ?? groups.count
            if left != right { return left < right }
            return lhs.name.localizedStandardCompare(rhs.name) == .orderedAscending
        }
        var choices = [
            SensorChoice(
                id: FanCurve.primarySensorID,
                title: FanCurve.sensorName(FanCurve.primarySensorID, in: nil))
        ]
        choices += sorted.map { SensorChoice(id: $0.id, title: "\($0.name) · \($0.source)") }
        if let selected, !choices.contains(where: { $0.id == selected }) {
            let name = FanCurve.sensorName(selected, in: nil)
            choices.append(SensorChoice(id: selected, title: String(localized: "\(name)（暂不可读）")))
        }
        return choices
    }

    private func problem(_ text: String) -> some View {
        Label(text, systemImage: "exclamationmark.triangle.fill")
            .font(DesignTokens.TypeSize.metadataFont)
            .foregroundStyle(DesignTokens.Colors.statusCritical)
    }

    /// How rules start, end and yield; kept to a readable measure.
    private var footnote: some View {
        AutomationRuleFootnote(unit: unit)
    }
}

