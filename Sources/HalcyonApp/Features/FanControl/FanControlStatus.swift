import HalcyonCore
import HalcyonUI
import HalcyonPlatform
import SwiftUI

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
struct ControlStatusCard: View {
    let unsupportedReason: String?
    /// False while the hint already says that the helper is missing.
    let showsStatus: Bool
    @EnvironmentObject private var state: PanelState
    @EnvironmentObject private var draft: FanControlDraft
    @EnvironmentObject private var launchAtLogin: LaunchAtLoginController

    var body: some View {
        let status = state.status
        let controlling = status.isHalcyonControlling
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

