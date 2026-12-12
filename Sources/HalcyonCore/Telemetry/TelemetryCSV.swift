import Foundation
import HalcyonPlatform

/// CSV fields use RFC 4180 escaping; numeric values use Swift's locale-independent representation.
package enum TelemetryCSV {
    package static func history<Samples: Collection>(
        _ samples: Samples, fanIDs: [Int] = []
    ) -> String where Samples.Element == TelemetrySample {
        var fanIDs = Set(fanIDs)
        for sample in samples {
            fanIDs.formUnion(sample.fanRPM.keys)
        }
        let fans = fanIDs.sorted()
        let formatter = ISO8601DateFormatter()
        formatter.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        formatter.timeZone = TimeZone(secondsFromGMT: 0)

        var csv = CSVWriter()
        csv.appendRaw("时间,主温度来源") // localization-ignore: stable CSV column identifiers
        Self.appendHistoryColumns(fans: fans, to: &csv)
        for sample in samples {
            csv.appendUnescaped(formatter.string(from: sample.date))
            csv.appendField(sample.temperatureSource.rawValue)
            for source in PrimaryTemperatureSource.allCases {
                csv.appendNumber(sample.temperatureSource == source ? sample.temperature : nil)
            }
            for fan in fans {
                csv.appendNumber(sample.fanRPM[fan])
            }
            Self.appendMetricFields(from: sample, to: &csv)
            csv.endRow()
        }
        return csv.output
    }

    /// Exports the selected history rows in their original order.
    package static func exportHistory(
        _ rows: [TelemetryHistoryExport.Row], fanIDs: [Int]
    ) throws -> Data {
        try Task.checkCancellation()
        var allFanIDs = Set(fanIDs)
        for row in rows {
            try Task.checkCancellation()
            allFanIDs.formUnion(row.sample.fanRPM.keys)
        }
        let fans = allFanIDs.sorted()
        try Task.checkCancellation()

        let formatter = ISO8601DateFormatter()
        formatter.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        formatter.timeZone = TimeZone(secondsFromGMT: 0)

        var csv = CSVWriter()
        csv.appendRaw("时间,记录类型,汇总间隔 (s),主温度来源") // localization-ignore: stable CSV column identifiers
        Self.appendHistoryColumns(fans: fans, to: &csv)

        for row in rows {
            try Task.checkCancellation()
            let sample = row.sample
            let temperature = sample.temperature.flatMap { $0.isFinite ? $0 : nil }

            csv.appendUnescaped(formatter.string(from: sample.date))
            csv.appendUnescaped(row.aggregateInterval == nil ? "sample" : "average") // localization-ignore: stable CSV values
            if let interval = row.aggregateInterval {
                csv.appendUnescaped(String(interval))
            } else {
                csv.appendUnescaped("")
            }
            csv.appendField(temperature == nil ? "" : sample.temperatureSource.rawValue)
            for source in PrimaryTemperatureSource.allCases {
                csv.appendNumber(sample.temperatureSource == source ? temperature : nil)
            }
            for fan in fans {
                csv.appendNumber(sample.fanRPM[fan])
            }
            Self.appendMetricFields(from: sample, to: &csv)
            csv.endRow()
        }

        try Task.checkCancellation()
        return Data(csv.output.utf8)
    }

    private static func appendHistoryColumns(fans: [Int], to csv: inout CSVWriter) {
        for source in PrimaryTemperatureSource.allCases {
            csv.appendRaw(",\(source.rawValue) (°C)")
        }
        for fan in fans {
            let (number, overflow) = fan.addingReportingOverflow(1)
            let displayedNumber = overflow ? String(UInt(bitPattern: fan) + 1) : String(number)
            csv.appendRaw(",风扇 \(displayedNumber) (RPM)") // localization-ignore: stable CSV column identifiers
        }
        csv.appendRaw(",系统功耗 (W),适配器输入 (W),CPU (%),电池功率 (W),电池电量 (%)") // localization-ignore: stable CSV column identifiers
        csv.appendRaw(",内存已用 (%),GPU (%),下载 (B/s),上传 (B/s),磁盘读取 (B/s),磁盘写入 (B/s)") // localization-ignore: stable CSV column identifiers
        csv.endRow()
    }

    private static func appendMetricFields(from sample: TelemetrySample, to csv: inout CSVWriter) {
        csv.appendNumber(sample.systemWatts)
        csv.appendNumber(sample.adapterWatts)
        csv.appendNumber(sample.cpuUsage.map { $0 * 100 })
        csv.appendNumber(sample.batteryWatts)
        csv.appendNumber(sample.batteryPercent)
        csv.appendNumber(sample.memoryUsedFraction.map { $0 * 100 })
        csv.appendNumber(sample.gpuPercent)
        csv.appendNumber(sample.networkDownloadBytesPerSecond)
        csv.appendNumber(sample.networkUploadBytesPerSecond)
        csv.appendNumber(sample.diskReadBytesPerSecond)
        csv.appendNumber(sample.diskWriteBytesPerSecond)
    }

    package static func sensors(_ sensors: [TemperatureSensor], statistics: [String: SensorStatistics]) -> String {
        // Column identifiers are stable across locales; names and groups follow the UI language.
        var csv = CSVWriter()
        csv.appendRaw("id,名称,分组,来源,当前 (°C),最低 (°C),平均 (°C),最高 (°C)") // localization-ignore: stable CSV column identifiers
        csv.endRow()
        for sensor in sensors {
            let stats = statistics[sensor.id]
            csv.appendField(sensor.id)
            csv.appendField(sensor.name)
            csv.appendField(sensor.group.title)
            csv.appendField(sensor.source)
            csv.appendNumber(sensor.celsius)
            csv.appendNumber(stats?.minimum)
            csv.appendNumber(stats?.average)
            csv.appendNumber(stats?.maximum)
            csv.endRow()
        }
        return csv.output
    }
}

private struct CSVWriter {
    private(set) var output = ""
    private var isFirstField = true

    mutating func appendRaw(_ text: String) {
        output.append(contentsOf: text)
    }

    mutating func appendUnescaped(_ field: String) {
        beginField()
        output.append(contentsOf: field)
    }

    mutating func appendNumber(_ value: Double?) {
        beginField()
        guard let value, value.isFinite else { return }
        output.append(contentsOf: String(value))
    }

    mutating func appendField(_ field: String) {
        beginField()
        let bytes = field.utf8
        guard let firstSpecial = bytes.firstIndex(where: {
            $0 == 0x22 || $0 == 0x2C || $0 == 0x0D || $0 == 0x0A
        }) else {
            output.append(contentsOf: field)
            return
        }

        output.append("\"")
        var segmentStart = bytes.startIndex
        var index = firstSpecial
        while index < bytes.endIndex {
            if bytes[index] == 0x22 {
                output.append(contentsOf: field[segmentStart..<index])
                output.append(contentsOf: "\"\"")
                bytes.formIndex(after: &index)
                segmentStart = index
            } else {
                bytes.formIndex(after: &index)
            }
        }
        output.append(contentsOf: field[segmentStart..<bytes.endIndex])
        output.append("\"")
    }

    mutating func endRow() {
        output.append(contentsOf: "\r\n")
        isFirstField = true
    }

    private mutating func beginField() {
        if isFirstField {
            isFirstField = false
        } else {
            output.append(",")
        }
    }
}
