import Testing

@testable import HalcyonCore

@Suite
struct OverviewLayoutTests {
    @Test func standardDefaultsPreserveOriginalFiveMetricsAndKeySensorsSummary() {
        let standard = OverviewLayoutConfiguration.standard
        #expect(standard.metrics == [.cpu, .memory, .peakTemperature, .fanRPM, .batteryOrPower])
        #expect(OverviewMetricKind.peakTemperature.title == String(localized: "主温度"))
        #expect(OverviewMetricKind.peakTemperature.rawValue == "peakTemperature")
        #expect(standard.summaries == [.sensors])
    }

    @Test func encodeDecodeRoundTripPreservesOrderAndDeduplicates() throws {
        let layout = OverviewLayoutConfiguration(
            metrics: [.gpu, .cpu, .gpu, .network],
            summaries: [.fanControl, .sensors, .fanControl])
        #expect(layout.metrics == [.gpu, .cpu, .network])
        #expect(layout.summaries == [.fanControl, .sensors])

        let decoded = try #require(OverviewLayoutConfiguration.decode(layout.encode()))
        #expect(decoded == layout)
        #expect(OverviewLayoutConfiguration.decode("") == nil)
        #expect(OverviewLayoutConfiguration.decode("not-json") == nil)
    }

    @Test func toggleAndMoveUpdateMetricsAndSummariesWithinBounds() {
        var layout = OverviewLayoutConfiguration.standard
        layout.toggleMetric(.gpu)
        #expect(layout.metrics.last == .gpu)
        layout.moveMetric(.gpu, offset: -1)
        #expect(layout.metrics[4] == .gpu)
        layout.moveMetric(.cpu, offset: -1)
        #expect(layout.metrics.first == .cpu)
        layout.toggleMetric(.cpu)
        #expect(!layout.metrics.contains(.cpu))

        layout.toggleSummary(.performance)
        #expect(layout.summaries == [.sensors, .performance])
        layout.moveSummary(.performance, offset: -1)
        #expect(layout.summaries == [.performance, .sensors])
        layout.toggleSummary(.sensors)
        #expect(layout.summaries == [.performance])
    }

    @Test func visibleItemsRespectEnabledModules() {
        let layout = OverviewLayoutConfiguration(
            metrics: [.cpu, .peakTemperature, .fanRPM, .systemPower, .network],
            summaries: [.sensors, .performance, .fanControl, .batteryPower])
        let enabled: Set<AppModule> = [.performance, .batteryPower]
        #expect(layout.visibleMetrics(enabledModules: enabled) == [.cpu, .systemPower, .network])
        #expect(layout.visibleSummaries(enabledModules: enabled) == [.performance, .batteryPower])
    }
}
