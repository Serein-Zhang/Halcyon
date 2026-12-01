import HalcyonCore
import HalcyonUI
import SwiftUI

private struct ControlStatusTone {
    let symbol: String
    let color: Color

    init(_ status: ControlStatus) {
        switch status {
        case .automatic:
            (symbol, color) = ("fanblades", DesignTokens.Colors.textSecondary)
        case .applying, .controlling:
            (symbol, color) = ("fanblades.fill", DesignTokens.Colors.accent)
        case .fallback:
            (symbol, color) = ("arrow.uturn.backward", DesignTokens.Colors.statusAttention)
        case .failed:
            (symbol, color) = ("exclamationmark.triangle.fill", DesignTokens.Colors.statusCritical)
        case .unavailable:
            (symbol, color) = ("slash.circle", DesignTokens.Colors.textTertiary)
        }
    }
}

struct ControlBanner: View {
    @EnvironmentObject private var state: PanelState
    @EnvironmentObject private var draft: FanControlDraft

    var body: some View {
        let status = state.status
        let tone = ControlStatusTone(status)
        DesignCard {
            HStack(spacing: DesignTokens.Spacing.x3) {
                // No native spinner (DESIGN §5): while applying, the title already says so.
                Image(systemName: tone.symbol)
                    .foregroundStyle(tone.color)
                    .frame(width: 20)
                    .accessibilityHidden(true)
                VStack(alignment: .leading, spacing: DesignTokens.Spacing.x1) {
                    Text(status.title(presets: draft.presets, curves: state.curves))
                        .font(DesignTokens.TypeSize.cardTitleFont)
                        .foregroundStyle(DesignTokens.Colors.textPrimary)
                    Text(status.detail(presets: draft.presets, curves: state.curves))
                        .font(DesignTokens.TypeSize.bodyFont)
                        .foregroundStyle(DesignTokens.Colors.textSecondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
                Spacer(minLength: DesignTokens.Spacing.x3)
                if status.isHalcyonControlling {
                    Button(String(localized: "切回自动")) {
                        Task { await state.select(.automatic, presets: draft.presets) }
                    }
                    .buttonStyle(SoftButtonStyle(tint: DesignTokens.Colors.accent))
                    .disabled(state.isBusy)
                }
            }
        }
    }
}
