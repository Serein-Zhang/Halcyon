import HalcyonCore
import HalcyonUI
import MistCore
import SwiftUI

struct FanControlView: View {
    @EnvironmentObject private var state: PanelState
    @EnvironmentObject private var draft: FanControlDraft
    @State private var editingCustom = false
    @State private var naming: PresetNaming?

    var body: some View {
        let snapshot = state.snapshot
        let fans = snapshot?.fanList ?? []
        let unsupportedReason: String? = {
            if case .unsupported(let reason) = state.controlSupport { return HelperReason.localized(reason) }
            return nil
        }()
        let locked = unsupportedReason != nil || helperInstalling || state.isBusy
        ScrollView {
            VStack(alignment: .leading, spacing: Theme.sectionSpacing) {
                PageHeader(String(localized: "风扇控制"), subtitle: subtitle(snapshot)) {
                    HStack(spacing: 8) {
                        if case .beta = state.controlSupport {
                            StatusPill(title: String(localized: "测试版"), color: Theme.power)
                                .help("此机型的风扇控制尚在测试，请留意风扇状态。")
                                .accessibilityLabel("测试版")
                                .accessibilityHint("此机型的风扇控制尚在测试，请留意风扇状态")
                        }
                        Text(state.status.title(presets: draft.presets, curves: state.curves))
                            .font(.app(.callout).weight(.medium))
                            .foregroundStyle(
                                state.status.isFanfoldControlling ? Color.accentColor : Color.secondary)
                            .motion(Motion.status, value: state.status, moves: false)
                    }
                }
                FanColumn(snapshot: snapshot)
                ProControlNotice()
                if case .beta = state.controlSupport {
                    Text("此机型的风扇控制尚在测试，请留意风扇状态。")
                        .font(.app(.caption))
                        .foregroundStyle(.secondary)
                }
                if showsControlBanner {
                    ControlBanner()
                }
                ControlHint(unsupportedReason: unsupportedReason)
                ModeList(fans: fans, locked: locked, naming: $naming)
                CustomSection(
                    fans: fans, locked: locked, naming: $naming, editing: $editingCustom)
                if let curve = draft.curveDraft {
                    FanCurveEditor(
                        curve: Binding(
                            get: { draft.curveDraft ?? curve },
                            // A late write from a closed or replaced editor must not reopen it.
                            set: { edited in
                                if draft.curveDraft?.id == edited.id { draft.curveDraft = edited }
                            }),
                        fans: fans, locked: locked
                    )
                    .id(curve.id)
                    .padding(20)
                    .instrumentCard()
                }
                AutomationRulesSection()
                HistoryCard(metric: .fanSpeed)
                ControlFooter()
            }
            .padding(Theme.pagePadding)
        }
        .onAppear {
            draft.loadPresets()
            state.loadCurves()
            if let targets = state.mode.customTargets, draft.validatedTargets(for: fans) == nil {
                draft.loadDraft(from: targets)
            }
            if draft.curveDraft == nil, let id = state.mode.curveID {
                draft.curveDraft = state.curves.first { $0.id == id }
            }
        }
        .sheet(item: $naming) { naming in
            PresetNameSheet(naming: naming, fans: fans)
                .environmentObject(draft)
        }
    }

    private var showsControlBanner: Bool {
        if case .unavailable = state.status, state.helper == .notInstalled || state.helper == .outdated {
            return false
        }
        return true
    }

    /// Installing the helper locks the mode controls.
    private var helperInstalling: Bool {
        state.helper == .installing
    }

    private func subtitle(_ snapshot: HardwareSnapshot?) -> String {
        guard let snapshot else { return String(localized: "正在读取风扇…") }
        switch snapshot.fans {
        case .available(let fans): return String(localized: "\(snapshot.model) · \(fans.count) 台风扇")
        case .fanless: return String(localized: "\(snapshot.model) · 没有风扇")
        case .unsupported, .unavailable, .notSampled: return String(localized: "\(snapshot.model) · 风扇读数不可用")
        }
    }
}

private struct FanColumn: View {
    let snapshot: HardwareSnapshot?

    var body: some View {
        VStack(alignment: .leading, spacing: Theme.rowSpacing) {
            switch snapshot?.fans {
            case .available(let fans) where !fans.isEmpty:
                LazyVGrid(
                    columns: [GridItem(.adaptive(minimum: 300), spacing: Theme.rowSpacing)],
                    alignment: .leading, spacing: Theme.rowSpacing
                ) {
                    ForEach(fans) { fan in
                        FanOverview(fan: fan)
                    }
                }
            case .available, .unavailable:
                FanStateCard(
                    symbol: "exclamationmark.triangle", title: String(localized: "风扇读数不可用"),
                    detail: String(localized: "风扇接口存在，但没有读到可信的风扇数量。"))
            case .fanless:
                FanStateCard(
                    symbol: "wind", title: String(localized: "此机型没有风扇"),
                    detail: String(localized: "无风扇机型依靠被动散热；清晏只显示温度与功耗。"))
            case .unsupported:
                FanStateCard(
                    symbol: "questionmark.circle", title: String(localized: "不支持风扇监测"),
                    detail: String(localized: "没有找到此机型受支持的风扇接口。"))
            case .notSampled, nil:
                FanStateCard(
                    symbol: "hourglass", title: String(localized: "正在读取风扇"),
                    detail: String(localized: "首次采样完成后显示。"))
            }
        }
    }
}

private extension FanMode {
    var customTargets: [Int: Int]? {
        guard case .custom(let targets) = self else { return nil }
        return targets
    }
}

private struct FanOverview: View {
    @EnvironmentObject private var state: PanelState
    @EnvironmentObject private var draft: FanControlDraft
    let fan: FanReading

    var body: some View {
        let range = ScaleBar.fanRange(fan)
        let rpmValue = DisplayFormat.rpmValue(fan.rpm)
        let target = fan.targetRPM.flatMap { $0.isFinite && $0 >= 0 ? $0 : nil }
        VStack(alignment: .leading, spacing: Theme.rowSpacing) {
            HStack(alignment: .top, spacing: 10) {
                FanGlyph(rpm: fan.rpm, tint: Theme.fanColor(fan.id))
                VStack(alignment: .leading, spacing: 3) {
                    Text("风扇 \(fan.id + 1)").font(.app(.subheadline).weight(.semibold))
                    Text("实际转速").font(.app(.caption)).foregroundStyle(.secondary)
                }
                Spacer(minLength: 8)
                VStack(alignment: .trailing, spacing: 3) {
                    RollingReadout(
                        text: rpmValue,
                        font: .instrumentDigits(size: 30, weight: .light),
                        color: .labelColor,
                        unit: rpmValue == DisplayFormat.unavailable ? nil : "RPM",
                        unitFont: .instrumentDigits(size: 12, weight: .regular))
                    Text(shareOfMaximum).font(.app(.caption)).foregroundStyle(.secondary)
                }
            }
            FanProgressBar(
                fraction: ScaleBar.fraction(fan.rpm, in: range),
                target: ScaleBar.fraction(target, in: range),
                controlling: state.status.isFanfoldControlling, tint: Theme.fanColor(fan.id)
            )
            .help("刻度为风扇报告的最低至最高转速，标记表示控制器当前的目标转速。")
            HStack {
                Text(
                    range.map { DisplayFormat.rpmValue($0.lowerBound) }
                        ?? String(localized: "范围不可用"))
                Spacer(minLength: 6)
                Text("目标 \(DisplayFormat.rpm(target))")
                    .help("风扇控制器当前追随的目标转速（SMC F\(fan.id)Tg）")
                Spacer(minLength: 6)
                Text(range.map { DisplayFormat.rpmValue($0.upperBound) } ?? "")
            }
            .font(.app(.caption).monospacedDigit())
            .foregroundStyle(.secondary)
            Text(state.status.title(presets: draft.presets, curves: state.curves))
                .font(.app(.caption))
                .foregroundStyle(
                    state.status.isFanfoldControlling ? Color.accentColor : Color.secondary)
        }
        .padding(18)
        .frame(maxWidth: .infinity, alignment: .leading)
        .instrumentCard()
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("风扇 \(fan.id + 1)")
        .accessibilityValue(
            "实际转速 \(DisplayFormat.rpm(fan.rpm))，\(shareOfMaximum)，目标转速 \(DisplayFormat.rpm(target))，最低 \(DisplayFormat.rpm(range?.lowerBound))，最高 \(DisplayFormat.rpm(range?.upperBound))，\(state.status.title(presets: draft.presets, curves: state.curves))"
        )
    }

    private var shareOfMaximum: String {
        guard let rpm = fan.rpm, rpm.isFinite, rpm >= 0, let maximum = fan.maximumRPM,
            maximum.isFinite, maximum > 0
        else { return String(localized: "占最高转速 —") }
        return String(localized: "占最高转速 \(DisplayFormat.percent(rpm / maximum))")
    }
}

// MARK: - Hint

/// At most one line about what stands between the user and fan control.
private struct ControlHint: View {
    let unsupportedReason: String?
    @EnvironmentObject private var state: PanelState
    @EnvironmentObject private var draft: FanControlDraft
    @EnvironmentObject private var launchAtLogin: LaunchAtLoginController

    var body: some View {
        if let unsupportedReason {
            HintRow(text: unsupportedReason)
        } else {
            switch state.helper {
            case .notInstalled, .outdated:
                let outdated = state.helper == .outdated
                HintRow(
                    text: outdated
                        ? String(localized: "清晏已更新，需要更新后台助手（输入一次密码）。")
                        : String(localized: "切换风扇模式需要安装后台助手，只需输入一次密码。"),
                    note: state.message
                ) {
                    Button(outdated ? String(localized: "更新后台助手…") : String(localized: "安装后台助手…")) { requestInstall() }
                }
            case .unreachable:
                HintRow(text: PanelState.unreachableMessage, note: state.message) {
                    Button("打开登录项设置") { launchAtLogin.openLoginItemsSettings() }
                    Button("重新安装…") { requestInstall() }
                }
            case .checking, .ready, .installing:
                statusHint
            }
        }
    }

    @ViewBuilder private var statusHint: some View {
        switch state.status {
        case .fallback(let reason):
            HintRow(text: reason, note: state.message) {
                if state.mode != .automatic {
                    Button("重新应用") {
                        Task { await state.select(state.mode, presets: draft.presets) }
                    }
                    .disabled(state.isBusy)
                }
            }
        case .failed(let reason):
            HintRow(text: reason, color: Theme.alarm, note: state.message)
        case .automatic, .applying, .controlling, .unavailable:
            if let message = state.message {
                HintRow(text: message)
            }
        }
    }

    private func requestInstall() {
        state.installRequest = InstallRequest(mode: state.mode)
    }
}

private struct HintRow<Actions: View>: View {
    let text: String
    var color: Color = .primary
    /// The latest action's result, when it differs from the hint itself.
    var note: String? = nil
    @ViewBuilder var actions: () -> Actions

    var body: some View {
        HStack(alignment: .center, spacing: Theme.rowSpacing) {
            VStack(alignment: .leading, spacing: 3) {
                Text(text)
                    .font(.app(.callout))
                    .foregroundStyle(color)
                    .fixedSize(horizontal: false, vertical: true)
                if let note, note != text {
                    Text(note)
                        .font(.app(.caption))
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
            Spacer(minLength: 12)
            actions()
                .buttonStyle(SoftButtonStyle())
        }
        .padding(16)
        .instrumentCard()
    }
}

extension HintRow where Actions == EmptyView {
    init(text: String, color: Color = .primary, note: String? = nil) {
        self.init(text: text, color: color, note: note) { EmptyView() }
    }
}

// MARK: - Modes

private struct ModeList: View {
    let fans: [FanReading]
    let locked: Bool
    @Binding var naming: PresetNaming?
    @EnvironmentObject private var state: PanelState
    @EnvironmentObject private var draft: FanControlDraft
    @AppStorage(SettingsKey.temperatureUnit) private var unit = AppSettings.standard.temperatureUnit

    var body: some View {
        VStack(alignment: .leading, spacing: Theme.sectionSpacing) {
            VStack(alignment: .leading, spacing: 12) {
                CardHeader(String(localized: "一键档位"), symbol: "speedometer") {
                    Text("按每台风扇的转速范围计算")
                }
                row(.automatic, title: String(localized: "系统自动"), detail: String(localized: "macOS 根据温度和负载调节"))
                HStack(alignment: .top, spacing: 12) {
                    ForEach(BoostLevel.allCases, id: \.self) { level in
                        boostCard(level)
                    }
                }
            }
            .padding(20)
            .instrumentCard()

            VStack(alignment: .leading, spacing: 10) {
                CardHeader(String(localized: "预设"), symbol: "slider.horizontal.3")
                if draft.presets.isEmpty {
                    Text("尚无预设。可在自定义中设定转速并存储。")
                        .font(.app(.callout)).foregroundStyle(.secondary)
                } else {
                    ForEach(draft.presets) { preset in presetRow(preset) }
                }
                if draft.presetReadFailed {
                    storageProblem(String(localized: "无法读取已保存的预设，未覆盖原有数据。"))
                } else if draft.presetWriteFailed {
                    storageProblem(String(localized: "无法更新已保存的预设。"))
                }
            }
            .padding(20)
            .instrumentCard(selected: {
                if case .preset = state.mode { return true }
                return false
            }())

            VStack(alignment: .leading, spacing: 10) {
                CardHeader(String(localized: "曲线"), symbol: "chart.xyaxis.line")
                ForEach(state.curves) { curve in curveRow(curve) }
                ModeRow(title: String(localized: "新建曲线…"), detail: String(localized: "按传感器温度自动调整转速"), symbol: "plus") {
                    draft.curveDraft = FanCurve.template(name: FanCurveEditing.newName(in: state.curves))
                }
                .disabled(state.curveReadFailed || locked)
                if state.curveReadFailed {
                    storageProblem(String(localized: "无法读取已保存的曲线，未覆盖原有数据。"))
                } else if state.curveWriteFailed {
                    storageProblem(String(localized: "无法更新已保存的曲线。"))
                }
            }
            .padding(20)
            .instrumentCard(selected: state.mode.curveID != nil)
        }
    }

    private func boostCard(_ level: BoostLevel) -> some View {
        let mode = FanMode.boost(level)
        let selected = state.mode == mode
        let targets = level.targets(for: fans).map { DisplayFormat.targets($0) }
            ?? DisplayFormat.unavailable
        return Button {
            Task { await state.select(mode, presets: draft.presets) }
        } label: {
            VStack(alignment: .leading, spacing: 10) {
                HStack {
                    Image(systemName: "speedometer")
                        .foregroundStyle(.secondary)
                    Text(level.title).font(.app(.subheadline).weight(.semibold))
                    Spacer(minLength: 4)
                    Text("\(level.rawValue)%").font(.app(.caption).monospacedDigit())
                        .foregroundStyle(.secondary)
                }
                Text(targets)
                    .font(.system(size: 17 + Theme.fontIncrease, weight: .medium).monospacedDigit())
                    .lineLimit(1)
                    .minimumScaleFactor(0.75)
                if state.status == .applying(mode) {
                    ProgressView().controlSize(.mini)
                } else {
                    Text(selected ? String(localized: "当前选中") : String(localized: "点击切换"))
                        .font(.app(.caption)).foregroundStyle(.secondary)
                }
            }
            .frame(maxWidth: .infinity, minHeight: 78, alignment: .topLeading)
            .padding(14)
        }
        .buttonStyle(CardButtonStyle(selected: selected))
        .disabled(locked)
        .accessibilityLabel(level.title)
        .accessibilityValue("\(level.rawValue)% · \(targets)")
        .accessibilityAddTraits(selected ? .isSelected : [])
    }

    private func storageProblem(_ text: String) -> some View {
        Text(text)
            .font(.app(.caption))
            .foregroundStyle(Theme.alarm)
    }

    private func row(_ mode: FanMode, title: String, detail: String) -> some View {
        ModeRow(
            title: title, detail: detail, selected: state.mode == mode,
            applying: state.status == .applying(mode)
        ) {
            Task { await state.select(mode, presets: draft.presets) }
        }
        .disabled(locked)
    }

    private func presetRow(_ preset: FixedRPMPreset) -> some View {
        let matches = FixedRPMPresetEditing.matchesFans(preset, fans: fans)
        let detail =
            matches || fans.isEmpty ? DisplayFormat.targets(preset.targets) : String(localized: "与当前风扇不匹配")
        return row(.preset(preset.id), title: preset.name, detail: detail)
            .disabled(!matches)
            .contextMenu {
                Button("重命名…") { naming = .rename(preset) }
                Button("用自定义值更新") { draft.updatePreset(id: preset.id, fans: fans) }
                    .disabled(!matches || draft.validatedTargets(for: fans) == nil)
                Divider()
                Button("删除", role: .destructive) { delete(preset) }
            }
    }


    /// Selecting a curve also opens it in the editor, where its live reading is plotted; clicking
    /// the curve already in control only opens it, since every request restarts the helper's checks.
    private func curveRow(_ curve: FanCurve) -> some View {
        let mode = FanMode.curve(curve.id)
        let sensor = FanCurve.sensorName(curve.sensorID, in: state.snapshot)
        // The raw reading, and the output for the smoothed reading the curve actually follows.
        let output = state.outputCelsius(for: curve).map {
            DisplayFormat.number(curve.percent(at: $0), fractionDigits: 0)
        }
        let reading = curve.reading(in: state.snapshot).map { celsius in
            let temperature = DisplayFormat.temperature(celsius, unit: unit, fractionDigits: 0)
            return "\(temperature) → \(output ?? DisplayFormat.unavailable)%"
        }
        return ModeRow(
            title: curve.name, detail: "\(sensor) · \(reading ?? DisplayFormat.unavailable)",
            selected: state.mode == mode, applying: state.status == .applying(mode)
        ) {
            if draft.curveDraft?.id != curve.id { draft.curveDraft = curve }
            guard state.mode != mode || !state.status.isFanfoldControlling else { return }
            Task { await state.select(mode, presets: draft.presets) }
        }
        .disabled(locked)
        .contextMenu {
            Button("编辑…") {
                if draft.curveDraft?.id != curve.id { draft.curveDraft = curve }
            }
            Divider()
            Button("删除", role: .destructive) {
                Task {
                    guard await state.deleteCurve(id: curve.id, presets: draft.presets) else { return }
                    if draft.curveDraft?.id == curve.id { draft.curveDraft = nil }
                }
            }
        }
    }

    private func delete(_ preset: FixedRPMPreset) {
        Task {
            if state.mode == .preset(preset.id) {
                await state.select(.automatic, presets: draft.presets)
            }
            // A preset still in use stays, e.g. when another action was in progress.
            guard state.mode != .preset(preset.id) else { return }
            draft.deletePreset(id: preset.id)
        }
    }
}

private struct ModeRow: View {
    let title: String
    let detail: String
    var selected = false
    var applying = false
    /// Replaces the selection circle on a row that acts instead of selecting a mode.
    var symbol: String?
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            HStack(spacing: 10) {
                Image(systemName: symbol ?? (selected ? "largecircle.fill.circle" : "circle"))
                    .foregroundStyle(selected ? Color.accentColor : Theme.faint)
                    .frame(width: 16)
                    .accessibilityHidden(true)
                Text(title)
                    .font(.app(.body))
                    .lineLimit(1)
                Spacer(minLength: 12)
                if applying {
                    ProgressView().controlSize(.mini)
                } else {
                    Text(detail)
                        .font(.system(size: 11 + Theme.fontIncrease, design: .monospaced))
                        .foregroundStyle(Theme.faint)
                        .lineLimit(1)
                }
            }
            .padding(.horizontal, 10)
            .padding(.vertical, 8)
            .contentShape(Rectangle())
            .motion(Motion.status, value: selected, moves: false)
        }
        .buttonStyle(RowButtonStyle())
        .accessibilityLabel(title)
        .accessibilityValue(applying ? String(localized: "正在切换") : detail)
        .accessibilityAddTraits(selected ? .isSelected : [])
    }
}

// MARK: - Custom targets
private struct CustomSection: View {
    let fans: [FanReading]
    let locked: Bool
    @Binding var naming: PresetNaming?
    @Binding var editing: Bool
    @EnvironmentObject private var state: PanelState
    @EnvironmentObject private var draft: FanControlDraft

    var body: some View {
        let current = state.mode.customTargets
        VStack(alignment: .leading, spacing: 12) {
            CardHeader(String(localized: "自定义"), symbol: "slider.horizontal.3")
            ModeRow(
                title: String(localized: "固定转速"),
                detail: current.map { DisplayFormat.targets($0) } ?? String(localized: "设定每台风扇的固定转速"),
                selected: current != nil,
                applying: current != nil && state.status == .applying(state.mode)
            ) {
                if let current { draft.loadDraft(from: current) }
                editing = true
            }
            .disabled(locked)
            if editing || current != nil {
                Divider()
                CustomEditor(fans: fans, locked: locked, naming: $naming)
            }
        }
        .padding(20)
        .instrumentCard(selected: current != nil)
    }
}


private struct CustomEditor: View {
    let fans: [FanReading]
    let locked: Bool
    @Binding var naming: PresetNaming?
    @EnvironmentObject private var state: PanelState
    @EnvironmentObject private var draft: FanControlDraft

    var body: some View {
        let targets = draft.validatedTargets(for: fans)
        VStack(alignment: .leading, spacing: Theme.rowSpacing) {
            Text("为每台风扇设定目标转速")
                .font(.app(.caption))
                .foregroundStyle(.secondary)
            if fans.isEmpty {
                Text("读不到风扇信息，暂时无法设定。")
                    .font(.app(.callout))
                    .foregroundStyle(.secondary)
            }
            ForEach(fans) { fan in
                FanTargetRow(fan: fan, fans: fans)
            }
            if fans.count > 1 {
                Toggle(
                    "同步所有风扇",
                    isOn: Binding(
                        get: { draft.syncAllFans },
                        set: { draft.setSyncAllFans($0, among: fans) })
                )
                .toggleStyle(.switch)
                .controlSize(.small)
            }
            HStack(spacing: 10) {
                Button("存为预设…") { naming = .save }
                    .disabled(targets == nil || draft.presetReadFailed)
                Spacer(minLength: 12)
                Button("应用") {
                    guard let targets else { return }
                    Task { await state.select(.custom(targets), presets: draft.presets) }
                }
                .buttonStyle(.borderedProminent)
                .disabled(targets == nil || locked)
            }
        }
    }
}

private struct FanTargetRow: View {
    let fan: FanReading
    let fans: [FanReading]
    @EnvironmentObject private var draft: FanControlDraft

    var body: some View {
        let range = FixedRPMPresetEditing.range(for: fan)
        let value = draft.validatedRPM(for: fan)
        VStack(alignment: .leading, spacing: 6) {
            HStack(alignment: .center, spacing: 10) {
                Text("风扇 \(fan.id + 1)")
                Text("实测 \(DisplayFormat.rpm(fan.rpm))")
                    .font(.system(size: 11 + Theme.fontIncrease, design: .monospaced))
                    .foregroundStyle(Theme.faint)
                Spacer(minLength: 8)
                AccessibleDraftTextField(
                    placeholder: String(localized: "未设置"),
                    text: Binding(
                        get: { draft.text(for: fan) },
                        set: { draft.setText($0, for: fan, among: fans) }),
                    monospacedDigits: true,
                    alignment: .right,
                    accessibilityLabel: String(localized: "风扇 \(fan.id + 1) 的目标转速，单位 RPM"),
                    accessibilityHint: range.map { String(localized: "请输入 \($0.lowerBound) 至 \($0.upperBound) 的整数") }
                        ?? String(localized: "支持范围不可用")
                )
                .frame(width: 92)
                .disabled(range == nil)
                Text("RPM").font(.app(.caption)).foregroundStyle(.secondary)
            }
            if let range, range.lowerBound < range.upperBound {
                // Values snap to whole hundreds through the binding.
                Slider(
                    value: Binding(
                        get: { Double(value ?? range.lowerBound) },
                        set: {
                            draft.setText(
                                String(FanTargetMath.rounded($0, in: range)), for: fan, among: fans)
                        }),
                    in: Double(range.lowerBound)...Double(range.upperBound)
                ) {
                    Text("风扇 \(fan.id + 1) 目标转速")
                } minimumValueLabel: {
                    Text(DisplayFormat.rpm(range.lowerBound))
                } maximumValueLabel: {
                    Text(DisplayFormat.rpm(range.upperBound))
                }
                .labelsHidden()
                .font(.system(size: 11 + Theme.fontIncrease, design: .monospaced))
                .foregroundStyle(Theme.faint)
                .opacity(value == nil ? 0.55 : 1)
                .accessibilityHidden(true)
            } else if range == nil {
                Text("支持范围不可用").font(.app(.caption)).foregroundStyle(.secondary)
            }
            if draft.isInvalid(fan), let range {
                Text("请输入 \(DisplayFormat.rpm(range.lowerBound))–\(DisplayFormat.rpm(range.upperBound)) 的整数")
                    .font(.app(.caption))
                    .foregroundStyle(Theme.alarm)
            }
        }
    }
}

// MARK: - Preset names

private enum PresetNaming: Identifiable {
    case save
    case rename(FixedRPMPreset)

    var id: String { presetID?.uuidString ?? "save" }

    var presetID: UUID? {
        guard case .rename(let preset) = self else { return nil }
        return preset.id
    }
}

private struct PresetNameSheet: View {
    let naming: PresetNaming
    let fans: [FanReading]
    @EnvironmentObject private var draft: FanControlDraft
    @Environment(\.dismiss) private var dismiss
    @State private var name: String
    @State private var problem: String?

    init(naming: PresetNaming, fans: [FanReading]) {
        self.naming = naming
        self.fans = fans
        if case .rename(let preset) = naming {
            _name = State(initialValue: preset.name)
        } else {
            _name = State(initialValue: "")
        }
    }

    var body: some View {
        let renaming = naming.presetID != nil
        VStack(alignment: .leading, spacing: 12) {
            Text(renaming ? String(localized: "重命名预设") : String(localized: "存为预设")).font(.app(.headline))
            AccessibleDraftTextField(
                placeholder: String(localized: "预设名称"), text: $name, accessibilityLabel: String(localized: "预设名称"))
            if let problem {
                Text(problem)
                    .font(.app(.caption))
                    .foregroundStyle(Theme.alarm)
            }
            HStack {
                Spacer()
                Button("取消") { dismiss() }
                    .keyboardShortcut(.cancelAction)
                Button(renaming ? String(localized: "重命名") : String(localized: "保存")) { commit() }
                    .keyboardShortcut(.defaultAction)
            }
        }
        .padding(20)
        .frame(width: 390)
    }

    private func commit() {
        let normalized = FixedRPMPresetEditing.normalizedName(name)
        guard !normalized.isEmpty else {
            problem = String(localized: "请输入名称。")
            return
        }
        guard
            !FixedRPMPresetEditing.hasName(
                normalized, in: draft.presets, excluding: naming.presetID)
        else {
            problem = String(localized: "已有同名预设。")
            return
        }
        let saved: Bool
        switch naming {
        case .save: saved = draft.savePreset(named: normalized, fans: fans) != nil
        case .rename(let preset): saved = draft.renamePreset(id: preset.id, to: normalized)
        }
        guard saved else {
            problem = draft.presetReadFailed
                ? String(localized: "无法读取已保存的预设，未覆盖原有数据。")
                : String(localized: "无法保存预设。")
            return
        }
        dismiss()
    }
}

// MARK: - Footer

private struct ControlFooter: View {
    var body: some View {
        HStack(alignment: .center, spacing: 6) {
            Text("切换立即生效。退出清晏、Mac 睡眠或芯片温度过高时，风扇会交回系统自动。")
                .font(.app(.caption))
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
            InfoPopoverButton(label: String(localized: "说明")) {
                ControlDetails()
            }
        }
    }
}

private struct ControlDetails: View {
    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            bullet(String(localized: "设定的是固定转速，可在最低到最高之间任选。"))
            bullet(String(localized: "后台助手每秒检查一次。系统热压力升高，或芯片温度持续 5 秒达到 95 °C 时（风扇已接近最高转速时除外），会交回系统自动。"))
            bullet(String(localized: "风扇模式被系统或其他风扇软件改动时，会重新设定一次；一分钟内再被改动就交回系统。"))
            bullet(String(localized: "曲线由清晏计算，退出清晏后交回系统自动。"))
            bullet(String(localized: "Apple 芯片且带风扇的 Mac 可使用控制；Mac17,9 经验证，其他机型为测试版。Intel Mac 仅提供监测。"))
        }
        .font(.app(.callout))
        .foregroundStyle(.secondary)
        .fixedSize(horizontal: false, vertical: true)
    }

    private func bullet(_ text: String) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 6) {
            Text("•")
            Text(text).fixedSize(horizontal: false, vertical: true)
        }
    }
}
