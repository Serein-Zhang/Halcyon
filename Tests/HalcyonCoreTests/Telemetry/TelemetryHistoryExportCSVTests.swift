import Foundation
import HalcyonPlatform
import Testing
@testable import HalcyonCore

@Test func historyExportCSVWritesMixedRowsInOrderAndBlanksUnavailableValues() throws {
    let average = TelemetrySample(
        date: Date(timeIntervalSince1970: 2.5), temperature: 52.5, fanRPM: [1: 1250, 4: .infinity],
        systemWatts: .nan, adapterWatts: 12.25, cpuUsage: .greatestFiniteMagnitude,
        batteryWatts: -.infinity, batteryPercent: 80, memoryUsedFraction: .nan, gpuPercent: .infinity,
        networkDownloadBytesPerSecond: 11, networkUploadBytesPerSecond: nil,
        diskReadBytesPerSecond: 22, diskWriteBytesPerSecond: 23, temperatureSource: .cpuAverage)
    let missingTemperature = TelemetrySample(
        date: Date(timeIntervalSince1970: 1.125), temperature: nil, fanRPM: [0: .nan, 3: 3300],
        systemWatts: 1.5, adapterWatts: nil, cpuUsage: 0.25, batteryWatts: 2,
        batteryPercent: .nan, memoryUsedFraction: 0.25, gpuPercent: 50,
        networkDownloadBytesPerSecond: .infinity, networkUploadBytesPerSecond: 7,
        diskReadBytesPerSecond: nil, diskWriteBytesPerSecond: 8, temperatureSource: .allMaximum)
    let invalidTemperature = TelemetrySample(
        date: Date(timeIntervalSince1970: 0), temperature: .nan, fanRPM: [:],
        systemWatts: -.infinity, adapterWatts: nil, cpuUsage: .greatestFiniteMagnitude,
        temperatureSource: .cpuMaximum)
    let rows = [
        TelemetryHistoryExport.Row(sample: average, aggregateInterval: 60),
        TelemetryHistoryExport.Row(sample: missingTemperature, aggregateInterval: nil),
        TelemetryHistoryExport.Row(sample: invalidTemperature, aggregateInterval: nil),
    ]

    let expected = [
        [
            "时间", "记录类型", "汇总间隔 (s)", "主温度来源", "chipMaximum (°C)", "cpuAverage (°C)",
            "cpuMaximum (°C)", "allMaximum (°C)", "风扇 1 (RPM)", "风扇 2 (RPM)", "风扇 4 (RPM)",
            "风扇 5 (RPM)", "系统功耗 (W)", "适配器输入 (W)", "CPU (%)", "电池功率 (W)", "电池电量 (%)",
            "内存已用 (%)", "GPU (%)", "下载 (B/s)", "上传 (B/s)", "磁盘读取 (B/s)", "磁盘写入 (B/s)",
        ].joined(separator: ","),
        [
            "1970-01-01T00:00:02.500Z", "average", "60", "cpuAverage", "", "52.5", "", "",
            "", "1250.0", "", "", "", "12.25", "", "", "80.0", "", "", "11.0", "", "22.0", "23.0",
        ].joined(separator: ","),
        [
            "1970-01-01T00:00:01.125Z", "sample", "", "", "", "", "", "", "", "", "3300.0", "",
            "1.5", "", "25.0", "2.0", "", "25.0", "50.0", "", "7.0", "", "8.0",
        ].joined(separator: ","),
        [
            "1970-01-01T00:00:00.000Z", "sample", "", "", "", "", "", "", "", "", "", "",
            "", "", "", "", "", "", "", "", "", "", "",
        ].joined(separator: ","),
    ].joined(separator: "\r\n") + "\r\n"

    let data = try TelemetryCSV.exportHistory(rows, fanIDs: [3, 0, 3])
    #expect(data == Data(expected.utf8))
}

@Test func historyExportCSVHandlesFanIDNumberingOverflow() throws {
    let sample = TelemetrySample(
        date: Date(timeIntervalSince1970: 0), temperature: nil, fanRPM: [Int.max: 1800],
        systemWatts: nil, adapterWatts: nil, cpuUsage: nil)
    let row = TelemetryHistoryExport.Row(sample: sample, aggregateInterval: nil)
    let data = try TelemetryCSV.exportHistory([row], fanIDs: [])
    let csv = String(decoding: data, as: UTF8.self)

    #expect(csv.contains("风扇 \(String(UInt(bitPattern: Int.max) + 1)) (RPM)"))
}

@Test func legacyTelemetryCSVFormatsRemainAvailableAlongsideHistoryExport() {
    let sample = TelemetrySample(
        date: Date(timeIntervalSince1970: 0), temperature: 25, fanRPM: [:],
        systemWatts: 1, adapterWatts: 2, cpuUsage: 0.5)
    let history = "时间,主温度来源,chipMaximum (°C),cpuAverage (°C),cpuMaximum (°C),allMaximum (°C),系统功耗 (W),适配器输入 (W),CPU (%),电池功率 (W),电池电量 (%),内存已用 (%),GPU (%),下载 (B/s),上传 (B/s),磁盘读取 (B/s),磁盘写入 (B/s)\r\n"
        + "1970-01-01T00:00:00.000Z,chipMaximum,25.0,,,,1.0,2.0,50.0,,,,,,,,\r\n"

    #expect(TelemetryCSV.history([sample]) == history)
    #expect(TelemetryCSV.sensors([], statistics: [:]) == "id,名称,分组,来源,当前 (°C),最低 (°C),平均 (°C),最高 (°C)\r\n")
}
