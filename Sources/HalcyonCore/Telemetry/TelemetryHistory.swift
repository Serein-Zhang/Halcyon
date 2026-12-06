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
        storage = Array(suffix(newCapacity))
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
    package let temperatureSource: PrimaryTemperatureSource
    package let fixedTemperature: Double?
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
        diskReadBytesPerSecond: Double? = nil, diskWriteBytesPerSecond: Double? = nil,
        temperatureSource: PrimaryTemperatureSource = .chipMaximum,
        fixedTemperature: Double? = nil
    ) {
        self.date = date
        self.temperatureSource = temperatureSource
        self.fixedTemperature = fixedTemperature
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
            temperature: snapshot.primaryTemperature.flatMap { $0.celsius.isFinite ? $0.celsius : nil },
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
            diskWriteBytesPerSecond: valid(system?.diskWriteBytesPerSecond),
            temperatureSource: snapshot.primaryTemperatureSource,
            fixedTemperature: snapshot.temperature.flatMap { $0.celsius.isFinite ? $0.celsius : nil })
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

/// The latest source sample, separate from the plotted points.
package struct SeriesLatestSample: Equatable, Sendable {
    package let date: Date
    package let value: Double?

    package init(date: Date, value: Double?) {
        self.date = date
        self.value = value.flatMap { $0.isFinite ? $0 : nil }
    }
}

/// A plotted value. Points in different segments are separated by a gap and never joined.
package struct SeriesPoint: Equatable, Sendable, Identifiable {
    package let date: Date
    package let value: Double
    package let segment: Int
    package let latestSample: SeriesLatestSample?

    package var id: Date { date }

    package init(
        date: Date, value: Double, segment: Int, latestSample: SeriesLatestSample? = nil
    ) {
        self.date = date
        self.value = value
        self.segment = segment
        self.latestSample = latestSample
    }

    package func withLatestSample(_ latestSample: SeriesLatestSample?) -> Self {
        Self(date: date, value: value, segment: segment, latestSample: latestSample)
    }
    package func mapValue(_ transform: (Double) -> Double) -> Self {
        let latestSample = latestSample.map {
            SeriesLatestSample(date: $0.date, value: $0.value.map(transform))
        }
        return Self(
            date: date, value: transform(value), segment: segment, latestSample: latestSample)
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
    private var temperatureStatisticsBySource: [String: SensorStatistics] = [:]
    private var lastSensorSeriesPrune: Date?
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
        let temperatureSourceKey = sample.temperatureSource.rawValue
        if let temperature = sample.temperature {
            if temperatureStatisticsBySource[temperatureSourceKey] == nil {
                temperatureStatisticsBySource[temperatureSourceKey] = SensorStatistics(temperature)
            } else {
                temperatureStatisticsBySource[temperatureSourceKey]?.include(temperature)
            }
        }
        temperatureStatistics = temperatureStatisticsBySource[temperatureSourceKey]
        if lastSensorSeriesPrune.map({ snapshot.sampledAt.timeIntervalSince($0) >= 60 }) ?? true {
            let cutoff = snapshot.sampledAt.addingTimeInterval(-Double(max(0, historyMinutes)) * 60)
            var expiredIDs: [String] = []
            for (id, points) in sensorSeries {
                if let latest = points.last, latest.date < cutoff { expiredIDs.append(id) }
            }
            for id in expiredIDs { sensorSeries.removeValue(forKey: id) }
            lastSensorSeriesPrune = snapshot.sampledAt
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
    package func chartWindow(
        range: TelemetryRange, includesArchive: Bool = false, now: Date = Date()
    ) -> TelemetryChartWindow {
        let end = latest?.date ?? now
        let requestedStart = end.addingTimeInterval(-Double(range.seconds))
        let retainedDuration = Double(max(0, historyMinutes)) * 60
        let retainedStart = end.addingTimeInterval(-retainedDuration)
        let start = includesArchive ? requestedStart : max(requestedStart, retainedStart)
        let limitedByHistory = !includesArchive && requestedStart < retainedStart
        let displayedSeconds = max(0, Int(end.timeIntervalSince(start).rounded()))
        return TelemetryChartWindow(
            start: start, end: end, limitedByHistory: limitedByHistory,
            archiveEnd: includesArchive ? (samples.first?.date ?? end) : nil,
            startLabel: TelemetryRange.startLabel(forSeconds: displayedSeconds))
    }

    package func chartSeries(
        in window: TelemetryChartWindow, archived: [TelemetryArchivePoint] = [],
        maximumCount: Int = 240, value: (TelemetrySample) -> Double?
    ) -> [SeriesPoint] {
        guard maximumCount > 0 else { return [] }

        struct Candidate {
            let sample: TelemetrySample
            let date: Date
            let boundsStart: Date
            let boundsEnd: Date
            let resolution: TimeInterval
        }

        let memoryResolution = intervalSeconds.isFinite && intervalSeconds > 0 ? intervalSeconds : 1
        var archiveIndex = 0
        if window.archiveEnd != nil {
            var low = 0
            var high = archived.count
            while low < high {
                let middle = (low + high) / 2
                if archived[middle].sample.date < window.start { low = middle + 1 } else { high = middle }
            }
            archiveIndex = low
        }
        func nextArchivedCandidate() -> Candidate? {
            guard let archiveEnd = window.archiveEnd else { return nil }
            while archiveIndex < archived.count {
                let point = archived[archiveIndex]
                archiveIndex += 1
                let bucketStart = point.sample.date
                if bucketStart >= archiveEnd || bucketStart > window.end { return nil }
                let interval = point.interval
                guard interval.isFinite, interval >= 0 else { continue }
                let bucketEnd = bucketStart.addingTimeInterval(interval)
                guard bucketStart >= window.start, bucketEnd <= archiveEnd,
                    bucketEnd <= window.end else { continue }
                return Candidate(
                    sample: point.sample,
                    date: interval > 0 ? bucketStart.addingTimeInterval(interval / 2) : bucketStart,
                    boundsStart: bucketStart, boundsEnd: bucketEnd,
                    resolution: interval > 0 ? interval : memoryResolution)
            }
            return nil
        }

        let memoryStartDate = max(window.start, window.archiveEnd ?? window.start)
        var low = 0
        var high = samples.count
        while low < high {
            let middle = (low + high) / 2
            if samples[middle].date < memoryStartDate { low = middle + 1 } else { high = middle }
        }
        let memoryStart = low
        low = memoryStart
        high = samples.count
        while low < high {
            let middle = (low + high) / 2
            if samples[middle].date <= window.end { low = middle + 1 } else { high = middle }
        }
        let memoryEnd = low

        var points: [SeriesPoint] = []
        let archiveCapacity = window.archiveEnd == nil ? 0 : archived.count
        points.reserveCapacity(archiveCapacity + memoryEnd - memoryStart)
        var segment = 0
        var previous: Candidate?
        var previousHadValue = false
        var lastCoordinate: Date?
        var latestSample: SeriesLatestSample?
        func consume(_ candidate: Candidate) {
            guard candidate.date != lastCoordinate else { return }
            lastCoordinate = candidate.date
            let candidateValue = value(candidate.sample)
            latestSample = SeriesLatestSample(date: candidate.date, value: candidateValue)
            guard let currentValue = candidateValue, currentValue.isFinite else {
                previous = candidate
                previousHadValue = false
                return
            }
            if !points.isEmpty {
                if !previousHadValue {
                    segment += 1
                } else if let previous {
                    let gap = candidate.boundsStart.timeIntervalSince(previous.boundsEnd)
                    if gap > max(candidate.resolution, previous.resolution) * 2 {
                        segment += 1
                    }
                }
            }
            points.append(SeriesPoint(date: candidate.date, value: currentValue, segment: segment))
            previous = candidate
            previousHadValue = true
        }

        var archiveCandidate = nextArchivedCandidate()
        var memoryIndex = memoryStart
        while archiveCandidate != nil || memoryIndex < memoryEnd {
            if let candidate = archiveCandidate, memoryIndex < memoryEnd,
                samples[memoryIndex].date > candidate.date
            {
                consume(candidate)
                archiveCandidate = nextArchivedCandidate()
            } else if memoryIndex < memoryEnd {
                let sample = samples[memoryIndex]
                memoryIndex += 1
                consume(
                    Candidate(
                        sample: sample, date: sample.date, boundsStart: sample.date,
                        boundsEnd: sample.date, resolution: memoryResolution))
            } else if let candidate = archiveCandidate {
                consume(candidate)
                archiveCandidate = nextArchivedCandidate()
            }
        }
        var result = Self.boundedDownsample(points, maximumCount: maximumCount)
        if let latestSample, let lastIndex = result.indices.last {
            result[lastIndex] = result[lastIndex].withLatestSample(latestSample)
        }
        return result
    }
    package func primaryTemperatureSeries(
        in window: TelemetryChartWindow, archived: [TelemetryArchivePoint] = [],
        source: PrimaryTemperatureSource, maximumCount: Int = 240
    ) -> [SeriesPoint] {
        chartSeries(in: window, archived: archived, maximumCount: maximumCount) {
            $0.temperatureSource == source ? $0.temperature : nil
        }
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
        var latestSample: SeriesLatestSample?
        for sample in samples {
            defer { previousDate = sample.date }
            let sampleValue = value(sample)
            latestSample = SeriesLatestSample(date: sample.date, value: sampleValue)
            guard let current = sampleValue, current.isFinite else {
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
        if let latestSample, let lastIndex = points.indices.last {
            points[lastIndex] = points[lastIndex].withLatestSample(latestSample)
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
        if let latestSample = points.last?.latestSample, let lastIndex = result.indices.last {
            result[lastIndex] = result[lastIndex].withLatestSample(latestSample)
        }
        return result
    }

    private static func boundedDownsample(
        _ points: [SeriesPoint], maximumCount: Int
    ) -> [SeriesPoint] {
        guard maximumCount > 0 else { return [] }
        guard points.count > maximumCount else { return points }

        struct SegmentSpan {
            let start: Int
            let end: Int
            var count: Int { end - start }
        }

        var spans: [SegmentSpan] = []
        var start = 0
        while start < points.count {
            var end = start + 1
            while end < points.count, points[end].segment == points[start].segment {
                end += 1
            }
            spans.append(SegmentSpan(start: start, end: end))
            start = end
        }

        if spans.count > maximumCount {
            let selected = spans.enumerated()
                .sorted { lhs, rhs in
                    if lhs.element.count != rhs.element.count {
                        return lhs.element.count > rhs.element.count
                    }
                    return lhs.element.start < rhs.element.start
                }
                .prefix(maximumCount)
                .map { $0.element }
                .sorted { $0.start < $1.start }
            return selected.map { span in
                let point = points[span.start]
                return SeriesPoint(date: point.date, value: point.value, segment: point.segment)
            }
        }

        var quotas = Array(repeating: 1, count: spans.count)
        var remaining = maximumCount - spans.count
        while remaining > 0 {
            var bestIndex: Int?
            var bestPriority = 0.0
            for index in spans.indices where quotas[index] < spans[index].count {
                let priority = Double(spans[index].count) / Double(quotas[index] + 1)
                if priority > bestPriority {
                    bestIndex = index
                    bestPriority = priority
                }
            }
            guard let bestIndex else { break }
            quotas[bestIndex] += 1
            remaining -= 1
        }

        var result: [SeriesPoint] = []
        result.reserveCapacity(maximumCount)
        for (spanIndex, span) in spans.enumerated() {
            let bucketCount = quotas[spanIndex]
            for bucketIndex in 0..<bucketCount {
                let bucketStart = span.start + bucketIndex * span.count / bucketCount
                let bucketEnd = span.start + (bucketIndex + 1) * span.count / bucketCount
                var valueSum = 0.0
                var timeSum = 0.0
                for point in points[bucketStart..<bucketEnd] {
                    valueSum += point.value
                    timeSum += point.date.timeIntervalSinceReferenceDate
                }
                let count = Double(bucketEnd - bucketStart)
                result.append(
                    SeriesPoint(
                        date: Date(timeIntervalSinceReferenceDate: timeSum / count),
                        value: valueSum / count, segment: points[bucketStart].segment))
            }
        }
        return result
    }
}
