import SwiftUI
import Testing

@testable import HalcyonCore
@testable import HalcyonUI

@Suite struct LiveChartLegendTests {
    @Test func invalidLatestPointShowsUnavailableInsteadOfPreviousValue() {
        let start = Date(timeIntervalSince1970: 1_000)
        let points = TelemetryHistory.downsample(
            TelemetryHistory.series([
                TelemetrySample(
                    date: start, temperature: 42, fanRPM: [:], systemWatts: nil,
                    adapterWatts: nil, cpuUsage: nil),
                TelemetrySample(
                    date: start.addingTimeInterval(1), temperature: 43, fanRPM: [:],
                    systemWatts: nil, adapterWatts: nil, cpuUsage: nil),
                TelemetrySample(
                    date: start.addingTimeInterval(2), temperature: nil, fanRPM: [:],
                    systemWatts: nil, adapterWatts: nil, cpuUsage: nil),
            ], maximumGap: 2) { $0.temperature },
            maximumCount: 1)
        let line = render(points, start: start, end: start.addingTimeInterval(2))
        #expect(line.points.map(\.value) == [42.5])

        #expect(line.legendValueText(format: { String($0) }) == "—")
    }

    @Test func explicitInvalidLatestSampleOverridesPreviousPlotPoint() {
        let start = Date(timeIntervalSince1970: 1_000)
        let series = LiveChartSeries(
            id: "cpu", name: "CPU", color: .blue,
            points: [SeriesPoint(date: start, value: 42, segment: 0)],
            latestSample: SeriesLatestSample(date: start.addingTimeInterval(1), value: nil))
        let line = RenderedChartSeries.prepare(
            [series], domain: start...start.addingTimeInterval(1))[0]

        #expect(line.legendValueText(format: { String($0) }) == "—")
    }

    @Test func middleMissingSampleDoesNotHideTheLatestValidValue() {
        let start = Date(timeIntervalSince1970: 1_000)
        let points = TelemetryHistory.series([
            TelemetrySample(
                date: start, temperature: 42, fanRPM: [:], systemWatts: nil,
                adapterWatts: nil, cpuUsage: nil),
            TelemetrySample(
                date: start.addingTimeInterval(1), temperature: nil, fanRPM: [:],
                systemWatts: nil, adapterWatts: nil, cpuUsage: nil),
            TelemetrySample(
                date: start.addingTimeInterval(2), temperature: 43, fanRPM: [:],
                systemWatts: nil, adapterWatts: nil, cpuUsage: nil),
        ], maximumGap: 2) { $0.temperature }
        let line = render(points, start: start, end: start.addingTimeInterval(2))

        #expect(line.legendValueText(format: { String($0) }) == "43.0")
    }

    @Test func validLatestPointIsFormattedInLegend() {
        let start = Date(timeIntervalSince1970: 1_000)
        let line = render([
            SeriesPoint(date: start, value: 42, segment: 0),
            SeriesPoint(date: start.addingTimeInterval(1), value: 43, segment: 0),
        ], start: start, end: start.addingTimeInterval(1))

        #expect(line.legendValueText(format: { String($0) }) == "43.0")
    }

    @Test func missingLatestPointShowsUnavailable() {
        let start = Date(timeIntervalSince1970: 1_000)
        let line = render([], start: start, end: start.addingTimeInterval(1))

        #expect(line.legendValueText(format: { String($0) }) == "—")
    }

    @Test func hoverStillUsesTheSampleAtTheCursorWhenLatestPointIsInvalid() {
        let start = Date(timeIntervalSince1970: 1_000)
        let line = render([
            SeriesPoint(date: start, value: 42, segment: 0),
            SeriesPoint(date: start.addingTimeInterval(1), value: .nan, segment: 0),
        ], start: start, end: start.addingTimeInterval(1))

        let hovered = ChartHoverSample.nearest(in: line.points, to: start, interval: 1)
        #expect(hovered?.value == 42)
    }

    private func render(
        _ points: [SeriesPoint], start: Date, end: Date
    ) -> RenderedChartSeries {
        RenderedChartSeries.prepare(
            [.init(id: "cpu", name: "CPU", color: .blue, points: points)],
            domain: start...end)[0]
    }
}
