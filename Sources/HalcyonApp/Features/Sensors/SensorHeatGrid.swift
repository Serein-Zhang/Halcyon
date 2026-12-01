import HalcyonCore
import HalcyonPlatform
import HalcyonUI
import SwiftUI

// MARK: - Folded groups

/// A folded group: every sensor as a compact cell with its name, reading and a bar filled to the
/// reading, so a long group reads at a glance and the hot sensor still stands out by color and
/// length. Cells sit on the card with whitespace between them, not in boxes of their own.
struct SensorHeatGrid: View {
    let sensors: [TemperatureSensor]
    let window: SensorWindow
    let open: (TemperatureSensor) -> Void

    var body: some View {
        LazyVGrid(
            columns: [
                GridItem(
                    .adaptive(minimum: window.compact ? 108 : 128), spacing: 24, alignment: .leading)
            ],
            alignment: .leading, spacing: 16
        ) {
            ForEach(sensors) { sensor in
                SensorHeatCell(sensor: sensor, unit: window.unit) { open(sensor) }
            }
        }
        .padding(.top, 4)
    }
}

struct SensorHeatCell: View {
    let sensor: TemperatureSensor
    let unit: TemperatureUnit
    let open: () -> Void

    @EnvironmentObject private var sensorPreferences: SensorPreferences
    @Environment(\.colorScheme) private var colorScheme

    var body: some View {
        let value = sensor.celsius.isFinite ? sensor.celsius : nil
        let favorite = sensorPreferences.isFavorite(sensor.id)
        let spokenValue = value.map { DisplayFormat.temperature($0, unit: unit) }
            ?? String(localized: "不可用")
        Button(action: open) {
            VStack(alignment: .leading, spacing: 5) {
                HStack(alignment: .top, spacing: 4) {
                    if favorite {
                        Image(systemName: "star.fill")
                            .font(.system(size: 9, weight: .semibold))
                            .foregroundStyle(DesignTokens.Colors.accentText)
                            .accessibilityHidden(true)
                    }
                    Text(verbatim: sensor.name)
                        .font(
                            sensor.group == .smcRaw
                                ? DesignTokens.TypeSize.metadataFont.monospaced()
                                : DesignTokens.TypeSize.metadataFont
                        )
                        .foregroundStyle(DesignTokens.Colors.textSecondary)
                        .lineLimit(2)
                        .fixedSize(horizontal: false, vertical: true)
                        .truncationMode(.middle)
                }
                SensorTemperatureReadout(celsius: value, unit: unit, size: 17)
                    .fixedSize()
                HeatBar(
                    fraction: value.flatMap { TemperatureRamp.fraction($0) },
                    color: value.flatMap { TemperatureRamp.color(at: $0, scheme: colorScheme) })
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .contentShape(Rectangle())
        }
        .buttonStyle(
            RowButtonStyle(highlightInsets: EdgeInsets(top: -6, leading: -8, bottom: -6, trailing: -8))
        )
        .help(Text(verbatim: sensor.source.isEmpty ? sensor.name : "\(sensor.name) · \(sensor.source)"))
        .accessibilityLabel(Text(verbatim: sensor.name))
        .accessibilityValue(
            favorite
                ? String(localized: "\(spokenValue)，已收藏")
                : spokenValue
        )
        .accessibilityHint("打开传感器详情")
    }
}

/// A thin track filled to the reading in the reading's own temperature color. An unreadable
/// sensor keeps the bare track: no fill, never a zero-length bar dressed as a value.
private struct HeatBar: View {
    let fraction: Double?
    let color: Color?

    var body: some View {
        GeometryReader { proxy in
            ZStack(alignment: .leading) {
                Capsule().fill(DesignTokens.Colors.hairline)
                if let fraction, let color {
                    Capsule()
                        .fill(color)
                        .frame(width: max(proxy.size.width * fraction, 3))
                }
            }
        }
        .frame(height: 3)
        .accessibilityHidden(true)
    }
}
