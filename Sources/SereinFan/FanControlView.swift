import HalcyonCore
import HalcyonUI
import MistCore
import SwiftUI

/// The page's module color: card marks, fan tiles and level meters.
private var pageTint: Color { SidebarPage.fanControl.tint }

/// Reads top-down: the fans now, who holds them, the modes to choose from, then rules and history.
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
                PageHeader(
                    String(localized: "风扇控制"), subtitle: subtitle(snapshot),
                    symbol: SidebarPage.fanControl.symbol, tint: pageTint
                ) {
                    if case .beta = state.controlSupport {
                        StatusPill(title: String(localized: "测试版"), color: Theme.power)
                            .help("此机型的风扇控制尚在测试，请留意风扇状态。")
                            .accessibilityLabel("测试版")
                            .accessibilityHint("此机型的风扇控制尚在测试，请留意风扇状态")
                    }
                }
                // Now: what the fans do, and who holds them.
                VStack(alignment: .leading, spacing: Theme.gridSpacing) {
                    FanColumn(snapshot: snapshot)
                    ControlStatusCard(
                        unsupportedReason: unsupportedReason, showsStatus: showsStatusRow)
                }
                // Choices: quick modes, exact speeds, saved presets and curves.
                VStack(alignment: .leading, spacing: Theme.gridSpacing) {
                    ModeList(
                        fans: fans, locked: locked,
                        lockNote: lockNote(unsupported: unsupportedReason != nil))
                    CustomSection(
                        fans: fans, locked: locked, naming: $naming, editing: $editingCustom)
                    EqualColumns(counts: [2, 1], minWidth: 300) {
                        PresetList(fans: fans, locked: locked, naming: $naming)
                        CurveList(locked: locked)
                    }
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
                        .padding(Theme.cardPadding)
                        .instrumentCard()
                    }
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

    /// False while the status would only say that control waits for the helper the hint offers.
    private var showsStatusRow: Bool {
        if case .unavailable = state.status, state.helper == .notInstalled || state.helper == .outdated {
            return false
        }
        return true
    }

    /// Installing the helper locks the mode controls.
    private var helperInstalling: Bool {
        state.helper == .installing
    }

    /// Why the modes are dimmed, next to them; the full reason sits in the status card.
    private func lockNote(unsupported: Bool) -> LockNote? {
        if unsupported { return LockNote(text: String(localized: "控制不可用"), inProgress: false) }
        if helperInstalling {
            return LockNote(text: String(localized: "正在安装后台助手…"), inProgress: true)
        }
        if state.isBusy { return LockNote(text: String(localized: "正在切换…"), inProgress: true) }
        return nil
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

// MARK: - Fans

private struct FanColumn: View {
    let snapshot: HardwareSnapshot?

    var body: some View {
        switch snapshot?.fans {
        case .available(let fans) where !fans.isEmpty:
            EqualColumns(counts: [2, 1], minWidth: 300) {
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

/// Marks for the modes, shared by the mode cards, list headers and the status card.
private enum ModeSymbol {
    static let automatic = "a.circle"
    static let preset = "bookmark"
    static let custom = "slider.horizontal.3"
    static let curve = "chart.xyaxis.line"
}

private extension FanMode {
    var customTargets: [Int: Int]? {
        guard case .custom(let targets) = self else { return nil }
        return targets
    }

    var symbol: String {
        switch self {
        case .automatic: ModeSymbol.automatic
        case .boost(let level): level.symbol
        case .preset: ModeSymbol.preset
        case .custom: ModeSymbol.custom
        case .curve: ModeSymbol.curve
        }
    }
}

private extension BoostLevel {
    /// The needle sits where the level puts the fans in their range.
    var symbol: String {
        switch self {
        case .balanced: "gauge.with.dots.needle.50percent"
        case .strong: "gauge.with.dots.needle.67percent"
        case .full: "gauge.with.dots.needle.100percent"
        }
    }
}

/// The actual reading is primary; the controller target and reported range are separate.
private struct FanOverview: View {
    @EnvironmentObject private var state: PanelState
    let fan: FanReading

    var body: some View {
        let range = ScaleBar.fanRange(fan)
        let rpmValue = DisplayFormat.rpmValue(fan.rpm)
        let target = fan.targetRPM.flatMap { $0.isFinite && $0 >= 0 ? $0 : nil }
        let actualFraction = fan.rpm.flatMap { rpm -> Double? in
            guard let range, range.contains(rpm) else { return nil }
            return ScaleBar.fraction(rpm, in: range)
        }
        let targetFraction = target.flatMap { rpm -> Double? in
            guard let range, range.contains(rpm) else { return nil }
            return ScaleBar.fraction(rpm, in: range)
        }
        let controlling = state.status.isFanfoldControlling
        let targetColor = controlling && target != nil ? Theme.accent : Color.secondary
        VStack(alignment: .leading, spacing: 12) {
            ViewThatFits(in: .horizontal) {
                HStack(alignment: .center, spacing: 12) {
                    heading
                    Spacer(minLength: 8)
                    readout(rpmValue: rpmValue, target: target, targetFraction: targetFraction, targetColor: targetColor)
                }
                VStack(alignment: .leading, spacing: 8) {
                    heading
                    readout(rpmValue: rpmValue, target: target, targetFraction: targetFraction, targetColor: targetColor)
                        .frame(maxWidth: .infinity, alignment: .trailing)
                }
            }
            VStack(alignment: .leading, spacing: 4) {
                if let range {
                    if actualFraction != nil || targetFraction != nil {
                        FanProgressBar(
                            fraction: actualFraction, target: targetFraction,
                            controlling: controlling, tint: Theme.fanColor(fan.id)
                        )
                        .help("刻度为风扇报告的最低至最高转速，标记表示控制器当前的目标转速。")
                    }
                    ViewThatFits(in: .horizontal) {
                        HStack(spacing: 8) {
                            Text("最低 \(DisplayFormat.rpm(range.lowerBound))")
                                .fixedSize(horizontal: true, vertical: false)
                            Spacer(minLength: 8)
                            Text("最高 \(DisplayFormat.rpm(range.upperBound))")
                                .fixedSize(horizontal: true, vertical: false)
                        }
                        VStack(alignment: .leading, spacing: 4) {
                            Text("最低 \(DisplayFormat.rpm(range.lowerBound))")
                            Text("最高 \(DisplayFormat.rpm(range.upperBound))")
                        }
                    }
                } else {
                    Text("范围不可用")
                }
            }
            .font(.app(.caption).monospacedDigit())
            .foregroundStyle(.secondary)
        }
        .padding(Theme.cardPadding)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .instrumentCard()
        .accessibilityElement(children: .combine)
    }

    private var heading: some View {
        VStack(alignment: .leading, spacing: 4) {
            Text("风扇 \(fan.id + 1)").font(.app(.headline).weight(.semibold))
            HStack(spacing: 8) {
                Text("实际转速")
                if fan.rpm == 0 {
                    Text("已停转")
                }
            }
            .font(.app(.caption))
            .foregroundStyle(.secondary)
        }
        .fixedSize(horizontal: true, vertical: false)
    }

    private func readout(
        rpmValue: String, target: Double?, targetFraction: Double?, targetColor: Color
    ) -> some View {
        VStack(alignment: .trailing, spacing: 4) {
            RollingReadout(
                text: rpmValue,
                font: .instrumentDigits(size: 30, weight: .light),
                color: rpmValue == DisplayFormat.unavailable ? .secondaryLabelColor : .labelColor,
                unit: rpmValue == DisplayFormat.unavailable ? nil : "RPM",
                unitFont: .instrumentDigits(size: 12, weight: .regular))
            HStack(spacing: 4) {
                if targetFraction != nil {
                    Capsule().fill(targetColor).frame(width: 2, height: 10)
                        .accessibilityHidden(true)
                }
                Text("控制器目标 \(DisplayFormat.rpm(target))")
                    .fixedSize(horizontal: true, vertical: false)
            }
            .font(.app(.caption).monospacedDigit())
            .foregroundStyle(targetColor)
            .help("风扇控制器当前追随的目标转速（SMC F\(fan.id)Tg）")
        }
    }
}

// MARK: - Control status

/// What stands between the user and fan control, at most one line, with its way forward.
private struct Hint {
    enum Action {
        case install(outdated: Bool)
        case unreachable
        case reapply
    }

    let text: String
    var color: Color = .primary
    /// The latest action's result, when it differs from the hint itself.
    var note: String? = nil
    var symbol = "info.circle"
    var inProgress = false
    var action: Action? = nil
}

/// Who holds the fans now, with the way back to System Auto while Halcyon does; Halcyon in
/// control rings the card in the accent. Below it, the hint, an install in progress and the
/// beta note.
private struct ControlStatusCard: View {
    let unsupportedReason: String?
    /// False while the hint already says that the helper is missing.
    let showsStatus: Bool
    @EnvironmentObject private var state: PanelState
    @EnvironmentObject private var draft: FanControlDraft
    @EnvironmentObject private var launchAtLogin: LaunchAtLoginController

    var body: some View {
        let status = state.status
        let controlling = status.isFanfoldControlling
        let hint = self.hint
        VStack(alignment: .leading, spacing: 14) {
            if showsStatus {
                statusRow(status, controlling: controlling, hint: hint)
            }
            if let hint {
                HintRow(hint: hint) { actions(hint.action) }
            }
            if state.helper == .installing {
                HintRow(
                    hint: Hint(text: String(localized: "正在安装后台助手…"), inProgress: true)
                ) { EmptyView() }
            }
            // The trial and its end; nothing once licensed.
            ProControlNotice()
            if case .beta = state.controlSupport {
                Label {
                    Text("此机型的风扇控制尚在测试，请留意风扇状态。")
                } icon: {
                    Image(systemName: "testtube.2").foregroundStyle(Theme.power)
                }
                .font(.app(.caption))
                .foregroundStyle(.secondary)
            }
        }
        .padding(Theme.cardPadding)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .background(
            RoundedRectangle(cornerRadius: Theme.panelRadius, style: .continuous)
                .fill(Theme.accent.opacity(controlling ? 0.06 : 0))
        )
        .instrumentCard(selected: controlling)
        .motion(Motion.status, value: controlling, moves: false)
    }

    private func statusRow(_ status: ControlStatus, controlling: Bool, hint: Hint?) -> some View {
        let detail = status.detail(presets: draft.presets, curves: state.curves)
        return HStack(alignment: .center, spacing: 14) {
            SymbolBadge(symbol(for: status), tint: tint(for: status), size: 40)
            VStack(alignment: .leading, spacing: 2) {
                Text("风扇模式")
                    .font(.app(.caption))
                    .foregroundStyle(.secondary)
                Text(status.title(presets: draft.presets, curves: state.curves))
                    .font(.system(size: 17 + Theme.fontIncrease, weight: .semibold))
                    .foregroundStyle(controlling ? Theme.accent : Color.primary)
                    .lineLimit(1)
                // The hint below repeats a hand-back or failure reason with its action.
                if hint?.text != detail {
                    Text(detail)
                        .font(.app(.caption))
                        .foregroundStyle(.secondary)
                        .lineLimit(2)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
            Spacer(minLength: 12)
            if case .applying = status {
                ProgressView().controlSize(.small)
            }
            if controlling {
                Button("切回自动") {
                    Task { await state.select(.automatic, presets: draft.presets) }
                }
                .buttonStyle(SoftButtonStyle(tint: Theme.accent))
                .disabled(state.isBusy)
            }
        }
        .motion(Motion.status, value: status, moves: false)
    }

    private func symbol(for status: ControlStatus) -> String {
        switch status {
        case .automatic: FanMode.automatic.symbol
        case .applying(let mode), .controlling(let mode, _): mode.symbol
        case .fallback: "arrow.uturn.backward.circle"
        case .failed: "exclamationmark.triangle"
        case .unavailable: "slash.circle"
        }
    }

    private func tint(for status: ControlStatus) -> Color {
        switch status {
        case .automatic, .unavailable: Color.secondary
        case .applying, .controlling: Theme.accent
        case .fallback: Theme.power
        case .failed: Theme.alarm
        }
    }

    private var hint: Hint? {
        if let unsupportedReason {
            return Hint(text: unsupportedReason, symbol: "lock.fill")
        }
        switch state.helper {
        case .notInstalled, .outdated:
            let outdated = state.helper == .outdated
            return Hint(
                text: outdated
                    ? String(localized: "清晏已更新，需要更新后台助手（输入一次密码）。")
                    : String(localized: "切换风扇模式需要安装后台助手，只需输入一次密码。"),
                note: state.message, symbol: "arrow.down.circle",
                action: .install(outdated: outdated))
        case .unreachable:
            return Hint(
                text: PanelState.unreachableMessage, note: state.message,
                symbol: "bolt.horizontal.circle", action: .unreachable)
        case .checking, .ready, .installing:
            switch state.status {
            case .fallback(let reason):
                return Hint(
                    text: reason, note: state.message, symbol: "arrow.uturn.backward.circle",
                    action: state.mode != .automatic ? .reapply : nil)
            case .failed(let reason):
                return Hint(
                    text: reason, color: Theme.alarm, note: state.message,
                    symbol: "exclamationmark.triangle.fill")
            case .automatic, .applying, .controlling, .unavailable:
                return state.message.map { Hint(text: $0) }
            }
        }
    }

    @ViewBuilder private func actions(_ action: Hint.Action?) -> some View {
        switch action {
        case .install(let outdated):
            Button(outdated ? String(localized: "更新后台助手…") : String(localized: "安装后台助手…")) {
                requestInstall()
            }
            .buttonStyle(PrimaryButtonStyle())
        case .unreachable:
            Button("打开登录项设置") { launchAtLogin.openLoginItemsSettings() }
            Button("重新安装…") { requestInstall() }
        case .reapply:
            Button("重新应用") {
                Task { await state.select(state.mode, presets: draft.presets) }
            }
            .disabled(state.isBusy)
        case nil:
            EmptyView()
        }
    }

    private func requestInstall() {
        state.installRequest = InstallRequest(mode: state.mode)
    }
}

/// A hint inside the status card: an inset line with its icon, washed in its color when that
/// color carries meaning.
private struct HintRow<Actions: View>: View {
    let hint: Hint
    @ViewBuilder var actions: () -> Actions

    var body: some View {
        let colored = hint.color != .primary
        HStack(alignment: .center, spacing: Theme.rowSpacing) {
            Group {
                if hint.inProgress {
                    ProgressView().controlSize(.small)
                } else {
                    Image(systemName: hint.symbol)
                        .font(.system(size: 15, weight: .medium))
                        .foregroundStyle(colored ? hint.color : Color.secondary)
                }
            }
            .frame(width: 20)
            .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 3) {
                Text(hint.text)
                    .font(.app(.callout))
                    .foregroundStyle(hint.color)
                    .fixedSize(horizontal: false, vertical: true)
                if let note = hint.note, note != hint.text {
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
        .padding(.horizontal, 12)
        .padding(.vertical, 10)
        .background(
            RoundedRectangle(cornerRadius: 10, style: .continuous)
                .fill(colored ? hint.color.opacity(0.08) : Theme.panel)
        )
    }
}

// MARK: - Modes

/// Why the modes are dimmed, shown beside the section title.
private struct LockNote {
    let text: String
    let inProgress: Bool
}

private struct ModeList: View {
    let fans: [FanReading]
    let locked: Bool
    let lockNote: LockNote?
    @EnvironmentObject private var state: PanelState
    @EnvironmentObject private var draft: FanControlDraft

    var body: some View {
        VStack(alignment: .leading, spacing: Theme.rowSpacing) {
            SectionHeader(String(localized: "选择模式")) {
                HStack(spacing: 6) {
                    if let lockNote {
                        if lockNote.inProgress {
                            ProgressView().controlSize(.mini)
                        } else {
                            Image(systemName: "lock.fill")
                        }
                        Text(lockNote.text)
                    } else {
                        Text("按每台风扇的转速范围计算")
                    }
                }
                .motion(Motion.status, value: lockNote?.text, moves: false)
            }
            EqualColumns(counts: [4, 2, 1], minWidth: 150) {
                automaticCard
                ForEach(BoostLevel.allCases, id: \.self) { level in
                    boostCard(level)
                }
            }
        }
    }

    private var automaticCard: some View {
        let mode = FanMode.automatic
        let selected = state.mode == mode
        let applying = state.status == .applying(mode)
        let title = String(localized: "系统自动")
        let detail = String(localized: "macOS 根据温度和负载调节")
        return ModeCard(
            title: title, symbol: mode.symbol, selected: selected, applying: applying
        ) {
            Task { await state.select(mode, presets: draft.presets) }
        } detail: {
            Text(detail)
                .font(.app(.callout))
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
        }
        .disabled(locked)
        .accessibilityLabel(title)
        .accessibilityValue(applying ? String(localized: "正在切换") : detail)
        .accessibilityAddTraits(selected ? .isSelected : [])
    }

    private func boostCard(_ level: BoostLevel) -> some View {
        let mode = FanMode.boost(level)
        let selected = state.mode == mode
        let levelTargets = level.targets(for: fans)
        let targets = levelTargets.map { DisplayFormat.targets($0) } ?? DisplayFormat.unavailable
        return ModeCard(
            title: level.title, symbol: level.symbol,
            selected: selected, applying: state.status == .applying(mode)
        ) {
            Task { await state.select(mode, presets: draft.presets) }
        } detail: {
            VStack(alignment: .leading, spacing: 10) {
                Text(verbatim: levelTargets.map(Self.compact) ?? DisplayFormat.unavailable)
                    .font(.system(size: 18 + Theme.fontIncrease, weight: .medium).monospacedDigit())
                    .lineLimit(1)
                    .minimumScaleFactor(0.7)
                // The level's share of each fan's range.
                HStack(spacing: 8) {
                    MeterBar(
                        fraction: Double(level.rawValue) / 100,
                        tint: selected ? Theme.accent : pageTint, height: 4)
                    Text(verbatim: "\(level.rawValue)%")
                        .font(.app(.caption).monospacedDigit())
                        .foregroundStyle(.secondary)
                        .frame(width: 38, alignment: .trailing)
                }
            }
        }
        .disabled(locked)
        .accessibilityLabel(level.title)
        .accessibilityValue("\(level.rawValue)% · \(targets)")
        .accessibilityAddTraits(selected ? .isSelected : [])
    }

    /// One figure when every fan gets the same target, which is the usual case.
    private static func compact(_ targets: [Int: Int]) -> String {
        let values = Set(targets.values)
        if values.count == 1, let value = values.first {
            return "\(DisplayFormat.rpm(value)) RPM"
        }
        return DisplayFormat.targets(targets)
    }
}

/// A mode as a card: its mark and name, then what it does. The one in use is ringed and washed in
/// the accent and checked in its corner, where a switch in progress shows its spinner instead.
private struct ModeCard<Detail: View>: View {
    let title: String
    let symbol: String
    let selected: Bool
    let applying: Bool
    let action: () -> Void
    @ViewBuilder let detail: () -> Detail

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: Theme.panelRadius, style: .continuous)
        Button(action: action) {
            VStack(alignment: .leading, spacing: 12) {
                HStack(alignment: .center, spacing: 8) {
                    SymbolBadge(symbol, tint: selected ? Theme.accent : Color.secondary, size: 26)
                    Text(title)
                        .font(.app(.headline).weight(.semibold))
                        .foregroundStyle(.primary)
                        .lineLimit(1)
                    Spacer(minLength: 4)
                    ZStack {
                        if applying {
                            ProgressView().controlSize(.small)
                        } else if selected {
                            Image(systemName: "checkmark.circle.fill")
                                .font(.system(size: 16, weight: .semibold))
                                .foregroundStyle(Theme.accent)
                        }
                    }
                    .frame(width: 18, height: 18)
                    .accessibilityHidden(true)
                }
                detail()
            }
            .padding(14)
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
            .background(shape.fill(Theme.accent.opacity(selected ? 0.07 : 0)))
            .contentShape(shape)
            .motion(Motion.status, value: selected, moves: false)
        }
        .buttonStyle(CardButtonStyle(selected: selected))
    }
}

/// A mode in a list. A filled radio and an accent wash mark the one in use; `symbol` turns the row
/// into an action, such as starting a new curve.
private struct ModeRow: View {
    let title: String
    let detail: String
    var selected = false
    var applying = false
    /// Replaces the selection mark on a row that acts instead of selecting a mode.
    var symbol: String?
    /// The row's curve is open in the editor.
    var editing = false
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            HStack(spacing: 10) {
                indicator
                    .frame(width: 18)
                    .accessibilityHidden(true)
                Text(title)
                    .font(.app(.body).weight(selected ? .semibold : .regular))
                    .foregroundStyle(symbol == nil ? Color.primary : Theme.accent)
                    .lineLimit(1)
                if editing {
                    Image(systemName: "pencil")
                        .font(.app(.caption).weight(.semibold))
                        .foregroundStyle(Theme.accent)
                        .accessibilityHidden(true)
                }
                Spacer(minLength: 12)
                if applying {
                    ProgressView().controlSize(.mini)
                } else {
                    Text(detail)
                        .font(.app(.caption).monospacedDigit())
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                }
            }
            .padding(.horizontal, 10)
            .padding(.vertical, 8)
            .background(
                RoundedRectangle(cornerRadius: Theme.controlRadius, style: .continuous)
                    .fill(Theme.accent.opacity(selected ? 0.09 : 0))
            )
            .contentShape(Rectangle())
            .motion(Motion.status, value: selected, moves: false)
        }
        .buttonStyle(RowButtonStyle())
        .accessibilityLabel(title)
        .accessibilityValue(applying ? String(localized: "正在切换") : detail)
        .accessibilityAddTraits(selected ? .isSelected : [])
    }

    @ViewBuilder private var indicator: some View {
        if let symbol {
            Image(systemName: symbol)
                .font(.system(size: 13, weight: .bold))
                .foregroundStyle(Theme.accent)
        } else {
            RadioMark(selected: selected)
        }
    }
}

private struct RadioMark: View {
    let selected: Bool

    var body: some View {
        ZStack {
            Circle()
                .strokeBorder(selected ? Theme.accent : Theme.faint, lineWidth: 1.5)
            if selected {
                Circle().fill(Theme.accent).padding(3.5)
            }
        }
        .frame(width: 15, height: 15)
    }
}

/// The same actions as the row's context menu, visible at the end of the row.
private struct RowMenu<Items: View>: View {
    @ViewBuilder let items: () -> Items

    var body: some View {
        Menu {
            items()
        } label: {
            Image(systemName: "ellipsis.circle")
                .font(.system(size: 14, weight: .regular))
        }
        .menuStyle(.button)
        .buttonStyle(.borderless)
        .menuIndicator(.hidden)
        .fixedSize()
        // A borderless menu draws its label in the tint.
        .tint(Color.secondary)
        .help("更多…")
        .accessibilityLabel("更多…")
    }
}

/// An empty list: a dashed outline where its rows will appear.
private struct EmptyListNote: View {
    let symbol: String
    let text: String

    var body: some View {
        HStack(alignment: .center, spacing: 10) {
            Image(systemName: symbol)
                .font(.system(size: 15, weight: .regular))
                .foregroundStyle(Theme.faint)
                .accessibilityHidden(true)
            Text(text)
                .font(.app(.callout))
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
            Spacer(minLength: 0)
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 12)
        .background(
            RoundedRectangle(cornerRadius: 10, style: .continuous)
                .strokeBorder(Theme.faint.opacity(0.7), style: StrokeStyle(lineWidth: 1, dash: [4, 3]))
        )
    }
}

@MainActor private func storageProblem(_ text: String) -> some View {
    Label(text, systemImage: "exclamationmark.triangle.fill")
        .font(.app(.caption))
        .foregroundStyle(Theme.alarm)
}

private struct PresetList: View {
    let fans: [FanReading]
    let locked: Bool
    @Binding var naming: PresetNaming?
    @EnvironmentObject private var state: PanelState
    @EnvironmentObject private var draft: FanControlDraft

    var body: some View {
        let active: Bool = {
            if case .preset = state.mode { return true }
            return false
        }()
        VStack(alignment: .leading, spacing: 10) {
            CardHeader(String(localized: "预设"), symbol: ModeSymbol.preset, tint: pageTint)
            if draft.presets.isEmpty {
                EmptyListNote(
                    symbol: "tray", text: String(localized: "尚无预设。可在自定义中设定转速并存储。"))
            } else {
                VStack(spacing: 2) {
                    ForEach(draft.presets) { preset in presetRow(preset) }
                }
            }
            if draft.presetReadFailed {
                storageProblem(String(localized: "无法读取已保存的预设，未覆盖原有数据。"))
            } else if draft.presetWriteFailed {
                storageProblem(String(localized: "无法更新已保存的预设。"))
            }
        }
        .padding(Theme.cardPadding)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .instrumentCard(selected: active)
    }

    private func presetRow(_ preset: FixedRPMPreset) -> some View {
        let mode = FanMode.preset(preset.id)
        let matches = FixedRPMPresetEditing.matchesFans(preset, fans: fans)
        let detail =
            matches || fans.isEmpty ? DisplayFormat.targets(preset.targets) : String(localized: "与当前风扇不匹配")
        return HStack(spacing: 2) {
            ModeRow(
                title: preset.name, detail: detail, selected: state.mode == mode,
                applying: state.status == .applying(mode)
            ) {
                Task { await state.select(mode, presets: draft.presets) }
            }
            .disabled(locked)
            .disabled(!matches)
            RowMenu { actions(preset, matches: matches) }
        }
        .contextMenu { actions(preset, matches: matches) }
    }

    @ViewBuilder private func actions(_ preset: FixedRPMPreset, matches: Bool) -> some View {
        Button("重命名…") { naming = .rename(preset) }
        Button("用自定义值更新") { draft.updatePreset(id: preset.id, fans: fans) }
            .disabled(!matches || draft.validatedTargets(for: fans) == nil)
        Divider()
        Button("删除", role: .destructive) { delete(preset) }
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

private struct CurveList: View {
    let locked: Bool
    @EnvironmentObject private var state: PanelState
    @EnvironmentObject private var draft: FanControlDraft
    @AppStorage(SettingsKey.temperatureUnit) private var unit = AppSettings.standard.temperatureUnit

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            CardHeader(String(localized: "曲线"), symbol: ModeSymbol.curve, tint: pageTint)
            VStack(spacing: 2) {
                ForEach(state.curves) { curve in curveRow(curve) }
                ModeRow(
                    title: String(localized: "新建曲线…"), detail: String(localized: "按传感器温度自动调整转速"),
                    symbol: "plus"
                ) {
                    draft.curveDraft = FanCurve.template(name: FanCurveEditing.newName(in: state.curves))
                }
                .disabled(state.curveReadFailed || locked)
            }
            if state.curveReadFailed {
                storageProblem(String(localized: "无法读取已保存的曲线，未覆盖原有数据。"))
            } else if state.curveWriteFailed {
                storageProblem(String(localized: "无法更新已保存的曲线。"))
            }
        }
        .padding(Theme.cardPadding)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .instrumentCard(selected: state.mode.curveID != nil)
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
        return HStack(spacing: 2) {
            ModeRow(
                title: curve.name, detail: "\(sensor) · \(reading ?? DisplayFormat.unavailable)",
                selected: state.mode == mode, applying: state.status == .applying(mode),
                editing: draft.curveDraft?.id == curve.id
            ) {
                if draft.curveDraft?.id != curve.id { draft.curveDraft = curve }
                guard state.mode != mode || !state.status.isFanfoldControlling else { return }
                Task { await state.select(mode, presets: draft.presets) }
            }
            .disabled(locked)
            RowMenu { actions(curve) }
        }
        .contextMenu { actions(curve) }
    }

    @ViewBuilder private func actions(_ curve: FanCurve) -> some View {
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
            CardHeader(String(localized: "自定义"), symbol: ModeSymbol.custom, tint: pageTint)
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
        .padding(Theme.cardPadding)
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
                EmptyListNote(symbol: "fanblades", text: String(localized: "读不到风扇信息，暂时无法设定。"))
            }
            ForEach(fans) { fan in
                FanTargetRow(fan: fan, fans: fans)
            }
            HStack(spacing: 10) {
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
                Spacer(minLength: 12)
                Button("存为预设…") { naming = .save }
                    .buttonStyle(SoftButtonStyle())
                    .disabled(targets == nil || draft.presetReadFailed)
                Button("应用") {
                    guard let targets else { return }
                    Task { await state.select(.custom(targets), presets: draft.presets) }
                }
                .buttonStyle(PrimaryButtonStyle())
                .disabled(targets == nil || locked)
            }
            .padding(.top, 2)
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
        let tint = Theme.fanColor(fan.id)
        VStack(alignment: .leading, spacing: 8) {
            HStack(alignment: .center, spacing: 10) {
                Circle()
                    .fill(tint)
                    .frame(width: 8, height: 8)
                    .accessibilityHidden(true)
                Text("风扇 \(fan.id + 1)")
                    .font(.app(.body).weight(.medium))
                Text("实测 \(DisplayFormat.rpm(fan.rpm))")
                    .font(.app(.caption).monospacedDigit())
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
                .tint(tint)
                .font(.app(.caption).monospacedDigit())
                .foregroundStyle(Theme.faint)
                .opacity(value == nil ? 0.55 : 1)
                .accessibilityHidden(true)
            } else if range == nil {
                Text("支持范围不可用").font(.app(.caption)).foregroundStyle(.secondary)
            }
            if draft.isInvalid(fan), let range {
                Label(
                    "请输入 \(DisplayFormat.rpm(range.lowerBound))–\(DisplayFormat.rpm(range.upperBound)) 的整数",
                    systemImage: "exclamationmark.circle.fill"
                )
                .font(.app(.caption))
                .foregroundStyle(Theme.alarm)
            }
        }
        .padding(12)
        .background(
            RoundedRectangle(cornerRadius: 10, style: .continuous).fill(Theme.panel))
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
        VStack(alignment: .leading, spacing: 14) {
            HStack(spacing: 10) {
                SymbolBadge(ModeSymbol.preset, tint: pageTint, size: 30)
                Text(renaming ? String(localized: "重命名预设") : String(localized: "存为预设"))
                    .font(.app(.headline))
            }
            AccessibleDraftTextField(
                placeholder: String(localized: "预设名称"), text: $name, accessibilityLabel: String(localized: "预设名称"))
            if let problem {
                Label(problem, systemImage: "exclamationmark.circle.fill")
                    .font(.app(.caption))
                    .foregroundStyle(Theme.alarm)
            }
            HStack(spacing: 8) {
                Spacer()
                Button("取消") { dismiss() }
                    .keyboardShortcut(.cancelAction)
                    .buttonStyle(SoftButtonStyle())
                Button(renaming ? String(localized: "重命名") : String(localized: "保存")) { commit() }
                    .keyboardShortcut(.defaultAction)
                    .buttonStyle(PrimaryButtonStyle())
            }
        }
        .padding(20)
        .frame(width: 390)
        .tint(Theme.accent)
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
        HStack(alignment: .center, spacing: 8) {
            Image(systemName: "checkmark.shield")
                .foregroundStyle(.secondary)
                .accessibilityHidden(true)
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

// MARK: - Layout

/// Equal columns: the first count in `counts` whose columns stay at least `minWidth` wide, never
/// more than there are children. A row is as tall as its tallest child and offers every child that
/// height, so the cards in a row end together.
private struct EqualColumns: Layout {
    var counts: [Int]
    var minWidth: CGFloat
    var spacing: CGFloat = Theme.gridSpacing

    private struct Arrangement {
        var columns = 1
        var columnWidth: CGFloat = 0
        var rowHeights: [CGFloat] = []
    }

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        let width = resolvedWidth(proposal, count: subviews.count)
        let grid = arrangement(width: width, subviews: subviews)
        return CGSize(width: width, height: height(of: grid))
    }

    func placeSubviews(
        in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()
    ) {
        let grid = arrangement(width: bounds.width, subviews: subviews)
        var y = bounds.minY
        for (row, height) in grid.rowHeights.enumerated() {
            for column in 0..<grid.columns {
                let index = row * grid.columns + column
                guard index < subviews.count else { break }
                let x = bounds.minX + CGFloat(column) * (grid.columnWidth + spacing)
                subviews[index].place(
                    at: CGPoint(x: x, y: y), anchor: .topLeading,
                    proposal: ProposedViewSize(width: grid.columnWidth, height: height))
            }
            y += height + spacing
        }
    }

    private func height(of arrangement: Arrangement) -> CGFloat {
        arrangement.rowHeights.reduce(0, +)
            + CGFloat(max(arrangement.rowHeights.count - 1, 0)) * spacing
    }

    private func resolvedWidth(_ proposal: ProposedViewSize, count: Int) -> CGFloat {
        if let width = proposal.width, width.isFinite { return width }
        let columns = CGFloat(max(1, min(counts.first ?? 1, count)))
        return columns * minWidth + (columns - 1) * spacing
    }

    private func arrangement(width: CGFloat, subviews: Subviews) -> Arrangement {
        var grid = Arrangement()
        let count = subviews.count
        guard count > 0 else { return grid }
        for choice in counts {
            let columns = max(1, min(choice, count))
            let columnWidth = (width - CGFloat(columns - 1) * spacing) / CGFloat(columns)
            if columns == 1 || columnWidth >= minWidth {
                grid.columns = columns
                break
            }
        }
        grid.columnWidth = max(0, (width - CGFloat(grid.columns - 1) * spacing) / CGFloat(grid.columns))
        var start = 0
        while start < count {
            let end = min(start + grid.columns, count)
            let proposal = ProposedViewSize(width: grid.columnWidth, height: nil)
            grid.rowHeights.append(
                subviews[start..<end].map { $0.sizeThatFits(proposal).height }.max() ?? 0)
            start = end
        }
        return grid
    }
}
