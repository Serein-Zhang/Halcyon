import AppKit
import HalcyonCore
import HalcyonPlatform
import SwiftUI

@MainActor
final class DailyToolsViewModel: ObservableObject {
    @Published private(set) var states: [DailyTool: DailyToolState]
    @Published private(set) var pendingTools: Set<DailyTool> = []
    @Published private(set) var errors: [DailyTool: String] = [:]
    @Published private(set) var observationError: String?
    @Published private(set) var pendingAction: DailyToolAction?
    @Published private(set) var actionResults: [DailyToolAction: DailyToolActionResult] = [:]
    @Published private(set) var actionAvailabilities: [DailyToolAction: DailyToolActionAvailability] = [:]
    @Published private(set) var actionErrors: [DailyToolAction: String] = [:]
    @Published private(set) var actionFeedbacks: [DailyToolAction: String] = [:]
    @Published private(set) var lastClipboardAction: DailyToolAction?
    @Published private(set) var restoredClipboardAction: DailyToolAction?

    private struct ClipboardUndoWindow {
        let action: DailyToolAction
        let changeCount: Int
        let expiresAt: ContinuousClock.Instant
    }

    private static let clipboardUndoLifetime: Duration = .seconds(120)
    private static let clipboardUndoCheckInterval: Duration = .seconds(1)

    private let clipboardUndoNow: @MainActor () -> ContinuousClock.Instant
    private let pasteboardChangeCount: @MainActor () -> Int
    private let scheduleClipboardUndoRefresh: @MainActor (
        ContinuousClock.Instant,
        @escaping @MainActor () -> Void
    ) -> @MainActor () -> Void
    private var clipboardUndoWindow: ClipboardUndoWindow?
    private var cancelScheduledClipboardUndoRefresh: (@MainActor () -> Void)?
    private var clipboardUndoCheckID: UUID?
    private var isObserving = false
    private var observationID: UUID?
    private var operations: [DailyTool: Task<Void, Never>] = [:]
    private var operationIDs: [DailyTool: UUID] = [:]
    private var submittedAction: DailyToolAction?
    private var observedPendingAction: DailyToolAction?

    /// Initial states, when supplied by a host, must be actual backend readback snapshots.
    init(
        states: [DailyTool: DailyToolState] = [:],
        clipboardUndoNow: @escaping @MainActor () -> ContinuousClock.Instant = { ContinuousClock().now },
        pasteboardChangeCount: @escaping @MainActor () -> Int = { NSPasteboard.general.changeCount },
        scheduleClipboardUndoRefresh: (@MainActor (
            ContinuousClock.Instant,
            @escaping @MainActor () -> Void
        ) -> @MainActor () -> Void)? = nil
    ) {
        self.states = states
        self.clipboardUndoNow = clipboardUndoNow
        self.pasteboardChangeCount = pasteboardChangeCount
        self.scheduleClipboardUndoRefresh = scheduleClipboardUndoRefresh ?? { deadline, action in
            let task = Task { @MainActor in
                do {
                    try await ContinuousClock().sleep(until: deadline)
                } catch {
                    return
                }
                guard !Task.isCancelled else { return }
                action()
            }
            return { task.cancel() }
        }
    }

    func observe(_ service: any DailyToolsService) async {
        cancelClipboardUndoRefresh(clearWindow: false)
        isObserving = true
        let id = UUID()
        observationID = id
        states = [:]
        observationError = nil
        for await snapshot in service.states {
            guard !Task.isCancelled, observationID == id else { return }
            if states != snapshot { states = snapshot }
            readActions(from: service)
        }
        guard !Task.isCancelled, observationID == id else { return }
        // A terminal unavailable snapshot is a valid preview, not a dead connection.
        let unavailableOnly = DailyTool.allCases.allSatisfy {
            if case .unavailable? = states[$0] { true } else { false }
        }
        if !unavailableOnly {
            observationError = String(localized: "工具状态更新已中断，请重新进入本页后再试。")
        }
    }

    @discardableResult
    func change(
        _ tool: DailyTool, active: Bool, until: Date?, service: any DailyToolsService,
        mode: KeepAwakeMode = .system
    ) -> Task<Void, Never>? {
        guard service.availability == .ready, !pendingTools.contains(tool), let state = states[tool]
        else { return nil }
        if active {
            guard observationError == nil, !state.canRestore else { return nil }
            if case .unavailable = state { return nil }
        } else if !state.canRestore {
            return nil
        }
        let id = UUID()
        operationIDs[tool] = id
        pendingTools.insert(tool)
        errors[tool] = nil
        let work = Task { [weak self] in
            guard let self else { return }
            defer {
                if operationIDs[tool] == id {
                    operations[tool] = nil
                    operationIDs[tool] = nil
                    pendingTools.remove(tool)
                }
            }
            do {
                try Task.checkCancellation()
                if active {
                    let effect: DailyToolEffect = switch tool {
                    case .keepAwake: .keepAwake(mode)
                    case .hideDesktopIcons: .hideDesktopIcons
                    case .cleanKeyboard: .cleanKeyboard
                    }
                    try await service.activate(effect, until: until)
                } else {
                    try await service.deactivate(tool)
                }
                // Only the service's readback stream changes the tool status.
            } catch {
                guard !Task.isCancelled, operationIDs[tool] == id else { return }
                errors[tool] = error.localizedDescription
            }
        }
        operations[tool] = work
        return work
    }

    func perform(_ request: DailyToolActionRequest, service: any DailyToolsService) {
        let action = request.action
        guard pendingAction == nil, service.actionAvailability(action) == .ready else { return }
        submittedAction = action
        pendingAction = action
        actionResults[action] = nil
        actionErrors[action] = nil
        actionFeedbacks[action] = nil
        // Once requested, the service owns the operation and its result, even if this page closes.
        Task { [weak self] in
            do {
                let result = try await service.perform(request)
                if let self {
                    self.acceptActionResult(result, for: action)
                    self.submittedAction = nil
                    self.readActions(from: service)
                }
            } catch {
                self?.submittedAction = nil
                self?.readActions(from: service)
                self?.actionErrors[action] = error.localizedDescription
                self?.actionFeedbacks[action] = nil
            }
        }
    }

    private func acceptActionResult(_ result: DailyToolActionResult, for action: DailyToolAction) {
        actionResults[action] = result
        actionErrors[action] = nil
        if case .clipboard = result { actionFeedbacks[.clearClipboard] = nil }
        if case .clipboard(.clearedWithoutBackup) = result {
            actionFeedbacks[action] = String(localized: "已清空；敏感内容不保留备份，无法撤销")
        } else {
            actionFeedbacks[action] = nil
        }
        switch result {
        case .clipboard(let change):
            lastClipboardAction = action
            restoredClipboardAction = nil
            if case .clearedWithoutBackup = change {
                cancelClipboardUndoRefresh(clearWindow: true)
            } else {
                let changeCount = pasteboardChangeCount()
                if clipboardUndoWindow?.action != action || clipboardUndoWindow?.changeCount != changeCount {
                    cancelClipboardUndoRefresh(clearWindow: false)
                    clipboardUndoWindow = ClipboardUndoWindow(
                        action: action,
                        changeCount: changeCount,
                        expiresAt: clipboardUndoNow().advanced(by: Self.clipboardUndoLifetime))
                }
            }
        case .clipboardRestored:
            restoredClipboardAction = lastClipboardAction
            cancelClipboardUndoRefresh(clearWindow: true)
        case .completed, .cancelled, .ejectedExternalDisks, .quitApplications:
            break
        }
    }

    private func readActions(from service: any DailyToolsService) {
        let progress = service.actionProgress
        if let pending = progress.pending {
            observedPendingAction = pending
        } else if let action = observedPendingAction {
            if let result = progress.results[action] {
                acceptActionResult(result, for: action)
            }
            observedPendingAction = nil
        }

        if pendingAction != (progress.pending ?? submittedAction) {
            pendingAction = progress.pending ?? submittedAction
        }
        if actionResults != progress.results { actionResults = progress.results }
        if actionErrors != progress.errors { actionErrors = progress.errors }
        let availabilities = Dictionary(uniqueKeysWithValues: DailyToolAction.allCases.map {
            ($0, service.actionAvailability($0))
        })
        if actionAvailabilities != availabilities { actionAvailabilities = availabilities }
        synchronizeClipboardUndoRefresh(from: service, availabilities: availabilities)
    }

    private func synchronizeClipboardUndoRefresh(
        from service: any DailyToolsService,
        availabilities: [DailyToolAction: DailyToolActionAvailability]
    ) {
        guard isObserving else {
            cancelClipboardUndoRefresh(clearWindow: false)
            return
        }
        guard availabilities[.undoClipboardChange] == .ready,
            let action = lastClipboardAction,
            restoredClipboardAction != action,
            let result = actionResults[action],
            case .clipboard(let change) = result
        else {
            cancelClipboardUndoRefresh(clearWindow: true)
            return
        }
        if case .clearedWithoutBackup = change {
            cancelClipboardUndoRefresh(clearWindow: true)
            return
        }

        let currentChangeCount = pasteboardChangeCount()
        if clipboardUndoWindow?.action != action
            || clipboardUndoWindow?.changeCount != currentChangeCount
        {
            cancelClipboardUndoRefresh(clearWindow: false)
            clipboardUndoWindow = ClipboardUndoWindow(
                action: action,
                changeCount: currentChangeCount,
                expiresAt: clipboardUndoNow().advanced(by: Self.clipboardUndoLifetime))
        }
        guard let window = clipboardUndoWindow else { return }
        guard clipboardUndoNow() < window.expiresAt else {
            cancelClipboardUndoRefresh(clearWindow: false)
            return
        }
        guard clipboardUndoCheckID == nil else { return }

        let nextCheck = min(
            clipboardUndoNow().advanced(by: Self.clipboardUndoCheckInterval),
            window.expiresAt)
        let id = UUID()
        clipboardUndoCheckID = id
        cancelScheduledClipboardUndoRefresh = scheduleClipboardUndoRefresh(nextCheck) { [weak self, weak service] in
            guard let self, self.clipboardUndoCheckID == id else { return }
            self.clipboardUndoCheckID = nil
            self.cancelScheduledClipboardUndoRefresh = nil
            guard let service,
                let currentWindow = self.clipboardUndoWindow,
                currentWindow.action == window.action,
                currentWindow.changeCount == window.changeCount,
                currentWindow.expiresAt == window.expiresAt
            else { return }
            let pasteboardChanged =
                self.pasteboardChangeCount() != currentWindow.changeCount
            self.refreshClipboardUndoAvailability(
                from: service,
                pasteboardChanged: pasteboardChanged)
        }
    }
    private func refreshClipboardUndoAvailability(
        from service: any DailyToolsService,
        pasteboardChanged: Bool
    ) {
        let serviceAvailability = service.actionAvailability(.undoClipboardChange)
        let availability = pasteboardChanged
            ? .unavailable(reason: String(localized: "剪贴板已有新内容，无法撤销。"))
            : serviceAvailability
        var availabilities = actionAvailabilities
        availabilities[.undoClipboardChange] = availability
        if actionAvailabilities != availabilities { actionAvailabilities = availabilities }
        synchronizeClipboardUndoRefresh(from: service, availabilities: availabilities)
    }

    private func cancelClipboardUndoRefresh(clearWindow: Bool) {
        cancelScheduledClipboardUndoRefresh?()
        cancelScheduledClipboardUndoRefresh = nil
        clipboardUndoCheckID = nil
        if clearWindow { clipboardUndoWindow = nil }
    }

    func stop() {
        isObserving = false
        observationID = nil
        cancelClipboardUndoRefresh(clearWindow: false)
        for task in operations.values { task.cancel() }
        operations.removeAll()
        operationIDs.removeAll()
        pendingTools.removeAll()
    }

    deinit { for task in operations.values { task.cancel() } }
}
