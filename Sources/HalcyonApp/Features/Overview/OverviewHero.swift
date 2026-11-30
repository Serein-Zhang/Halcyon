import HalcyonCore
import HalcyonPlatform
import HalcyonUI
import SwiftUI

struct OverviewHero: View {
    @EnvironmentObject private var model: AppModel
    @Environment(\.colorScheme) private var colorScheme

    let snapshot: HardwareSnapshot?
    let temperature: Double?
    let statistics: SensorStatistics?
    let unit: TemperatureUnit

    var body: some View {
        HStack(alignment: .center, spacing: 24) {
            VStack(alignment: .leading, spacing: 8) {
                Text(model.statusAssessment?.title ?? String(localized: "等待读取"))
                    .font(.system(size: 44, weight: .semibold))
                    .tracking(-0.5)
                    .foregroundStyle(statusColor)
                    .accessibilityAddTraits(.isHeader)
                Text(model.statusAssessment?.reason ?? String(localized: "正在读取传感器…"))
                    .font(DesignTokens.TypeSize.bodyFont)
                    .foregroundStyle(DesignTokens.Colors.textSecondary)
                    .fixedSize(horizontal: false, vertical: true)
                HStack(spacing: 6) {
                    Text(String(localized: "系统热压力"))
                    Text(snapshot?.pressure.title ?? String(localized: "未知"))
                }
                .font(DesignTokens.TypeSize.metadataFont)
                .foregroundStyle(DesignTokens.Colors.textSecondary)
                .accessibilityElement(children: .combine)
                HStack(spacing: 20) {
                    sessionStatistic(String(localized: "会话最低"), statistics?.minimum)
                    sessionStatistic(String(localized: "会话最高"), statistics?.maximum)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            VStack(spacing: 4) {
                TemperatureGauge(celsius: temperature, unit: unit, fractionDigits: 1)
                    .frame(width: 120, height: 120)
                Text(
                    String(localized: "主温度") + " · "
                        + (snapshot?.temperature?.label ?? DisplayFormat.unavailable)
                )
                .font(DesignTokens.TypeSize.metadataFont)
                .foregroundStyle(DesignTokens.Colors.textSecondary)
            }
            .multilineTextAlignment(.center)
            .fixedSize(horizontal: false, vertical: true)
            .frame(width: 180)
        }
        .padding(.horizontal, 8)
        .padding(.vertical, 6)
        .background(alignment: .center) {
            AmbientGlow(
                color: statusColor, state: model.statusAssessment?.title ?? "waiting", height: 220
            )
            .offset(y: -12)
        }
    }

    private var statusColor: Color {
        switch model.statusAssessment?.level {
        case .clear: DesignTokens.Colors.accent
        case .attention: DesignTokens.Colors.statusAttention
        case .elevated: DesignTokens.Colors.statusElevated
        case .critical: DesignTokens.Colors.statusCritical
        case nil: DesignTokens.Colors.textTertiary
        }
    }

    private func sessionStatistic(_ title: String, _ celsius: Double?) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 6) {
            Text(title)
                .font(DesignTokens.TypeSize.metadataFont)
                .foregroundStyle(DesignTokens.Colors.textTertiary)
            Text(DisplayFormat.temperature(celsius, unit: unit))
                .font(DesignTokens.TypeSize.bodyFont)
                .monospacedDigit()
                .foregroundStyle(
                    celsius.flatMap {
                        TemperatureRamp.color(at: $0, scheme: colorScheme)
                    } ?? DesignTokens.Colors.textTertiary)
        }
        .accessibilityElement(children: .combine)
    }
}
