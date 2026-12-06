import Foundation
import HalcyonPlatform
import Testing

@testable import HalcyonApp
@testable import HalcyonCore

@Suite @MainActor
struct MonitoringHistoryWindowCacheTests {
    @Test func incrementallyAppendedPointsMatchOneShotConversion() {
        let times: [TimeInterval] = [0, 80, 160, 240, 320, 400, 480, 600, 680]
        let temperatures: [Double?] = [10, 12, nil, 14, 10, 30, 9, 20, 15]
        let gap: TimeInterval = 100
        var history = TelemetryHistory(historyMinutes: 15, intervalSeconds: 80)
        let cache = MonitoringHistoryWindowCache()

        for (index, temperature) in temperatures.enumerated() {
            history.record(monitoringSnapshot(temperature, at: times[index]))
            let window = MonitoringChartWindow(
                history: history, minutes: 5, historyLength: .fifteenMinutes)
            let samples = cache.samples(in: history, for: window)
            let incremental = cache.seriesPoints(
                key: "temperature", samples: samples, window: window, gap: gap,
                maximumPixels: 2_000
            ) { $0.temperature }
            let oneShot = TelemetryHistory.series(samples, maximumGap: gap) { $0.temperature }
            #expect(incremental == oneShot)
        }
    }

    @Test func switchingWindowResetsToTheSelectedHistory() {
        let times: [TimeInterval] = [0, 100, 200, 300, 400, 800, 900, 1_000]
        var history = TelemetryHistory(historyMinutes: 60, intervalSeconds: 100)
        for (index, time) in times.enumerated() {
            history.record(monitoringSnapshot(Double(index + 20), at: time))
        }
        let cache = MonitoringHistoryWindowCache()
        let gap: TimeInterval = 150
        let longWindow = MonitoringChartWindow(
            history: history, minutes: 15, historyLength: .sixtyMinutes)
        let longSamples = cache.samples(in: history, for: longWindow)
        _ = cache.seriesPoints(
            key: "temperature", samples: longSamples, window: longWindow, gap: gap,
            maximumPixels: 2_000
        ) { $0.temperature }

        let shortWindow = MonitoringChartWindow(
            history: history, minutes: 5, historyLength: .sixtyMinutes)
        let shortSamples = cache.samples(in: history, for: shortWindow)
        let actual = cache.seriesPoints(
            key: "temperature", samples: shortSamples, window: shortWindow, gap: gap,
            maximumPixels: 2_000
        ) { $0.temperature }
        let expected = TelemetryHistory.series(shortSamples, maximumGap: gap) { $0.temperature }

        #expect(actual == expected)
        #expect(actual.first?.date == shortSamples.first?.date)
        #expect(actual.first?.segment == 0)
    }

    @Test func missingSamplesAndPausesStartNewSegments() {
        let times: [TimeInterval] = [0, 2, 4, 6, 8, 30, 32]
        let temperatures: [Double?] = [30, 32, nil, 34, 36, 38, 40]
        let gap: TimeInterval = 6
        var history = TelemetryHistory(historyMinutes: 15, intervalSeconds: 2)
        for (index, temperature) in temperatures.enumerated() {
            history.record(monitoringSnapshot(temperature, at: times[index]))
        }
        let window = MonitoringChartWindow(
            history: history, minutes: 5, historyLength: .fifteenMinutes)
        let cache = MonitoringHistoryWindowCache()
        let samples = cache.samples(in: history, for: window)
        let points = cache.seriesPoints(
            key: "temperature", samples: samples, window: window, gap: gap,
            maximumPixels: 2_000
        ) { $0.temperature }

        #expect(points == TelemetryHistory.series(samples, maximumGap: gap) { $0.temperature })
        #expect(points.map(\.segment) == [0, 0, 1, 1, 2, 2])
    }

    @Test func decimatorPreservesEachSegmentEndpointsAndExtrema() {
        let values: [Double] = [5, 4, 1, 6, 9, 7, 2, 3, 8, 6, 7, 6, 2, 4, 9, 8, 1, 3, 10, 5]
        let points = values.enumerated().map { index, value in
            SeriesPoint(
                date: Date(timeIntervalSinceReferenceDate: Double(index)), value: value,
                segment: index < 10 ? 0 : 1)
        }
        let result = MonitoringSeriesDecimator.points(
            points,
            domain: Date(timeIntervalSinceReferenceDate: 0)...Date(timeIntervalSinceReferenceDate: 19),
            maximumPixels: 2)

        for index in [0, 2, 4, 9, 10, 16, 18, 19] {
            #expect(result.contains(points[index]))
        }
        #expect(result.map(\.segment) == [0, 0, 0, 0, 1, 1, 1, 1])
    }
}

private func monitoringSnapshot(_ temperature: Double?, at seconds: TimeInterval) -> HardwareSnapshot {
    HardwareSnapshot(
        model: "Mac", pressure: .unknown,
        temperature: temperature.map { TemperatureReading(label: "Primary", celsius: $0) },
        fans: .fanless, sampledAt: Date(timeIntervalSinceReferenceDate: seconds))
}
@Suite @MainActor
struct MonitoringHistoryWindowCacheInvalidationTests {
    @Test func changedConfigurationRollbackAndClearDiscardOldSeries() {
        let cache = MonitoringHistoryWindowCache()
        var history = TelemetryHistory(historyMinutes: 30, intervalSeconds: 2)
        for (value, time) in [(20.0, 0.0), (21.0, 2.0), (22.0, 4.0)] {
            history.record(monitoringSnapshot(value, at: time))
        }
        let initialWindow = MonitoringChartWindow(
            history: history, minutes: 5, historyLength: .thirtyMinutes)
        let initialSamples = cache.samples(in: history, for: initialWindow)
        let initialPoints = cache.seriesPoints(
            key: "temperature", samples: initialSamples, window: initialWindow, gap: 6,
            maximumPixels: 2_000
        ) { $0.temperature }
        #expect(initialPoints.map(\.value) == [20, 21, 22])

        history = TelemetryHistory(historyMinutes: 60, intervalSeconds: 1)
        for (value, time) in [(50.0, 2.0), (60.0, 4.0)] {
            history.record(monitoringSnapshot(value, at: time))
        }
        let configuredWindow = MonitoringChartWindow(
            history: history, minutes: 5, historyLength: .sixtyMinutes)
        let configuredSamples = cache.samples(in: history, for: configuredWindow)
        let configuredPoints = cache.seriesPoints(
            key: "temperature", samples: configuredSamples, window: configuredWindow, gap: 6,
            maximumPixels: 2_000
        ) { $0.temperature }
        #expect(configuredPoints.map(\.value) == [50, 60])
        #expect(configuredPoints == TelemetryHistory.series(
            configuredSamples, maximumGap: 6) { $0.temperature })

        history = TelemetryHistory(historyMinutes: 60, intervalSeconds: 1)
        for (value, time) in [(5.0, 0.0), (6.0, 1.0)] {
            history.record(monitoringSnapshot(value, at: time))
        }
        let rollbackWindow = MonitoringChartWindow(
            history: history, minutes: 5, historyLength: .sixtyMinutes)
        let rollbackSamples = cache.samples(in: history, for: rollbackWindow)
        let rollbackPoints = cache.seriesPoints(
            key: "temperature", samples: rollbackSamples, window: rollbackWindow, gap: 6,
            maximumPixels: 2_000
        ) { $0.temperature }
        #expect(rollbackPoints.map(\.value) == [5, 6])
        #expect(rollbackPoints == TelemetryHistory.series(
            rollbackSamples, maximumGap: 6) { $0.temperature })

        history = TelemetryHistory(historyMinutes: 60, intervalSeconds: 1)
        let emptyWindow = MonitoringChartWindow(
            history: history, minutes: 5, historyLength: .sixtyMinutes)
        let emptySamples = cache.samples(in: history, for: emptyWindow)
        let emptyPoints = cache.seriesPoints(
            key: "temperature", samples: emptySamples, window: emptyWindow, gap: 6,
            maximumPixels: 2_000
        ) { $0.temperature }
        #expect(emptyPoints.isEmpty)
    }

    @Test func cachedSeriesMarksTrailingMissingSampleWithoutAddingAPlotPoint() {
        var history = TelemetryHistory(historyMinutes: 5, intervalSeconds: 1)
        history.record(monitoringSnapshot(10, at: 0))
        history.record(monitoringSnapshot(nil, at: 1))
        let window = MonitoringChartWindow(
            history: history, minutes: 5, historyLength: .sixtyMinutes)
        let cache = MonitoringHistoryWindowCache()
        let samples = cache.samples(in: history, for: window)
        let points = cache.seriesPoints(
            key: "temperature", samples: samples, window: window, gap: 2,
            maximumPixels: 2_000) { $0.temperature }

        #expect(points.map(\.value) == [10])
        #expect(points.last?.latestSample == SeriesLatestSample(
            date: Date(timeIntervalSinceReferenceDate: 1), value: nil))
    }

    @Test func cachedSeriesUsesLatestValidSampleAfterAMiddleGap() {
        var history = TelemetryHistory(historyMinutes: 5, intervalSeconds: 1)
        history.record(monitoringSnapshot(10, at: 0))
        history.record(monitoringSnapshot(nil, at: 1))
        history.record(monitoringSnapshot(12, at: 2))
        let window = MonitoringChartWindow(
            history: history, minutes: 5, historyLength: .sixtyMinutes)
        let cache = MonitoringHistoryWindowCache()
        let samples = cache.samples(in: history, for: window)
        let points = cache.seriesPoints(
            key: "temperature", samples: samples, window: window, gap: 2,
            maximumPixels: 2_000) { $0.temperature }

        #expect(points.map(\.value) == [10, 12])
        #expect(points.last?.latestSample == SeriesLatestSample(
            date: Date(timeIntervalSinceReferenceDate: 2), value: 12))
    }
}
