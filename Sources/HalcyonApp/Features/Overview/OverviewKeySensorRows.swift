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
        VStack(alignment: .leading, spacing: 12) {
            if items.isEmpty {
                Text(waiting ? String(localized: "正在读取传感器…") : String(localized: "没有可用的温度传感器"))
                    .font(DesignTokens.TypeSize.bodyFont)
                    .foregroundStyle(DesignTokens.Colors.textSecondary)
            } else {
                ForEach(items) { item in
                    let celsius = item.sensor.flatMap { $0.celsius.isFinite ? $0.celsius : nil }
                    HStack(alignment: .firstTextBaseline, spacing: 12) {
                        Text(favorites ? item.name : (item.sensor?.group.title ?? item.name))
                            .foregroundStyle(DesignTokens.Colors.textSecondary)
                            .lineLimit(2)
                            .fixedSize(horizontal: false, vertical: true)
                            .help(item.detail)
                        Spacer(minLength: 0)
                        Text(DisplayFormat.temperature(celsius, unit: unit))
                            .monospacedDigit()
                            .foregroundStyle(
                                celsius.flatMap {
                                    TemperatureRamp.color(at: $0, scheme: colorScheme)
                                } ?? DesignTokens.Colors.textTertiary
                            )
                            .fixedSize()
                    }
                    .font(DesignTokens.TypeSize.bodyFont)
                    .accessibilityElement(children: .ignore)
                    .accessibilityLabel(
                        "\(item.detail) \(DisplayFormat.temperature(celsius, unit: unit))")
                }
                Text(favorites ? String(localized: "收藏的传感器") : String(localized: "各组最热的传感器"))
                    .font(DesignTokens.TypeSize.metadataFont)
                    .foregroundStyle(DesignTokens.Colors.textTertiary)
            }
        }
    }
}


