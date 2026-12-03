import HalcyonCore
import HalcyonUI
import SwiftUI

/// 时间范围图表的数据上下文。
struct TelemetryRangeContext {
    let history: TelemetryHistory
    let window: TelemetryChartWindow
    let archived: [TelemetryArchivePoint]
    let fetchesArchive: Bool
    let isLoadingArchive: Bool
    let archiveError: String?
}

/// 按所选时间范围提供内存历史与可用的长期归档。
struct TelemetryRangeReader<Content: View>: View {
    private struct ArchiveDataKey: Equatable {
        let rangeSeconds: Int
        let requested: Bool
        let revision: UInt64
    }

    private struct ArchiveTaskKey: Equatable {
        let data: ArchiveDataKey
        let isActive: Bool

        var fetchesArchive: Bool { data.requested }
    }

    @EnvironmentObject private var model: AppModel
    @ObservedObject var historyUpdates: SampledValue<TelemetryHistory>
    let range: TelemetryRange
    @Environment(\.surfaceIsActive) private var surfaceIsActive
    @State private var archivedPoints: [TelemetryArchivePoint] = []
    @State private var archiveError: String?
    @State private var archiveLoadingKey: ArchiveTaskKey?
    @State private var archivedDataKey: ArchiveDataKey?
    private let content: (TelemetryRangeContext) -> Content

    init(
        historyUpdates: SampledValue<TelemetryHistory>, range: TelemetryRange,
        @ViewBuilder content: @escaping (TelemetryRangeContext) -> Content
    ) {
        self.historyUpdates = historyUpdates
        self.range = range
        self.content = content
    }

    private var shouldReadArchive: Bool {
        range.seconds > historyUpdates.value.historyMinutes * 60
    }

    private var archiveTaskKey: ArchiveTaskKey {
        ArchiveTaskKey(
            data: ArchiveDataKey(
                rangeSeconds: range.seconds,
                requested: shouldReadArchive,
                revision: model.historyArchiveRevision),
            isActive: surfaceIsActive)
    }

    var body: some View {
        let history = historyUpdates.value
        let request = archiveTaskKey
        let window = history.chartWindow(
            range: range, includesArchive: request.fetchesArchive, now: Date())
        let availableArchive = request.fetchesArchive && archivedDataKey == request.data
            ? archivedPoints : []
        let context = TelemetryRangeContext(
            history: history,
            window: window,
            archived: availableArchive,
            fetchesArchive: request.fetchesArchive,
            isLoadingArchive: archiveLoadingKey == request,
            archiveError: request.fetchesArchive && archivedDataKey == request.data
                ? archiveError : nil)

        content(context)
            .task(id: request) {
                await refreshArchive(for: request)
            }
    }

    private func refreshArchive(for key: ArchiveTaskKey) async {
        guard key.fetchesArchive else {
            guard !Task.isCancelled else { return }
            archivedPoints = []
            archiveError = nil
            archiveLoadingKey = nil
            archivedDataKey = key.data
            return
        }
        guard key.isActive else {
            archiveLoadingKey = nil
            return
        }
        if archivedDataKey != key.data {
            archivedPoints = []
            archiveError = nil
            archivedDataKey = key.data
        }

        while !Task.isCancelled {
            let history = historyUpdates.value
            let window = history.chartWindow(
                range: range, includesArchive: true, now: Date())
            if let archiveEnd = window.archiveEnd, archiveEnd > window.start {
                archiveLoadingKey = key
                do {
                    let points = try await model.archivedTelemetry(
                        since: window.start, before: archiveEnd)
                    guard !Task.isCancelled else { return }
                    archivedPoints = points
                    archiveError = nil
                } catch {
                    guard !Task.isCancelled else { return }
                    archivedPoints = []
                    archiveError = error.localizedDescription
                }
                if archiveLoadingKey == key { archiveLoadingKey = nil }
            } else {
                archivedPoints = []
                archiveError = nil
                archiveLoadingKey = nil
            }
            do {
                try await Task.sleep(for: .seconds(60))
            } catch {
                return
            }
        }
    }
}

/// 展示当前时间范围的内存保留与长期归档状态。
struct TelemetryRangeNotes: View {
    let context: TelemetryRangeContext
    let historyLength: HistoryLength

    @ViewBuilder
    var body: some View {
        if context.window.limitedByHistory {
            HistoryLimitNote(historyLength: historyLength)
            Text(String(localized: "超出内存保留范围的时段不在图表中显示。"))
                .monitoringFootnote()
        }
        if context.fetchesArchive,
            context.window.archiveEnd.map({ $0 > context.window.start }) == true
        {
            if let archiveError = context.archiveError {
                Text(String(localized: "无法读取长历史归档：\(archiveError)。当前仍显示内存样本。"))
                    .monitoringFootnote()
            } else if context.isLoadingArchive {
                Text(String(localized: "正在读取长历史归档；归档以分钟或小时聚合，空档保持断线。"))
                    .monitoringFootnote()
            } else if context.archived.isEmpty {
                Text(String(localized: "所选范围内没有可用归档样本；图线只显示内存样本。"))
                    .monitoringFootnote()
            } else {
                Text(String(localized: "长历史归档可用，按分钟或小时聚合；采样空档保持断线，不跨空档连线。"))
                    .monitoringFootnote()
                if let archiveEnd = context.window.archiveEnd {
                    Text(String(localized: "归档与内存交界（内存样本从此处开始）：\(archiveEnd.formatted(date: .abbreviated, time: .shortened))。"))
                        .monitoringFootnote()
                }
            }
        }
    }
}
