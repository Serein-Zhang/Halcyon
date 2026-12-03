import Foundation
import HalcyonCore
import HalcyonPlatform
import SwiftUI

/// One application-owned gate for the page, compact controls, shortcuts, and module shutdown.
@MainActor
final class DailyToolsCommands: DailyToolsService {
    private nonisolated let service: any DailyToolsService
    private let model: AppModel
    private let defaults: UserDefaults
    private let now: () -> Date
    private var changingEffects = false

    init(
        service: any DailyToolsService, model: AppModel, defaults: UserDefaults = .standard,
        now: @escaping () -> Date = Date.init
    ) {
        self.service = service
        self.model = model
        self.defaults = defaults
        self.now = now
    }

    var isModuleEnabled: Bool { model.isEnabled(.dailyTools) }
    nonisolated var availability: ModuleBackendAvailability { service.availability }
    var states: AsyncStream<[DailyTool: DailyToolState]> { service.states }
    var actionProgress: DailyToolActionProgress { service.actionProgress }

    func activate(_ effect: DailyToolEffect, until: Date?) async throws {
        try await changeEffects { try await service.activate(effect, until: until) }
    }

    func deactivate(_ tool: DailyTool) async throws {
        try await changeEffects { try await service.deactivate(tool) }
    }

    func actionAvailability(_ action: DailyToolAction) -> DailyToolActionAvailability {
        guard isModuleEnabled else {
            return .unavailable(reason: DailyToolsCommandError.moduleDisabled.message)
        }
        return service.actionAvailability(action)
    }

    func perform(_ request: DailyToolActionRequest) async throws -> DailyToolActionResult {
        try checkEnabled()
        guard !changingEffects else { throw DailyToolsCommandError.busy }
        // One-off requests already submitted to the service don't own a restorable effect.
        return try await service.perform(request)
    }

    func startKeepAwake(_ mode: KeepAwakeMode, minutes: Int?) async throws {
        try await changeEffects {
            let deadline: Date?
            if let minutes {
                let seconds = Double(minutes) * 60
                guard seconds > 0, seconds < Double(Int.max) else {
                    throw DailyToolsCommandError.invalidDuration
                }
                deadline = now().addingTimeInterval(seconds)
            } else {
                deadline = nil
            }
            try await enableKeepAwake(mode, until: deadline)
        }
    }

    func stopKeepAwake() async throws {
        try await changeEffects { try await restoreKeepAwake() }
    }

    func isKeepingAwake() async throws -> Bool {
        try checkEnabled()
        let state = try await readKeepAwake()
        try checkEnabled()
        switch state {
        case .active(effect: .keepAwake, until: _): return true
        case .inactive: return false
        default: throw DailyToolsCommandError.backend(state.failureReason ?? Self.keepAwakeUnconfirmed)
        }
    }

    func toggleKeepAwake() async throws {
        try await changeEffects {
            let state = try await readKeepAwake()
            if state.canRestore {
                try await restoreKeepAwake()
            } else if state == .inactive {
                try await enableKeepAwake(.system, until: KeepAwakeDuration.oneHour.deadline(from: now()))
            } else {
                throw DailyToolsCommandError.backend(state.failureReason ?? Self.keepAwakeUnconfirmed)
            }
        }
    }

    func turnOffModule() async throws {
        guard isModuleEnabled else { return }
        try await changeEffects {
            let snapshot = try await readCompleteSnapshot()
            // Restore the keyboard first, then the other owned effects. A failure in one does
            // not prevent releasing the others, but must leave all recovery entrances visible.
            let toolsToRestore = DailyTool.allCases.reversed().filter { snapshot[$0]?.canRestore == true }
            if !toolsToRestore.isEmpty {
                var failures: [String] = []
                for tool in toolsToRestore {
                    do {
                        try await service.deactivate(tool)
                    } catch {
                        try Task.checkCancellation()
                        failures.append(String(localized: "\(tool.title)：\(error.localizedDescription)"))
                    }
                }
                if !failures.isEmpty {
                    throw DailyToolsCommandError.couldNotTurnOff(failures.joined(separator: "\n"))
                }
                let after = try await readCompleteSnapshot()
                for tool in DailyTool.allCases {
                    guard let state = after[tool], state.canRestore else { continue }
                    let reason = state.failureReason ?? String(localized: "系统未确认工具已恢复。")
                    failures.append(String(localized: "\(tool.title)：\(reason)"))
                }
                if !failures.isEmpty {
                    throw DailyToolsCommandError.couldNotTurnOff(failures.joined(separator: "\n"))
                }
            }
            // Commit while the same gate is still held; no surface can start another effect
            // between the confirmed restoration and the persisted module switch.
            model.setModuleEnabled(.dailyTools, false, defaults: defaults)
        }
    }

    private func checkEnabled() throws {
        try Task.checkCancellation()
        guard isModuleEnabled else { throw DailyToolsCommandError.moduleDisabled }
    }

    private func changeEffects(_ operation: @MainActor () async throws -> Void) async throws {
        try checkEnabled()
        guard !changingEffects else { throw DailyToolsCommandError.busy }
        changingEffects = true
        defer { changingEffects = false }
        try await operation()
    }

    private func readCompleteSnapshot() async throws -> [DailyTool: DailyToolState] {
        var readback = service.states.makeAsyncIterator()
        let snapshot = await readback.next()
        try Task.checkCancellation()
        guard let snapshot, DailyTool.allCases.allSatisfy({ snapshot[$0] != nil }) else {
            throw DailyToolsCommandError.stateUnavailable
        }
        return snapshot
    }

    private func readKeepAwake() async throws -> DailyToolState {
        var readback = service.states.makeAsyncIterator()
        let snapshot = await readback.next()
        try Task.checkCancellation()
        guard let state = snapshot?[.keepAwake] else {
            throw DailyToolsCommandError.backend(Self.keepAwakeUnconfirmed)
        }
        return state
    }

    private func enableKeepAwake(_ mode: KeepAwakeMode, until deadline: Date?) async throws {
        let effect = DailyToolEffect.keepAwake(mode)
        try await service.activate(effect, until: deadline)
        let state = try await readKeepAwake()
        guard state == .active(effect: effect, until: deadline) else {
            throw DailyToolsCommandError.backend(
                state.failureReason ?? String(localized: "系统未确认工具已生效。"))
        }
    }

    private func restoreKeepAwake() async throws {
        try await service.deactivate(.keepAwake)
        let state = try await readKeepAwake()
        guard state == .inactive else {
            throw DailyToolsCommandError.backend(
                state.failureReason ?? String(localized: "系统未确认工具已恢复。"))
        }
    }

    private static var keepAwakeUnconfirmed: String {
        String(localized: "无法确认系统的保持唤醒状态。")
    }
}

private extension DailyToolState {
    var failureReason: String? {
        switch self {
        case .failed(let reason, _), .unavailable(let reason, _): reason
        case .active, .inactive: nil
        }
    }
}

enum DailyToolsCommandError: LocalizedError, Equatable {
    case moduleDisabled, busy, invalidDuration, stateUnavailable
    case couldNotTurnOff(String), backend(String)

    var errorDescription: String? { message }

    var message: String {
        switch self {
        case .moduleDisabled: String(localized: "日常工具已在清晏设置中关闭。")
        case .busy: String(localized: "日常工具正在处理其他请求，请稍后再试。")
        case .invalidDuration: String(localized: "保持唤醒的时长必须为有效的正整数分钟。")
        case .stateUnavailable: String(localized: "无法确认日常工具的当前状态。")
        case .couldNotTurnOff(let reason): String(localized: "无法关闭日常工具：\(reason)")
        case .backend(let reason): reason
        }
    }
}

private struct TurnOffDailyToolsKey: EnvironmentKey {
    static let defaultValue: @MainActor () async throws -> Void = { throw ModuleServiceError.unavailable }
}

extension EnvironmentValues {
    var turnOffDailyTools: @MainActor () async throws -> Void {
        get { self[TurnOffDailyToolsKey.self] }
        set { self[TurnOffDailyToolsKey.self] = newValue }
    }
}
