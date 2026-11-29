import HalcyonCore
import HalcyonUI
import MistCore
import SwiftUI

/// Actual readings lead; mode selection, exact targets and helper authorization stay separate.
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
        let showsStatusCard = needsControlStatusCard(unsupportedReason: unsupportedReason)
        ScrollView {
            PageScaffold(
                title: String(localized: "折扇"), subtitle: subtitle(snapshot)
            ) {
                HStack(spacing: DesignTokens.Spacing.x2) {
                    if !showsStatusCard {
                        StatusCapsule(
                            title: String(localized: "后台助手已就绪"),
                            color: DesignTokens.Colors.statusNormal)
                    }
                    if case .beta = state.controlSupport {
                        StatusCapsule(title: String(localized: "测试版"), color: DesignTokens.Colors.statusAttention)
                            .help("此机型的风扇控制尚在测试，请留意风扇状态。")
                            .accessibilityLabel("测试版")
                            .accessibilityHint("此机型的风扇控制尚在测试，请留意风扇状态")
                    }
                }
            } content: {
                VStack(alignment: .leading, spacing: DesignTokens.Spacing.cardGap) {
                    FanColumn(snapshot: snapshot)
                    ModeList(
                        fans: fans, locked: locked,
                        lockNote: lockNote(unsupported: unsupportedReason != nil),
                        naming: $naming, editing: $editingCustom)
                    if showsStatusCard {
                        ControlStatusCard(
                            unsupportedReason: unsupportedReason, showsStatus: showsStatusRow)
                    }
                    ProControlNotice()
                    EqualColumns(counts: [2, 1], minWidth: 300) {
                        PresetList(fans: fans, locked: locked, naming: $naming)
                        CurveList(locked: locked)
                    }
                    if let curve = draft.curveDraft {
                        DesignCard(hoverable: false) {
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
                        }
                    }
                    AutomationRulesSection()
                    FanSpeedHistory()
                    ControlFooter()
                }
            }
        }
        .font(DesignTokens.TypeSize.bodyFont)
        .tint(DesignTokens.Colors.accentFill)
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

    /// Collapse the helper status card into a header capsule when the helper is ready and idle.
    private func needsControlStatusCard(unsupportedReason: String?) -> Bool {
        if unsupportedReason != nil { return true }
        if state.helper != .ready { return true }
        if state.status != .automatic { return true }
        if state.message != nil { return true }
        if case .beta = state.controlSupport { return true }
        return false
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
            EqualColumns(counts: [2, 1], minWidth: 260) {
                ForEach(fans) { fan in
                    FanOverview(fan: fan)
                }
            }
        case .available, .unavailable:
            unavailable(
                "exclamationmark.triangle", String(localized: "风扇读数不可用"),
                String(localized: "风扇接口存在，但没有读到可信的风扇数量。"))
        case .fanless:
            unavailable(
                "wind", String(localized: "此机型没有风扇"),
                String(localized: "无风扇机型依靠被动散热；清晏只显示温度与功耗。"))
        case .unsupported:
            unavailable(
                "questionmark.circle", String(localized: "不支持风扇监测"),
                String(localized: "没有找到此机型受支持的风扇接口。"))
        case .notSampled, nil:
            unavailable(
                "hourglass", String(localized: "正在读取风扇"),
                String(localized: "首次采样完成后显示。"))
        }
    }

    private func unavailable(_ symbol: String, _ title: String, _ message: String) -> some View {
        DesignCard(hoverable: false) {
            EmptyStateView(symbol: symbol, title: title, message: message)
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

/// Actual RPM is the primary signal; the controller's target is never presented as a reading.
private struct FanOverview: View {
    @EnvironmentObject private var state: PanelState
    let fan: FanReading

    var body: some View {
        let rpm = fan.rpm.flatMap { $0.isFinite && $0 >= 0 ? $0 : nil }
        let target = fan.targetRPM.flatMap { $0.isFinite && $0 >= 0 ? $0 : nil }
        let range: ClosedRange<Double>? = {
            guard let lower = fan.minimumRPM, let upper = fan.maximumRPM,
                lower.isFinite, upper.isFinite, lower >= 0, upper > lower
            else { return nil }
            return lower...upper
        }()
        let actualFraction = rpm.flatMap { value -> Double? in
            guard let range, range.contains(value) else { return nil }
            return (value - range.lowerBound) / (range.upperBound - range.lowerBound)
        }
        let targetFraction = target.flatMap { value -> Double? in
            guard let range, range.contains(value) else { return nil }
            return (value - range.lowerBound) / (range.upperBound - range.lowerBound)
        }
        let tint = DesignTokens.Colors.fan(fan.id)
        let targetTint = state.status.isFanfoldControlling && target != nil
            ? DesignTokens.Colors.accent : DesignTokens.Colors.textSecondary
        DesignCard(hoverable: false) {
            CardHeaderRow(String(localized: "风扇 \(fan.id + 1)")) {
                FanRotor(rpm: rpm, tint: tint)
                    .frame(width: 24, height: 24)
            }
        } content: {
            VStack(alignment: .leading, spacing: DesignTokens.Spacing.x3) {
                HStack(alignment: .firstTextBaseline, spacing: DesignTokens.Spacing.x2) {
                    DesignReadout(
                        label: String(localized: "实际转速"),
                        value: rpm.map { DisplayFormat.rpmValue($0) }, numericValue: rpm,
                        unit: "RPM", size: DesignTokens.TypeSize.primaryReadout)
                    Spacer(minLength: 0)
                    if rpm == 0 {
                        Text("已停转")
                            .font(DesignTokens.TypeSize.metadataFont)
                            .foregroundStyle(DesignTokens.Colors.textSecondary)
                    }
                }
                HStack(alignment: .firstTextBaseline, spacing: DesignTokens.Spacing.x2) {
                    Text("控制器目标")
                        .font(DesignTokens.TypeSize.metadataFont)
                        .foregroundStyle(DesignTokens.Colors.textSecondary)
                    Spacer(minLength: 0)
                    DesignReadout(
                        value: target.map { DisplayFormat.rpmValue($0) }, numericValue: target,
                        unit: "RPM", size: 18)
                }
                .help("风扇控制器当前追随的目标转速（SMC F\(fan.id)Tg）")
                VStack(alignment: .leading, spacing: DesignTokens.Spacing.x2) {
                    HStack(spacing: DesignTokens.Spacing.x2) {
                        Text("实际转速范围")
                        Spacer(minLength: 0)
                        if targetFraction != nil {
                            HStack(spacing: DesignTokens.Spacing.x1) {
                                RoundedRectangle(cornerRadius: 1)
                                    .fill(targetTint)
                                    .frame(width: 2, height: 10)
                                Text("目标刻线")
                            }
                        }
                    }
                    LoadIntensityBar(fraction: actualFraction, tint: tint)
                        .overlay {
                            if let targetFraction {
                                GeometryReader { geometry in
                                    RoundedRectangle(cornerRadius: 1)
                                        .fill(targetTint)
                                        .frame(width: 2, height: 12)
                                        .position(
                                            x: 1 + (geometry.size.width - 2) * targetFraction,
                                            y: geometry.size.height / 2)
                                }
                                .accessibilityHidden(true)
                            }
                        }
                        .help("刻度为风扇报告的最低至最高转速，标记表示控制器当前的目标转速。")
                    if let range {
                        HStack {
                            Text("最低 \(DisplayFormat.rpm(range.lowerBound))")
                            Spacer(minLength: DesignTokens.Spacing.x2)
                            Text("最高 \(DisplayFormat.rpm(range.upperBound))")
                        }
                    } else {
                        Text("范围不可用")
                    }
                }
                .font(DesignTokens.TypeSize.metadataFont)
                .monospacedDigit()
                .foregroundStyle(DesignTokens.Colors.textTertiary)
            }
        }
        .accessibilityElement(children: .combine)
    }
}

/// Integrates speed only when RPM changes; drawing never mutates view state.
private struct FanRotor: View {
    let rpm: Double?
    let tint: Color
    @Environment(\.surfaceIsActive) private var surfaceIsActive
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var anchorDate = Date()
    @State private var anchorTurns = 0.0
    @State private var turnsPerSecond = 0.0

    private var requestedSpeed: Double {
        guard surfaceIsActive, !reduceMotion, let rpm, rpm.isFinite, rpm > 0 else { return 0 }
        // 6000 RPM is the animation calibration, not an inferred hardware range.
        return min(rpm / 6000, 1)
    }

    var body: some View {
        TimelineView(.animation(minimumInterval: 1.0 / 30, paused: turnsPerSecond == 0)) { context in
            let turns = anchorTurns + max(0, context.date.timeIntervalSince(anchorDate)) * turnsPerSecond
            Image(systemName: "fanblades")
                .font(.system(size: 22, weight: .regular))
                .foregroundStyle(tint)
                .rotationEffect(.degrees(turns.truncatingRemainder(dividingBy: 1) * 360))
        }
        .onAppear { setSpeed(requestedSpeed) }
        .onChange(of: requestedSpeed) { setSpeed($0) }
        .onDisappear { setSpeed(0) }
        .accessibilityHidden(true)
    }

    private func setSpeed(_ speed: Double) {
        let now = Date()
        anchorTurns = (anchorTurns + max(0, now.timeIntervalSince(anchorDate)) * turnsPerSecond)
            .truncatingRemainder(dividingBy: 1)
        anchorDate = now
        turnsPerSecond = speed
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
    var color: Color = DesignTokens.Colors.textPrimary
    /// The latest action's result, when it differs from the hint itself.
    var note: String? = nil
    var symbol = "info.circle"
    var inProgress = false
    var action: Action? = nil
}

/// Authorization and recovery actions keep their original paths; only the presentation changes.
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
        DesignCard(hoverable: false) {
            CardHeaderRow(String(localized: "后台助手"), symbol: "checkmark.shield") {
                Text(helperAvailability)
                    .font(DesignTokens.TypeSize.metadataFont)
                    .foregroundStyle(DesignTokens.Colors.textSecondary)
            }
        } content: {
            VStack(alignment: .leading, spacing: DesignTokens.Spacing.x3) {
                if showsStatus, status != .automatic {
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
                if case .beta = state.controlSupport {
                    Label {
                        Text("此机型的风扇控制尚在测试，请留意风扇状态。")
                    } icon: {
                        Image(systemName: "testtube.2")
                            .foregroundStyle(DesignTokens.Colors.statusAttention)
                    }
                    .font(DesignTokens.TypeSize.metadataFont)
                    .foregroundStyle(DesignTokens.Colors.textSecondary)
                }
            }
        }
    }

    private var helperAvailability: String {
        switch state.helper {
        case .checking: String(localized: "正在检查…")
        case .notInstalled: String(localized: "未安装")
        case .outdated: String(localized: "需要更新")
        case .unreachable: String(localized: "无法连接")
        case .ready: String(localized: "已就绪")
        case .installing: String(localized: "正在安装…")
        }
    }

    private func statusRow(_ status: ControlStatus, controlling: Bool, hint: Hint?) -> some View {
        let detail = status.detail(presets: draft.presets, curves: state.curves)
        return HStack(alignment: .center, spacing: DesignTokens.Spacing.x3) {
            Image(systemName: symbol(for: status))
                .font(.system(size: 20, weight: .medium))
                .foregroundStyle(tint(for: status))
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: DesignTokens.Spacing.x1) {
                Text(status.title(presets: draft.presets, curves: state.curves))
                    .font(DesignTokens.TypeSize.cardTitleFont)
                    .foregroundStyle(controlling ? DesignTokens.Colors.accent : DesignTokens.Colors.textPrimary)
                    .fixedSize(horizontal: false, vertical: true)
                if hint?.text != detail {
                    Text(detail)
                        .font(DesignTokens.TypeSize.bodyFont)
                        .foregroundStyle(DesignTokens.Colors.textSecondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
            Spacer(minLength: DesignTokens.Spacing.x2)
            if case .applying = status {
                ProgressView().controlSize(.small)
            }
            if controlling {
                Button("切回自动") {
                    Task { await state.select(.automatic, presets: draft.presets) }
                }
                .buttonStyle(SoftButtonStyle(tint: DesignTokens.Colors.accent))
                .disabled(state.isBusy)
            }
        }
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
        case .automatic, .unavailable: DesignTokens.Colors.textSecondary
        case .applying, .controlling: DesignTokens.Colors.accent
        case .fallback: DesignTokens.Colors.statusAttention
        case .failed: DesignTokens.Colors.statusCritical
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
                    text: reason, color: DesignTokens.Colors.statusCritical, note: state.message,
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

/// A plain inline hint, not another card inside the helper card.
private struct HintRow<Actions: View>: View {
    let hint: Hint
    @ViewBuilder var actions: () -> Actions

    var body: some View {
        ViewThatFits(in: .horizontal) {
            HStack(alignment: .center, spacing: DesignTokens.Spacing.x3) {
                message
                Spacer(minLength: DesignTokens.Spacing.x3)
                actions()
            }
            VStack(alignment: .leading, spacing: DesignTokens.Spacing.x3) {
                message
                actions()
            }
        }
        .buttonStyle(SoftButtonStyle())
    }

    private var message: some View {
        HStack(alignment: .top, spacing: DesignTokens.Spacing.x2) {
            Group {
                if hint.inProgress {
                    ProgressView().controlSize(.small)
                } else {
                    Image(systemName: hint.symbol)
                        .font(.system(size: 15, weight: .medium))
                        .foregroundStyle(
                            hint.color == DesignTokens.Colors.textPrimary
                                ? DesignTokens.Colors.textSecondary : hint.color)
                }
            }
            .frame(width: 20)
            .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: DesignTokens.Spacing.x1) {
                Text(hint.text)
                    .font(DesignTokens.TypeSize.bodyFont)
                    .foregroundStyle(hint.color)
                    .fixedSize(horizontal: false, vertical: true)
                if let note = hint.note, note != hint.text {
                    Text(note)
                        .font(DesignTokens.TypeSize.metadataFont)
                        .foregroundStyle(DesignTokens.Colors.textSecondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
        }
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
    @Binding var naming: PresetNaming?
    @Binding var editing: Bool
    @EnvironmentObject private var state: PanelState
    @EnvironmentObject private var draft: FanControlDraft

    var body: some View {
        DesignCard(hoverable: false) {
            CardHeaderRow(String(localized: "风扇模式"), symbol: "slider.horizontal.3") {
                if let lockNote {
                    HStack(spacing: DesignTokens.Spacing.x1) {
                        if lockNote.inProgress {
                            ProgressView().controlSize(.mini)
                        } else {
                            Image(systemName: "lock.fill")
                        }
                        Text(lockNote.text)
                    }
                    .font(DesignTokens.TypeSize.metadataFont)
                    .foregroundStyle(DesignTokens.Colors.textSecondary)
                }
            }
        } content: {
            VStack(alignment: .leading, spacing: DesignTokens.Spacing.x3) {
                SegmentedControl<FanMode?>(
                    String(localized: "风扇模式"),
                    options: [
                        .init(String(localized: "系统自动"), value: .automatic),
                        .init(BoostLevel.balanced.title, value: .boost(.balanced)),
                        .init(BoostLevel.strong.title, value: .boost(.strong)),
                        .init(BoostLevel.full.title, value: .boost(.full)),
                    ],
                    selection: Binding(
                        get: {
                            switch state.mode {
                            case .automatic, .boost: state.mode
                            case .preset, .custom, .curve: nil
                            }
                        },
                        set: { mode in
                            guard let mode else { return }
                            Task { await state.select(mode, presets: draft.presets) }
                        }))
                    .help(
                        BoostLevel.allCases.map { level in
                            let targets = level.targets(for: fans).map { DisplayFormat.targets($0) }
                                ?? DisplayFormat.unavailable
                            return "\(level.title) · \(level.rawValue)% · \(targets)"
                        }.joined(separator: "\n"))
                    .disabled(locked)
                if state.mode != .automatic || state.status == .applying(state.mode) {
                    currentDetail
                }
                HairlineDivider()
                CustomSection(fans: fans, locked: locked, naming: $naming, editing: $editing)
            }
        }
    }

    private var currentDetail: some View {
        HStack(alignment: .top, spacing: DesignTokens.Spacing.x3) {
            if state.mode != .automatic {
                Image(systemName: state.mode.symbol)
                    .font(.system(size: 18, weight: .regular))
                    .foregroundStyle(DesignTokens.Colors.accent)
                    .frame(width: 24)
                    .accessibilityHidden(true)
            }
            VStack(alignment: .leading, spacing: DesignTokens.Spacing.x2) {
                if state.mode != .automatic || state.status == .applying(state.mode) {
                    HStack(alignment: .firstTextBaseline, spacing: DesignTokens.Spacing.x2) {
                        Text(state.mode.title(presets: draft.presets, curves: state.curves))
                            .font(DesignTokens.TypeSize.cardTitleFont)
                            .foregroundStyle(DesignTokens.Colors.textPrimary)
                            .fixedSize(horizontal: false, vertical: true)
                        if state.status == .applying(state.mode) {
                            ProgressView().controlSize(.mini)
                        }
                    }
                }
                switch state.mode {
                case .automatic:
                    Text("macOS 根据温度和负载调节")
                        .foregroundStyle(DesignTokens.Colors.textSecondary)
                case .boost(let level):
                    Text(level.targets(for: fans).map { DisplayFormat.targets($0) } ?? DisplayFormat.unavailable)
                        .monospacedDigit()
                        .foregroundStyle(DesignTokens.Colors.textSecondary)
                    HStack(spacing: DesignTokens.Spacing.x2) {
                        LoadIntensityBar(
                            fraction: Double(level.rawValue) / 100,
                            tint: DesignTokens.Colors.fan1, height: 4)
                            .frame(maxWidth: 180)
                        Text(verbatim: "\(level.rawValue)%")
                            .font(DesignTokens.TypeSize.metadataFont)
                            .monospacedDigit()
                            .foregroundStyle(DesignTokens.Colors.textTertiary)
                    }
                    Text("按每台风扇的转速范围计算")
                        .font(DesignTokens.TypeSize.metadataFont)
                        .foregroundStyle(DesignTokens.Colors.textTertiary)
                case .custom(let targets):
                    Text(DisplayFormat.targets(targets))
                        .monospacedDigit()
                        .foregroundStyle(DesignTokens.Colors.textSecondary)
                case .preset(let id):
                    Text(draft.presets.first { $0.id == id }.map { DisplayFormat.targets($0.targets) }
                         ?? DisplayFormat.unavailable)
                        .monospacedDigit()
                        .foregroundStyle(DesignTokens.Colors.textSecondary)
                case .curve(let id):
                    if let curve = state.curves.first(where: { $0.id == id }) {
                        Text(FanCurve.sensorName(curve.sensorID, in: state.snapshot))
                            .foregroundStyle(DesignTokens.Colors.textSecondary)
                        Button("编辑…") {
                            if draft.curveDraft?.id != curve.id { draft.curveDraft = curve }
                        }
                        .buttonStyle(SoftButtonStyle())
                        .controlSize(.small)
                    }
                }
            }
            .font(DesignTokens.TypeSize.bodyFont)
            .fixedSize(horizontal: false, vertical: true)
            Spacer(minLength: 0)
        }
    }
}

/// Saved selections use inline radio rows, with a separate, always-visible actions menu.
private struct ModeRow: View {
    let title: String
    let detail: String
    var selected = false
    var applying = false
    var symbol: String?
    var editing = false
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            HStack(alignment: .top, spacing: DesignTokens.Spacing.x2) {
                Group {
                    if let symbol {
                        Image(systemName: symbol)
                    } else {
                        Image(systemName: selected ? "largecircle.fill.circle" : "circle")
                    }
                }
                .font(.system(size: 14, weight: .medium))
                .foregroundStyle(selected || symbol != nil
                    ? DesignTokens.Colors.accent : DesignTokens.Colors.textTertiary)
                .frame(width: 18, height: 18)
                .accessibilityHidden(true)
                VStack(alignment: .leading, spacing: DesignTokens.Spacing.x1) {
                    HStack(spacing: DesignTokens.Spacing.x2) {
                        Text(title)
                            .font(.system(size: 13, weight: selected ? .semibold : .regular))
                            .foregroundStyle(
                                symbol == nil ? DesignTokens.Colors.textPrimary : DesignTokens.Colors.accent)
                        if editing {
                            Image(systemName: "pencil")
                                .font(DesignTokens.TypeSize.metadataFont)
                                .foregroundStyle(DesignTokens.Colors.accent)
                                .accessibilityHidden(true)
                        }
                    }
                    Text(detail)
                        .font(DesignTokens.TypeSize.metadataFont)
                        .monospacedDigit()
                        .foregroundStyle(DesignTokens.Colors.textSecondary)
                }
                .fixedSize(horizontal: false, vertical: true)
                Spacer(minLength: DesignTokens.Spacing.x1)
                if applying { ProgressView().controlSize(.mini) }
            }
            .padding(.vertical, DesignTokens.Spacing.x1)
        }
        .buttonStyle(SidebarRowButtonStyle(selected: selected))
        .accessibilityLabel(title)
        .accessibilityValue(applying ? String(localized: "正在切换") : detail)
        .accessibilityAddTraits(selected ? .isSelected : [])
    }
}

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
        .tint(DesignTokens.Colors.textSecondary)
        .help("更多…")
        .accessibilityLabel("更多…")
    }
}

private struct EmptyListNote: View {
    let symbol: String
    let text: String

    var body: some View {
        Label(text, systemImage: symbol)
            .font(DesignTokens.TypeSize.bodyFont)
            .foregroundStyle(DesignTokens.Colors.textSecondary)
            .fixedSize(horizontal: false, vertical: true)
            .padding(.vertical, DesignTokens.Spacing.x2)
    }
}

@MainActor private func storageProblem(_ text: String) -> some View {
    Label(text, systemImage: "exclamationmark.triangle.fill")
        .font(DesignTokens.TypeSize.metadataFont)
        .foregroundStyle(DesignTokens.Colors.statusCritical)
}

private struct PresetList: View {
    let fans: [FanReading]
    let locked: Bool
    @Binding var naming: PresetNaming?
    @EnvironmentObject private var state: PanelState
    @EnvironmentObject private var draft: FanControlDraft

    var body: some View {
        DesignCard(hoverable: false) {
            CardHeaderRow(String(localized: "预设"), symbol: ModeSymbol.preset)
        } content: {
            if draft.presets.isEmpty {
                EmptyListNote(
                    symbol: "tray", text: String(localized: "尚无预设。可在自定义中设定转速并存储。"))
            } else {
                VStack(spacing: DesignTokens.Spacing.x1) {
                    ForEach(draft.presets) { preset in presetRow(preset) }
                }
            }
            if draft.presetReadFailed {
                storageProblem(String(localized: "无法读取已保存的预设，未覆盖原有数据。"))
            } else if draft.presetWriteFailed {
                storageProblem(String(localized: "无法更新已保存的预设。"))
            }
        }
    }

    private func presetRow(_ preset: FixedRPMPreset) -> some View {
        let mode = FanMode.preset(preset.id)
        let matches = FixedRPMPresetEditing.matchesFans(preset, fans: fans)
        let detail =
            matches || fans.isEmpty ? DisplayFormat.targets(preset.targets) : String(localized: "与当前风扇不匹配")
        return HStack(spacing: DesignTokens.Spacing.x1) {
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
        DesignCard(hoverable: false) {
            CardHeaderRow(String(localized: "曲线"), symbol: ModeSymbol.curve)
        } content: {
            VStack(spacing: DesignTokens.Spacing.x1) {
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
    }

    private func curveRow(_ curve: FanCurve) -> some View {
        let mode = FanMode.curve(curve.id)
        let sensor = FanCurve.sensorName(curve.sensorID, in: state.snapshot)
        let output = state.outputCelsius(for: curve).map {
            DisplayFormat.number(curve.percent(at: $0), fractionDigits: 0)
        }
        let reading = curve.reading(in: state.snapshot).map { celsius in
            let temperature = DisplayFormat.temperature(celsius, unit: unit, fractionDigits: 0)
            return "\(temperature) → \(output ?? DisplayFormat.unavailable)%"
        }
        return HStack(spacing: DesignTokens.Spacing.x1) {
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
        VStack(alignment: .leading, spacing: DesignTokens.Spacing.x3) {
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
                CustomEditor(fans: fans, locked: locked, naming: $naming)
            }
        }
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
        VStack(alignment: .leading, spacing: DesignTokens.Spacing.x3) {
            Text("为每台风扇设定目标转速")
                .font(DesignTokens.TypeSize.metadataFont)
                .foregroundStyle(DesignTokens.Colors.textSecondary)
            if fans.isEmpty {
                EmptyListNote(symbol: "fanblades", text: String(localized: "读不到风扇信息，暂时无法设定。"))
            }
            ForEach(fans) { fan in
                FanTargetRow(fan: fan, fans: fans)
                if fan.id != fans.last?.id { HairlineDivider() }
            }
            ViewThatFits(in: .horizontal) {
                HStack(spacing: DesignTokens.Spacing.x3) {
                    synchronization
                    Spacer(minLength: DesignTokens.Spacing.x3)
                    buttons(targets: targets)
                }
                VStack(alignment: .leading, spacing: DesignTokens.Spacing.x3) {
                    synchronization
                    HStack { Spacer(minLength: 0); buttons(targets: targets) }
                }
            }
        }
    }

    @ViewBuilder private var synchronization: some View {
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
    }

    private func buttons(targets: [Int: Int]?) -> some View {
        HStack(spacing: DesignTokens.Spacing.x2) {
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
    }
}

private struct FanTargetRow: View {
    let fan: FanReading
    let fans: [FanReading]
    @EnvironmentObject private var draft: FanControlDraft

    var body: some View {
        let range = FixedRPMPresetEditing.range(for: fan)
        let value = draft.validatedRPM(for: fan)
        let tint = DesignTokens.Colors.fan(fan.id)
        VStack(alignment: .leading, spacing: DesignTokens.Spacing.x2) {
            HStack(alignment: .center, spacing: DesignTokens.Spacing.x2) {
                Circle().fill(tint).frame(width: 7, height: 7).accessibilityHidden(true)
                VStack(alignment: .leading, spacing: DesignTokens.Spacing.x1) {
                    Text("风扇 \(fan.id + 1)")
                        .font(DesignTokens.TypeSize.cardTitleFont)
                        .foregroundStyle(DesignTokens.Colors.textPrimary)
                    Text("实测 \(DisplayFormat.rpm(fan.rpm))")
                        .font(DesignTokens.TypeSize.metadataFont)
                        .monospacedDigit()
                        .foregroundStyle(DesignTokens.Colors.textSecondary)
                }
                Spacer(minLength: DesignTokens.Spacing.x2)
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
                Text("RPM")
                    .font(DesignTokens.TypeSize.metadataFont)
                    .foregroundStyle(DesignTokens.Colors.textSecondary)
            }
            if let range, range.lowerBound < range.upperBound {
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
                .tint(DesignTokens.Colors.accentFill)
                .font(DesignTokens.TypeSize.metadataFont)
                .monospacedDigit()
                .foregroundStyle(DesignTokens.Colors.textTertiary)
                .opacity(value == nil ? 0.55 : 1)
                .accessibilityHidden(true)
            } else if range == nil {
                Text("支持范围不可用")
                    .font(DesignTokens.TypeSize.metadataFont)
                    .foregroundStyle(DesignTokens.Colors.textSecondary)
            }
            if draft.isInvalid(fan), let range {
                Label(
                    "请输入 \(DisplayFormat.rpm(range.lowerBound))–\(DisplayFormat.rpm(range.upperBound)) 的整数",
                    systemImage: "exclamationmark.circle.fill"
                )
                .font(DesignTokens.TypeSize.metadataFont)
                .foregroundStyle(DesignTokens.Colors.statusCritical)
            }
        }
        .padding(.vertical, DesignTokens.Spacing.x2)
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
        VStack(alignment: .leading, spacing: DesignTokens.Spacing.x4) {
            CardHeaderRow(
                renaming ? String(localized: "重命名预设") : String(localized: "存为预设"),
                symbol: ModeSymbol.preset)
            AccessibleDraftTextField(
                placeholder: String(localized: "预设名称"), text: $name, accessibilityLabel: String(localized: "预设名称"))
            if let problem {
                Label(problem, systemImage: "exclamationmark.circle.fill")
                    .font(DesignTokens.TypeSize.metadataFont)
                    .foregroundStyle(DesignTokens.Colors.statusCritical)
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
        .font(DesignTokens.TypeSize.bodyFont)
        .tint(DesignTokens.Colors.accentFill)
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
                .font(DesignTokens.TypeSize.metadataFont)
                .foregroundStyle(DesignTokens.Colors.textSecondary)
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
        .font(DesignTokens.TypeSize.bodyFont)
        .foregroundStyle(DesignTokens.Colors.textSecondary)
        .fixedSize(horizontal: false, vertical: true)
    }

    private func bullet(_ text: String) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 6) {
            Text("•")
            Text(text).fixedSize(horizontal: false, vertical: true)
        }
    }
}

// MARK: - Actual RPM history

private struct FanSpeedHistory: View {
    @EnvironmentObject private var model: AppModel
    @EnvironmentObject private var state: PanelState
    @AppStorage(SettingsKey.historyLength) private var historyLength = AppSettings.standard.historyLength
    @AppStorage(SettingsKey.chartRange) private var range = ChartRange.fifteenMinutes

    var body: some View {
        let history = model.history
        let end = history.latest?.date ?? Date()
        let start = end.addingTimeInterval(-range.seconds(limitedBy: historyLength))
        let samples = history.samples(since: start)
        let gap = max(history.intervalSeconds * 3, 6)
        let fans = state.snapshot?.fanList ?? []
        DesignCard(hoverable: false) {
            CardHeaderRow(String(localized: "历史"), symbol: "chart.xyaxis.line") {
                SegmentedControl(
                    String(localized: "时间范围"),
                    options: ChartRange.allCases.map {
                        SegmentedControl<ChartRange>.Option($0.title, value: $0)
                    },
                    selection: $range)
                    .controlSize(.small)
                    .fixedSize()
            }
        } content: {
            if range.rawValue > historyLength.rawValue {
                Label(
                    String(localized: "历史长度设置为 \(historyLength.title)，图表最多显示这么长。"),
                    systemImage: "info.circle")
                    .font(DesignTokens.TypeSize.metadataFont)
                    .foregroundStyle(DesignTokens.Colors.textSecondary)
            }
            if fans.isEmpty {
                EmptyStateView(
                    symbol: "fanblades", title: String(localized: "风扇读数不可用"),
                    message: String(localized: "首次采样完成后显示。"))
            } else {
                ForEach(0..<((fans.count + 2) / 3), id: \.self) { group in
                    LiveChart(
                        title: String(localized: "风扇实际转速"),
                        series: fans[(group * 3)..<min(group * 3 + 3, fans.count)].map { fan in
                            LiveChartSeries(
                                id: "fan\(fan.id)", name: String(localized: "风扇 \(fan.id + 1)"),
                                color: DesignTokens.Colors.fan(fan.id),
                                points: TelemetryHistory.downsample(
                                    TelemetryHistory.series(samples, maximumGap: gap) { $0.fanRPM[fan.id] },
                                    maximumCount: 240))
                        },
                        domain: start...end,
                        format: { DisplayFormat.rpm($0) },
                        axisFormat: { DisplayFormat.rpmValue($0) },
                        scale: .automatic(minimumSpan: 400, floor: 0), height: 200,
                        startLabel: String(localized: "−\(Int(range.seconds(limitedBy: historyLength) / 60)) 分"))
                }
            }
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
    var spacing: CGFloat = DesignTokens.Spacing.cardGap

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
