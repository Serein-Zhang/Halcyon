import Foundation
import MistCore

/// CSV fields use RFC 4180 escaping; numeric values use Swift's locale-independent representation.
package enum TelemetryCSV {
    package static func history(_ samples: [TelemetrySample], fanIDs: [Int] = []) -> String {
        let fans = Set(fanIDs + samples.flatMap { $0.fanRPM.keys }).sorted()
        let header = ["时间", "主温度 (°C)"] + fans.map { "风扇 \($0 + 1) (RPM)" } // localization-ignore: stable CSV column identifiers
            + ["系统功耗 (W)", "适配器输入 (W)", "CPU (%)", "电池功率 (W)", "电池电量 (%)", // localization-ignore: stable CSV column identifiers
               "内存已用 (%)", "GPU (%)", "下载 (B/s)", "上传 (B/s)", "磁盘读取 (B/s)", "磁盘写入 (B/s)"] // localization-ignore: stable CSV column identifiers
        let formatter = ISO8601DateFormatter()
        formatter.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        formatter.timeZone = TimeZone(secondsFromGMT: 0)
        var rows = [header]
        rows.reserveCapacity(samples.count + 1)
        for sample in samples {
            rows.append(
                [formatter.string(from: sample.date), number(sample.temperature)]
                + fans.map { number(sample.fanRPM[$0]) }
                + [number(sample.systemWatts), number(sample.adapterWatts),
                   number(sample.cpuUsage.map { $0 * 100 }), number(sample.batteryWatts),
                   number(sample.batteryPercent), number(sample.memoryUsedFraction.map { $0 * 100 }),
                   number(sample.gpuPercent), number(sample.networkDownloadBytesPerSecond),
                   number(sample.networkUploadBytesPerSecond), number(sample.diskReadBytesPerSecond),
                   number(sample.diskWriteBytesPerSecond)])
        }
        return encode(rows)
    }

    package static func sensors(_ sensors: [TemperatureSensor], statistics: [String: SensorStatistics]) -> String {
        // Column identifiers are stable across locales; names and groups follow the UI language.
        var rows = [["id", "名称", "分组", "来源", "当前 (°C)", "最低 (°C)", "平均 (°C)", "最高 (°C)"]] // localization-ignore: stable CSV column identifiers
        rows.reserveCapacity(sensors.count + 1)
        for sensor in sensors {
            let stats = statistics[sensor.id]
            rows.append([
                sensor.id, sensor.name, sensor.group.title, sensor.source, number(sensor.celsius),
                number(stats?.minimum), number(stats?.average), number(stats?.maximum),
            ])
        }
        return encode(rows)
    }

    static func encode(_ rows: [[String]]) -> String {
        rows.map { row in
            row.map { field in
                if field.contains(",") || field.contains("\"") || field.contains("\r") || field.contains("\n") {
                    return "\"" + field.replacingOccurrences(of: "\"", with: "\"\"") + "\""
                }
                return field
            }.joined(separator: ",")
        }.joined(separator: "\r\n") + "\r\n"
    }

    private static func number(_ value: Double?) -> String {
        guard let value, value.isFinite else { return "" }
        return String(value)
    }
}
