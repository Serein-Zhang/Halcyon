import Foundation
import HalcyonPlatform

/// Fixed-capacity FIFO that overwrites its oldest element once full. Iterates oldest first.
package struct RingBuffer<Element>: RandomAccessCollection {
    private var storage: [Element] = []
    /// Position of the oldest element in `storage`; zero until the buffer first fills.
    private var head = 0
    private(set) var capacity: Int

    init(capacity: Int) {
        precondition(capacity > 0, "RingBuffer capacity must be positive")
        self.capacity = capacity
        storage.reserveCapacity(capacity)
    }

    package var startIndex: Int { 0 }
    package var endIndex: Int { storage.count }

    package subscript(position: Int) -> Element {
        precondition(position >= 0 && position < storage.count, "RingBuffer index out of range")
        return storage[(head + position) % storage.count]
    }

    mutating func append(_ element: Element) {
        if storage.count < capacity {
            storage.append(element)
        } else {
            storage[head] = element
            head = (head + 1) % capacity
        }
    }

    /// Changes the capacity, keeping the newest elements that still fit.
    mutating func resize(to newCapacity: Int) {
        precondition(newCapacity > 0, "RingBuffer capacity must be positive")
        guard newCapacity != capacity else { return }
        var kept = Array(suffix(newCapacity))
        kept.reserveCapacity(newCapacity)
        storage = kept
        head = 0
        capacity = newCapacity
    }
}

extension RingBuffer: Equatable where Element: Equatable {
    package static func == (lhs: Self, rhs: Self) -> Bool {
        lhs.capacity == rhs.capacity && lhs.elementsEqual(rhs)
    }
}

extension RingBuffer: Sendable where Element: Sendable {}

/// One sampler tick. Unreadable values are nil or absent, never zero.
package struct TelemetrySample: Equatable, Sendable {
    package let date: Date
    /// Primary temperature in °C.
    package let temperature: Double?
    /// Actual RPM of each readable fan, keyed by fan id.
    package let fanRPM: [Int: Double]
    package let systemWatts: Double?
    package let adapterWatts: Double?
    /// Busy fraction 0...1.
    package let cpuUsage: Double?
    /// Signed battery power and charge percentage, when available.
    package let batteryWatts: Double?
    package let batteryPercent: Double?
    /// Memory and CPU are fractions; GPU is a percentage. Rates are bytes per second.
    package let memoryUsedFraction: Double?
    package let gpuPercent: Double?
    package let networkDownloadBytesPerSecond: Double?
    package let networkUploadBytesPerSecond: Double?
    package let diskReadBytesPerSecond: Double?
    package let diskWriteBytesPerSecond: Double?

    init(
        date: Date, temperature: Double?, fanRPM: [Int: Double], systemWatts: Double?,
        adapterWatts: Double?, cpuUsage: Double?, batteryWatts: Double? = nil,
        batteryPercent: Double? = nil, memoryUsedFraction: Double? = nil, gpuPercent: Double? = nil,
        networkDownloadBytesPerSecond: Double? = nil, networkUploadBytesPerSecond: Double? = nil,
        diskReadBytesPerSecond: Double? = nil, diskWriteBytesPerSecond: Double? = nil
    ) {
        self.date = date
        self.temperature = temperature
        self.fanRPM = fanRPM
        self.systemWatts = systemWatts
        self.adapterWatts = adapterWatts
        self.cpuUsage = cpuUsage
        self.batteryWatts = batteryWatts
        self.batteryPercent = batteryPercent
        self.memoryUsedFraction = memoryUsedFraction
        self.gpuPercent = gpuPercent
        self.networkDownloadBytesPerSecond = networkDownloadBytesPerSecond
        self.networkUploadBytesPerSecond = networkUploadBytesPerSecond
        self.diskReadBytesPerSecond = diskReadBytesPerSecond
        self.diskWriteBytesPerSecond = diskWriteBytesPerSecond
    }
}

extension TelemetrySample {
    init(_ snapshot: HardwareSnapshot) {
        func valid(_ value: Double?) -> Double? {
            guard let value, value.isFinite, value >= 0 else { return nil }
            return value
        }
        var fans: [Int: Double] = [:]
        for fan in snapshot.fanList {
            if let rpm = valid(fan.rpm) { fans[fan.id] = rpm }
        }
        let system = snapshot.system
        let memoryUsedFraction: Double?
        if let used = system?.memoryUsedBytes, let total = system?.memoryTotalBytes, total > 0, used <= total {
            memoryUsedFraction = Double(used) / Double(total)
        } else {
            memoryUsedFraction = nil
        }
        self.init(
            date: snapshot.sampledAt,
            temperature: snapshot.temperature.flatMap { $0.celsius.isFinite ? $0.celsius : nil },
            fanRPM: fans,
            systemWatts: valid(snapshot.power.systemWatts),
            adapterWatts: valid(snapshot.power.adapterInputWatts),
            cpuUsage: valid(snapshot.cpuUsage).flatMap { $0 <= 1 ? $0 : nil },
            batteryWatts: snapshot.power.battery?.watts.flatMap { $0.isFinite ? $0 : nil },
            batteryPercent: valid(snapshot.power.battery?.chargePercent).flatMap { $0 <= 100 ? $0 : nil },
            memoryUsedFraction: memoryUsedFraction,
            gpuPercent: valid(system?.gpuUsagePercent).flatMap { $0 <= 100 ? $0 : nil },
            networkDownloadBytesPerSecond: valid(system?.networkDownloadBytesPerSecond),
            networkUploadBytesPerSecond: valid(system?.networkUploadBytesPerSecond),
            diskReadBytesPerSecond: valid(system?.diskReadBytesPerSecond),
            diskWriteBytesPerSecond: valid(system?.diskWriteBytesPerSecond))
    }
}

package struct SensorPoint: Equatable, Sendable {
    package let date: Date
    package let celsius: Double
}

/// Running extremes since launch.
package struct SensorStatistics: Equatable, Sendable {
    package private(set) var minimum: Double
    package private(set) var maximum: Double
    package private(set) var latest: Double
    package private(set) var average: Double
    private var count: Int

    init(_ value: Double) {
        minimum = value
        maximum = value
        latest = value
        average = value
        count = 1
    }

    mutating func include(_ value: Double) {
        minimum = Swift.min(minimum, value)
        maximum = Swift.max(maximum, value)
        latest = value
        count += 1
        average += (value - average) / Double(count)
    }
}

/// A plotted value. Points in different segments are separated by a gap and never joined.
package struct SeriesPoint: Equatable, Sendable, Identifiable {
    package let date: Date
    package let value: Double
    package let segment: Int

    package var id: Date { date }

    package init(date: Date, value: Double, segment: Int) {
        self.date = date
        self.value = value
        self.segment = segment
    }
}

/// In-memory telemetry for charts, sparklines and session extremes. Nothing is persisted.
package struct TelemetryHistory: Sendable {
    /// Window displayed by the compact per-sensor sparklines.
    package static let sparklineDuration: TimeInterval = 5 * 60

    package private(set) var historyMinutes: Int
    package private(set) var intervalSeconds: Double
    package private(set) var samples: RingBuffer<TelemetrySample>
    private(set) var sensorSeries: [String: RingBuffer<SensorPoint>] = [:]
    package private(set) var sensorStatistics: [String: SensorStatistics] = [:]
    /// Last discovered sensor metadata; current values must come from the latest snapshot.
    package private(set) var sensorCatalog: [String: TemperatureSensor] = [:]
    package private(set) var temperatureStatistics: SensorStatistics?

    package init(historyMinutes: Int, intervalSeconds: Double) {
        self.historyMinutes = historyMinutes
        self.intervalSeconds = intervalSeconds
        samples = RingBuffer(
            capacity: Self.capacity(historyMinutes: historyMinutes, intervalSeconds: intervalSeconds))
    }

    /// Enough samples to span the whole history window at the given interval.
    static func capacity(historyMinutes: Int, intervalSeconds: Double) -> Int {
        guard historyMinutes > 0, intervalSeconds.isFinite, intervalSeconds > 0 else { return 1 }
        return Int((Double(historyMinutes) * 60 / intervalSeconds).rounded(.up)) + 1
    }

    static func sparklineCapacity(intervalSeconds: Double) -> Int {
        guard intervalSeconds.isFinite, intervalSeconds > 0 else { return 2 }
        return max(2, Int((sparklineDuration / intervalSeconds).rounded(.up)) + 1)
    }

    package var latest: TelemetrySample? { samples.last }

    package mutating func configure(historyMinutes: Int, intervalSeconds: Double) {
        self.historyMinutes = historyMinutes
        self.intervalSeconds = intervalSeconds
        samples.resize(
            to: Self.capacity(historyMinutes: historyMinutes, intervalSeconds: intervalSeconds))
        let capacity = Self.capacity(historyMinutes: historyMinutes, intervalSeconds: intervalSeconds)
        for id in Array(sensorSeries.keys) {
            sensorSeries[id]?.resize(to: capacity)
        }
    }

    package mutating func record(_ snapshot: HardwareSnapshot) {
        let sample = TelemetrySample(snapshot)
        samples.append(sample)
        if let temperature = sample.temperature {
            if temperatureStatistics == nil {
                temperatureStatistics = SensorStatistics(temperature)
            } else {
                temperatureStatistics?.include(temperature)
            }
        }
        let capacity = Self.capacity(historyMinutes: historyMinutes, intervalSeconds: intervalSeconds)
        for sensor in snapshot.sensors where sensor.celsius.isFinite {
            if sensorCatalog[sensor.id] == nil { sensorCatalog[sensor.id] = sensor }
            if sensorStatistics[sensor.id] == nil {
                sensorStatistics[sensor.id] = SensorStatistics(sensor.celsius)
            } else {
                sensorStatistics[sensor.id]?.include(sensor.celsius)
            }
            sensorSeries[sensor.id, default: RingBuffer(capacity: capacity)]
                .append(SensorPoint(date: snapshot.sampledAt, celsius: sensor.celsius))
        }
    }

    /// Samples at or after `cutoff`, oldest first.
    package func samples(since cutoff: Date) -> [TelemetrySample] {
        var low = 0
        var high = samples.count
        while low < high {
            let middle = (low + high) / 2
            if samples[middle].date < cutoff { low = middle + 1 } else { high = middle }
        }
        return Array(samples[low...])
    }

    /// Retained points within the requested window, relative to the most recent sampling tick.
    package func sensorSeries(for id: String, minutes: Int) -> [SensorPoint] {
        guard let end = latest?.date, let points = sensorSeries[id], minutes > 0, historyMinutes > 0 else { return [] }
        let cutoff = end.addingTimeInterval(-Double(min(minutes, historyMinutes)) * 60)
        var low = 0
        var high = points.count
        while low < high {
            let middle = (low + high) / 2
            if points[middle].date < cutoff { low = middle + 1 } else { high = middle }
        }
        let start = low
        high = points.count
        while low < high {
            let middle = (low + high) / 2
            if points[middle].date <= end { low = middle + 1 } else { high = middle }
        }
        return Array(points[start..<low])
    }

    /// A gap-aware series: a missing value or a pause longer than `maximumGap` starts a new segment.
    package static func series(
        _ samples: [TelemetrySample], maximumGap: TimeInterval,
        value: (TelemetrySample) -> Double?
    ) -> [SeriesPoint] {
        var points: [SeriesPoint] = []
        points.reserveCapacity(samples.count)
        var segment = 0
        var previousDate: Date?
        var previousHadValue = false
        for sample in samples {
            defer { previousDate = sample.date }
            guard let current = value(sample), current.isFinite else {
                previousHadValue = false
                continue
            }
            if !points.isEmpty {
                let paused = previousDate.map { sample.date.timeIntervalSince($0) > maximumGap } ?? true
                if !previousHadValue || paused { segment += 1 }
            }
            points.append(SeriesPoint(date: sample.date, value: current, segment: segment))
            previousHadValue = true
        }
        return points
    }

    package static func series(
        _ points: some Sequence<SensorPoint>, since cutoff: Date, maximumGap: TimeInterval
    ) -> [SeriesPoint] {
        var result: [SeriesPoint] = []
        var segment = 0
        var previous: Date?
        for point in points where point.date >= cutoff && point.celsius.isFinite {
            if let previous, point.date.timeIntervalSince(previous) > maximumGap { segment += 1 }
            result.append(SeriesPoint(date: point.date, value: point.celsius, segment: segment))
            previous = point.date
        }
        return result
    }

    /// Averages consecutive points of one segment so a series has about `maximumCount` points.
    package static func downsample(_ points: [SeriesPoint], maximumCount: Int) -> [SeriesPoint] {
        guard maximumCount > 0, points.count > maximumCount else { return points }
        let bucket = Int((Double(points.count) / Double(maximumCount)).rounded(.up))
        var result: [SeriesPoint] = []
        result.reserveCapacity(maximumCount + 8)
        var start = 0
        while start < points.count {
            let segment = points[start].segment
            var end = start
            var valueSum = 0.0
            var timeSum = 0.0
            while end < points.count, end - start < bucket, points[end].segment == segment {
                valueSum += points[end].value
                timeSum += points[end].date.timeIntervalSinceReferenceDate
                end += 1
            }
            let count = Double(end - start)
            result.append(
                SeriesPoint(
                    date: Date(timeIntervalSinceReferenceDate: timeSum / count),
                    value: valueSum / count, segment: segment))
            start = end
        }
        return result
    }
}
