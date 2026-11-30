import HalcyonCore
import HalcyonUI
import SwiftUI

private struct ControlStatusTone {
    let symbol: String
    let color: Color
    let emphasized: Bool

    init(_ status: ControlStatus) {
        switch status {
        case .automatic:
            (symbol, color, emphasized) = ("fanblades", DesignTokens.Colors.textSecondary, false)
        case .applying, .controlling:
            (symbol, color, emphasized) = ("fanblades.fill", DesignTokens.Colors.accent, true)
        case .fallback:
            (symbol, color, emphasized) = (
                "arrow.uturn.backward", DesignTokens.Colors.statusAttention, true
            )
        case .failed:
            (symbol, color, emphasized) = (
                "exclamationmark.triangle.fill", DesignTokens.Colors.statusCritical, true
            )
        case .unavailable:
            (symbol, color, emphasized) = ("slash.circle", DesignTokens.Colors.textTertiary, false)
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
            HStack(spacing: 12) {
                if case .applying = status {
                    ProgressView().controlSize(.small)
                } else {
                    Image(systemName: tone.symbol)
                        .foregroundStyle(tone.color)
                        .accessibilityHidden(true)
                }
                VStack(alignment: .leading, spacing: 4) {
                    Text(status.title(presets: draft.presets, curves: state.curves))
                        .font(DesignTokens.TypeSize.cardTitleFont)
                        .foregroundStyle(DesignTokens.Colors.textPrimary)
                    Text(status.detail(presets: draft.presets, curves: state.curves))
                        .font(DesignTokens.TypeSize.bodyFont)
                        .foregroundStyle(DesignTokens.Colors.textSecondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
                Spacer(minLength: 12)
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
