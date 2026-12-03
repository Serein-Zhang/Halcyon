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
    @Published private(set) var actionErrors: [DailyToolAction: String] = [:]
    @Published private(set) var actionAvailabilities: [DailyToolAction: DailyToolActionAvailability] = [:]
    @Published private(set) var lastClipboardAction: DailyToolAction?
    @Published private(set) var restoredClipboardAction: DailyToolAction?
    private var observationID: UUID?
    private var operations: [DailyTool: Task<Void, Never>] = [:]
    private var operationIDs: [DailyTool: UUID] = [:]
    private var submittedAction: DailyToolAction?
    private var observedPendingAction: DailyToolAction?

    /// Initial states, when supplied by a host, must be actual backend readback snapshots.
    init(states: [DailyTool: DailyToolState] = [:]) { self.states = states }

    func observe(_ service: any DailyToolsService) async {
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
        // Once requested, the service owns the operation and its result, even if this page closes.
        Task { [weak self] in
            do {
                let result = try await service.perform(request)
                if let self {
                    switch result {
                    case .clipboard(_):
                        self.lastClipboardAction = action
                        self.restoredClipboardAction = nil
                    case .clipboardRestored:
                        self.restoredClipboardAction = self.lastClipboardAction
                    default:
                        break
                    }
                }
                self?.submittedAction = nil
                self?.readActions(from: service)
            } catch {
                self?.submittedAction = nil
                self?.readActions(from: service)
                self?.actionErrors[action] = error.localizedDescription
            }
        }
    }

    private func readActions(from service: any DailyToolsService) {
        let progress = service.actionProgress
        if let pending = progress.pending {
            observedPendingAction = pending
        } else if let action = observedPendingAction {
            if let result = progress.results[action] {
                switch result {
                case .clipboard(_):
                    lastClipboardAction = action
                    restoredClipboardAction = nil
                case .clipboardRestored:
                    restoredClipboardAction = lastClipboardAction
                default:
                    break
                }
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
    }

    func stop() {
        observationID = nil
        for task in operations.values { task.cancel() }
        operations.removeAll()
        operationIDs.removeAll()
        pendingTools.removeAll()
    }

    deinit { for task in operations.values { task.cancel() } }
}
