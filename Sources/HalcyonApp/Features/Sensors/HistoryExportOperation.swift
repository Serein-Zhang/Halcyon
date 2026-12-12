import Foundation
import HalcyonCore

@MainActor
struct HistoryExportOperation {
    struct Prepared: Sendable {
        fileprivate let data: Data
        let rowCount: Int
        fileprivate var archiveRevision: UInt64? = nil
    }

    static func prepare(
        range: TelemetryHistoryExport.Scope, model: AppModel, fanIDs: [Int]
    ) async throws -> Prepared? {
        let now = Date()
        let revision = model.historyArchiveRevision
        var consultedArchive = false
        var prepared = try await prepare(
            range: range, now: now, memory: model.history.samples, fanIDs: fanIDs
        ) { start, end in
            consultedArchive = true
            do {
                return try await model.archivedTelemetry(since: start, before: end)
            } catch let error as CocoaError where error.code == .fileNoSuchFile {
                // AppModel has no archive location. A missing archive is not a failed export.
                return []
            } catch {
                try Task.checkCancellation()
                throw ExportError.archiveUnreadable
            }
        }
        if consultedArchive {
            guard model.historyArchiveRevision == revision else { throw ExportError.archiveChanged }
            prepared?.archiveRevision = revision
        }
        return prepared
    }

    static func prepare(
        range: TelemetryHistoryExport.Scope, now: Date, memory: RingBuffer<TelemetrySample>,
        fanIDs: [Int], loadArchive: @MainActor (Date, Date) async throws -> [TelemetryArchivePoint]
    ) async throws -> Prepared? {
        let plan = try await makePlan(range: range, memory: memory, now: now)
        try Task.checkCancellation()
        let archived: [TelemetryArchivePoint]
        if let window = plan.archiveWindow {
            archived = try await loadArchive(window.start, window.end)
        } else {
            archived = []
        }
        return try await encode(plan: plan, archived: archived, fanIDs: fanIDs)
    }

    static func save(_ prepared: Prepared, to url: URL, model: AppModel) async throws {
        if let revision = prepared.archiveRevision, model.historyArchiveRevision != revision {
            throw ExportError.archiveChanged
        }
        try await write(prepared, to: url)
    }

    nonisolated static func write(_ prepared: Prepared, to url: URL) async throws {
        try Task.checkCancellation()
        // Cancellation is honored before this commit; never report cancellation after replacing the file.
        try prepared.data.write(to: url, options: .atomic)
    }

    private nonisolated static func makePlan(
        range: TelemetryHistoryExport.Scope, memory: RingBuffer<TelemetrySample>, now: Date
    ) async throws -> TelemetryHistoryExport.Plan {
        try TelemetryHistoryExport.plan(for: range, memory: memory, now: now)
    }

    private nonisolated static func encode(
        plan: TelemetryHistoryExport.Plan, archived: [TelemetryArchivePoint], fanIDs: [Int]
    ) async throws -> Prepared? {
        let rows = try TelemetryHistoryExport.rows(for: plan, archived: archived)
        guard !rows.isEmpty else { return nil }
        let data = try TelemetryCSV.exportHistory(rows, fanIDs: fanIDs)
        return Prepared(data: data, rowCount: rows.count)
    }

    private enum ExportError: LocalizedError {
        case archiveChanged, archiveUnreadable

        var errorDescription: String? {
            switch self {
            case .archiveChanged: String(localized: "长历史归档已更改，请重新导出。")
            case .archiveUnreadable: String(localized: "无法读取长历史归档，未保存 CSV 文件。")
            }
        }
    }
}
