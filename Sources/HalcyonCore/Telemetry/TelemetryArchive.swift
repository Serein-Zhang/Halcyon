import Foundation
import HalcyonPlatform

/// A durable aggregate covering `[sample.date, sample.date + interval)`.
package struct TelemetryArchivePoint: Sendable {
    package let sample: TelemetrySample
    package let interval: TimeInterval

    package init(sample: TelemetrySample, interval: TimeInterval) {
        self.sample = sample
        self.interval = interval
    }
}

/// Optional, local-only long-term telemetry. Only closed UTC-aligned buckets are written.
package actor TelemetryArchive {
    package static let directory: URL? = FileManager.default.urls(
        for: .applicationSupportDirectory, in: .userDomainMask
    ).first?.appendingPathComponent("Halcyon", isDirectory: true)
        .appendingPathComponent("TelemetryArchive", isDirectory: true)

    private static let maximumDirectoryBytes = 16 * 1024 * 1024
    package static let maximumBucketBytes = 1024 * 1024
    // Keep up to one extra hour of minute buckets to align the resolution boundary.
    fileprivate static let minuteRetention = 25 * 60
    fileprivate static let hourRetention = 365 * 24
    private static let secondsPerDay: TimeInterval = 24 * 60 * 60

    private let directory: URL
    private let fileManager = FileManager.default
    private let trashItem: @Sendable (URL) throws -> Void
    private var activeMinute: TelemetryArchiveBucket?
    private var lastRecordedDate: Date?
    private var minuteBuckets: [Int: TelemetryArchiveBucket] = [:]
    private var hourBuckets: [Int: TelemetryArchiveBucket] = [:]
    private var cacheLoaded = false
    private var storageFailed = false
    private var cleared = false

    package init(
        directory: URL,
        trashItem: @escaping @Sendable (URL) throws -> Void = { url in
            try FileManager.default.trashItem(at: url, resultingItemURL: nil)
        }
    ) {
        self.directory = directory
        self.trashItem = trashItem
    }

    /// Completed buckets are persisted on the next sample after their boundary. Each completed
    /// minute also contributes once to its hourly aggregate; gaps do not create synthetic buckets.
    @discardableResult
    package func record(_ sample: TelemetrySample) -> TelemetryArchiveSaveStatus {
        guard !cleared else { return .ready }
        guard !storageFailed else { return .failed }
        guard sample.date.timeIntervalSince1970.isFinite,
            let minuteIndex = Self.bucketIndex(for: sample.date, interval: .minute)
        else { return .ready }
        if let lastRecordedDate, sample.date < lastRecordedDate { return .ready }
        lastRecordedDate = sample.date

        if let activeMinute, activeMinute.index != minuteIndex {
            do {
                let minuteStart = Date(timeIntervalSince1970: activeMinute.startSeconds)
                guard let hourIndex = Self.bucketIndex(for: minuteStart, interval: .hour) else {
                    throw TelemetryArchiveFailure.corruptData
                }
                var hourContribution = TelemetryArchiveBucket(index: hourIndex, resolution: .hour)
                hourContribution.merge(activeMinute)
                try persist(hourContribution)
                try persist(activeMinute)
                self.activeMinute = nil
            } catch {
                storageFailed = true
                return .failed
            }
        }

        if activeMinute == nil {
            activeMinute = TelemetryArchiveBucket(index: minuteIndex, resolution: .minute)
        }
        activeMinute?.include(sample)
        return .ready
    }

    /// Returns complete buckets in `[cutoff, end)`, oldest first. A bucket crossing either query
    /// boundary is excluded so archived aggregates never overlap raw in-memory history.
    package func samples(
        since cutoff: Date, before end: Date, now: Date = Date()
    ) throws -> [TelemetryArchivePoint] {
        try Task.checkCancellation()
        guard !cleared else { return [] }
        guard !storageFailed else { throw TelemetryArchiveFailure.storageUnavailable }
        let cutoffSeconds = cutoff.timeIntervalSince1970
        let endSeconds = end.timeIntervalSince1970
        let nowSeconds = now.timeIntervalSince1970
        guard cutoffSeconds.isFinite, endSeconds.isFinite, nowSeconds.isFinite,
            cutoffSeconds < endSeconds
        else { return [] }

        try loadCacheIfNeeded()

        let hourInterval = ArchiveResolution.hour.interval
        let minuteBoundary = floor((nowSeconds - Self.secondsPerDay) / hourInterval) * hourInterval
        let oldestRetainedHour = nowSeconds - 365 * Self.secondsPerDay
        let minuteLowerBound = max(cutoffSeconds, minuteBoundary)
        let minuteUpperBound = min(endSeconds, nowSeconds)
        let hourLowerBound = max(cutoffSeconds, oldestRetainedHour)
        let hourUpperBound = min(endSeconds, minuteBoundary)
        var points: [TelemetryArchivePoint] = []
        points.reserveCapacity(minuteBuckets.count + hourBuckets.count)

        for bucket in hourBuckets.values {
            try Task.checkCancellation()
            let start = bucket.startSeconds
            let bucketEnd = start + bucket.resolution.interval
            guard start >= hourLowerBound, bucketEnd <= hourUpperBound else { continue }
            points.append(
                TelemetryArchivePoint(sample: bucket.sample, interval: bucket.resolution.interval))
        }
        for bucket in minuteBuckets.values {
            try Task.checkCancellation()
            let start = bucket.startSeconds
            let bucketEnd = start + bucket.resolution.interval
            guard start >= minuteLowerBound, bucketEnd <= minuteUpperBound else { continue }
            points.append(
                TelemetryArchivePoint(sample: bucket.sample, interval: bucket.resolution.interval))
        }
        points.sort {
            if $0.sample.date != $1.sample.date { return $0.sample.date < $1.sample.date }
            return $0.interval < $1.interval
        }
        try Task.checkCancellation()
        return points
    }

    /// Moves this archive's directory to the user's Trash. On success this actor is inert, so a
    /// later stray record call cannot recreate data after the user cleared history. Missing paths
    /// mean there is no removable archive; every other failure leaves this actor intact for a
    /// later attempt.
    package func moveToTrash() throws -> TelemetryArchiveClearResult {
        guard !cleared else { return .noData }
        let result: TelemetryArchiveClearResult
        do {
            try trashItem(directory)
            result = .movedToTrash
        } catch {
            guard Self.isMissingItem(error) else { throw error }
            result = .noData
        }
        activeMinute = nil
        minuteBuckets.removeAll(keepingCapacity: false)
        hourBuckets.removeAll(keepingCapacity: false)
        cacheLoaded = true
        storageFailed = false
        cleared = true
        return result
    }

    private func persist(_ bucket: TelemetryArchiveBucket) throws {
        try fileManager.createDirectory(at: directory, withIntermediateDirectories: true)
        let target = Self.fileURL(for: bucket, in: directory)
        var valueToWrite = bucket

        if let previous = try Self.existingBucket(at: target) {
            guard previous.slot == bucket.slot, previous.resolution == bucket.resolution else {
                throw TelemetryArchiveFailure.corruptData
            }
            if previous.index == bucket.index {
                valueToWrite = previous
                valueToWrite.merge(bucket)
            }
        }

        let encoder = PropertyListEncoder()
        encoder.outputFormat = .binary
        let data = try encoder.encode(valueToWrite)
        let existingBytes = try directoryFileBytes(excluding: target)
        guard data.count <= Self.maximumBucketBytes,
            data.count <= Self.maximumDirectoryBytes - existingBytes
        else { throw TelemetryArchiveFailure.capacityExceeded }

        try data.write(to: target, options: .atomic)
        if cacheLoaded {
            switch bucket.resolution {
            case .minute: minuteBuckets[bucket.slot] = valueToWrite
            case .hour: hourBuckets[bucket.slot] = valueToWrite
            }
        }
    }

    private static func existingBucket(at url: URL) throws -> TelemetryArchiveBucket? {
        let values: URLResourceValues
        do {
            values = try url.resourceValues(
                forKeys: [.fileSizeKey, .isRegularFileKey, .isSymbolicLinkKey])
        } catch {
            if isMissingItem(error) { return nil }
            throw error
        }
        guard values.isRegularFile == true, values.isSymbolicLink != true else {
            throw TelemetryArchiveFailure.corruptData
        }
        return try decodeBucket(at: url)
    }

    private func directoryFileBytes(excluding target: URL) throws -> Int {
        let files = try fileManager.contentsOfDirectory(
            at: directory, includingPropertiesForKeys: [.fileSizeKey, .isRegularFileKey])
        var total = 0
        for file in files where file != target {
            let values = try file.resourceValues(forKeys: [.fileSizeKey, .isRegularFileKey])
            guard values.isRegularFile == true, let fileSize = values.fileSize, fileSize >= 0,
                fileSize <= Self.maximumDirectoryBytes - total
            else { throw TelemetryArchiveFailure.capacityExceeded }
            total += fileSize
        }
        return total
    }

    private func loadCacheIfNeeded() throws {
        guard !cacheLoaded else { return }
        let files: [URL]
        do {
            files = try fileManager.contentsOfDirectory(
                at: directory, includingPropertiesForKeys: nil)
        } catch {
            if Self.isMissingItem(error) {
                cacheLoaded = true
                return
            }
            throw error
        }

        // Commit only a complete cache, so a canceled or failed read leaves no partial snapshot.
        var minutes: [Int: TelemetryArchiveBucket] = [:]
        var hours: [Int: TelemetryArchiveBucket] = [:]
        for file in files {
            try Task.checkCancellation()
            guard let bucket = try Self.decodeRecognizedBucket(at: file) else { continue }
            switch bucket.resolution {
            case .minute: minutes[bucket.slot] = bucket
            case .hour: hours[bucket.slot] = bucket
            }
        }
        try Task.checkCancellation()
        minuteBuckets = minutes
        hourBuckets = hours
        cacheLoaded = true
    }

    private static func decodeRecognizedBucket(at url: URL) throws -> TelemetryArchiveBucket? {
        let name = url.lastPathComponent
        guard name.hasPrefix("minute-") || name.hasPrefix("hour-"), name.hasSuffix(".plist") else {
            return nil
        }
        return try decodeBucket(at: url)
    }

    private static func decodeBucket(at url: URL) throws -> TelemetryArchiveBucket {
        do {
            let values = try url.resourceValues(
                forKeys: [.fileSizeKey, .isRegularFileKey, .isSymbolicLinkKey])
            guard values.isRegularFile == true, values.isSymbolicLink != true,
                let fileSize = values.fileSize, fileSize >= 0,
                fileSize <= maximumBucketBytes
            else { throw TelemetryArchiveFailure.corruptData }

            let handle = try FileHandle(forReadingFrom: url)
            defer { try? handle.close() }
            var data = Data()
            data.reserveCapacity(fileSize)
            while true {
                let remaining = maximumBucketBytes + 1 - data.count
                guard remaining > 0 else { throw TelemetryArchiveFailure.corruptData }
                let readSize = min(64 * 1024, remaining)
                guard let chunk = try handle.read(upToCount: readSize), !chunk.isEmpty else { break }
                guard chunk.count <= maximumBucketBytes - data.count else {
                    throw TelemetryArchiveFailure.corruptData
                }
                data.append(chunk)
            }
            guard data.count == fileSize else { throw TelemetryArchiveFailure.corruptData }

            let bucket = try PropertyListDecoder().decode(TelemetryArchiveBucket.self, from: data)
            guard bucket.index == Int64(exactly: floor(bucket.startSeconds / bucket.resolution.interval)),
                url == fileURL(for: bucket, in: url.deletingLastPathComponent())
            else { throw TelemetryArchiveFailure.corruptData }
            return bucket
        } catch let error as TelemetryArchiveFailure {
            throw error
        } catch {
            throw TelemetryArchiveFailure.corruptData
        }
    }

    private static func fileURL(for bucket: TelemetryArchiveBucket, in directory: URL) -> URL {
        let prefix = bucket.resolution == .minute ? "minute" : "hour"
        return directory.appendingPathComponent(String(format: "%@-%04d.plist", prefix, bucket.slot))
    }

    private static func bucketIndex(for date: Date, interval: ArchiveResolution) -> Int64? {
        let value = floor(date.timeIntervalSince1970 / interval.seconds)
        guard value.isFinite, value >= Double(Int64.min), value < Double(Int64.max) else {
            return nil
        }
        return Int64(value)
    }

    private static func isMissingItem(_ error: Error) -> Bool {
        let value = error as NSError
        return
            (value.domain == NSCocoaErrorDomain
            && (value.code == CocoaError.fileReadNoSuchFile.rawValue
                || value.code == CocoaError.fileNoSuchFile.rawValue))
            || (value.domain == NSPOSIXErrorDomain && value.code == POSIXErrorCode.ENOENT.rawValue)
    }
}

private enum ArchiveResolution: String, Codable, Sendable {
    case minute
    case hour

    var seconds: TimeInterval { interval }
    var interval: TimeInterval {
        switch self {
        case .minute: 60
        case .hour: 60 * 60
        }
    }
    var retention: Int {
        switch self {
        case .minute: TelemetryArchive.minuteRetention
        case .hour: TelemetryArchive.hourRetention
        }
    }
}

private struct MetricAggregate: Codable, Sendable {
    private(set) var sum: Double = 0
    private(set) var count: UInt64 = 0

    mutating func include(_ value: Double?) {
        guard let value, value.isFinite, count < UInt64.max else { return }
        let next = sum + value
        guard next.isFinite else { return }
        sum = next
        count += 1
    }

    mutating func merge(_ other: Self) {
        guard other.count > 0, count <= UInt64.max - other.count else { return }
        let next = sum + other.sum
        guard next.isFinite else { return }
        sum = next
        count += other.count
    }

    var average: Double? {
        guard count > 0 else { return nil }
        let value = sum / Double(count)
        return value.isFinite ? value : nil
    }
}

private struct TelemetryArchiveBucket: Codable, Sendable {
    let index: Int64
    let resolution: ArchiveResolution
    private(set) var temperature = MetricAggregate()
    private(set) var temperatureSource: PrimaryTemperatureSource?
    private(set) var mixedTemperatureSources = false
    private(set) var fanRPM: [Int: MetricAggregate] = [:]
    private(set) var systemWatts = MetricAggregate()
    private(set) var adapterWatts = MetricAggregate()
    private(set) var cpuUsage = MetricAggregate()
    private(set) var batteryWatts = MetricAggregate()
    private(set) var batteryPercent = MetricAggregate()
    private(set) var memoryUsedFraction = MetricAggregate()
    private(set) var gpuPercent = MetricAggregate()
    private(set) var networkDownloadBytesPerSecond = MetricAggregate()
    private(set) var networkUploadBytesPerSecond = MetricAggregate()
    private(set) var diskReadBytesPerSecond = MetricAggregate()
    private(set) var diskWriteBytesPerSecond = MetricAggregate()

    var startSeconds: TimeInterval { Double(index) * resolution.interval }

    /// A circular slot bounds both the number of files and the in-memory cache.
    var slot: Int {
        let retention = Int64(resolution.retention)
        let remainder = index % retention
        return Int(remainder >= 0 ? remainder : remainder + retention)
    }

    mutating func include(_ sample: TelemetrySample) {
        includeTemperature(sample.temperature, source: sample.temperatureSource)
        for (fanID, rpm) in sample.fanRPM {
            fanRPM[fanID, default: MetricAggregate()].include(rpm)
        }
        systemWatts.include(sample.systemWatts)
        adapterWatts.include(sample.adapterWatts)
        cpuUsage.include(sample.cpuUsage)
        batteryWatts.include(sample.batteryWatts)
        batteryPercent.include(sample.batteryPercent)
        memoryUsedFraction.include(sample.memoryUsedFraction)
        gpuPercent.include(sample.gpuPercent)
        networkDownloadBytesPerSecond.include(sample.networkDownloadBytesPerSecond)
        networkUploadBytesPerSecond.include(sample.networkUploadBytesPerSecond)
        diskReadBytesPerSecond.include(sample.diskReadBytesPerSecond)
        diskWriteBytesPerSecond.include(sample.diskWriteBytesPerSecond)
    }

    /// Combines the metrics only: callers pair matching slots or add a minute to its containing hour.
    mutating func merge(_ other: Self) {
        if !mixedTemperatureSources {
            if other.mixedTemperatureSources {
                discardTemperature()
                mixedTemperatureSources = true
            } else if let otherSource = other.temperatureSource {
                if let temperatureSource, temperatureSource.rawValue != otherSource.rawValue {
                    discardTemperature()
                    mixedTemperatureSources = true
                } else {
                    temperatureSource = otherSource
                    temperature.merge(other.temperature)
                }
            }
        }
        for (fanID, metric) in other.fanRPM {
            fanRPM[fanID, default: MetricAggregate()].merge(metric)
        }
        systemWatts.merge(other.systemWatts)
        adapterWatts.merge(other.adapterWatts)
        cpuUsage.merge(other.cpuUsage)
        batteryWatts.merge(other.batteryWatts)
        batteryPercent.merge(other.batteryPercent)
        memoryUsedFraction.merge(other.memoryUsedFraction)
        gpuPercent.merge(other.gpuPercent)
        networkDownloadBytesPerSecond.merge(other.networkDownloadBytesPerSecond)
        networkUploadBytesPerSecond.merge(other.networkUploadBytesPerSecond)
        diskReadBytesPerSecond.merge(other.diskReadBytesPerSecond)
        diskWriteBytesPerSecond.merge(other.diskWriteBytesPerSecond)
    }

    var sample: TelemetrySample {
        TelemetrySample(
            date: Date(timeIntervalSince1970: startSeconds),
            temperature: mixedTemperatureSources ? nil : temperature.average,
            fanRPM: fanRPM.compactMapValues(\.average),
            systemWatts: systemWatts.average,
            adapterWatts: adapterWatts.average,
            cpuUsage: cpuUsage.average,
            batteryWatts: batteryWatts.average,
            batteryPercent: batteryPercent.average,
            memoryUsedFraction: memoryUsedFraction.average,
            gpuPercent: gpuPercent.average,
            networkDownloadBytesPerSecond: networkDownloadBytesPerSecond.average,
            networkUploadBytesPerSecond: networkUploadBytesPerSecond.average,
            diskReadBytesPerSecond: diskReadBytesPerSecond.average,
            diskWriteBytesPerSecond: diskWriteBytesPerSecond.average,
            temperatureSource: temperatureSource ?? .chipMaximum)
    }

    private mutating func includeTemperature(_ value: Double?, source: PrimaryTemperatureSource) {
        guard let value, value.isFinite, !mixedTemperatureSources else { return }
        if let temperatureSource, temperatureSource.rawValue != source.rawValue {
            discardTemperature()
            mixedTemperatureSources = true
        } else {
            temperatureSource = source
            temperature.include(value)
        }
    }

    private mutating func discardTemperature() {
        temperature = MetricAggregate()
        temperatureSource = nil
    }
}

package enum TelemetryArchiveClearResult: Equatable, Sendable {
    case noData
    case movedToTrash
}

package enum TelemetryArchiveSaveStatus: Equatable, Sendable {
    case ready
    case failed
}

private enum TelemetryArchiveFailure: Error {
    case storageUnavailable
    case capacityExceeded
    case corruptData
}
