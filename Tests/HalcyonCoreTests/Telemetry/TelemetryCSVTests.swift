import Foundation
import HalcyonPlatform
import Testing
@testable import HalcyonCore

@Test func csvEscapesFieldsAndKeepsMissingValuesEmpty() {
    let sample = TelemetrySample(
        date: Date(timeIntervalSince1970: 0), temperature: nil, fanRPM: [0: 3000],
        systemWatts: 12.5, adapterWatts: nil, cpuUsage: 0.25,
        batteryWatts: -9.25, batteryPercent: 75, memoryUsedFraction: 0.625, gpuPercent: 32,
        networkDownloadBytesPerSecond: 1024, networkUploadBytesPerSecond: nil,
        diskReadBytesPerSecond: 4096, diskWriteBytesPerSecond: 0)
    let csv = TelemetryCSV.history([sample], fanIDs: [0, 1])
    let header = [
        "时间", "主温度来源", "chipMaximum (°C)", "cpuAverage (°C)", "cpuMaximum (°C)", "allMaximum (°C)",
        "风扇 1 (RPM)", "风扇 2 (RPM)",
        "系统功耗 (W)", "适配器输入 (W)", "CPU (%)", "电池功率 (W)", "电池电量 (%)",
        "内存已用 (%)", "GPU (%)", "下载 (B/s)", "上传 (B/s)", "磁盘读取 (B/s)", "磁盘写入 (B/s)",
    ].joined(separator: ",") + "\r\n"
    let row = [
        "1970-01-01T00:00:00.000Z", "chipMaximum", "", "", "", "",
        "3000.0", "", "12.5", "", "25.0", "-9.25", "75.0", "62.5", "32.0",
        "1024.0", "", "4096.0", "0.0",
    ].joined(separator: ",") + "\r\n"
    #expect(csv == header + row)
    let sensor = TemperatureSensor(id: "hid:x", name: "a,b", source: "x\"y", group: .other, celsius: 35.5)
    let table = TelemetryCSV.sensors([sensor], statistics: [:])
    let sensorHeader = "id,名称,分组,来源,当前 (°C),最低 (°C),平均 (°C),最高 (°C)\r\n"
    #expect(table == sensorHeader + "hid:x,\"a,b\",\(String(localized: "其他")),\"x\"\"y\",35.5,,,\r\n")
}

@Test func historyCSVKeepsHeadersForEmptyHistoryAndExplicitFans() {
    let samples: [TelemetrySample] = []
    let prefix = "时间,主温度来源,chipMaximum (°C),cpuAverage (°C),cpuMaximum (°C),allMaximum (°C)"
    let suffix = ",系统功耗 (W),适配器输入 (W),CPU (%),电池功率 (W),电池电量 (%),内存已用 (%),GPU (%),下载 (B/s),上传 (B/s),磁盘读取 (B/s),磁盘写入 (B/s)\r\n"
    #expect(TelemetryCSV.history(samples) == prefix + suffix)
    #expect(
        TelemetryCSV.history(samples, fanIDs: [3, 1, 3])
            == prefix + ",风扇 2 (RPM),风扇 4 (RPM)" + suffix
    )
}

@Test func historyCSVSeparatesTemperaturesBySource() {
    let cpuAverage = TelemetrySample(
        date: Date(timeIntervalSince1970: 1), temperature: 51.5, fanRPM: [:],
        systemWatts: nil, adapterWatts: nil, cpuUsage: nil, temperatureSource: .cpuAverage)
    let allMaximum = TelemetrySample(
        date: Date(timeIntervalSince1970: 2), temperature: 83.25, fanRPM: [:],
        systemWatts: nil, adapterWatts: nil, cpuUsage: nil, temperatureSource: .allMaximum)
    let header = [
        "时间", "主温度来源", "chipMaximum (°C)", "cpuAverage (°C)", "cpuMaximum (°C)", "allMaximum (°C)",
        "系统功耗 (W)", "适配器输入 (W)", "CPU (%)", "电池功率 (W)", "电池电量 (%)",
        "内存已用 (%)", "GPU (%)", "下载 (B/s)", "上传 (B/s)", "磁盘读取 (B/s)", "磁盘写入 (B/s)",
    ].joined(separator: ",") + "\r\n"
    let emptyMetrics = Array(repeating: "", count: 11)
    let firstRow = (
        ["1970-01-01T00:00:01.000Z", "cpuAverage", "", "51.5", "", ""] + emptyMetrics
    ).joined(separator: ",") + "\r\n"
    let secondRow = (
        ["1970-01-01T00:00:02.000Z", "allMaximum", "", "", "", "83.25"] + emptyMetrics
    ).joined(separator: ",") + "\r\n"
    #expect(TelemetryCSV.history([cpuAverage, allMaximum]) == header + firstRow + secondRow)
}

@Test func historyCSVDiscoversFansAcrossWrappedRingBuffer() {
    let overwritten = TelemetrySample(
        date: Date(timeIntervalSince1970: 0), temperature: nil, fanRPM: [7: 9999],
        systemWatts: nil, adapterWatts: nil, cpuUsage: nil)
    let first = TelemetrySample(
        date: Date(timeIntervalSince1970: 1.125), temperature: .nan,
        fanRPM: [3: 4300, 1: 2100, 2: .infinity], systemWatts: -Double.infinity,
        adapterWatts: 20.125, cpuUsage: nil, batteryWatts: -0.0, batteryPercent: .nan,
        networkDownloadBytesPerSecond: 0)
    let second = TelemetrySample(
        date: Date(timeIntervalSince1970: 2.5), temperature: 42.25, fanRPM: [2: 3200],
        systemWatts: nil, adapterWatts: nil, cpuUsage: 0.125)
    var samples = RingBuffer<TelemetrySample>(capacity: 2)
    samples.append(overwritten)
    samples.append(first)
    samples.append(second)

    let header = [
        "时间", "主温度来源", "chipMaximum (°C)", "cpuAverage (°C)", "cpuMaximum (°C)", "allMaximum (°C)",
        "风扇 1 (RPM)", "风扇 2 (RPM)", "风扇 3 (RPM)", "风扇 4 (RPM)",
        "系统功耗 (W)", "适配器输入 (W)", "CPU (%)", "电池功率 (W)", "电池电量 (%)",
        "内存已用 (%)", "GPU (%)", "下载 (B/s)", "上传 (B/s)", "磁盘读取 (B/s)", "磁盘写入 (B/s)",
    ].joined(separator: ",") + "\r\n"
    let firstRow = [
        "1970-01-01T00:00:01.125Z", "chipMaximum", "", "", "", "",
        "", "2100.0", "", "4300.0", "", "20.125", "", "-0.0", "", "", "", "0.0", "", "", "",
    ].joined(separator: ",") + "\r\n"
    let secondRow = [
        "1970-01-01T00:00:02.500Z", "chipMaximum", "42.25", "", "", "",
        "", "", "3200.0", "", "", "", "12.5", "", "", "", "", "", "", "", "",
    ].joined(separator: ",") + "\r\n"
    #expect(TelemetryCSV.history(samples, fanIDs: [2, 0, 1, 0]) == header + firstRow + secondRow)
}

@Test func sensorCSVQuotesMultilineFieldsAndPreservesUnicodeBytes() {
    let sensor = TemperatureSensor(
        id: "sensor,\"A\"", name: "line\r\nend", source: "e\u{0301}\"尾\r",
        group: .other, celsius: .infinity)
    let empty = TemperatureSensor(id: "", name: "", source: "", group: .other, celsius: .nan)
    let newline = TemperatureSensor(id: "lf", name: "line\nend", source: "", group: .other, celsius: 0)
    var stats = SensorStatistics(30)
    stats.include(40)
    let header = "id,名称,分组,来源,当前 (°C),最低 (°C),平均 (°C),最高 (°C)\r\n"
    let firstRow = [
        "\"sensor,\"\"A\"\"\"", "\"line\r\nend\"", String(localized: "其他"), "\"e\u{0301}\"\"尾\r\"",
        "", "30.0", "35.0", "40.0",
    ].joined(separator: ",") + "\r\n"
    let secondRow = ["", "", String(localized: "其他"), "", "", "", "", ""].joined(separator: ",") + "\r\n"
    let thirdRow = ["lf", "\"line\nend\"", String(localized: "其他"), "", "0.0", "", "", ""].joined(separator: ",") + "\r\n"
    let expected = header + firstRow + secondRow + thirdRow
    let actual = TelemetryCSV.sensors([sensor, empty, newline], statistics: [sensor.id: stats])
    #expect(actual.utf8.elementsEqual(expected.utf8))
    #expect(TelemetryCSV.sensors([], statistics: [:]) == header)
}
