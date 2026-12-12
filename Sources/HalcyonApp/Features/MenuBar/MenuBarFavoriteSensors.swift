import HalcyonCore
import HalcyonPlatform
import HalcyonUI
import SwiftUI

struct PanelFavoriteSensors: View {
    @ObservedObject var snapshotUpdates: SampledValue<HardwareSnapshot?>
    @ObservedObject var historyUpdates: SampledValue<TelemetryHistory>
    let favoriteIDs: [String]
    let unit: TemperatureUnit
    let colorScheme: ColorScheme

    var body: some View {
        let items = KeySensorSelection.items(
            sensors: snapshotUpdates.value?.sensors ?? [], favoriteIDs: favoriteIDs,
            catalog: historyUpdates.value.sensorCatalog
        ).map { item in
            let celsius = item.sensor.flatMap { $0.celsius.isFinite ? $0.celsius : nil }
            return PanelFavoriteReading(
                id: item.id,
                name: item.name,
                temperature: DisplayFormat.temperature(celsius, unit: unit),
                colorTemperature: displayedCelsius(celsius))
        }
        return PanelFavoriteSensorRows(items: items, colorScheme: colorScheme).equatable()
    }

    private func displayedCelsius(_ celsius: Double?) -> Double? {
        guard let celsius, celsius.isFinite else { return nil }
        let displayedValue = unit.value(fromCelsius: celsius)
        guard displayedValue.isFinite else { return nil }
        return unit.celsius(fromValue: (displayedValue * 10).rounded() / 10)
    }
}

struct PanelFavoriteReading: Equatable, Identifiable {
    let id: String
    let name: String
    let temperature: String
    let colorTemperature: Double?
}

struct PanelFavoriteSensorRows: View, @preconcurrency Equatable {
    let items: [PanelFavoriteReading]
    let colorScheme: ColorScheme

    static func == (lhs: Self, rhs: Self) -> Bool {
        lhs.items == rhs.items && lhs.colorScheme == rhs.colorScheme
    }

    var body: some View {
        PanelScrollingList(rowCount: items.count) {
            VStack(spacing: 0) {
                ForEach(items) { item in
                    PanelFavoriteSensorRow(
                        item: item, colorScheme: colorScheme,
                        showsDivider: item.id != items.first?.id)
                        .equatable()
                }
            }
        }
    }
}

enum PanelListLayout {
    static let rowHeight: CGFloat = 26
    static let maximumVisibleRows = 5

    /// `dividerThickness` is the hairline between rows: one physical pixel on screen.
    static func height(forRowCount count: Int, dividerThickness: CGFloat = 1) -> CGFloat {
        let rows = CGFloat(min(max(count, 0), maximumVisibleRows))
        return rows * rowHeight + max(0, rows - 1) * dividerThickness
    }

    static func scrolls(rowCount: Int) -> Bool {
        rowCount > maximumVisibleRows
    }
}

struct PanelScrollingList<Content: View>: View {
    let rowCount: Int
    let content: Content
    @Environment(\.displayScale) private var displayScale

    init(rowCount: Int, @ViewBuilder content: () -> Content) {
        self.rowCount = rowCount
        self.content = content()
    }

    @ViewBuilder
    var body: some View {
        if PanelListLayout.scrolls(rowCount: rowCount) {
            // Rows draw their hover fill 6 pt past the text; keep that inside the clip.
            ScrollView(.vertical) {
                content.padding(.horizontal, 6)
            }
            .frame(
                height: PanelListLayout.height(
                    forRowCount: rowCount, dividerThickness: 1 / max(displayScale, 1)))
            .padding(.horizontal, -6)
        } else {
            content
        }
    }
}

struct PanelFavoriteSensorRow: View, @preconcurrency Equatable {
    let item: PanelFavoriteReading
    let colorScheme: ColorScheme
    let showsDivider: Bool

    @Environment(\.appActions) private var actions

    static func == (lhs: Self, rhs: Self) -> Bool {
        lhs.item == rhs.item
            && lhs.colorScheme == rhs.colorScheme
            && lhs.showsDivider == rhs.showsDivider
    }

    var body: some View {
        VStack(spacing: 0) {
            if showsDivider { HairlineDivider() }
            Button {
                actions.showMainWindow(.sensors)
            } label: {
                HStack(alignment: .center, spacing: 8) {
                    Image(systemName: "thermometer.medium")
                        .font(.system(size: 11, weight: .medium))
                        .foregroundStyle(DesignTokens.Colors.textTertiary)
                        .frame(width: 14)
                        .accessibilityHidden(true)
                    Text(verbatim: item.name)
                        .lineLimit(1)
                        .truncationMode(.middle)
                        .help(Text(verbatim: item.name))
                    Spacer(minLength: 0)
                    Text(verbatim: item.temperature)
                        .foregroundStyle(
                            item.colorTemperature.flatMap {
                                TemperatureRamp.color(at: $0, scheme: colorScheme)
                            } ?? DesignTokens.Colors.textTertiary)
                        .monospacedDigit()
                        .fixedSize()
                }
                .font(.system(size: 11, weight: .medium))
                .frame(maxWidth: .infinity)
                .frame(height: PanelListLayout.rowHeight)
                .contentShape(Rectangle())
            }
            .buttonStyle(PanelRowButtonStyle())
            .accessibilityLabel("传感器 \(item.name)")
            .accessibilityValue(
                item.temperature == DisplayFormat.unavailable
                    ? String(localized: "暂无读数") : item.temperature)
            .accessibilityHint("打开散热页面")
        }
    }
}
