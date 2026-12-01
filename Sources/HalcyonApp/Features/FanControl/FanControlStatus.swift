import HalcyonCore
import HalcyonUI
import HalcyonPlatform
import SwiftUI

struct HelperStatusIndicator: View {
    @EnvironmentObject private var state: PanelState

    var body: some View {
        HStack(spacing: DesignTokens.Spacing.x1) {
            if state.helper == .installing {
                BusyIndicator().accessibilityHidden(true)
                Text("正在安装后台助手…")
            } else if state.isBusy || isApplying {
                BusyIndicator().accessibilityHidden(true)
                Text("正在切换…")
            } else if case .unsupported = state.controlSupport {
                Image(systemName: "lock.fill")
                Text("控制不可用")
            } else {
                switch state.helper {
                case .checking:
                    BusyIndicator().accessibilityHidden(true)
                    Text("正在检查后台助手…")
                case .notInstalled:
                    dot(DesignTokens.Colors.textTertiary)
                    Text("后台助手未安装")
                case .outdated:
                    dot(DesignTokens.Colors.statusAttention)
                    Text("后台助手需要更新")
                case .unreachable:
                    dot(DesignTokens.Colors.statusAttention)
                    Text("无法连接后台助手")
                case .ready:
                    dot(DesignTokens.Colors.statusNormal)
                    Text("后台助手已就绪")
                case .installing:
                    EmptyView()
                }
            }
        }
        .font(DesignTokens.TypeSize.metadataFont)
        .foregroundStyle(DesignTokens.Colors.textSecondary)
    }

    private var isApplying: Bool {
        if case .applying = state.status { return true }
        return false
    }

    private func dot(_ color: Color) -> some View {
        Circle().fill(color).frame(width: 7, height: 7).accessibilityHidden(true)
    }
}

struct ControlStatusContent: View {
    @EnvironmentObject private var state: PanelState
    @EnvironmentObject private var draft: FanControlDraft
    @EnvironmentObject private var launchAtLogin: LaunchAtLoginController
    let snapshotUpdates: SampledValue<HardwareSnapshot?>

    private var description: String {
        switch state.status {
        case .automatic: String(localized: "macOS 根据温度和负载调节风扇")
        case .applying: String(localized: "正在切换…")
        case .controlling(_, let targets): DisplayFormat.targets(targets)
        case .fallback(let reason), .failed(let reason): reason
        case .unavailable(let reason):
            state.helper == .unreachable
                ? String(localized: "连不上后台助手，暂时无法确认风扇状态。") : reason
        }
    }

    private var title: String {
        if case .unavailable = state.status, state.helper == .notInstalled || state.helper == .outdated {
            return String(localized: "系统自动")
        }
        return state.status.title(presets: draft.presets, curves: state.curves)
    }

    private var symbol: String {
        switch state.status {
        case .automatic: ModeSymbol.automatic
        case .applying(let mode), .controlling(let mode, _): mode.symbol
        case .fallback: "arrow.uturn.backward.circle"
        case .failed: "exclamationmark.triangle.fill"
        case .unavailable:
            state.helper == .notInstalled || state.helper == .outdated ? ModeSymbol.automatic : "slash.circle"
        }
    }

    private var tint: Color {
        switch state.status {
        case .automatic, .unavailable: DesignTokens.Colors.textSecondary
        case .applying, .controlling: DesignTokens.Colors.accent
        case .fallback: DesignTokens.Colors.statusAttention
        case .failed: DesignTokens.Colors.statusCritical
        }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: DesignTokens.Spacing.x3) {
            ViewThatFits(in: .horizontal) {
                HStack(alignment: .top, spacing: DesignTokens.Spacing.x3) {
                    statusDetails
                    Spacer(minLength: DesignTokens.Spacing.x2)
                    statusAction
                }
                VStack(alignment: .leading, spacing: DesignTokens.Spacing.x2) {
                    statusDetails
                    statusAction.padding(.leading, 32)
                }
            }
            if let hint { hintRow(hint) }
        }
    }

    private var statusDetails: some View {
        HStack(alignment: .top, spacing: DesignTokens.Spacing.x3) {
            Image(systemName: symbol)
                .font(.system(size: 20, weight: .medium))
                .foregroundStyle(tint)
                .frame(width: 20)
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: DesignTokens.Spacing.x1) {
                Text(title)
                    .font(DesignTokens.TypeSize.cardTitleFont)
                    .foregroundStyle(isFailed ? DesignTokens.Colors.statusCritical : DesignTokens.Colors.textPrimary)
                Text(description)
                    .font(DesignTokens.TypeSize.bodyFont)
                    .monospacedDigit()
                    .foregroundStyle(DesignTokens.Colors.textSecondary)
                    .fixedSize(horizontal: false, vertical: true)
                if case .controlling(let mode, _) = state.status {
                    modeDetails(mode)
                    if case .beta = state.controlSupport {
                        Label {
                            Text("此机型的风扇控制尚在测试，请留意风扇状态。")
                        } icon: {
                            Image(systemName: "testtube.2").foregroundStyle(DesignTokens.Colors.statusAttention)
                        }
                        .font(DesignTokens.TypeSize.metadataFont)
                        .foregroundStyle(DesignTokens.Colors.textSecondary)
                        .fixedSize(horizontal: false, vertical: true)
                    }
                }
            }
            .fixedSize(horizontal: false, vertical: true)
        }
    }

    private var isFailed: Bool {
        if case .failed = state.status { return true }
        return false
    }

    @ViewBuilder private func modeDetails(_ mode: FanMode) -> some View {
        switch mode {
        case .boost(let level):
            HStack(spacing: DesignTokens.Spacing.x2) {
                LoadIntensityBar(fraction: Double(level.rawValue) / 100, tint: DesignTokens.Colors.fan1, height: 4)
                    .frame(maxWidth: 180)
                Text(verbatim: "\(level.rawValue)%")
                    .font(DesignTokens.TypeSize.metadataFont)
                    .monospacedDigit()
                    .foregroundStyle(DesignTokens.Colors.textTertiary)
            }
            Text("按每台风扇的转速范围计算")
                .font(DesignTokens.TypeSize.metadataFont)
                .foregroundStyle(DesignTokens.Colors.textTertiary)
        case .curve(let id):
            if let curve = state.curves.first(where: { $0.id == id }) {
                FanControlCurveSensorName(
                    sensorID: curve.sensorID, snapshotUpdates: snapshotUpdates)
                    .font(DesignTokens.TypeSize.bodyFont)
                    .foregroundStyle(DesignTokens.Colors.textSecondary)
                Button("编辑…") {
                    if draft.curveDraft?.id != curve.id { draft.curveDraft = curve }
                }
                .buttonStyle(SoftButtonStyle())
                .controlSize(.small)
            }
        case .automatic, .custom, .preset:
            EmptyView()
        }
    }

    @ViewBuilder private var statusAction: some View {
        switch state.status {
        case .controlling:
            Button("切回自动") {
                Task { await state.select(.automatic, presets: draft.presets) }
            }
            .buttonStyle(SoftButtonStyle(tint: DesignTokens.Colors.accent))
            .disabled(state.isBusy)
        case .fallback where state.mode != .automatic:
            Button("重新应用") {
                Task { await state.select(state.mode, presets: draft.presets) }
            }
            .buttonStyle(SoftButtonStyle())
            .disabled(state.isBusy)
        default:
            EmptyView()
        }
    }

    private struct Hint {
        let text: String
        let symbol: String
        let note: String?
        let action: HelperAvailability?
    }

    private var hint: Hint? {
        if case .unsupported(let reason) = state.controlSupport {
            let text = HelperReason.localized(reason)
            return Hint(text: text, symbol: "lock.fill", note: nil, action: nil)
        }
        let text: String
        let symbol: String
        switch state.helper {
        case .notInstalled:
            text = String(localized: "切换风扇模式需要安装后台助手，只需输入一次密码。")
            symbol = "arrow.down.circle"
        case .outdated:
            text = String(localized: "清晏已更新，需要更新后台助手（输入一次密码）。")
            symbol = "arrow.down.circle"
        case .unreachable:
            text = PanelState.unreachableMessage
            symbol = "bolt.horizontal.circle"
        case .checking, .ready, .installing:
            guard let message = state.message, !message.isEmpty, message != description else { return nil }
            return Hint(text: message, symbol: "info.circle", note: nil, action: nil)
        }
        let note = state.message.flatMap { $0.isEmpty || $0 == text || $0 == description ? nil : $0 }
        return Hint(text: text, symbol: symbol, note: note, action: state.helper)
    }

    private func hintRow(_ hint: Hint) -> some View {
        ViewThatFits(in: .horizontal) {
            HStack(alignment: .center, spacing: DesignTokens.Spacing.x3) {
                hintMessage(hint)
                Spacer(minLength: DesignTokens.Spacing.x3)
                hintActions(hint.action)
            }
            VStack(alignment: .leading, spacing: DesignTokens.Spacing.x3) {
                hintMessage(hint)
                hintActions(hint.action)
            }
        }
    }

    private func hintMessage(_ hint: Hint) -> some View {
        HStack(alignment: .top, spacing: DesignTokens.Spacing.x2) {
            Image(systemName: hint.symbol)
                .font(.system(size: 15, weight: .medium))
                .foregroundStyle(hint.symbol == "info.circle" ? DesignTokens.Colors.statusAttention : DesignTokens.Colors.textSecondary)
                .frame(width: 20)
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: DesignTokens.Spacing.x1) {
                Text(hint.text).font(DesignTokens.TypeSize.bodyFont)
                if let note = hint.note {
                    Text(note).font(DesignTokens.TypeSize.metadataFont)
                        .foregroundStyle(DesignTokens.Colors.textSecondary)
                }
            }
            .fixedSize(horizontal: false, vertical: true)
        }
    }

    @ViewBuilder private func hintActions(_ action: HelperAvailability?) -> some View {
        switch action {
        case .notInstalled, .outdated:
            Button(action == .outdated ? String(localized: "更新后台助手…") : String(localized: "安装后台助手…")) {
                state.installRequest = InstallRequest(mode: state.mode)
            }
            .buttonStyle(PrimaryButtonStyle())
        case .unreachable:
            HStack(spacing: DesignTokens.Spacing.x2) {
                Button("打开登录项设置") { launchAtLogin.openLoginItemsSettings() }
                Button("重新安装…") { state.installRequest = InstallRequest(mode: state.mode) }
            }
            .buttonStyle(SoftButtonStyle())
        default:
            EmptyView()
        }
    }
}
private struct FanControlCurveSensorName: View {
    let sensorID: String
    @ObservedObject var snapshotUpdates: SampledValue<HardwareSnapshot?>

    var body: some View {
        Text(FanCurve.sensorName(sensorID, in: snapshotUpdates.value))
    }
}
