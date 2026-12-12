import HalcyonCore
import HalcyonPlatform
import HalcyonUI
import SwiftUI

/// Presets/custom modes leave every segment unselected. Selection and install confirmation still
/// go through PanelState and the main window; this view does not issue hardware commands.
struct QuickControl: View {
    @EnvironmentObject private var state: PanelState
    @EnvironmentObject private var draft: FanControlDraft
    @Environment(\.appActions) private var actions

    let openFanSettings: @MainActor () -> Void

    init(openFanSettings: @escaping @MainActor () -> Void) {
        self.openFanSettings = openFanSettings
    }

    var body: some View {
        let unsupportedReason: String? = if case .unsupported(let reason) = state.controlSupport {
            reason
        } else {
            nil
        }
        let helperUnavailable = state.helper == .notInstalled
        let status = unsupportedReason.map { ControlStatus.unavailable(HelperReason.localized($0)) }
            ?? state.status
        VStack(alignment: .leading, spacing: DesignTokens.Spacing.x2) {
            SegmentedControl<FanMode?>(
                String(localized: "风扇模式"), options: options, selection: selection
            )
            .disabled(
                unsupportedReason != nil || helperUnavailable || state.helper == .installing
                    || state.isBusy)
            statusLine(status, offersSettings: helperUnavailable)
        }
    }

    private func statusLine(_ status: ControlStatus, offersSettings: Bool) -> some View {
        let title = status.title(presets: draft.presets, curves: state.curves)
        let message = state.message.flatMap { $0.isEmpty ? nil : $0 }
        let failure = status.failureParts
        // Failures and unsupported hardware explain what to do next; wrap them in full.
        let wrapsInFull: Bool = if failure != nil { true } else if case .unavailable = status { true } else { false }
        let detail: String
        let completeDetail: String
        if let failure {
            detail = DisplayText.sentences(failure.suggestion, failure.reason)
            completeDetail = DisplayText.sentences(failure.reason, failure.suggestion)
        } else {
            let fullDetail = message ?? statusDetail(status)
            completeDetail = fullDetail
            if message == nil, let compactDetail = compactStatusDetail(status) {
                detail = compactDetail
            } else {
                detail = fullDetail
            }
        }
        let fullText = "\(title) · \(completeDetail)"
        let dotColor: Color = switch status {
        case .failed: DesignTokens.Colors.statusCritical
        case .unavailable: DesignTokens.Colors.textTertiary
        case .fallback: DesignTokens.Colors.statusAttention
        case _ where message != nil: DesignTokens.Colors.statusAttention
        case .applying, .controlling: DesignTokens.Colors.accent
        case .automatic: DesignTokens.Colors.textTertiary
        }
        var text = AttributedString(title)
        text.font = .system(size: DesignTokens.TypeSize.metadata, weight: .medium)
        text.foregroundColor = DesignTokens.Colors.textPrimary
        text += AttributedString(" · \(detail)")

        return HStack(alignment: .firstTextBaseline, spacing: DesignTokens.Spacing.x2) {
            Circle()
                .fill(dotColor)
                .frame(width: 6, height: 6)
                .accessibilityHidden(true)
                .alignmentGuide(.firstTextBaseline) { $0[VerticalAlignment.center] + 4 }
            Text(text)
                .font(DesignTokens.TypeSize.metadataFont)
                .foregroundStyle(DesignTokens.Colors.textSecondary)
                .lineLimit(wrapsInFull ? 8 : 2, reservesSpace: !wrapsInFull)
                .truncationMode(.tail)
                .fixedSize(horizontal: false, vertical: true)
                .layoutPriority(1)
                .accessibilityElement(children: .ignore)
                .accessibilityLabel("风扇状态")
                .accessibilityValue(fullText)
                .help(fullText)
            if offersSettings {
                Button(String(localized: "前往设置")) {
                    openFanSettings()
                    actions.showMainWindow(nil)
                }
                .font(DesignTokens.TypeSize.metadataFont)
                .foregroundStyle(DesignTokens.Colors.accentText)
                .buttonStyle(PanelRowButtonStyle(horizontalBleed: 6, verticalBleed: 3))
                .fixedSize()
            }
        }
        .frame(minHeight: 32, alignment: .topLeading)
    }

    private func statusDetail(_ status: ControlStatus) -> String {
        if case .controlling(_, let targets) = status {
            return String(localized: "风扇目标转速：\(DisplayFormat.targets(targets))")
        }
        guard case .automatic = status else {
            return status.detail(presets: draft.presets, curves: state.curves)
        }
        switch state.helper {
        case .notInstalled: return String(localized: "切换模式前需要安装后台助手")
        case .outdated: return String(localized: "需要更新后台助手")
        default: return String(localized: "macOS 根据温度和负载调节风扇")
        }
    }

    private func compactStatusDetail(_ status: ControlStatus) -> String? {
        guard case .controlling(_, let targets) = status, targets.count >= 3 else {
            return nil
        }
        return String(localized: "风扇目标转速：\(DisplayFormat.compactTargets(targets))")
    }

    private var options: [SegmentedControl<FanMode?>.Option] {
        [SegmentedControl<FanMode?>.Option(String(localized: "自动"), value: .automatic)]
            + BoostLevel.allCases.map {
                SegmentedControl<FanMode?>.Option($0.title, value: .boost($0))
            }
    }

    private var selection: Binding<FanMode?> {
        Binding(
            get: { state.status.highlightedSegment },
            set: { mode in
                guard let mode else { return }
                Task {
                    await state.select(mode, presets: draft.presets)
                    if state.installRequest != nil { actions.showMainWindow(.fanControl) }
                }
            })
    }
}
