import HalcyonCore
import HalcyonUI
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

struct EditingRule: Equatable {
    let rule: AutomationRule
    let isNew: Bool
}

struct SensorChoice: Identifiable {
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
struct AutomationRuleEditor: View {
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
    @State private var secondsInput: String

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
        _secondsInput = State(initialValue: String(Int(rule.condition.duration ?? 30)))
        _form = State(initialValue: RuleForm(rule))
    }

    var body: some View {
        let edited = form.rule
        VStack(alignment: .leading, spacing: DesignTokens.Spacing.cardGap) {
            HairlineDivider()
            Label {
                Text(isNew ? String(localized: "新建规则") : String(localized: "编辑规则"))
            } icon: {
                Image(systemName: isNew ? "plus.circle.fill" : "pencil.circle.fill")
                    .foregroundStyle(DesignTokens.Colors.accent)
            }
            .font(DesignTokens.TypeSize.cardTitleFont)
            HStack(spacing: 10) {
                Text("条件")
                    .foregroundStyle(DesignTokens.Colors.textSecondary)
                    .accessibilityHidden(true)
                SelectMenu(
                    String(localized: "条件"), selection: $form.kind,
                    options: RuleForm.Kind.allCases.map { .init($0.title, value: $0) })
                    .controlSize(.small)
            }
            VStack(alignment: .leading, spacing: 10) {
                conditionFields
            }
            HStack(spacing: 10) {
                Text("动作")
                    .foregroundStyle(DesignTokens.Colors.textSecondary)
                    .accessibilityHidden(true)
                SelectMenu(
                    String(localized: "动作"), selection: $form.action, sections: actionSections)
                    .controlSize(.small)
                    .frame(maxWidth: .infinity, alignment: .leading)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            if customTargets == nil {
                Text("可先在自定义区域设置每台风扇的转速，再选为规则动作。")
                    .font(DesignTokens.TypeSize.metadataFont)
                    .foregroundStyle(DesignTokens.Colors.textSecondary)
            }
            if saveFailed {
                Label("无法保存规则。", systemImage: "exclamationmark.circle.fill")
                    .font(DesignTokens.TypeSize.metadataFont)
                    .foregroundStyle(DesignTokens.Colors.statusCritical)
            }
            HStack(spacing: 8) {
                Spacer()
                Button("取消", action: cancel)
                    .buttonStyle(SoftButtonStyle())
                Button(isNew ? String(localized: "添加") : String(localized: "保存")) {
                    saveFailed = !save(edited)
                }
                .buttonStyle(PrimaryButtonStyle())
                .disabled(!AutomationRuleEditing.isValid(edited) || !durationInputValid)
            }
        }
        .font(DesignTokens.TypeSize.bodyFont.monospacedDigit())
        .tint(DesignTokens.Colors.accentFill)
        .onChange(of: form.seconds) { value in
            secondsInput = String(Int(value))
        }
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
            HStack(spacing: 10) {
                Text("选择传感器")
                    .foregroundStyle(DesignTokens.Colors.textSecondary)
                    .accessibilityHidden(true)
                SelectMenu(
                    String(localized: "选择传感器"), selection: $form.sensorID,
                    options: sensors.map { .init($0.title, value: $0.id) })
                    .controlSize(.small)
                    .frame(maxWidth: .infinity, alignment: .leading)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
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
        VStack(alignment: .leading, spacing: 4) {
            HStack {
                Stepper(value: $form.seconds, in: AutomationRuleEditing.durationRange, step: 1) {
                    Text("持续 \(AutomationFormat.duration(form.seconds))")
                }
                TextField("秒", text: $secondsInput)
                    .frame(width: 81)
                    .accessibilityLabel("持续秒数")
                    .onChange(of: secondsInput) { input in
                        if let value = Int(input), AutomationRuleEditing.durationRange.contains(Double(value)) {
                            form.seconds = Double(value)
                        }
                    }
                Text("秒")
                    .foregroundStyle(DesignTokens.Colors.textSecondary)
            }
            if !durationInputValid {
                Text("请输入 0–86,400 之间的整数秒数。")
                    .font(DesignTokens.TypeSize.metadataFont)
                    .foregroundStyle(DesignTokens.Colors.statusCritical)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
    }

    private var durationInputValid: Bool {
        guard form.kind == .cpu || form.kind == .temperature else { return true }
        guard let value = Int(secondsInput) else { return false }
        return AutomationRuleEditing.durationRange.contains(Double(value))
    }

    private var actionSections: [SelectMenu<FanMode>.Section] {
        var sections: [SelectMenu<FanMode>.Section] = [
            .init(
                id: 0,
                options: [
                    .init(
                        FanMode.automatic.title(presets: presets, curves: curves),
                        value: .automatic)
                ] + BoostLevel.allCases.map { level in
                    .init(level.title, value: .boost(level))
                })
        ]
        if !presets.isEmpty {
            sections.append(
                .init(
                    String(localized: "预设"), id: 1,
                    options: presets.map { .init($0.name, value: .preset($0.id)) }))
        }
        if !curves.isEmpty {
            sections.append(
                .init(
                    String(localized: "曲线"), id: 2,
                    options: curves.map { .init($0.name, value: .curve($0.id)) }))
        }

        var additionalOptions: [SelectMenu<FanMode>.Option] = []
        if case .custom(let targets) = original.action {
            additionalOptions.append(
                .init(
                    String(localized: "已保存的自定义转速 · \(DisplayFormat.targets(targets))"),
                    value: original.action))
        }
        if let customTargets, original.action != .custom(customTargets) {
            additionalOptions.append(
                .init(
                    String(localized: "当前自定义转速 · \(DisplayFormat.targets(customTargets))"),
                    value: .custom(customTargets)))
        }
        if !AutomationRuleEditing.exists(
            original.action, presetIDs: Set(presets.map(\.id)), curveIDs: Set(curves.map(\.id)))
        {
            additionalOptions.append(
                .init(
                    String(localized: "\(original.action.title(presets: presets, curves: curves))（已删除）"),
                    value: original.action))
        }
        if !additionalOptions.isEmpty {
            sections.append(.init(id: 3, options: additionalOptions))
        }
        return sections
    }

    private func note(_ text: String) -> some View {
        Text(text)
            .font(DesignTokens.TypeSize.metadataFont)
            .foregroundStyle(DesignTokens.Colors.textSecondary)
            .fixedSize(horizontal: false, vertical: true)
    }
}
