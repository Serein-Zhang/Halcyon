import Foundation
import HalcyonPlatform

@MainActor
package final class LiveDailyToolsService: DailyToolsService {
    private struct Lease {
        let deadline: Date?
    }

    private let power: any KeepAwakeSystem
    private let desktop: any DailyTemporaryEffectSystem
    private let keyboard: any DailyTemporaryEffectSystem
    private let actions: any DailyToolsActionsSystem
    private let clock: any DailyToolsClock
    private var lifecycle: DailyToolsSystemLifecycle?
    private var leases: [DailyTool: Lease] = [:]
    private var restoreFailures: [DailyTool: String] = [:]
    private var subscribers: [UUID: AsyncStream<[DailyTool: DailyToolState]>.Continuation] = [:]
    private var lastSnapshot: [DailyTool: DailyToolState] = [:]
    private var cancelScheduledRefresh: (@MainActor () -> Void)?
    private var isTerminating = false

    package nonisolated let availability: ModuleBackendAvailability = .ready
    package private(set) var actionProgress = DailyToolActionProgress()

    package convenience init() {
        self.init(
            power: KeepAwakeAssertion(), desktop: DesktopItemsPreference(),
            keyboard: KeyboardCleaningTap(), actions: SystemDailyToolActions(), clock: DailyToolsWallClock())
        lifecycle = DailyToolsSystemLifecycle(
            refresh: { [weak self] in self?.refresh(forcePublish: true) },
            terminate: { [weak self] in self?.restoreForTermination() })
    }

    package init(
        power: any KeepAwakeSystem, desktop: any DailyTemporaryEffectSystem,
        keyboard: any DailyTemporaryEffectSystem, actions: any DailyToolsActionsSystem,
        clock: any DailyToolsClock
    ) {
        self.power = power
        self.desktop = desktop
        self.keyboard = keyboard
        self.actions = actions
        self.clock = clock
    }

    package var states: AsyncStream<[DailyTool: DailyToolState]> {
        let (stream, continuation) = AsyncStream<[DailyTool: DailyToolState]>.makeStream(
            bufferingPolicy: .bufferingNewest(1))
        let snapshot = readSnapshot()
        publish(snapshot)
        continuation.yield(snapshot)
        if isTerminating {
            continuation.finish()
        } else {
            let id = UUID()
            subscribers[id] = continuation
            continuation.onTermination = { [weak self] _ in
                Task { @MainActor in self?.subscribers.removeValue(forKey: id) }
            }
        }
        return stream
    }

    package func activate(_ effect: DailyToolEffect, until requestedDeadline: Date?) async throws {
        try Task.checkCancellation()
        guard !isTerminating else { throw ModuleServiceError.unavailable }
        let tool = effect.tool
        guard !hasResources(for: tool) else {
            throw DailyToolsPlatformError.operationFailed(String(localized: "请先结束此工具，再重新启用。"))
        }
        if tool == .cleanKeyboard {
            if actionProgress.pending == .lockScreen {
                throw DailyToolsPlatformError.operationFailed(String(localized: "锁屏请求尚未结束。"))
            }
            if actionProgress.pending == .pickColor {
                throw DailyToolsPlatformError.operationFailed(
                    String(localized: "请先结束屏幕取色，再启用键盘清洁。"))
            }
        }

        let now = clock.now
        let deadline: Date?
        if tool == .cleanKeyboard {
            let limit = now.addingTimeInterval(KeyboardCleaningDuration.maximum)
            deadline = requestedDeadline.map { min($0, limit) }
                ?? now.addingTimeInterval(KeyboardCleaningDuration.standard)
        } else {
            deadline = requestedDeadline
        }
        let seconds = deadline?.timeIntervalSince(now)
        if let seconds, !seconds.isFinite || seconds <= 0 {
            throw DailyToolsPlatformError.operationFailed(String(localized: "结束时间必须晚于现在。"))
        }
        leases[tool] = Lease(deadline: deadline)
        defer {
            publishReadback()
            scheduleRefresh()
        }
        do {
            switch effect {
            case .keepAwake(let mode): try power.enable(mode, for: seconds)
            case .hideDesktopIcons: try desktop.enable(for: seconds)
            case .cleanKeyboard: try keyboard.enable(for: seconds)
            }
            guard try readEffect(for: tool) == effect else {
                throw DailyToolsPlatformError.operationFailed(String(localized: "系统未确认工具已生效。"))
            }
        } catch {
            // A partially installed assertion, window, or tap is still ours. Track it until release.
            leases[tool] = Lease(deadline: now)
            restoreAfterError(tool)
            throw error
        }
    }

    package func deactivate(_ tool: DailyTool) async throws {
        try Task.checkCancellation()
        guard !isTerminating else { throw ModuleServiceError.unavailable }
        defer {
            publishReadback()
            scheduleRefresh()
        }
        do {
            try restore(tool)
        } catch {
            if hasResources(for: tool) { restoreFailures[tool] = error.localizedDescription }
            throw error
        }
    }

    package func actionAvailability(_ action: DailyToolAction) -> DailyToolActionAvailability {
        guard !isTerminating else {
            return .unavailable(reason: String(localized: "清晏正在退出。"))
        }
        if action == .lockScreen && keyboard.hasResources {
            return .unavailable(reason: String(localized: "请先结束键盘清洁，再锁定屏幕。"))
        }
        if action == .pickColor && keyboard.hasResources {
            return .unavailable(reason: String(localized: "请先结束键盘清洁，再启动屏幕取色。"))
        }
        return actions.availability(for: action)
    }

    package func perform(_ request: DailyToolActionRequest) async throws -> DailyToolActionResult {
        let action = request.action
        try Task.checkCancellation()
        if case .unavailable(let reason, let permission) = actionAvailability(action) {
            if let permission { throw DailyToolsPlatformError.permissionDenied(reason, permission) }
            throw DailyToolsPlatformError.unavailable(reason)
        }
        guard actionProgress.pending == nil else {
            throw DailyToolsPlatformError.operationFailed(String(localized: "请等待当前操作结束。"))
        }
        actionProgress.pending = action
        actionProgress.results[action] = nil
        actionProgress.errors[action] = nil
        publishReadback(force: true)
        defer {
            actionProgress.pending = nil
            publishReadback(force: true)
        }
        do {
            let result = try await actions.perform(request)
            actionProgress.results[action] = result
            return result
        } catch {
            actionProgress.errors[action] = error.localizedDescription
            throw error
        }
    }

    package func restoreForTermination() {
        isTerminating = true
        cancelScheduledRefresh?()
        cancelScheduledRefresh = nil
        for tool in DailyTool.allCases where leases[tool] != nil {
            restoreAfterError(tool)
        }
        publishReadback()
        for continuation in subscribers.values { continuation.finish() }
        subscribers.removeAll()
    }

    private func hasResources(for tool: DailyTool) -> Bool {
        switch tool {
        case .keepAwake: power.hasResources
        case .hideDesktopIcons: desktop.hasResources
        case .cleanKeyboard: keyboard.hasResources
        }
    }

    private func readEffect(for tool: DailyTool) throws -> DailyToolEffect? {
        switch tool {
        case .keepAwake: try power.readMode().map(DailyToolEffect.keepAwake)
        case .hideDesktopIcons: try desktop.readIsActive() ? .hideDesktopIcons : nil
        case .cleanKeyboard: try keyboard.readIsActive() ? .cleanKeyboard : nil
        }
    }

    private func state(for tool: DailyTool) -> DailyToolState {
        do {
            let effect = try readEffect(for: tool)
            if let message = restoreFailures[tool], hasResources(for: tool) {
                return .failed(message, canRestore: true)
            }
            guard let effect else {
                // A stale assertion, owned preference ledger or disabled tap may still need cleanup.
                return hasResources(for: tool)
                    ? .failed(String(localized: "系统未确认工具已生效。"), canRestore: true)
                    : .inactive
            }
            return .active(effect: effect, until: leases[tool]?.deadline)
        } catch {
            let canRestore = hasResources(for: tool)
            if !canRestore, let failure = error as? DailyToolsPlatformError {
                switch failure {
                case .permissionDenied(let reason, let permission):
                    return .unavailable(reason: reason, permission: permission)
                case .unavailable(let reason): return .unavailable(reason: reason)
                case .operationFailed: break
                }
            }
            return .failed(error.localizedDescription, canRestore: canRestore)
        }
    }

    private func readSnapshot() -> [DailyTool: DailyToolState] {
        Dictionary(uniqueKeysWithValues: DailyTool.allCases.map { ($0, state(for: $0)) })
    }

    private func publish(_ snapshot: [DailyTool: DailyToolState], force: Bool = false) {
        guard force || snapshot != lastSnapshot else { return }
        lastSnapshot = snapshot
        for continuation in subscribers.values { continuation.yield(snapshot) }
    }

    private func publishReadback(force: Bool = false) {
        guard !subscribers.isEmpty else { return }
        publish(readSnapshot(), force: force)
    }

    private func restore(_ tool: DailyTool) throws {
        defer {
            if !hasResources(for: tool) {
                leases[tool] = nil
                restoreFailures[tool] = nil
            }
        }
        if hasResources(for: tool) {
            switch tool {
            case .keepAwake: try power.disable()
            case .hideDesktopIcons: try desktop.disable()
            case .cleanKeyboard: try keyboard.disable()
            }
            guard !hasResources(for: tool) else {
                throw DailyToolsPlatformError.operationFailed(String(localized: "系统未确认工具已恢复。"))
            }
        }
    }

    private func restoreAfterError(_ tool: DailyTool) {
        do { try restore(tool) } catch { restoreFailures[tool] = error.localizedDescription }
    }

    private func refresh(forcePublish: Bool = false) {
        guard !isTerminating else { return }
        let now = clock.now
        let updateHeldTools = !forcePublish && !subscribers.isEmpty
        var snapshot = lastSnapshot
        for tool in DailyTool.allCases {
            guard let lease = leases[tool] else { continue }
            defer {
                if updateHeldTools {
                    let observed = state(for: tool)
                    if observed != snapshot[tool] { snapshot[tool] = observed }
                }
            }
            if let deadline = lease.deadline, deadline <= now {
                restoreAfterError(tool)
                continue
            }
            do {
                switch tool {
                case .keepAwake:
                    if try power.readMode() == nil { try restore(tool) }
                case .hideDesktopIcons: try desktop.refresh()
                case .cleanKeyboard: try keyboard.refresh()
                }
                restoreFailures[tool] = nil
            } catch {
                if hasResources(for: tool) { restoreFailures[tool] = error.localizedDescription }
            }
            if !hasResources(for: tool) {
                leases[tool] = nil
                restoreFailures[tool] = nil
            }
        }
        if forcePublish {
            publishReadback(force: true)
        } else if updateHeldTools {
            publish(snapshot)
        }
        scheduleRefresh()
    }

    private func scheduleRefresh() {
        cancelScheduledRefresh?()
        cancelScheduledRefresh = nil
        guard !isTerminating, !leases.isEmpty else { return }
        let now = clock.now
        // Poll only while holding resources: power assertions and event taps can be dropped by
        // macOS, and AppKit has no public notification for every wallpaper change.
        var next = now.addingTimeInterval(2)
        for lease in leases.values {
            if let deadline = lease.deadline, deadline > now, deadline < next { next = deadline }
        }
        cancelScheduledRefresh = clock.schedule(at: next) { [weak self] in self?.refresh() }
    }
}
