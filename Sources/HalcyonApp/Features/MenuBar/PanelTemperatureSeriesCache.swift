import HalcyonCore
import HalcyonPlatform
import HalcyonUI
import SwiftUI

struct PanelTemperatureSeriesCache {
    private var buffer = PanelTrendPointBuffer(capacity: 2)
    private var configuredUnit: String?
    private var configuredSource: PrimaryTemperatureSource?
    private var configuredInterval: TimeInterval?
    private var bucketSize = 1
    private var bucketCount = 0
    private var bucketMinimum: SeriesPoint?
    private var bucketMaximum: SeriesPoint?
    private var firstPoint: SeriesPoint?
    private var latestPoint: SeriesPoint?
    private var segment = 0
    private var latestSourceDate: Date?
    private var lastSourceHadTemperature = false
    private var isConfigured = false

    var points: [SeriesPoint] {
        var result = buffer.elements
        if let firstPoint, result.first?.date != firstPoint.date {
            result.insert(firstPoint, at: 0)
        }
        if let minimum = bucketMinimum, let maximum = bucketMaximum {
            if minimum.date <= maximum.date {
                if result.last?.date != minimum.date { result.append(minimum) }
                if result.last?.date != maximum.date { result.append(maximum) }
            } else {
                if result.last?.date != maximum.date { result.append(maximum) }
                if result.last?.date != minimum.date { result.append(minimum) }
            }
        } else if let minimum = bucketMinimum {
            if result.last?.date != minimum.date { result.append(minimum) }
        } else if let maximum = bucketMaximum {
            if result.last?.date != maximum.date { result.append(maximum) }
        }
        if let latestPoint, result.last?.date != latestPoint.date {
            result.append(latestPoint)
        }
        return result
    }

    var pointCount: Int {
        var count = buffer.count
        var lastDate = buffer.last?.date ?? firstPoint?.date
        if let firstPoint, buffer.first?.date != firstPoint.date { count += 1 }
        if let minimum = bucketMinimum, let maximum = bucketMaximum {
            if minimum.date <= maximum.date {
                if lastDate != minimum.date { count += 1; lastDate = minimum.date }
                if lastDate != maximum.date { count += 1; lastDate = maximum.date }
            } else {
                if lastDate != maximum.date { count += 1; lastDate = maximum.date }
                if lastDate != minimum.date { count += 1; lastDate = minimum.date }
            }
        } else if let minimum = bucketMinimum {
            if lastDate != minimum.date { count += 1; lastDate = minimum.date }
        } else if let maximum = bucketMaximum {
            if lastDate != maximum.date { count += 1; lastDate = maximum.date }
        }
        if let latestPoint, lastDate != latestPoint.date { count += 1 }
        return count
    }

    var firstPointDate: Date? {
        firstPoint?.date ?? buffer.first?.date ?? bucketMinimum?.date
            ?? bucketMaximum?.date ?? latestPoint?.date
    }

    mutating func update(
        history: TelemetryHistory, unit: TemperatureUnit, maximumPointCount: Int
    ) {
        let maximumPointCount = max(2, maximumPointCount)
        guard let latest = history.latest else {
            reset(
                maximumPointCount: maximumPointCount, unit: unit, source: nil,
                interval: history.intervalSeconds)
            return
        }
        let source = latest.temperatureSource
        let cutoff = latest.date.addingTimeInterval(-30 * 60)
        let mustRebuild = !isConfigured
            || configuredUnit != unit.rawValue
            || configuredSource != source
            || configuredInterval != history.intervalSeconds
            || buffer.capacity != maximumPointCount
            || latestSourceDate.map { $0 > latest.date || $0 < cutoff } == true

        if mustRebuild {
            reset(
                maximumPointCount: maximumPointCount, unit: unit, source: source,
                interval: history.intervalSeconds)
            append(
                history.samples(since: cutoff), source: source, unit: unit,
                interval: history.intervalSeconds)
        } else if let latestSourceDate {
            append(
                history.samples(since: max(cutoff, latestSourceDate)),
                source: source, unit: unit, interval: history.intervalSeconds)
        } else {
            append(
                history.samples(since: cutoff), source: source, unit: unit,
                interval: history.intervalSeconds)
        }
        buffer.removePoints(before: cutoff)
        if let firstPoint, firstPoint.date < cutoff { self.firstPoint = nil }
        if let bucketMinimum, bucketMinimum.date < cutoff { self.bucketMinimum = nil }
        if let bucketMaximum, bucketMaximum.date < cutoff { self.bucketMaximum = nil }
        if let latestPoint, latestPoint.date < cutoff { self.latestPoint = nil }
    }

    private mutating func reset(
        maximumPointCount: Int, unit: TemperatureUnit, source: PrimaryTemperatureSource?,
        interval: TimeInterval
    ) {
        buffer = PanelTrendPointBuffer(capacity: maximumPointCount)
        configuredUnit = unit.rawValue
        configuredSource = source
        configuredInterval = interval
        let safeInterval = interval.isFinite && interval > 0 ? interval : 1
        let estimatedCount = min(30 * 60 / safeInterval + 1, 1_000_000)
        let bucketBudget = max(1, maximumPointCount / 2)
        bucketSize = max(1, Int((estimatedCount / Double(bucketBudget)).rounded(.up)))
        bucketCount = 0
        bucketMinimum = nil
        bucketMaximum = nil
        firstPoint = nil
        latestPoint = nil
        segment = 0
        latestSourceDate = nil
        lastSourceHadTemperature = false
        isConfigured = true
    }

    private mutating func append(
        _ samples: [TelemetrySample], source: PrimaryTemperatureSource, unit: TemperatureUnit,
        interval: TimeInterval
    ) {
        for sample in samples where latestSourceDate.map({ sample.date > $0 }) ?? true {
            append(sample, source: source, unit: unit, interval: interval)
        }
    }

    private mutating func append(
        _ sample: TelemetrySample, source: PrimaryTemperatureSource, unit: TemperatureUnit,
        interval: TimeInterval
    ) {
        let maximumGap = max(interval * 2, 4)
        let gap = latestSourceDate.map {
            sample.date.timeIntervalSince($0) > maximumGap
        } ?? false
        guard sample.temperatureSource == source,
            let celsius = sample.temperature, celsius.isFinite
        else {
            finishBucket(preservingLatest: true)
            latestPoint = nil
            latestSourceDate = sample.date
            lastSourceHadTemperature = false
            return
        }
        let value = unit.value(fromCelsius: celsius)
        guard value.isFinite else {
            finishBucket(preservingLatest: true)
            latestPoint = nil
            latestSourceDate = sample.date
            lastSourceHadTemperature = false
            return
        }
        if !lastSourceHadTemperature || gap {
            if lastSourceHadTemperature { finishBucket(preservingLatest: true) }
            if latestSourceDate != nil { segment += 1 }
        }

        let point = SeriesPoint(date: sample.date, value: value, segment: segment)
        if firstPoint == nil { firstPoint = point }
        latestPoint = point
        if bucketMinimum.map({ value < $0.value }) ?? true { bucketMinimum = point }
        if bucketMaximum.map({ value > $0.value }) ?? true { bucketMaximum = point }
        bucketCount += 1
        if bucketCount >= bucketSize { finishBucket(preservingLatest: false) }
        latestSourceDate = sample.date
        lastSourceHadTemperature = true
    }

    private mutating func finishBucket(preservingLatest: Bool) {
        var lastDate = buffer.last?.date
        if let minimum = bucketMinimum, let maximum = bucketMaximum {
            if minimum.date <= maximum.date {
                if lastDate != minimum.date {
                    buffer.append(minimum)
                    lastDate = minimum.date
                }
                if lastDate != maximum.date {
                    buffer.append(maximum)
                    lastDate = maximum.date
                }
            } else {
                if lastDate != maximum.date {
                    buffer.append(maximum)
                    lastDate = maximum.date
                }
                if lastDate != minimum.date {
                    buffer.append(minimum)
                    lastDate = minimum.date
                }
            }
        } else if let minimum = bucketMinimum {
            if lastDate != minimum.date {
                buffer.append(minimum)
                lastDate = minimum.date
            }
        } else if let maximum = bucketMaximum {
            if lastDate != maximum.date {
                buffer.append(maximum)
                lastDate = maximum.date
            }
        }
        if preservingLatest, let latestPoint, lastDate != latestPoint.date {
            buffer.append(latestPoint)
        }
        bucketCount = 0
        bucketMinimum = nil
        bucketMaximum = nil
    }
}

struct PanelTrendPointBuffer {
    private var storage: [SeriesPoint?]
    private var head = 0
    private(set) var count = 0
    let capacity: Int

    init(capacity: Int) {
        let capacity = max(2, capacity)
        self.capacity = capacity
        storage = Array(repeating: nil, count: capacity)
    }

    var first: SeriesPoint? {
        guard count > 0 else { return nil }
        return storage[head]
    }
    var last: SeriesPoint? {
        guard count > 0 else { return nil }
        return storage[(head + count - 1) % capacity]
    }

    var elements: [SeriesPoint] {
        var result: [SeriesPoint] = []
        result.reserveCapacity(count)
        for offset in 0..<count {
            if let point = storage[(head + offset) % capacity] { result.append(point) }
        }
        return result
    }

    mutating func append(_ point: SeriesPoint) {
        if count < capacity {
            storage[(head + count) % capacity] = point
            count += 1
        } else {
            storage[head] = point
            head = (head + 1) % capacity
        }
    }

    mutating func replaceLast(_ point: SeriesPoint) {
        guard count > 0 else {
            append(point)
            return
        }
        storage[(head + count - 1) % capacity] = point
    }

    mutating func removePoints(before cutoff: Date) {
        while let first, first.date < cutoff {
            storage[head] = nil
            head = (head + 1) % capacity
            count -= 1
        }
    }
}
