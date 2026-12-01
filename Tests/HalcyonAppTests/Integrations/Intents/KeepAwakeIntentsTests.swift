import AppIntents
import Foundation
import HalcyonCore
import HalcyonPlatform
import Testing

@testable import HalcyonApp

@Suite(.serialized)
@MainActor
struct KeepAwakeIntentsTests {
    private static let now = Date(timeIntervalSince1970: 1_800_000_000)

    @Test(arguments: [IntentKeepAwakeMode.system, .display])
    func startConvertsModeAndOptionalMinutes(_ mode: IntentKeepAwakeMode) async throws {
        let service = DailyToolsServiceStub()
        let intent = StartKeepAwakeIntent()
        intent.mode = mode
        intent.minutes = mode == .system ? nil : 15
        let effect: DailyToolEffect = mode == .system ? .keepAwake(.system) : .keepAwake(.display)
        let until = mode == .system ? nil : Self.now.addingTimeInterval(900)

        try await withBridge(service) {
            _ = try await intent.perform()
            #expect(service.requests == [.activate(effect, until)])
            #expect(service.currentStates[.keepAwake] == .active(effect: effect, until: until))
        }
    }

    @Test(arguments: [0, -1])
    func nonpositiveMinutesDoNotReachTheService(_ minutes: Int) async throws {
        let service = DailyToolsServiceStub()
        let intent = StartKeepAwakeIntent()
        intent.mode = .system
        intent.minutes = minutes

        try await withBridge(service) {
            await #expect(throws: DailyToolsCommandError.invalidDuration) { try await intent.perform() }
            #expect(service.requests.isEmpty)
        }
    }

    @Test
    func stopReleasesTheActiveSession() async throws {
        let service = DailyToolsServiceStub(states: [
            .keepAwake: .active(effect: .keepAwake(.display), until: nil),
        ])

        try await withBridge(service) {
            _ = try await StopKeepAwakeIntent().perform()
            #expect(service.requests == [.deactivate(.keepAwake)])
            #expect(service.currentStates[.keepAwake] == .inactive)
        }
    }

    @Test(arguments: [true, false])
    func startThrowsWhenRefusedOrUnconfirmed(_ refused: Bool) async throws {
        let service = DailyToolsServiceStub()
        service.activationError = refused ? BackendRefusal.rejected : nil
        service.updatesReadback = refused
        let intent = StartKeepAwakeIntent()
        intent.mode = .display
        intent.minutes = nil

        try await withBridge(service) {
            if refused {
                await #expect(throws: BackendRefusal.rejected) { try await intent.perform() }
            } else {
                await #expect(throws: DailyToolsCommandError.self) { try await intent.perform() }
            }
            #expect(service.requests == [.activate(.keepAwake(.display), nil)])
        }
    }

    @Test(arguments: [true, false])
    func stopThrowsWhenRefusedOrUnconfirmed(_ refused: Bool) async throws {
        let service = DailyToolsServiceStub(states: [
            .keepAwake: .active(effect: .keepAwake(.system), until: nil),
        ])
        if refused { service.deactivationErrors[.keepAwake] = BackendRefusal.rejected }
        service.updatesReadback = refused

        try await withBridge(service) {
            let intent = StopKeepAwakeIntent()
            if refused {
                await #expect(throws: BackendRefusal.rejected) { try await intent.perform() }
            } else {
                await #expect(throws: DailyToolsCommandError.self) { try await intent.perform() }
            }
            #expect(service.requests == [.deactivate(.keepAwake)])
        }
    }

    @Test
    func queryReturnsConfirmedStateWithoutChangingIt() async throws {
        let service = DailyToolsServiceStub()
        let intent = GetKeepAwakeStatusIntent()

        try await withBridge(service) {
            let inactive = try await intent.perform()
            #expect(inactive.value == false)

            service.currentStates[.keepAwake] = .active(effect: .keepAwake(.display), until: nil)
            let active = try await intent.perform()
            #expect(active.value == true)

            service.currentStates[.keepAwake] = .failed("Readback unavailable")
            await #expect(throws: DailyToolsCommandError.backend("Readback unavailable")) {
                try await intent.perform()
            }
            #expect(service.requests.isEmpty)
        }
    }

    @Test
    func disabledModuleRejectsAllThreeIntents() async throws {
        let service = DailyToolsServiceStub(states: [
            .keepAwake: .active(effect: .keepAwake(.system), until: nil),
        ])
        let start = StartKeepAwakeIntent()
        start.mode = .system
        start.minutes = nil

        try await withBridge(service, enabled: false) {
            await #expect(throws: DailyToolsCommandError.moduleDisabled) { try await start.perform() }
            await #expect(throws: DailyToolsCommandError.moduleDisabled) { try await StopKeepAwakeIntent().perform() }
            await #expect(throws: DailyToolsCommandError.moduleDisabled) { try await GetKeepAwakeStatusIntent().perform() }
            #expect(service.requests.isEmpty)
        }
    }

    private func withBridge(
        _ service: DailyToolsServiceStub, enabled: Bool = true, run: @MainActor () async throws -> Void
    ) async throws {
        let suite = "halcyon.tests.keep-awake-intents.\(UUID().uuidString)"
        let defaults = try #require(UserDefaults(suiteName: suite))
        let previousBridge = IntentBridgeRegistry.bridge
        defer {
            IntentBridgeRegistry.bridge = previousBridge
            defaults.removePersistentDomain(forName: suite)
        }

        var settings = AppSettings()
        if !enabled { settings.enabledModules.remove(.dailyTools) }
        let model = AppModel(settings: settings)
        let commands = DailyToolsCommands(service: service, model: model, defaults: defaults, now: { Self.now })
        IntentBridgeRegistry.bridge = KeepAwakeIntentBridge(dailyTools: commands)
        try await run()
    }
}

@MainActor
private final class KeepAwakeIntentBridge: IntentBridge {
    let dailyTools: DailyToolsCommands
    var snapshot: HardwareSnapshot? { nil }

    init(dailyTools: DailyToolsCommands) {
        self.dailyTools = dailyTools
    }

    func selectMode(_ mode: IntentFanMode, named: String?) async throws {
        throw HalcyonIntentError.appNotReady
    }
}

private enum BackendRefusal: Error, Equatable {
    case rejected
}
