import HalcyonCore
import HalcyonPlatform
import HalcyonUI
import SwiftUI

struct BatteryHealthCard: View {
    let snapshotUpdates: SampledValue<HardwareSnapshot?>
    let unit: TemperatureUnit

    @Environment(\.colorScheme) private var colorScheme

    init(snapshotUpdates: SampledValue<HardwareSnapshot?>, unit: TemperatureUnit) {
        self.snapshotUpdates = snapshotUpdates
        self.unit = unit
    }

    var body: some View {
        SampledProjection(
            source: snapshotUpdates,
            project: { snapshot in
                BatteryHealthCardProjection(
                    snapshot: snapshot, unit: unit, colorScheme: colorScheme)
            }
        ) { projection in
            if projection.hasBattery {
                DesignCard(hoverable: false) {
                    CardHeaderRow(String(localized: "电池健康"), symbol: "heart") {
                        switch projection.level {
                        case .reduced:
                            StatusCapsule(
                                title: String(localized: "容量已下降"),
                                color: DesignTokens.Colors.statusAttention)
                        case .low:
                            StatusCapsule(
                                title: String(localized: "容量明显下降"),
                                color: DesignTokens.Colors.statusCritical)
                        case .good, .unknown:
                            EmptyView()
                        }
                    }
                } content: {
                    VStack(alignment: .leading, spacing: DesignTokens.Spacing.x3) {
                        DesignReadout(
                            label: String(localized: "容量保持率"),
                            value: projection.healthValue,
                            numericValue: projection.presentation.healthPercent,
                            unit: "%",
                            size: DesignTokens.TypeSize.cardReadout,
                            color: healthColor(for: projection.level))

                        LoadIntensityBar(
                            fraction: projection.presentation.capacityFraction,
                            tint: capacityBarTint(for: projection.level),
                            height: 6)

                        let fullCharge =
                            projection.fullChargeCapacityValue ?? DisplayFormat.unavailable
                        let designCapacity =
                            projection.designCapacityValue ?? DisplayFormat.unavailable
                        let fullChargeSpoken =
                            projection.fullChargeCapacityValue ?? DesignReadout.unknownSpokenValue
                        let designCapacitySpoken =
                            projection.designCapacityValue ?? DesignReadout.unknownSpokenValue
                        Text(String(localized: "满充 \(fullCharge) / 设计 \(designCapacity) mAh"))
                            .font(DesignTokens.TypeSize.metadataFont)
                            .monospacedDigit()
                            .foregroundStyle(DesignTokens.Colors.textSecondary)
                            .fixedSize(horizontal: false, vertical: true)
                            .accessibilityLabel(Text(String(localized: "满充容量 \(fullChargeSpoken) 毫安时，设计容量 \(designCapacitySpoken) 毫安时")))

                        HairlineDivider()

                        HStack(alignment: .top, spacing: DesignTokens.Spacing.x4) {
                            BatteryHealthFact(
                                label: String(localized: "循环次数"),
                                value: projection.cycleCountValue,
                                color: DesignTokens.Colors.textPrimary)
                                .frame(maxWidth: .infinity, alignment: .leading)

                            BatteryHealthFact(
                                label: String(localized: "电池温度"),
                                value: projection.temperatureValue,
                                unit: projection.temperatureValue == nil
                                    ? nil : projection.temperatureUnit,
                                color: temperatureColor(
                                    for: projection.temperatureCelsius,
                                    isDarkMode: projection.isDarkMode))
                                .frame(maxWidth: .infinity, alignment: .leading)
                        }
                    }
                    .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
                } footer: {
                    Text(
                        projection.presentation.hasAnyReading
                            ? String(localized: "容量保持率按满充容量 ÷ 设计容量计算，可能与系统设置中的「最大容量」不同。")
                            : String(localized: "电池健康数据暂不可读。"))
                        .monitoringFootnote()
                }
            }
        }
    }
    private func healthColor(for level: BatteryHealthLevel) -> Color {
        switch level {
        case .good: DesignTokens.Colors.textPrimary
        case .reduced: DesignTokens.Colors.statusAttention
        case .low: DesignTokens.Colors.statusCritical
        case .unknown: DesignTokens.Colors.textTertiary
        }
    }

    private func capacityBarTint(for level: BatteryHealthLevel) -> Color {
        level == .good ? DesignTokens.Colors.power : healthColor(for: level)
    }

    private func temperatureColor(for celsius: Double?, isDarkMode: Bool) -> Color {
        guard let celsius else { return DesignTokens.Colors.textTertiary }
        return TemperatureRamp.color(
            at: celsius, scheme: isDarkMode ? .dark : .light) ?? DesignTokens.Colors.textTertiary
    }

}

@MainActor
private struct BatteryHealthCardProjection: @preconcurrency Equatable {
    let presentation: BatteryHealthPresentation
    let hasBattery: Bool
    let level: BatteryHealthLevel
    let healthValue: String?
    let cycleCountValue: String?
    let temperatureValue: String?
    let temperatureUnit: String
    let temperatureCelsius: Double?
    let fullChargeCapacityValue: String?
    let designCapacityValue: String?
    let isDarkMode: Bool

    init(snapshot: HardwareSnapshot?, unit: TemperatureUnit, colorScheme: ColorScheme) {
        presentation = BatteryHealthPresentation(
            battery: snapshot?.power.battery, sensors: snapshot?.sensors ?? [])
        hasBattery = snapshot?.power.battery != nil
        level = presentation.level
        healthValue = PowerFormat.number(presentation.healthPercent, digits: 0)
        cycleCountValue = presentation.cycleCount.map { String($0) }
        temperatureValue = presentation.temperatureCelsius.map {
            DisplayFormat.temperatureValue($0, unit: unit)
        }
        temperatureUnit = unit.symbol
        temperatureCelsius = presentation.temperatureCelsius
        fullChargeCapacityValue = PowerFormat.number(presentation.fullChargeCapacitymAh, digits: 0)
        designCapacityValue = PowerFormat.number(presentation.designCapacitymAh, digits: 0)
        isDarkMode = colorScheme == .dark
    }

}

private struct BatteryHealthFact: View {
    let label: String
    let value: String?
    var unit: String? = nil
    var color: Color = DesignTokens.Colors.textPrimary

    var body: some View {
        VStack(alignment: .leading, spacing: DesignTokens.Spacing.x1) {
            Text(label)
                .font(DesignTokens.TypeSize.metadataFont)
                .foregroundStyle(DesignTokens.Colors.textSecondary)
                .fixedSize(horizontal: false, vertical: true)

            HStack(alignment: .firstTextBaseline, spacing: DesignTokens.Spacing.x1) {
                if let value {
                    Text(verbatim: value)
                        .font(DesignTokens.TypeSize.bodyFont.weight(.semibold))
                        .monospacedDigit()
                        .foregroundStyle(color)
                    if let unit {
                        Text(verbatim: unit)
                            .font(.system(size: DesignTokens.TypeSize.metadata))
                            .foregroundStyle(DesignTokens.Colors.textSecondary)
                            .fixedSize()
                    }
                } else {
                    Text(verbatim: DisplayFormat.unavailable)
                        .font(DesignTokens.TypeSize.bodyFont.weight(.semibold))
                        .monospacedDigit()
                        .foregroundStyle(DesignTokens.Colors.textTertiary)
                        .accessibilityLabel(Text(verbatim: DesignReadout.unknownSpokenValue))
                }
            }
        }
        .accessibilityElement(children: .combine)
    }
}
