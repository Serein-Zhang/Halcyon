import HalcyonCore
import HalcyonPlatform
import SwiftUI

struct OverviewNetworkMetric {
    let value: String?
    let numericValue: Double?
    let unit: String?
    let subtitle: String?
    let points: [SeriesPoint]

    init(system: SystemMetrics?, samples: [TelemetrySample], maximumGap: TimeInterval) {
        let down = system?.networkDownloadBytesPerSecond.flatMap { $0.isFinite && $0 >= 0 ? $0 : nil }
        let up = system?.networkUploadBytesPerSecond.flatMap { $0.isFinite && $0 >= 0 ? $0 : nil }
        let total: Double? = {
            switch (down, up) {
            case (let d?, let u?): return d + u
            case (let d?, nil): return d
            case (nil, let u?): return u
            case (nil, nil): return nil
            }
        }()
        numericValue = total
        if let total, total < Double(Int64.max) {
            let formatter = ByteCountFormatter()
            formatter.countStyle = .file
            formatter.allowsNonnumericFormatting = false
            formatter.includesUnit = false
            let count = formatter.string(fromByteCount: Int64(total))
            formatter.includesCount = false
            formatter.includesUnit = true
            let byteUnit = formatter.string(fromByteCount: Int64(total))
            value = count
            unit = "\(byteUnit)/s"
        } else {
            value = nil
            unit = nil
        }
        subtitle = system?.networkInterfaceName
        points = TelemetryHistory.series(samples, maximumGap: maximumGap) { sample in
            let d = sample.networkDownloadBytesPerSecond.flatMap { $0.isFinite && $0 >= 0 ? $0 : nil }
            let u = sample.networkUploadBytesPerSecond.flatMap { $0.isFinite && $0 >= 0 ? $0 : nil }
            switch (d, u) {
            case (let d?, let u?): return d + u
            case (let d?, nil): return d
            case (nil, let u?): return u
            case (nil, nil): return nil
            }
        }
    }
}
