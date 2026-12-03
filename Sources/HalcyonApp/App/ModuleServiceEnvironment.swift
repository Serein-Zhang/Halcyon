import HalcyonCore
import HalcyonUI
import HalcyonPlatform
import SwiftUI

/// A deliberate non-filesystem fallback for previews and tests.
final class UnavailableSweepService: SweepService {
    var availability: ModuleBackendAvailability {
        .unavailable(reason: String(localized: "后端尚未接入"))
    }

    func scan(_ scope: SweepScope) -> AsyncThrowingStream<SweepScanEvent, Error> {
        AsyncThrowingStream { $0.finish(throwing: ModuleServiceError.unavailable) }
    }

    func prepareSelection(scanID: UUID, paths: Set<URL>) async throws -> SweepSelection {
        throw ModuleServiceError.unavailable
    }

    func prepareDirectDeletion(_ selection: SweepSelection) async throws -> SweepConfirmation {
        throw ModuleServiceError.unavailable
    }

    func clean(_ selection: SweepSelection, using method: SweepCleanupMethod) throws -> SweepBatch {
        throw ModuleServiceError.unavailable
    }

    func undo(_ receipt: SweepUndoReceipt) throws -> SweepBatch {
        throw ModuleServiceError.unavailable
    }
}

final class UnavailableDailyToolsService: DailyToolsService {
    var availability: ModuleBackendAvailability {
        .unavailable(reason: String(localized: "后端尚未接入"))
    }

    var states: AsyncStream<[DailyTool: DailyToolState]> {
        AsyncStream { continuation in
            continuation.yield(Dictionary(uniqueKeysWithValues: DailyTool.allCases.map {
                ($0, .unavailable(reason: String(localized: "后端尚未接入")))
            }))
            continuation.finish()
        }
    }

    func activate(_ effect: DailyToolEffect, until: Date?) async throws {
        throw ModuleServiceError.unavailable
    }

    func deactivate(_ tool: DailyTool) async throws {
        throw ModuleServiceError.unavailable
    }

    var actionProgress: DailyToolActionProgress { DailyToolActionProgress() }

    func actionAvailability(_ action: DailyToolAction) -> DailyToolActionAvailability {
        .unavailable(reason: String(localized: "后端尚未接入"))
    }

    func perform(_ request: DailyToolActionRequest) async throws -> DailyToolActionResult {
        throw ModuleServiceError.unavailable
    }
}

private struct SweepServiceKey: EnvironmentKey {
    static let defaultValue: any SweepService = UnavailableSweepService()
}

private struct DailyToolsServiceKey: EnvironmentKey {
    static let defaultValue: any DailyToolsService = UnavailableDailyToolsService()
}

extension EnvironmentValues {
    var sweepService: any SweepService {
        get { self[SweepServiceKey.self] }
        set { self[SweepServiceKey.self] = newValue }
    }

    var dailyToolsService: any DailyToolsService {
        get { self[DailyToolsServiceKey.self] }
        set { self[DailyToolsServiceKey.self] = newValue }
    }
}

extension ModuleBackendAvailability {
    var statusTitle: String {
        switch self {
        case .unavailable: String(localized: "后端未接入")
        case .needsPermission: String(localized: "需要权限")
        case .ready: String(localized: "就绪")
        }
    }

    var statusDetail: String {
        switch self {
        case .unavailable(let reason): reason
        case .needsPermission(let detail): detail
        case .ready: String(localized: "后端已就绪，操作仅在你主动发起时执行。")
        }
    }

    var statusColor: Color {
        switch self {
        case .needsPermission: DesignTokens.Colors.statusAttention
        case .unavailable, .ready: DesignTokens.Colors.textSecondary
        }
    }
}

struct SweepBackendBadge: View {
    @Environment(\.sweepService) private var service

    var body: some View {
        StatusCapsule(title: service.availability.statusTitle, color: service.availability.statusColor)
            .help(service.availability.statusDetail)
            .accessibilityLabel(service.availability.statusTitle)
            .accessibilityValue(service.availability.statusDetail)
    }
}

struct DailyToolsBackendBadge: View {
    @Environment(\.dailyToolsService) private var service
    @StateObject private var model = DailyToolsViewModel()

    var body: some View {
        StatusCapsule(title: title, color: DesignTokens.Colors.textSecondary)
            .task { await model.observe(service) }
    }

    private var title: String {
        if model.observationError != nil { return String(localized: "状态不可用") }
        if service.availability != .ready { return service.availability.statusTitle }
        guard DailyTool.allCases.allSatisfy({ model.states[$0] != nil }) else {
            return String(localized: "正在读取状态")
        }
        if model.states.values.allSatisfy({ if case .unavailable = $0 { true } else { false } }) {
            return String(localized: "工具不可用")
        }
        if model.states.values.contains(where: { if case .unavailable = $0 { true } else { false } }) {
            return String(localized: "部分可用")
        }
        if model.states.values.contains(where: { if case .failed = $0 { true } else { false } }) {
            return String(localized: "操作失败")
        }
        return String(localized: "就绪")
    }
}
