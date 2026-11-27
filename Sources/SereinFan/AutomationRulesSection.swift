import HalcyonCore
import HalcyonUI
import MistCore
import SwiftUI

/// Display strings for rules.
enum AutomationFormat {
    /// “30 秒”, “2 分钟”, “1 分 30 秒”.
    static func duration(_ seconds: TimeInterval) -> String {
        guard AutomationRuleEditing.durationRange.contains(seconds) else {
            return String(localized: "无效时间")
        }
        let total = Int(seconds.rounded())
        guard total >= 60 else { return String(localized: "\(String(total)) 秒") }
        let minutes = total / 60
        let rest = total % 60
        return rest == 0
            ? String(localized: "\(String(minutes)) 分钟")
            : String(localized: "\(String(minutes)) 分 \(String(rest)) 秒")
    }

    /// “80%”; the sign stays outside localized formats.
    static func percent(_ value: Double) -> String {
        DisplayFormat.number(value, fractionDigits: 0) + "%"
    }
}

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
    /// The rule open in the editor, new or saved; nil while the editor is closed.
    @State private var editing: EditingRule?
    @State private var deleting: AutomationRule?

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            CardHeader(
                String(localized: "自动规则"), symbol: "wand.and.stars",
                tint: SidebarPage.fanControl.tint
            ) {
                Toggle(
                    "启用自动规则",
                    isOn: Binding(
                        get: { rules.configuration.isEnabled },
                        set: { _ = rules.setEnabled($0) })
                )
                .toggleStyle(.switch)
                .controlSize(.small)
                .labelsHidden()
                .disabled(!canEdit)
            }
            details
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(Theme.cardPadding)
        .instrumentCard(selected: isApplied)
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
            .font(.app(.callout))
            .foregroundStyle(Theme.warning)
        }
        statusLines
        if rules.readFailed {
            problem(String(localized: "无法读取已保存的规则，未覆盖原有数据。"))
        } else if rules.writeFailed {
            problem(String(localized: "无法更新已保存的规则。"))
        }
        if !rules.configuration.rules.isEmpty {
            // An inset group: one hairline between rules, in priority order.
            VStack(spacing: 0) {
                ForEach(Array(rules.configuration.rules.enumerated()), id: \.element.id) {
                    index, rule in
                    if index > 0 {
                        Divider().padding(.leading, 44)
                    }
                    row(rule, index: index)
                }
            }
            .padding(4)
            .background(
                RoundedRectangle(cornerRadius: 12, style: .continuous).fill(Theme.panel))
        }
        if let editing, canEdit {
            AutomationRuleEditor(
                rule: editing.rule, isNew: editing.isNew,
                sensors: sensorChoices(including: editing.rule.condition.sensorID),
                presets: draft.presets, curves: state.curves,
                customTargets: draft.validatedTargets(for: state.snapshot?.fanList ?? []),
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
            .buttonStyle(SoftButtonStyle(tint: Theme.accent))
        }
        footnote
    }

    // MARK: Status

    /// What the rules do now, on an inset strip that takes the accent while a rule holds the fans.
    private var statusLines: some View {
        let line = statusLine
        return HStack(alignment: .top, spacing: 10) {
            Image(systemName: statusSymbol)
                .font(.system(size: 14, weight: .semibold))
                .foregroundStyle(line.color)
                .frame(width: 18)
                .padding(.top, 1)
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 4) {
                Text(line.text)
                    .font(.app(.callout))
                    .foregroundStyle(line.color)
                    .fixedSize(horizontal: false, vertical: true)
                if showsBlockedReason, let reason = rules.blockedReason {
                    Text(reason)
                        .font(.app(.caption))
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
                if let failure = rules.failure {
                    Label(failure, systemImage: "exclamationmark.triangle.fill")
                        .font(.app(.caption))
                        .foregroundStyle(Theme.alarm)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
            Spacer(minLength: 0)
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 10)
        .background(
            RoundedRectangle(cornerRadius: 10, style: .continuous)
                .fill(isApplied ? Theme.accent.opacity(0.08) : Theme.panel)
        )
        .motion(Motion.status, value: rules.status, moves: false)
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
            return (String(localized: "自动规则已关闭，风扇保持你选择的模式。"), .secondary)
        case .watching:
            if rules.configuration.activeRules.isEmpty {
                return (String(localized: "还没有启用的规则。"), .secondary)
            }
            return (String(localized: "正在监视，暂无规则满足条件。"), .secondary)
        case .applied(let id, let baseline):
            return (
                String(
                    localized:
                        "正在执行「\(summary(id))」，条件结束后恢复「\(restoredTitle(baseline))」。"),
                Theme.accent
            )
        case .pending(let id):
            return (String(localized: "「\(summary(id))」已满足，尚未生效。"), .primary)
        case .paused:
            return (String(localized: "你手动选择了模式，满足中的规则已暂停，条件结束后再生效。"), .primary)
        case .restoring(let mode):
            return (String(localized: "规则已结束，正在恢复「\(restoredTitle(mode))」。"), .primary)
        }
    }

    // MARK: Rows

    private func row(_ rule: AutomationRule, index: Int) -> some View {
        let count = rules.configuration.rules.count
        let badge = badge(for: rule)
        let holding: Bool = {
            if case .applied(let id, _) = rules.status { return id == rule.id }
            return false
        }()
        return HStack(alignment: .center, spacing: 10) {
            Text(verbatim: "\(index + 1)")
                .font(.system(size: 11 + Theme.fontIncrease, weight: .medium).monospacedDigit())
                .foregroundStyle(Theme.faint)
                .frame(width: 16, alignment: .trailing)
                .accessibilityHidden(true)
            Toggle(
                "启用",
                isOn: Binding(
                    get: { rule.isEnabled },
                    set: { _ = rules.setRuleEnabled(id: rule.id, $0) })
            )
            .toggleStyle(.switch)
            .controlSize(.mini)
            .labelsHidden()
            .disabled(!canEdit)
            .accessibilityLabel(String(localized: "启用规则 \(String(index + 1))"))
            Image(systemName: conditionSymbol(rule.condition))
                .font(.system(size: 13, weight: .medium))
                .foregroundStyle(holding ? Theme.accent : Color.secondary)
                .frame(width: 18)
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 3) {
                Text(conditionTitle(rule.condition))
                    .font(.app(.body).weight(holding ? .semibold : .regular))
                    .foregroundStyle(rule.isEnabled ? .primary : .secondary)
                    .lineLimit(1)
                Text(detail(rule))
                    .font(.app(.caption).monospacedDigit())
                    .foregroundStyle(rule.isEnabled ? Color.secondary : Theme.faint)
                    .lineLimit(1)
            }
            Spacer(minLength: 8)
            if let badge {
                StatusPill(title: badge.title, color: badge.color)
                    .motion(Motion.status, value: badge.title, moves: false)
            }
            HStack(spacing: 2) {
                iconButton("chevron.up", label: String(localized: "上移（提高优先级）")) {
                    _ = rules.move(id: rule.id, by: -1)
                }
                .disabled(!canEdit || index == 0)
                iconButton("chevron.down", label: String(localized: "下移（降低优先级）")) {
                    _ = rules.move(id: rule.id, by: 1)
                }
                .disabled(!canEdit || index == count - 1)
                iconButton("pencil", label: String(localized: "编辑规则")) {
                    editing = EditingRule(rule: rule, isNew: false)
                }
                .disabled(!canEdit)
                iconButton("trash", label: String(localized: "删除规则")) { deleting = rule }
                    .disabled(!canEdit)
            }
            .foregroundStyle(.secondary)
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 8)
        .background(
            RoundedRectangle(cornerRadius: Theme.controlRadius, style: .continuous)
                .fill(Theme.accent.opacity(holding ? 0.09 : 0))
        )
        .hoverHighlight(horizontalBleed: 0)
        .accessibilityElement(children: .contain)
        .accessibilityLabel(String(localized: "规则 \(String(index + 1))：\(summary(rule))"))
    }

    private func conditionSymbol(_ condition: AutomationCondition) -> String {
        switch condition {
        case .externalPower: "powerplug"
        case .battery: "battery.50percent"
        case .cpu: "cpu"
        case .temperature: "thermometer.medium"
        }
    }

    private func iconButton(_ symbol: String, label: String, action: @escaping () -> Void)
        -> some View
    {
        Button(action: action) {
            Image(systemName: symbol)
                .font(.system(size: 12, weight: .semibold))
                .frame(width: 22, height: 22)
        }
        .buttonStyle(QuietButtonStyle())
        .help(label)
        .accessibilityLabel(label)
    }

    private func badge(for rule: AutomationRule) -> (title: String, color: Color)? {
        switch rules.status {
        case .applied(let id, _) where id == rule.id:
            return (String(localized: "生效中"), Theme.accent)
        case .pending(let id) where id == rule.id:
            return (String(localized: "等待生效"), Theme.faint)
        default:
            break
        }
        if rules.pausedRules.contains(rule.id) { return (String(localized: "已暂停"), Theme.faint) }
        return nil
    }

    /// The action, then the live reading and any count in progress.
    private func detail(_ rule: AutomationRule) -> String {
        var parts = ["→ " + actionTitle(rule.action)]
        if rule.isEnabled, rules.configuration.isEnabled {
            parts.append(reading(rule.condition))
            if let progress = progress(rule) { parts.append(progress) }
        }
        return parts.joined(separator: " · ")
    }

    private func reading(_ condition: AutomationCondition) -> String {
        let snapshot = state.snapshot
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
        guard let condition = rules.conditions[rule.id], let now = state.snapshot?.sampledAt else {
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
        rules.sensors[id]?.name ?? FanCurve.sensorName(id, in: state.snapshot)
    }

    /// The chip maximum first, then every sensor seen since launch, by group and name; a chosen
    /// sensor that is missing stays listed.
    private func sensorChoices(including selected: String?) -> [SensorChoice] {
        var known = rules.sensors
        for sensor in state.snapshot?.sensors ?? [] where known[sensor.id] == nil {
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
            .font(.app(.caption))
            .foregroundStyle(Theme.alarm)
    }

    /// How rules start, end and yield; kept to a readable measure.
    private var footnote: some View {
        let margin = AutomationRuleTracker.temperatureReleaseMargin
        let delta = DisplayFormat.number(
            unit == .fahrenheit ? margin * 9 / 5 : margin, fractionDigits: 0)
        return HStack(alignment: .firstTextBaseline, spacing: 6) {
            Image(systemName: "info.circle")
                .foregroundStyle(Theme.faint)
                .accessibilityHidden(true)
            Text(
                "排在前面的规则优先。CPU 低于阈值 10 个百分点、温度低于阈值 \(delta) \(unit.symbol)，并持续 30 秒后规则才结束；电源规则随电源切换立即开始或结束；读不到的数值既不会触发，也不会结束规则。规则结束后恢复你自己选择的模式；你手动切换后，满足中的规则暂停到条件结束。规则只在清晏运行、Pro 有效且后台助手就绪时生效，不会改变下次启动时恢复的模式。"
            )
            .foregroundStyle(.secondary)
            .fixedSize(horizontal: false, vertical: true)
        }
        .font(.app(.caption))
        .frame(maxWidth: 720, alignment: .leading)
    }
}

private struct EditingRule: Equatable {
    let rule: AutomationRule
    let isNew: Bool
}

private struct SensorChoice: Identifiable {
    let id: String
    let title: String
}

// MARK: - Editor

/// The editor's fields. Switching the kind keeps every kind's values until saving.
private struct RuleForm {
    enum Kind: CaseIterable, Identifiable {
        case externalPower, battery, cpu, temperature

        var id: Self { self }

        var title: String {
            switch self {
            case .externalPower: String(localized: "接通电源")
            case .battery: String(localized: "使用电池")
            case .cpu: String(localized: "CPU 负载")
            case .temperature: String(localized: "温度")
            }
        }
    }

    let id: UUID
    let isEnabled: Bool
    var kind: Kind
    var cpuPercent = 80.0
    var sensorID = FanCurve.primarySensorID
    var celsius = 85.0
    var seconds: TimeInterval = 30
    var action: FanMode

    init(_ rule: AutomationRule) {
        id = rule.id
        isEnabled = rule.isEnabled
        action = rule.action
        switch rule.condition {
        case .externalPower:
            kind = .externalPower
        case .battery:
            kind = .battery
        case .cpu(let percent, let seconds):
            kind = .cpu
            cpuPercent = percent
            self.seconds = seconds
        case .temperature(let sensorID, let celsius, let seconds):
            kind = .temperature
            self.sensorID = sensorID
            self.celsius = celsius
            self.seconds = seconds
        }
    }

    var rule: AutomationRule {
        let condition: AutomationCondition =
            switch kind {
            case .externalPower: .externalPower
            case .battery: .battery
            case .cpu: .cpu(percent: cpuPercent, seconds: seconds)
            case .temperature: .temperature(sensorID: sensorID, celsius: celsius, seconds: seconds)
            }
        return AutomationRule(id: id, isEnabled: isEnabled, condition: condition, action: action)
    }
}

/// Edits a copy of one rule; nothing changes until 「添加」 or 「保存」.
private struct AutomationRuleEditor: View {
    let isNew: Bool
    let sensors: [SensorChoice]
    let presets: [FixedRPMPreset]
    let curves: [FanCurve]
    let customTargets: [Int: Int]?
    let unit: TemperatureUnit
    /// False when the rule could not be saved; the editor then stays open.
    let save: (AutomationRule) -> Bool
    let cancel: () -> Void
    private let original: AutomationRule
    @State private var form: RuleForm
    @State private var saveFailed = false

    init(
        rule: AutomationRule, isNew: Bool, sensors: [SensorChoice], presets: [FixedRPMPreset],
        curves: [FanCurve], customTargets: [Int: Int]?, unit: TemperatureUnit,
        save: @escaping (AutomationRule) -> Bool,
        cancel: @escaping () -> Void
    ) {
        original = rule
        self.isNew = isNew
        self.sensors = sensors
        self.presets = presets
        self.customTargets = customTargets
        self.curves = curves
        self.unit = unit
        self.save = save
        self.cancel = cancel
        _form = State(initialValue: RuleForm(rule))
    }

    var body: some View {
        let edited = form.rule
        let shape = RoundedRectangle(cornerRadius: 12, style: .continuous)
        VStack(alignment: .leading, spacing: 14) {
            Label {
                Text(isNew ? String(localized: "新建规则") : String(localized: "编辑规则"))
            } icon: {
                Image(systemName: isNew ? "plus.circle.fill" : "pencil.circle.fill")
                    .foregroundStyle(Theme.accent)
            }
            .font(.app(.subheadline).weight(.semibold))
            SegmentedChoice(
                String(localized: "条件"),
                options: RuleForm.Kind.allCases.map {
                    SegmentedChoice<RuleForm.Kind>.Option($0, title: $0.title)
                },
                selection: Binding(
                    get: { form.kind },
                    set: { if let kind = $0 { form.kind = kind } }))
            VStack(alignment: .leading, spacing: 10) {
                conditionFields
            }
            Picker("动作", selection: $form.action) {
                actionChoices
            }
            .fixedSize()
            if customTargets == nil {
                Text("可先在自定义区域设置每台风扇的转速，再选为规则动作。")
                    .font(.app(.caption))
                    .foregroundStyle(.secondary)
            }
            if saveFailed {
                Label("无法保存规则。", systemImage: "exclamationmark.circle.fill")
                    .font(.app(.caption))
                    .foregroundStyle(Theme.alarm)
            }
            HStack(spacing: 8) {
                Spacer()
                Button("取消", action: cancel)
                    .buttonStyle(SoftButtonStyle())
                Button(isNew ? String(localized: "添加") : String(localized: "保存")) {
                    saveFailed = !save(edited)
                }
                .buttonStyle(PrimaryButtonStyle())
                .disabled(!AutomationRuleEditing.isValid(edited))
            }
        }
        .padding(16)
        .background(shape.fill(Theme.panel))
        .overlay(shape.strokeBorder(Theme.accent.opacity(0.3), lineWidth: 1))
    }

    @ViewBuilder private var conditionFields: some View {
        switch form.kind {
        case .externalPower:
            note(String(localized: "接上电源时开始，拔掉电源立即结束。"))
        case .battery:
            note(String(localized: "使用电池时开始，接上电源立即结束。"))
        case .cpu:
            Stepper(value: $form.cpuPercent, in: AutomationRuleEditing.cpuRange, step: 1) {
                Text("CPU 负载 ≥ \(AutomationFormat.percent(form.cpuPercent))")
            }
            durationPicker
            let release = AutomationFormat.percent(
                form.cpuPercent - AutomationRuleTracker.cpuReleaseMargin)
            if form.cpuPercent <= AutomationRuleTracker.cpuReleaseMargin {
                note(String(localized: "恢复阈值不高于 0%，CPU 负载无法低于它；需手动切换或关闭规则。"))
            } else {
                note(String(localized: "低于 \(release) 并持续 30 秒后结束；读不到负载时不会触发。"))
            }
        case .temperature:
            Picker("选择传感器", selection: $form.sensorID) {
                ForEach(sensors) { choice in
                    Text(choice.title).tag(choice.id)
                }
            }
            .fixedSize()
            Stepper(value: $form.celsius, in: AutomationRuleEditing.temperatureRange, step: 1) {
                Text("温度 ≥ \(DisplayFormat.temperature(form.celsius, unit: unit, fractionDigits: 0))")
            }
            durationPicker
            let release = DisplayFormat.temperature(
                form.celsius - AutomationRuleTracker.temperatureReleaseMargin, unit: unit,
                fractionDigits: 0)
            note(String(localized: "低于 \(release) 并持续 30 秒后结束；读不到该传感器时不会触发。"))
        }
    }

    private var durationPicker: some View {
        HStack {
            Stepper(value: $form.seconds, in: AutomationRuleEditing.durationRange, step: 1) {
                Text("持续 \(AutomationFormat.duration(form.seconds))")
            }
            TextField("秒", value: $form.seconds, format: .number.precision(.fractionLength(0)))
                .frame(width: 81)
                .accessibilityLabel("持续秒数")
        }
    }

    @ViewBuilder private var actionChoices: some View {
        Text(FanMode.automatic.title(presets: presets, curves: curves)).tag(FanMode.automatic)
        ForEach(BoostLevel.allCases, id: \.self) { level in
            Text(level.title).tag(FanMode.boost(level))
        }
        if !presets.isEmpty {
            Divider()
            ForEach(presets) { preset in
                Text(preset.name).tag(FanMode.preset(preset.id))
            }
        }
        if !curves.isEmpty {
            Divider()
            ForEach(curves) { curve in
                Text(curve.name).tag(FanMode.curve(curve.id))
            }
        }
        if case .custom(let targets) = original.action {
            Divider()
            Text("已保存的自定义转速 · \(DisplayFormat.targets(targets))")
                .tag(original.action)
        }
        if let customTargets, original.action != .custom(customTargets) {
            Divider()
            Text("当前自定义转速 · \(DisplayFormat.targets(customTargets))")
                .tag(FanMode.custom(customTargets))
        }
        if !AutomationRuleEditing.exists(
            original.action, presetIDs: Set(presets.map(\.id)), curveIDs: Set(curves.map(\.id)))
        {
            Divider()
            Text("\(original.action.title(presets: presets, curves: curves))（已删除）")
                .tag(original.action)
        }
    }

    private func note(_ text: String) -> some View {
        Text(text)
            .font(.app(.caption))
            .foregroundStyle(.secondary)
            .fixedSize(horizontal: false, vertical: true)
    }
}
