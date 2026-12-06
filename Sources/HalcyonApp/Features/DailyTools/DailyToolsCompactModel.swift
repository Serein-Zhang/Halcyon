import Foundation
import HalcyonCore
import HalcyonPlatform
import SwiftUI

enum DailyToolsCompactAction: Equatable {
    case enableKeepAwake
    case stop(DailyTool)
    case restore(DailyTool)

    var title: String {
        switch self {
        case .enableKeepAwake: String(localized: "启用")
        case .stop(let tool), .restore(let tool): tool.deactivationTitle
        }
    }

    var accessibilityTitle: String {
        switch self {
        case .enableKeepAwake:
            String(localized: "\(title) \(DailyTool.keepAwake.title)")
        case .stop(let tool), .restore(let tool):
            tool == .cleanKeyboard
                ? String(localized: "\(title) \(tool.title)") : title
        }
    }
}

enum DailyToolsCompactStatus: Equatable {
    case hidden
    case reading
    case unknown(String)
    case unavailable(String)
    case ready
    case active(DailyTool, until: Date?, additional: Int)
    case failed(DailyTool, reason: String, canRestore: Bool)

    var action: DailyToolsCompactAction? {
        switch self {
        case .ready: .enableKeepAwake
        case .active(let tool, _, _): .stop(tool)
        case .failed(let tool, _, true): .restore(tool)
        default: nil
        }
    }
}

@MainActor
final class DailyToolsCompactModel: ObservableObject {
    enum Readback: Equatable {
        case reading
        case snapshot([DailyTool: DailyToolState])
        case disconnected
    }

    // Keyboard cleaning comes first: it has the most immediate effect on the user.
    private static let toolOrder: [DailyTool] = [.cleanKeyboard, .hideDesktopIcons, .keepAwake]

    @Published private(set) var readback: Readback
    @Published private(set) var pending = false
    @Published private(set) var requestError: String?
    @Published private(set) var feedback: String?
    private var observationID: UUID?
    private var feedbackTask: Task<Void, Never>?

    init(initialStates: [DailyTool: DailyToolState]? = nil) {
        readback = initialStates.map(Readback.snapshot) ?? .reading
    }

    func observe(_ service: any DailyToolsService) async {
        let id = UUID()
        observationID = id
        resetReadback()
        for await states in service.states {
            guard !Task.isCancelled, observationID == id else { return }
            let update = Readback.snapshot(states)
            if readback != update { readback = update }
        }
        guard !Task.isCancelled, observationID == id else { return }
        if case .snapshot(let states) = readback,
            DailyTool.allCases.allSatisfy({
                if case .unavailable? = states[$0] { return true }
                return false
            })
        {
            return
        }
        readback = .disconnected
    }

    func pauseObservation() {
        observationID = nil
        resetReadback()
    }

    private func resetReadback() {
        if readback != .reading { readback = .reading }
    }

    func status(
        isModuleEnabled: Bool, availability: ModuleBackendAvailability, onlyActive: Bool = false
    ) -> DailyToolsCompactStatus {
        guard isModuleEnabled else { return .hidden }
        if case .disconnected = readback {
            return onlyActive ? .hidden : .unknown(String(localized: "回读已中断，当前状态未知。"))
        }
        if case .snapshot(let states) = readback {
            if !onlyActive {
                for tool in Self.toolOrder {
                    if case .failed(let reason, true)? = states[tool] {
                        return .failed(tool, reason: reason, canRestore: true)
                    }
                }
            }
            var firstActive: (tool: DailyTool, until: Date?)?
            var activeCount = 0
            for tool in Self.toolOrder {
                if case .active(_, let until)? = states[tool] {
                    if firstActive == nil { firstActive = (tool, until) }
                    activeCount += 1
                }
            }
            if let firstActive {
                return .active(
                    firstActive.tool, until: firstActive.until, additional: activeCount - 1)
            }
            if !onlyActive {
                switch states[.keepAwake] {
                case .failed(let reason, _)?:
                    return .failed(.keepAwake, reason: reason, canRestore: false)
                case .unavailable(let reason, _)?:
                    return .unavailable(reason)
                case .inactive? where availability == .ready:
                    return .ready
                default: break
                }
            }
        }
        if onlyActive { return .hidden }
        return availability == .ready ? .reading : .unavailable(availability.statusDetail)
    }

    func request(
        _ action: DailyToolsCompactAction, isModuleEnabled: Bool, service: any DailyToolsService,
        onlyActive: Bool = false, now: Date = .now
    ) async {
        guard !pending,
            status(
                isModuleEnabled: isModuleEnabled, availability: service.availability,
                onlyActive: onlyActive
            ).action == action
        else { return }
        beginRequest()
        defer { pending = false }
        do {
            switch action {
            case .enableKeepAwake:
                try await service.activate(
                    .keepAwake(.system), until: KeepAwakeDuration.oneHour.deadline(from: now))
            case .stop(let tool), .restore(let tool):
                try await service.deactivate(tool)
            }
            // Neither success nor failure replaces the backend's readback.
        } catch {
            requestError = error.localizedDescription
        }
    }

    func request(
        _ action: DailyToolAction, isModuleEnabled: Bool, service: any DailyToolsService
    ) async {
        guard !pending, isModuleEnabled, service.actionAvailability(action) == .ready else {
            return
        }
        beginRequest()
        do {
            let result = try await service.perform(DailyToolActionRequest(action))
            pending = false
            showFeedback(Self.feedback(for: action, result: result))
        } catch {
            pending = false
            requestError = error.localizedDescription
        }
    }

    func canActivate(
        _ tool: DailyTool, isModuleEnabled: Bool, service: any DailyToolsService
    ) -> Bool {
        guard !pending, isModuleEnabled, service.availability == .ready,
            case .snapshot(let states) = readback, let state = states[tool]
        else { return false }
        switch state {
        case .inactive: return true
        case .failed(_, let canRestore): return !canRestore
        case .unavailable, .active: return false
        }
    }

    func requestKeyboardCleaning(
        isModuleEnabled: Bool, service: any DailyToolsService, now: Date = .now,
        defaults: UserDefaults = .standard
    ) async {
        let seconds = KeyboardCleaningDuration.clamped(
            DailyToolsPreferences.keyboardCleaningSeconds(in: defaults))
        await requestActivation(
            .cleanKeyboard, seconds: seconds,
            isModuleEnabled: isModuleEnabled, service: service, now: now)
    }

    func requestHideDesktopIcons(
        isModuleEnabled: Bool, service: any DailyToolsService, now: Date = .now
    ) async {
        await requestActivation(
            .hideDesktopIcons, seconds: 3_600,
            isModuleEnabled: isModuleEnabled, service: service, now: now)
    }

    func cancelFeedback() {
        feedbackTask?.cancel()
        feedbackTask = nil
        feedback = nil
    }

    private func requestActivation(
        _ effect: DailyToolEffect, seconds: TimeInterval, isModuleEnabled: Bool,
        service: any DailyToolsService, now: Date
    ) async {
        guard canActivate(effect.tool, isModuleEnabled: isModuleEnabled, service: service) else {
            return
        }
        beginRequest()
        do {
            try await service.activate(effect, until: now.addingTimeInterval(seconds))
            pending = false
            showFeedback(String(localized: "已完成"))
        } catch {
            pending = false
            requestError = error.localizedDescription
        }
    }

    private func beginRequest() {
        requestError = nil
        cancelFeedback()
        pending = true
    }

    private func showFeedback(_ message: String) {
        feedbackTask?.cancel()
        feedback = message
        feedbackTask = Task { [weak self] in
            do {
                try await Task.sleep(for: .seconds(3))
            } catch {
                return
            }
            guard let self, !Task.isCancelled else { return }
            self.feedback = nil
            self.feedbackTask = nil
        }
    }

    private static func feedback(
        for action: DailyToolAction, result: DailyToolActionResult
    ) -> String {
        switch result {
        case .cancelled:
            String(localized: "已取消")
        case .clipboard(.pickedColor(let hex)):
            String(localized: "已复制 \(hex)")
        case .clipboard(.plainText):
            String(localized: "已转为纯文本")
        case .clipboard(.recognizedText):
            String(localized: "已复制识别文字")
        case .clipboard(.cleared):
            String(localized: "剪贴板已清空")
        case .clipboard(.clearedWithoutBackup):
            String(localized: "剪贴板已清空")
        case .clipboardRestored:
            String(localized: "已恢复剪贴板")
        case .completed where action == .sleepDisplay || action == .startScreenSaver:
            String(localized: "已请求")
        case .completed, .ejectedExternalDisks, .quitApplications:
            String(localized: "已完成")
        }
    }
}
