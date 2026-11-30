import HalcyonCore
import HalcyonPlatform
import SwiftUI

/// One temperature definition across the readout and every point of its sparkline.
struct OverviewPeakTemperatureMetric {
    let celsius: Double?
    let source: String?
    let points: [SeriesPoint]

    init(
        snapshot: HardwareSnapshot?, history: TelemetryHistory, samples: [TelemetrySample],
        maximumGap: TimeInterval, unit: TemperatureUnit
    ) {
        var hottest = snapshot?.temperature.flatMap { $0.celsius.isFinite ? $0 : nil }
        for sensor in snapshot?.sensors ?? [] where sensor.celsius.isFinite {
            if sensor.celsius > (hottest?.celsius ?? -.infinity) {
                hottest = TemperatureReading(label: sensor.name, celsius: sensor.celsius)
            }
        }
        celsius = hottest?.celsius
        source = hottest?.label
        var highestByDate: [Date: Double] = [:]
        highestByDate.reserveCapacity(samples.count)
        for sample in samples {
            if let value = sample.temperature, value.isFinite { highestByDate[sample.date] = value }
        }
        for id in history.sensorCatalog.keys {
            for point in history.sensorSeries(for: id, minutes: 1) where point.celsius.isFinite {
                highestByDate[point.date] = max(
                    highestByDate[point.date] ?? point.celsius, point.celsius)
            }
        }
        points = TelemetryHistory.series(samples, maximumGap: maximumGap) {
            highestByDate[$0.date].map(unit.value(fromCelsius:))
        }
    }
}
