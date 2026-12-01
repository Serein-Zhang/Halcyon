import HalcyonCore
import HalcyonPlatform
import HalcyonUI
import SwiftUI

// MARK: - Sensor lists

/// What every sensor row needs to draw its sparkline and extremes, and how much room it has.
struct SensorWindow {
    let history: TelemetryHistory
    let domain: ClosedRange<Date>
    let unit: TemperatureUnit
    /// Narrow rows retain a smaller sparkline and put extremes below the sensor name.
    let compact: Bool

    func points(_ sensor: TemperatureSensor) -> [SeriesPoint] {
        let series = history.sensorSeries(for: sensor.id, minutes: 5)
        return TelemetryHistory.series(
            series, since: domain.lowerBound, maximumGap: max(history.intervalSeconds * 2, 1))
    }
}

/// A favorite whose sensor is missing from the current sample.
struct MissingFavorite: Identifiable {
    let id: String
    let name: String
}

/// A raised card: a header over sensor rows parted by inset hairlines.
private struct SensorCard<Header: View, Rows: View>: View {
    @ViewBuilder let header: Header
    @ViewBuilder let rows: Rows

    var body: some View {
        DesignCard(hoverable: false) {
            header
        } content: {
            LazyVStack(alignment: .leading, spacing: 0) { rows }
        }
    }
}

struct FavoritesCard: View {
    let favorites: [TemperatureSensor]
    let missing: [MissingFavorite]
    let window: SensorWindow
    let open: (TemperatureSensor) -> Void

    var body: some View {
        SensorCard {
            CardHeaderRow(String(localized: "收藏"), symbol: "star.fill") {
                Text("\(favorites.count + missing.count) 个")
                    .monospacedDigit()
            }
        } rows: {
            SensorRows(sensors: favorites, window: window, open: open)
            ForEach(Array(missing.enumerated()), id: \.element.id) { index, item in
                if index > 0 || !favorites.isEmpty { RowSeparator() }
                MissingFavoriteRow(item: item, window: window)
            }
        }
    }
}

/// A labeled group. Unfolded it lists every sensor; folded it keeps the same card and header
/// and shows every reading as a compact cell, so folding never hides which sensor is hot.
struct SensorGroup: View {
    let group: TemperatureSensorGroup
    let sensors: [TemperatureSensor]
    let window: SensorWindow
    let expanded: Bool
    /// Nil while a search holds the group open.
    let toggle: (() -> Void)?
    let open: (TemperatureSensor) -> Void

    var body: some View {
        SensorCard {
            GroupHeader(
                group: group, sensors: sensors, unit: window.unit, expanded: expanded,
                toggle: toggle)
        } rows: {
            if expanded {
                SensorRows(sensors: sensors, window: window, open: open)
            } else {
                SensorHeatGrid(sensors: sensors, window: window, open: open)
                    .transition(.opacity)
            }
        }
    }
}

/// The card header, which folds and unfolds the group when it may.
private struct GroupHeader: View {
    let group: TemperatureSensorGroup
    let sensors: [TemperatureSensor]
    let unit: TemperatureUnit
    let expanded: Bool
    let toggle: (() -> Void)?

    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        let header = CardHeaderRow(group.title, symbol: group.iconSymbol) {
            HStack(spacing: 10) {
                GroupSummary(sensors: sensors, unit: unit)
                if toggle != nil {
                    DisclosureChevron(expanded: expanded)
                }
            }
        }
        if let toggle {
            Button {
                withAnimation(DesignTokens.Motion.animation(for: .standard, reduceMotion: reduceMotion)) {
                    toggle()
                }
            } label: {
                header.contentShape(Rectangle())
            }
            .buttonStyle(
                RowButtonStyle(
                    highlightInsets: EdgeInsets(top: -6, leading: -8, bottom: -6, trailing: -8)))
            .help(expanded ? String(localized: "收起为概览") : String(localized: "展开全部传感器"))
            .accessibilityLabel(group.title)
            .accessibilityValue(expanded ? String(localized: "已展开") : String(localized: "已收起"))
            .accessibilityHint("展开或收起这一组传感器")
        } else {
            header
        }
    }
}

/// Points right while folded and down while unfolded.
private struct DisclosureChevron: View {
    let expanded: Bool

    var body: some View {
        Image(systemName: "chevron.right")
            .font(.system(size: 11, weight: .semibold))
            .foregroundStyle(DesignTokens.Colors.textTertiary)
            .rotationEffect(.degrees(expanded ? 90 : 0))
            .frame(width: 14)
            .accessibilityHidden(true)
    }
}

struct SensorRows: View {
    let sensors: [TemperatureSensor]
    let window: SensorWindow
    let open: (TemperatureSensor) -> Void

    var body: some View {
        ForEach(Array(sensors.enumerated()), id: \.element.id) { index, sensor in
            if index > 0 { RowSeparator() }
            SensorRow(sensor: sensor, window: window) { open(sensor) }
        }
    }
}

/// A hairline that starts where the sensor names start, clear of the favorite column.
/// `Divider` keeps it on whole pixels, so every separator draws at the same weight.
private struct RowSeparator: View {
    var body: some View {
        HairlineDivider()
            .padding(.leading, SensorRow.textInset)
            .accessibilityHidden(true)
    }
}

/// Count, hottest and mean of the readable sensors. Unreadable readings take no part, and
/// unavailable summaries use a dash rather than a zero.
private struct GroupSummary: View {
    let sensors: [TemperatureSensor]
    let unit: TemperatureUnit

    @Environment(\.colorScheme) private var colorScheme
    var body: some View {
        let readable = sensors.lazy.map(\.celsius).filter(\.isFinite)
        let hottest = readable.max()
        let count = readable.reduce(0) { total, _ in total + 1 }
        let mean = count > 0 ? readable.reduce(0, +) / Double(count) : nil
        HStack(spacing: 6) {
            Text("\(sensors.count) 个")
            SummaryDot()
            Text("最高 \(DisplayFormat.temperature(hottest, unit: unit))")
                .fontWeight(.medium)
                .foregroundStyle(
                    hottest.flatMap { TemperatureRamp.color(at: $0, scheme: colorScheme) }
                        ?? DesignTokens.Colors.textTertiary)
            if sensors.count > 1 {
                SummaryDot()
                Text("平均 \(DisplayFormat.temperature(mean, unit: unit))")
                    .foregroundStyle(
                        mean == nil ? DesignTokens.Colors.textTertiary : DesignTokens.Colors.textSecondary)
            }
        }
        .font(DesignTokens.TypeSize.metadataFont)
        .foregroundStyle(DesignTokens.Colors.textSecondary)
        .monospacedDigit()
        .lineLimit(1)
        .fixedSize()
    }
}

private struct SummaryDot: View {
    var body: some View {
        Circle()
            .fill(DesignTokens.Colors.textTertiary)
            .frame(width: 3, height: 3)
            .accessibilityHidden(true)
    }
}

/// The unlabeled SMC keys: a recessed panel rather than a raised card, collapsed until asked
/// for, so the labeled sensors stay the page's subject.
struct RawSensorsGroup: View {
    let sensors: [TemperatureSensor]
    let loaded: Bool
    let isSearching: Bool
    @Binding var expanded: Bool
    let window: SensorWindow
    let open: (TemperatureSensor) -> Void

    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        let showsRows = expanded || (isSearching && !sensors.isEmpty)
        let shape = RoundedRectangle(cornerRadius: DesignTokens.Corner.card, style: .continuous)
        VStack(alignment: .leading, spacing: 0) {
            Button {
                withAnimation(DesignTokens.Motion.animation(for: .standard, reduceMotion: reduceMotion)) {
                    expanded.toggle()
                }
            } label: {
                HStack(spacing: 10) {
                    Image(systemName: TemperatureSensorGroup.smcRaw.iconSymbol)
                        .foregroundStyle(DesignTokens.Colors.textSecondary)
                    VStack(alignment: .leading, spacing: 2) {
                        Text(TemperatureSensorGroup.smcRaw.title)
                            .font(DesignTokens.TypeSize.cardTitleFont)
                        Text("按原始键名显示，不推断含义；收藏或用于菜单栏、提醒时会持续读取。")
                            .font(DesignTokens.TypeSize.metadataFont)
                            .foregroundStyle(DesignTokens.Colors.textSecondary)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                    Spacer(minLength: 8)
                    if loaded {
                        GroupSummary(sensors: sensors, unit: window.unit)
                    } else {
                        Text(verbatim: DisplayFormat.unavailable)
                            .font(DesignTokens.TypeSize.metadataFont)
                            .foregroundStyle(DesignTokens.Colors.textTertiary)
                            .accessibilityHidden(true)
                    }
                    DisclosureChevron(expanded: showsRows)
                }
                .contentShape(Rectangle())
            }
            .buttonStyle(PressScaleButtonStyle())
            .accessibilityLabel(TemperatureSensorGroup.smcRaw.title)
            .accessibilityValue(showsRows ? String(localized: "已展开") : String(localized: "已收起"))
            .accessibilityHint("展开或收起原始 SMC 温度键")

            if showsRows {
                Group {
                    if !loaded {
                        Text("尚未读到通过校验的 SMC 原始温度键。")
                            .font(DesignTokens.TypeSize.bodyFont)
                            .foregroundStyle(DesignTokens.Colors.textTertiary)
                            .padding(.vertical, 8)
                    } else if sensors.isEmpty {
                        Text(
                            isSearching
                                ? String(localized: "没有匹配的原始键。")
                                : String(localized: "未读到通过校验的 SMC 原始温度键。")
                        )
                        .font(DesignTokens.TypeSize.bodyFont)
                        .foregroundStyle(DesignTokens.Colors.textSecondary)
                        .padding(.vertical, 8)
                    } else {
                        LazyVStack(alignment: .leading, spacing: 0) {
                            SensorRows(sensors: sensors, window: window, open: open)
                        }
                    }
                }
                .padding(.top, 12)
                .transition(.opacity)
            }
        }
        .padding(DesignTokens.Spacing.cardPadding)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(shape.fill(DesignTokens.Colors.surface))
    }
}
