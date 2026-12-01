import HalcyonCore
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
    private var observationID: UUID?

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
        { return }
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
                return .active(firstActive.tool, until: firstActive.until, additional: activeCount - 1)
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
            status(isModuleEnabled: isModuleEnabled, availability: service.availability,
                   onlyActive: onlyActive).action == action
        else { return }
        requestError = nil
        pending = true
        defer { pending = false }
        do {
            switch action {
            case .enableKeepAwake:
                try await service.activate(.keepAwake(.system), until: KeepAwakeDuration.oneHour.deadline(from: now))
            case .stop(let tool), .restore(let tool):
                try await service.deactivate(tool)
            }
            // Neither success nor failure replaces the backend's readback.
        } catch {
            requestError = error.localizedDescription
        }
    }
}
