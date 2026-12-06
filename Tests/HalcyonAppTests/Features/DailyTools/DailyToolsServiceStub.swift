import Foundation
import HalcyonCore
import HalcyonPlatform

@MainActor
final class DailyToolsServiceStub: DailyToolsService {
    enum Request: Equatable {
        case activate(DailyToolEffect, Date?)
        case deactivate(DailyTool)
        case perform(DailyToolActionRequest)
    }

    nonisolated let availability: ModuleBackendAvailability
    var currentStates: [DailyTool: DailyToolState] {
        didSet {
            for continuation in subscribers.values { continuation.yield(currentStates) }
        }
    }
    var activationError: Error?
    var deactivationErrors: [DailyTool: Error] = [:]
    var beforeActivation: (@MainActor () async -> Void)?
    var performError: Error?
    var beforePerform: (@MainActor (DailyToolActionRequest) async -> Void)?
    var beforeDeactivation: (@MainActor (DailyTool) async -> Void)?
    var performResult: DailyToolActionResult = .completed
    var actionAvailabilityProvider: (@MainActor (DailyToolAction) -> DailyToolActionAvailability)?
    var updatesReadback = true
    private(set) var requests: [Request] = []
    private var progress = DailyToolActionProgress()
    private var subscribers: [UUID: AsyncStream<[DailyTool: DailyToolState]>.Continuation] = [:]

    init(states: [DailyTool: DailyToolState] = [:], availability: ModuleBackendAvailability = .ready) {
        currentStates = Dictionary(uniqueKeysWithValues: DailyTool.allCases.map { ($0, states[$0] ?? .inactive) })
        self.availability = availability
    }

    var states: AsyncStream<[DailyTool: DailyToolState]> {
        let (stream, continuation) = AsyncStream<[DailyTool: DailyToolState]>.makeStream(
            bufferingPolicy: .bufferingNewest(1))
        let id = UUID()
        subscribers[id] = continuation
        continuation.onTermination = { [weak self] _ in
            Task { @MainActor in self?.subscribers.removeValue(forKey: id) }
        }
        continuation.yield(currentStates)
        return stream
    }

    var actionProgress: DailyToolActionProgress { progress }
    func actionAvailability(_ action: DailyToolAction) -> DailyToolActionAvailability {
        actionAvailabilityProvider?(action) ?? .ready
    }

    func activate(_ effect: DailyToolEffect, until: Date?) async throws {
        requests.append(.activate(effect, until))
        await beforeActivation?()
        if let activationError { throw activationError }
        if updatesReadback { currentStates[effect.tool] = .active(effect: effect, until: until) }
    }

    func deactivate(_ tool: DailyTool) async throws {
        requests.append(.deactivate(tool))
        await beforeDeactivation?(tool)
        if let error = deactivationErrors[tool] { throw error }
        if updatesReadback { currentStates[tool] = .inactive }
    }

    func perform(_ request: DailyToolActionRequest) async throws -> DailyToolActionResult {
        requests.append(.perform(request))
        progress.pending = request.action
        progress.results[request.action] = nil
        progress.errors[request.action] = nil
        await beforePerform?(request)
        if let performError {
            progress.pending = nil
            progress.errors[request.action] = performError.localizedDescription
            throw performError
        }
        progress.pending = nil
        progress.results[request.action] = performResult
        return performResult
    }
}
