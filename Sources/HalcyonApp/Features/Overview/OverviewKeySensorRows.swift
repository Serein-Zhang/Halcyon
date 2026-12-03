import HalcyonCore
import HalcyonPlatform
import HalcyonUI
import SwiftUI

struct OverviewKeySensorRows: View {
    let items: [KeySensorItem]
    let unit: TemperatureUnit
    let waiting: Bool
    let favorites: Bool
    @Environment(\.colorScheme) private var colorScheme

    var body: some View {
        VStack(alignment: .leading, spacing: DesignTokens.Spacing.x3) {
            if items.isEmpty {
                Text(waiting ? String(localized: "正在读取传感器…") : String(localized: "没有可用的温度传感器"))
                    .font(DesignTokens.TypeSize.bodyFont)
                    .foregroundStyle(DesignTokens.Colors.textSecondary)
            } else {
                SummaryReadings(readings: items.map(reading))
                Text(favorites ? String(localized: "收藏的传感器") : String(localized: "各组最热的传感器"))
                    .font(DesignTokens.TypeSize.metadataFont)
                    .foregroundStyle(DesignTokens.Colors.textTertiary)
            }
        }
    }

    private func reading(_ item: KeySensorItem) -> SummaryReading {
        let celsius = item.sensor.flatMap { $0.celsius.isFinite ? $0.celsius : nil }
        let value = DisplayFormat.temperature(celsius, unit: unit)
        return SummaryReading(
            id: item.id,
            label: favorites ? item.name : (item.sensor?.group.title ?? item.name),
            value: value,
            numericValue: celsius,
            color: celsius.flatMap { TemperatureRamp.color(at: $0, scheme: colorScheme) },
            help: item.detail,
            accessibilityLabel: "\(item.detail) \(value)")
    }
}
