import HalcyonCore
import HalcyonPlatform
import HalcyonUI
import SwiftUI

// MARK: - Rows

/// Reports the press of a row's main button, so the whole row (favorite star included) can
/// darken and settle together.
private struct PressReportingButtonStyle: ButtonStyle {
    @Binding var isPressed: Bool

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .onChange(of: configuration.isPressed) { isPressed = $0 }
    }
}

/// The row's highlight: a soft fill under the pointer, a deeper one while pressed. It reaches
/// past the row's content into the card's padding, like a list selection.
private struct RowHighlight: View {
    let hovered: Bool
    let pressed: Bool

    var body: some View {
        ZStack {
            RoundedRectangle(cornerRadius: DesignTokens.Corner.control, style: .continuous)
                .fill(DesignTokens.Colors.hoverFill)
                .opacity(hovered && !pressed ? 1 : 0)
            RoundedRectangle(cornerRadius: DesignTokens.Corner.control, style: .continuous)
                .fill(DesignTokens.Colors.pressFill)
                .opacity(pressed ? 1 : 0)
        }
        .padding(.horizontal, -8)
    }
}

/// A sensor's favorite star. At rest a faint outline, clearer while the row is under the
/// pointer and in the module color under the pointer itself; a favorite is filled.
private struct FavoriteButton: View {
    let isFavorite: Bool
    let rowHovered: Bool
    let sensorName: String
    let toggle: () -> Void

    @State private var isHovered = false
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        Button(action: toggle) {
            Image(systemName: isFavorite ? "star.fill" : "star")
                .font(.system(size: 13, weight: .semibold))
                .foregroundStyle(color)
                .modifier(SymbolSwap())
                .frame(width: SensorRow.starWidth, height: SensorRow.starWidth)
                .contentShape(Rectangle())
        }
        .buttonStyle(PressScaleButtonStyle())
        .onHover { inside in
            withAnimation(DesignTokens.Motion.animation(
                for: inside ? .hoverIn : .hoverOut, reduceMotion: reduceMotion)) {
                isHovered = inside
            }
        }
        .help(isFavorite ? String(localized: "取消收藏") : String(localized: "收藏"))
        .accessibilityLabel(
            isFavorite
                ? String(localized: "取消收藏 \(sensorName)") : String(localized: "收藏 \(sensorName)"))
    }

    private var color: Color {
        if isFavorite || isHovered { return DesignTokens.Colors.accentText }
        return rowHovered ? DesignTokens.Colors.textSecondary : DesignTokens.Colors.textTertiary
    }
}

/// macOS 14 and later swap the outline and filled star as one symbol.
private struct SymbolSwap: ViewModifier {
    func body(content: Content) -> some View {
        if #available(macOS 14.0, *) {
            content.contentTransition(.symbolEffect(.replace))
        } else {
            content
        }
    }
}

struct SensorRow: View {
    static let starWidth: CGFloat = 22
    static let spacing: CGFloat = 10
    /// Where the name column starts, for separators.
    static var textInset: CGFloat { starWidth + spacing }

    let sensor: TemperatureSensor
    let window: SensorWindow
    let historyUpdates: SampledValue<TelemetryHistory>
    let open: () -> Void
    @EnvironmentObject private var sensorPreferences: SensorPreferences
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.colorScheme) private var colorScheme
    @State private var isHovered = false
    @State private var isPressed = false

    var body: some View {
        let history = historyUpdates.value
        let statistics = history.sensorStatistics[sensor.id]
        let end = history.latest?.date ?? Date()
        let domain = end.addingTimeInterval(-TelemetryHistory.sparklineDuration)...end
        let points = TelemetryHistory.series(
            history.sensorSeries(for: sensor.id, minutes: 5), since: domain.lowerBound,
            maximumGap: max(history.intervalSeconds * 2, 1))
        let reading = DisplayFormat.temperature(sensor.celsius, unit: window.unit)
        let unit = window.unit
        let raw = sensor.group == .smcRaw
        let color = SensorsPalette.color(at: sensor.celsius, scheme: colorScheme)
            ?? DesignTokens.Colors.textTertiary
        let low = DisplayFormat.temperatureValue(statistics?.minimum, unit: unit)
        let high = DisplayFormat.temperatureValue(statistics?.maximum, unit: unit)
        let spokenReading = sensor.celsius.isFinite ? reading : String(localized: "不可用")
        let spokenLow = statistics.map { DisplayFormat.temperature($0.minimum, unit: unit) }
            ?? String(localized: "不可用")
        let spokenHigh = statistics.map { DisplayFormat.temperature($0.maximum, unit: unit) }
            ?? String(localized: "不可用")
        HStack(spacing: Self.spacing) {
            FavoriteButton(
                isFavorite: sensorPreferences.isFavorite(sensor.id), rowHovered: isHovered,
                sensorName: sensor.name
            ) {
                withAnimation(DesignTokens.Motion.animation(for: .standard, reduceMotion: reduceMotion)) {
                    sensorPreferences.toggleFavorite(sensor.id)
                }
            }

            Button(action: open) {
                HStack(spacing: window.compact ? 12 : 20) {
                    VStack(alignment: .leading, spacing: 4) {
                        Text(verbatim: sensor.name)
                            .font(raw ? DesignTokens.TypeSize.bodyFont.monospaced() : DesignTokens.TypeSize.bodyFont)
                            .foregroundStyle(DesignTokens.Colors.textPrimary)
                            .fixedSize(horizontal: false, vertical: true)
                        if !sensor.source.isEmpty, raw || sensor.source != sensor.name {
                            Text(verbatim: raw ? "SMC · \(sensor.source)" : sensor.source)
                                .font(DesignTokens.TypeSize.metadataFont.monospaced())
                                .foregroundStyle(DesignTokens.Colors.textTertiary)
                                .fixedSize(horizontal: false, vertical: true)
                        }
                        HStack(spacing: 12) {
                            Text("最低 \(low)")
                            Text("最高 \(high)")
                        }
                        .font(DesignTokens.TypeSize.metadataFont)
                        .foregroundStyle(DesignTokens.Colors.textTertiary)
                        .monospacedDigit()
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .layoutPriority(1)
                    Sparkline(
                        points: points, domain: domain, tint: color,
                        minimumSpan: 3, lineWidth: 1.75,
                        coloring: SensorsPalette.chartColoring(
                            threshold: sensorPreferences.sensorThresholds[sensor.id]
                                ?? TemperatureChartThreshold.celsius,
                            unit: .celsius
                        ))
                        .frame(width: window.compact ? 56 : 100, height: 32)
                        .accessibilityHidden(true)
                    SensorTemperatureReadout(celsius: sensor.celsius, unit: unit, size: 24)
                        .fixedSize()
                        .frame(width: unit == .fahrenheit ? 112 : 96, alignment: .trailing)
                    Image(systemName: "chevron.right")
                        .font(.system(size: 11, weight: .semibold))
                        .foregroundStyle(
                            isHovered ? DesignTokens.Colors.textSecondary : DesignTokens.Colors.textTertiary)
                        .accessibilityHidden(true)
                }
                .contentShape(Rectangle())
            }
            .buttonStyle(PressReportingButtonStyle(isPressed: $isPressed))
            .accessibilityLabel(sensor.name)
            .accessibilityValue(
                "\(spokenReading)，最低 \(spokenLow)，最高 \(spokenHigh)，来源 \(sensor.source)"
            )
            .accessibilityHint("打开传感器详情")
        }
        .padding(.vertical, 12)
        .background(RowHighlight(hovered: isHovered, pressed: isPressed))
        .scaleEffect(isPressed && !reduceMotion ? 0.985 : 1)
        .animation(DesignTokens.Motion.animation(for: .standard, reduceMotion: reduceMotion), value: isPressed)
        .onHover { inside in
            withAnimation(DesignTokens.Motion.animation(
                for: inside ? .hoverIn : .hoverOut, reduceMotion: reduceMotion)) {
                isHovered = inside
            }
        }
    }
}

/// A favorite that the current sample does not contain: kept in place, unreadable, never zero.
struct MissingFavoriteRow: View {
    let item: MissingFavorite
    let window: SensorWindow
    @EnvironmentObject private var sensorPreferences: SensorPreferences
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var isHovered = false

    var body: some View {
        HStack(spacing: SensorRow.spacing) {
            FavoriteButton(isFavorite: true, rowHovered: isHovered, sensorName: item.name) {
                withAnimation(DesignTokens.Motion.animation(for: .standard, reduceMotion: reduceMotion)) {
                    sensorPreferences.toggleFavorite(item.id)
                }
            }
            HStack(spacing: window.compact ? 12 : 20) {
                VStack(alignment: .leading, spacing: 2) {
                    Text(verbatim: item.name)
                        .font(DesignTokens.TypeSize.bodyFont)
                        .foregroundStyle(DesignTokens.Colors.textSecondary)
                    Group {
                        if item.name == item.id {
                            Text("不可用")
                        } else {
                            Text(verbatim: "\(item.id) · ") + Text("不可用")
                        }
                    }
                    .font(DesignTokens.TypeSize.metadataFont.monospaced())
                    .foregroundStyle(DesignTokens.Colors.textTertiary)
                }
                .fixedSize(horizontal: false, vertical: true)
                .frame(maxWidth: .infinity, alignment: .leading)
                Text(verbatim: DisplayFormat.unavailable)
                    .font(DesignTokens.TypeSize.cardReadoutFont)
                    .foregroundStyle(DesignTokens.Colors.textTertiary)
                    .frame(width: window.unit == .fahrenheit ? 112 : 96, alignment: .trailing)
                // Matches the spacing and trailing chevron of a readable sensor row.
                Image(systemName: "chevron.right")
                    .font(.system(size: 11, weight: .semibold))
                    .hidden()
                    .accessibilityHidden(true)
            }
            .accessibilityElement(children: .ignore)
            .accessibilityLabel(Text(verbatim: item.name))
            .accessibilityValue(Text("不可用"))
        }
        .padding(.vertical, 12)
        .background(RowHighlight(hovered: isHovered, pressed: false))
        .onHover { inside in
            withAnimation(DesignTokens.Motion.animation(
                for: inside ? .hoverIn : .hoverOut, reduceMotion: reduceMotion)) {
                isHovered = inside
            }
        }
        .accessibilityElement(children: .contain)
    }
}

struct NoMatches: View {
    let query: String

    var body: some View {
        VStack(spacing: 10) {
            Image(systemName: "magnifyingglass")
                .font(.system(size: 22, weight: .light))
                .foregroundStyle(DesignTokens.Colors.textTertiary)
                .accessibilityHidden(true)
            Text("没有名称或原始键包含「\(query)」的传感器。")
                .font(DesignTokens.TypeSize.bodyFont)
                .foregroundStyle(DesignTokens.Colors.textSecondary)
                .multilineTextAlignment(.center)
        }
        .frame(maxWidth: .infinity)
        .padding(.vertical, 20)
    }
}
