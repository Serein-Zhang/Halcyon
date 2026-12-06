import HalcyonCore
import HalcyonPlatform
import HalcyonUI
import SwiftUI

struct OverviewHero: View {
    @ObservedObject var statusAssessmentUpdates: SampledValue<StatusWordAssessment?>

    let snapshotUpdates: SampledValue<HardwareSnapshot?>
    let historyUpdates: SampledValue<TelemetryHistory>
    let unit: TemperatureUnit

    var body: some View {
        let assessment = statusAssessmentUpdates.value
        let color = statusColor(for: assessment)
        HStack(alignment: .center, spacing: DesignTokens.Spacing.x6) {
            VStack(alignment: .leading, spacing: DesignTokens.Spacing.x2) {
                Text(assessment?.title ?? String(localized: "等待读取"))
                    .font(DesignTokens.TypeSize.primaryReadoutFont)
                    .tracking(-0.5)
                    .foregroundStyle(color)
                    .accessibilityAddTraits(.isHeader)
                Text(assessment?.reason ?? String(localized: "正在读取传感器…"))
                    .font(DesignTokens.TypeSize.bodyFont)
                    .foregroundStyle(DesignTokens.Colors.textSecondary)
                    .fixedSize(horizontal: false, vertical: true)
                OverviewHeroPressure(snapshotUpdates: snapshotUpdates)
                OverviewHeroTemperatureStatistics(historyUpdates: historyUpdates, unit: unit)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            OverviewHeroGauge(snapshotUpdates: snapshotUpdates, unit: unit)
        }
        .padding(DesignTokens.Spacing.x2)
        .background(alignment: .center) {
            OverviewHeroGlow(snapshotUpdates: snapshotUpdates, fallback: color)
                .offset(y: -12)
        }
    }

    private func statusColor(for assessment: StatusWordAssessment?) -> Color {
        switch assessment?.level {
        case .clear: DesignTokens.Colors.accent
        case .attention: DesignTokens.Colors.statusAttention
        case .elevated: DesignTokens.Colors.statusElevated
        case .critical: DesignTokens.Colors.statusCritical
        case nil: DesignTokens.Colors.textTertiary
        }
    }
}

private struct OverviewHeroGlow: View {
    @ObservedObject var snapshotUpdates: SampledValue<HardwareSnapshot?>

    let fallback: Color

    var body: some View {
        AmbientGlow(temperature: nil, fallback: fallback, height: 220)
    }
}

private struct OverviewHeroPressure: View {
    @ObservedObject var snapshotUpdates: SampledValue<HardwareSnapshot?>

    var body: some View {
        let pressure = (snapshotUpdates.value?.pressure).flatMap {
            $0 == .unknown ? nil : $0
        }
        HStack(alignment: .firstTextBaseline, spacing: DesignTokens.Spacing.x2) {
            Text(String(localized: "系统热压力"))
                .foregroundStyle(DesignTokens.Colors.textSecondary)
            Text(pressure?.title ?? DisplayFormat.unavailable)
                .foregroundStyle(
                    pressure == nil
                        ? DesignTokens.Colors.textTertiary : DesignTokens.Colors.textSecondary)
        }
        .font(DesignTokens.TypeSize.metadataFont)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(Text("系统热压力"))
        .accessibilityValue(Text(verbatim: DesignReadout.spokenValue(pressure?.title)))
    }
}

private struct OverviewHeroTemperatureStatistics: View {
    @ObservedObject var historyUpdates: SampledValue<TelemetryHistory>

    let unit: TemperatureUnit

    var body: some View {
        let statistics = historyUpdates.value.temperatureStatistics
        ViewThatFits(in: .horizontal) {
            HStack(spacing: DesignTokens.Spacing.x6) {
                sessionStatistic(String(localized: "会话最低"), statistics?.minimum)
                sessionStatistic(String(localized: "会话最高"), statistics?.maximum)
            }
            VStack(alignment: .leading, spacing: DesignTokens.Spacing.x1) {
                sessionStatistic(String(localized: "会话最低"), statistics?.minimum)
                sessionStatistic(String(localized: "会话最高"), statistics?.maximum)
            }
        }
    }

    @Environment(\.colorScheme) private var colorScheme

    private func sessionStatistic(_ title: String, _ celsius: Double?) -> some View {
        let value = DisplayFormat.temperature(celsius, unit: unit)
        let color =
            celsius.flatMap { TemperatureRamp.color(at: $0, scheme: colorScheme) }
            ?? DesignTokens.Colors.textTertiary
        let rollingNumber = RollingNumberText(
            value, numericValue: celsius, size: DesignTokens.TypeSize.body,
            weight: .regular, color: color)
        return HStack(alignment: .firstTextBaseline, spacing: DesignTokens.Spacing.x2) {
            Text(title)
                .font(DesignTokens.TypeSize.metadataFont)
                .foregroundStyle(DesignTokens.Colors.textTertiary)
                .lineLimit(1)
                .fixedSize(horizontal: true, vertical: false)
            rollingNumber
                .alignmentGuide(.firstTextBaseline) { _ in rollingNumber.firstTextBaseline }
                .fixedSize(horizontal: true, vertical: false)
                .accessibilityLabel(
                    Text(verbatim: DesignReadout.spokenValue(
                        celsius.map { DisplayFormat.temperature($0, unit: unit) })))
        }
        .accessibilityElement(children: .combine)
    }
}

private struct OverviewHeroGauge: View {
    @ObservedObject var snapshotUpdates: SampledValue<HardwareSnapshot?>

    let unit: TemperatureUnit

    var body: some View {
        let snapshot = snapshotUpdates.value
        let temperature = PrimaryTemperatureDisplay.celsius(snapshot)
        let title = PrimaryTemperatureDisplay.title(snapshot)
        VStack(spacing: DesignTokens.Spacing.x1) {
            TemperatureGauge(celsius: temperature, unit: unit, fractionDigits: 1)
                .frame(width: 144, height: 144)
                .accessibilityElement(children: .ignore)
                .accessibilityLabel(Text(verbatim: title))
                .accessibilityValue(
                    Text(verbatim: DesignReadout.spokenValue(
                        temperature.map { DisplayFormat.temperature($0, unit: unit) })))
            Text(verbatim: title)
                .font(DesignTokens.TypeSize.metadataFont)
                .foregroundStyle(DesignTokens.Colors.textSecondary)
                .lineLimit(2)
                .truncationMode(.tail)
                .frame(width: 200)
                .help(Text(verbatim: title))
        }
        .multilineTextAlignment(.center)
        .fixedSize(horizontal: false, vertical: true)
        .frame(width: 200)
    }
}
