import Foundation

/// Complete export rows, independent of the axis windows and sampling limits used by charts.
package enum TelemetryHistoryExport {
    package enum Scope: CaseIterable, Hashable, Sendable {
        case allAvailable, lastHour, lastDay, archiveOnly

        var duration: TimeInterval? {
            switch self {
            case .allAvailable, .archiveOnly: nil
            case .lastHour: 3_600
            case .lastDay: 86_400
            }
        }
    }

    package struct ArchiveWindow: Equatable, Sendable {
        package let start: Date
        package let end: Date
    }

    package struct Row: Sendable {
        package let sample: TelemetrySample
        /// `nil` for a raw sample, otherwise the duration in seconds from the row's bucket start.
        package let aggregateInterval: Int?

        package init(sample: TelemetrySample, aggregateInterval: Int?) {
            self.sample = sample
            self.aggregateInterval = aggregateInterval
        }
    }

    package struct Plan: Sendable {
        package let archiveWindow: ArchiveWindow?
        fileprivate let liveRows: [Row]
    }

    package static func plan(
        for scope: Scope, memory: RingBuffer<TelemetrySample>, now: Date
    ) throws -> Plan {
        try Task.checkCancellation()
        guard now.timeIntervalSince1970.isFinite else {
            return Plan(archiveWindow: nil, liveRows: [])
        }
        let duration = scope.duration
        let start = duration.map { now.addingTimeInterval(-$0) } ?? .distantPast
        var liveByDate: [Date: Row] = [:]
        if scope != .archiveOnly {
            for sample in memory {
                try Task.checkCancellation()
                guard sample.date.timeIntervalSince1970.isFinite,
                    sample.date <= now, duration == nil || sample.date >= start
                else { continue }
                // The FIFO retains insertion order even when the wall clock changed.
                liveByDate[sample.date] = Row(sample: sample, aggregateInterval: nil)
            }
        }
        let liveRows = liveByDate.values.sorted { $0.sample.date < $1.sample.date }
        try Task.checkCancellation()
        let archiveEnd = liveRows.first?.sample.date ?? now
        return Plan(
            archiveWindow: start < archiveEnd ? ArchiveWindow(start: start, end: archiveEnd) : nil,
            liveRows: liveRows)
    }

    package static func rows(for plan: Plan, archived: [TelemetryArchivePoint]) throws -> [Row] {
        try Task.checkCancellation()
        guard let window = plan.archiveWindow, !archived.isEmpty else { return plan.liveRows }
        var archiveByDate: [Date: Row] = [:]
        for point in archived {
            try Task.checkCancellation()
            let date = point.sample.date
            let seconds = point.interval
            guard date.timeIntervalSince1970.isFinite, date >= window.start,
                seconds == 60 || seconds == 3_600,
                date.addingTimeInterval(seconds) <= window.end
            else { continue }
            let interval = Int(seconds)
            // Prefer the finer resolution if both represent the same timestamp.
            if let previousInterval = archiveByDate[date]?.aggregateInterval,
                previousInterval < interval
            { continue }
            archiveByDate[date] = Row(sample: point.sample, aggregateInterval: interval)
        }
        var rows = archiveByDate.values.sorted { $0.sample.date < $1.sample.date }
        // A complete archived bucket ends at or before the first live row. The two sorted
        // segments can be concatenated without sorting them again or dropping any raw rows.
        rows.append(contentsOf: plan.liveRows)
        try Task.checkCancellation()
        return rows
    }
}
