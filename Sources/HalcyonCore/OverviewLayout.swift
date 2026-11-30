import Foundation

/// Metrics that can appear in the Overview key-readout strip. All reuse existing telemetry.
package enum OverviewMetricKind: String, CaseIterable, Codable, Identifiable, Sendable {
    case cpu
    case memory
    case peakTemperature
    case fanRPM
    case batteryOrPower
    case gpu
    case systemPower
    case network

    package static let defaults: [Self] = [
        .cpu, .memory, .peakTemperature, .fanRPM, .batteryOrPower,
    ]

    package var id: Self { self }

    package var title: String {
        switch self {
        case .cpu: "CPU"
        case .memory: String(localized: "内存")
        case .peakTemperature: String(localized: "最高温度")
        case .fanRPM: String(localized: "风扇实际转速")
        case .batteryOrPower: String(localized: "电池电量")
        case .gpu: "GPU"
        case .systemPower: String(localized: "整机功耗")
        case .network: String(localized: "网络速率")
        }
    }

    package var module: AppModule {
        switch self {
        case .cpu, .memory, .gpu, .network: .performance
        case .peakTemperature: .sensors
        case .fanRPM: .fanControl
        case .batteryOrPower, .systemPower: .batteryPower
        }
    }
}

/// Optional summary cards below the main Overview trend chart.
package enum OverviewSummaryKind: String, CaseIterable, Codable, Identifiable, Sendable {
    case sensors
    case performance
    case fanControl
    case batteryPower

    package static let defaults: [Self] = [.sensors]

    package var id: Self { self }

    package var title: String {
        switch self {
        case .sensors: String(localized: "重点传感器")
        case .performance: String(localized: "性能摘要")
        case .fanControl: String(localized: "折扇概览")
        case .batteryPower: String(localized: "电源与功耗")
        }
    }

    package var module: AppModule {
        switch self {
        case .sensors: .sensors
        case .performance: .performance
        case .fanControl: .fanControl
        case .batteryPower: .batteryPower
        }
    }
}

/// User-customized Overview layout persisted as JSON in UserDefaults.
package struct OverviewLayoutConfiguration: Equatable, Codable, Sendable {
    package static let defaultsKey = "halcyon.overview.layout.v1"

    package static let standard = Self(
        metrics: OverviewMetricKind.defaults,
        summaries: OverviewSummaryKind.defaults)

    package var metrics: [OverviewMetricKind]
    package var summaries: [OverviewSummaryKind]

    package init(metrics: [OverviewMetricKind], summaries: [OverviewSummaryKind]) {
        self.metrics = Self.deduplicated(metrics)
        self.summaries = Self.deduplicated(summaries)
    }

    package static func decode(_ raw: String) -> Self? {
        guard !raw.isEmpty, let data = raw.data(using: .utf8),
            let decoded = try? JSONDecoder().decode(Self.self, from: data)
        else { return nil }
        return Self(metrics: decoded.metrics, summaries: decoded.summaries)
    }

    package func encode() -> String {
        guard let data = try? JSONEncoder().encode(self),
            let text = String(data: data, encoding: .utf8)
        else { return "" }
        return text
    }

    package func visibleMetrics(enabledModules: Set<AppModule>) -> [OverviewMetricKind] {
        metrics.filter { enabledModules.contains($0.module) }
    }

    package func visibleSummaries(enabledModules: Set<AppModule>) -> [OverviewSummaryKind] {
        summaries.filter { enabledModules.contains($0.module) }
    }

    package mutating func toggleMetric(_ metric: OverviewMetricKind) {
        if let index = metrics.firstIndex(of: metric) {
            metrics.remove(at: index)
        } else {
            metrics.append(metric)
        }
    }

    package mutating func moveMetric(_ metric: OverviewMetricKind, offset: Int) {
        guard let index = metrics.firstIndex(of: metric) else { return }
        let destination = index + offset
        guard metrics.indices.contains(destination) else { return }
        metrics.swapAt(index, destination)
    }

    package mutating func toggleSummary(_ summary: OverviewSummaryKind) {
        if let index = summaries.firstIndex(of: summary) {
            summaries.remove(at: index)
        } else {
            summaries.append(summary)
        }
    }

    package mutating func moveSummary(_ summary: OverviewSummaryKind, offset: Int) {
        guard let index = summaries.firstIndex(of: summary) else { return }
        let destination = index + offset
        guard summaries.indices.contains(destination) else { return }
        summaries.swapAt(index, destination)
    }

    private static func deduplicated<T: Equatable>(_ items: [T]) -> [T] {
        var seen: [T] = []
        seen.reserveCapacity(items.count)
        for item in items where !seen.contains(item) {
            seen.append(item)
        }
        return seen
    }
}
