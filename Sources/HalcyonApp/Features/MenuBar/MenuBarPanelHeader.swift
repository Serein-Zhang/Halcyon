import HalcyonCore
import HalcyonPlatform
import HalcyonUI
import SwiftUI

enum PanelStatusAppearance {
    static func color(for assessment: StatusWordAssessment?) -> Color {
        switch assessment?.level {
        case .clear: DesignTokens.Colors.accent
        case .attention: DesignTokens.Colors.statusAttention
        case .elevated: DesignTokens.Colors.statusElevated
        case .critical: DesignTokens.Colors.statusCritical
        case nil: DesignTokens.Colors.textTertiary
        }
    }

    static func pressureColor(for pressure: ThermalPressure?) -> Color {
        switch pressure {
        case .nominal: DesignTokens.Colors.textSecondary
        case .fair: DesignTokens.Colors.statusAttention
        case .serious: DesignTokens.Colors.statusElevated
        case .critical: DesignTokens.Colors.statusCritical
        case .unknown, nil: DesignTokens.Colors.textTertiary
        }
    }
}

struct PanelStatusGlow: View {
    @ObservedObject var statusAssessmentUpdates: SampledValue<StatusWordAssessment?>
    let height: CGFloat

    var body: some View {
        AmbientGlow(
            temperature: nil,
            fallback: PanelStatusAppearance.color(for: statusAssessmentUpdates.value),
            height: height)
    }
}

enum PanelHeaderText {
    static func reason(for assessment: StatusWordAssessment?) -> String {
        guard let assessment else { return String(localized: "等待读取") }
        if assessment.level == .clear {
            return String(localized: "温度与风扇正常，无需处理")
        }
        return assessment.reason
    }
}

struct PanelHeader: View {
    @ObservedObject var statusAssessmentUpdates: SampledValue<StatusWordAssessment?>
    let snapshotUpdates: SampledValue<HardwareSnapshot?>

    var body: some View {
        let assessment = statusAssessmentUpdates.value
        let statusColor = PanelStatusAppearance.color(for: assessment)
        let reason = PanelHeaderText.reason(for: assessment)
        return VStack(alignment: .leading, spacing: 4) {
            HStack(alignment: .firstTextBaseline, spacing: DesignTokens.Spacing.x2) {
                Circle()
                    .fill(statusColor)
                    .frame(width: 7, height: 7)
                    .alignmentGuide(.firstTextBaseline) {
                        $0[VerticalAlignment.center] + 4
                    }
                    .accessibilityHidden(true)
                Text(verbatim: assessment?.title ?? DisplayFormat.unavailable)
                    .font(.system(size: 18, weight: .semibold))
                    .foregroundStyle(statusColor)
                    .lineLimit(1)
                    .layoutPriority(1)
                    .accessibilityLabel("清晏")
                    .accessibilityValue(
                        assessment?.title ?? String(localized: "等待读取")
                    )
                    .accessibilityAddTraits(.isHeader)
                Spacer(minLength: 0)
                PanelSnapshotMetadata(snapshotUpdates: snapshotUpdates)
            }
            Text(verbatim: reason)
                .font(.system(size: 11))
                .foregroundStyle(DesignTokens.Colors.textSecondary)
                .lineLimit(2, reservesSpace: true)
                .truncationMode(.tail)
                .fixedSize(horizontal: false, vertical: true)
                .help(String(localized: "状态词与高温判断按固定芯片温度。\(reason)"))
        }
    }
}

struct PanelSnapshotMetadata: View {
    @ObservedObject var snapshotUpdates: SampledValue<HardwareSnapshot?>

    var body: some View {
        let snapshot = snapshotUpdates.value
        let pressureName = snapshot?.pressure.title ?? DisplayFormat.unavailable
        ViewThatFits(in: .horizontal) {
            pressureLabel(
                text: String(localized: "系统热压力 \(pressureName)"),
                value: snapshot?.pressure.title ?? String(localized: "暂无读数"),
                snapshot: snapshot)
            pressureLabel(
                text: pressureName,
                value: snapshot?.pressure.title ?? String(localized: "暂无读数"),
                snapshot: snapshot)
        }
    }

    private func pressureLabel(
        text: String,
        value: String,
        snapshot: HardwareSnapshot?
    ) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: DesignTokens.Spacing.x2) {
            Text(verbatim: text)
                .font(.system(size: 11, weight: .medium))
                .foregroundStyle(DesignTokens.Colors.textSecondary)
                .lineLimit(1)
                .fixedSize(horizontal: true, vertical: false)
            Circle()
                .fill(PanelStatusAppearance.pressureColor(for: snapshot?.pressure))
                .frame(width: 6, height: 6)
                .alignmentGuide(.firstTextBaseline) { $0[VerticalAlignment.center] + 4 }
                .accessibilityHidden(true)
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("系统热压力")
        .accessibilityValue(Text(verbatim: value))
        .help(snapshot?.model ?? String(localized: "等待读取机型"))
    }
}
