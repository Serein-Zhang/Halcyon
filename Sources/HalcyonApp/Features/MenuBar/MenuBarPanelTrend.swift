import HalcyonCore
import HalcyonPlatform
import HalcyonUI
import SwiftUI

struct PanelTemperatureTrend: View {
    @ObservedObject var historyUpdates: SampledValue<TelemetryHistory>
    let unit: TemperatureUnit
    let isPanelVisible: Bool
    let colorScheme: ColorScheme

    @Environment(\.displayScale) private var displayScale
    @State private var seriesCache = PanelTemperatureSeriesCache()

    var body: some View {
        let history = historyUpdates.value
        let latestDate = history.latest?.date
        let source = history.latest?.temperatureSource
        let sourceTitle = source?.title ?? DisplayFormat.unavailable
        let spokenSourceTitle = source?.title ?? String(localized: "暂无读数")
        let caption = visibleCaption(history: history, sourceTitle: sourceTitle)
        let accessibleCaption = accessibilityCaption(
            history: history, sourceTitle: spokenSourceTitle)
        GeometryReader { geometry in
            let maximumPointCount = max(
                2, Int((geometry.size.width * displayScale).rounded(.down)))
            Group {
                if isPanelVisible {
                    trend(
                        history: history,
                        source: source,
                        points: seriesCache.points,
                        caption: caption)
                } else {
                    Color.clear.frame(height: 63)
                }
            }
            .onAppear { refresh(maximumPointCount: maximumPointCount) }
            .onChange(of: latestDate) { _ in
                refresh(maximumPointCount: maximumPointCount)
            }
            .onChange(of: source) { _ in
                refresh(maximumPointCount: maximumPointCount)
            }
            .onChange(of: isPanelVisible) { visible in
                if visible { refresh(maximumPointCount: maximumPointCount) }
            }
            .onChange(of: maximumPointCount) { _ in
                refresh(maximumPointCount: maximumPointCount)
            }
            .onChange(of: unit.rawValue) { _ in
                refresh(maximumPointCount: maximumPointCount)
            }
        }
        .frame(height: 63)
        .help(String(localized: "曲线说明：\(accessibleCaption)，最多显示 30 分钟"))
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(String(localized: "主温度变化（\(spokenSourceTitle)）"))
        .accessibilityValue(accessibleCaption)
    }

    private func visibleCaption(history: TelemetryHistory, sourceTitle: String) -> String {
        guard isPanelVisible, seriesCache.pointCount > 0 else { return sourceTitle }
        let end = history.latest?.date ?? Date()
        let start = end.addingTimeInterval(-30 * 60)
        let span = end.timeIntervalSince(max(start, seriesCache.firstPointDate ?? end))
        let duration = MenuBarPanel.durationLabel(for: span)
        return "\(sourceTitle) · \(String(localized: "近 \(duration)"))"
    }

    private func accessibilityCaption(history: TelemetryHistory, sourceTitle: String) -> String {
        guard isPanelVisible, seriesCache.pointCount > 0 else {
            return String(localized: "主温度（\(sourceTitle)） · 暂无数据")
        }
        let end = history.latest?.date ?? Date()
        let start = end.addingTimeInterval(-30 * 60)
        let celsius = history.latest?.temperature.flatMap { $0.isFinite ? $0 : nil }
        let reading = celsius.map { DisplayFormat.temperature($0, unit: unit) }
            ?? String(localized: "暂无读数")
        let span = end.timeIntervalSince(max(start, seriesCache.firstPointDate ?? end))
        let duration = MenuBarPanel.durationLabel(for: span)
        return String(localized: "主温度（\(sourceTitle)） \(reading) · 近 \(duration)")
    }

    private func trend(
        history: TelemetryHistory, source: PrimaryTemperatureSource?, points: [SeriesPoint],
        caption: String
    ) -> some View {
        let end = history.latest?.date ?? Date()
        let start = end.addingTimeInterval(-30 * 60)
        let celsius = history.latest?.temperature.flatMap { $0.isFinite ? $0 : nil }
        return VStack(spacing: DesignTokens.Spacing.x1) {
            ZStack {
                if points.isEmpty {
                    Rectangle()
                        .fill(DesignTokens.Colors.hairline)
                        .frame(height: 1)
                    Text("暂无数据")
                        .font(DesignTokens.TypeSize.metadataFont)
                        .foregroundStyle(DesignTokens.Colors.textSecondary)
                        .padding(.horizontal, 6)
                        .background(DesignTokens.Colors.floatingSurface)
                        .accessibilityHidden(true)
                } else {
                    Sparkline(
                        points: points, domain: start...end,
                        tint: celsius.flatMap { TemperatureRamp.color(at: $0, scheme: colorScheme) }
                            ?? DesignTokens.Colors.textTertiary,
                        minimumSpan: unit == .celsius ? 3 : 5.4, lineWidth: 1.75, fitsDataSpan: true,
                        coloring: .temperature(threshold: unit.value(
                            fromCelsius: TemperatureChartThreshold.celsius))
                    )
                    .id(source)
                    .frame(height: 48)
                    .environment(\.surfaceIsActive, isPanelVisible)
                }
            }
            .frame(height: 48)
            HStack {
                Text(verbatim: caption)
                    .lineLimit(1)
                    .truncationMode(.middle)
                    .layoutPriority(-1)
                Spacer(minLength: DesignTokens.Spacing.x2)
                Text("现在").fixedSize()
            }
            .font(DesignTokens.TypeSize.metadataFont)
            .foregroundStyle(DesignTokens.Colors.textTertiary)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
    }

    private func refresh(maximumPointCount: Int) {
        guard isPanelVisible else { return }
        seriesCache.update(
            history: historyUpdates.value, unit: unit, maximumPointCount: maximumPointCount)
    }
}
