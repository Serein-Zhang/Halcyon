import HalcyonTestSupport
import Foundation
import HalcyonCore
import HalcyonPlatform
import Testing

@testable import HalcyonApp

@MainActor
@Suite
struct DailyToolsCommandsTests {
    @Test
    func disablingRestoresActiveAndRecoverableToolsBeforePersistingOff() async throws {
        let service = DailyToolsServiceStub(states: [
            .keepAwake: .active(effect: .keepAwake(.display), until: nil),
            .hideDesktopIcons: .failed("Cover status uncertain", canRestore: true),
            .cleanKeyboard: .active(effect: .cleanKeyboard, until: nil),
        ])
        let fixture = try Fixture(service: service)
        defer { withExtendedLifetime(fixture) {} }
        service.beforeDeactivation = { _ in
            #expect(fixture.model.isEnabled(.dailyTools))
            #expect(fixture.defaults.object(forKey: fixture.moduleKey) == nil)
        }

        try await fixture.commands.turnOffModule()

        #expect(service.requests == [.deactivate(.cleanKeyboard), .deactivate(.hideDesktopIcons), .deactivate(.keepAwake)])
        #expect(service.currentStates.values.allSatisfy { !$0.canRestore })
        #expect(!fixture.model.isEnabled(.dailyTools))
        #expect(fixture.defaults.object(forKey: fixture.moduleKey) as? Bool == false)
        let serviceClient: any DailyToolsService = fixture.commands
        await #expect(throws: DailyToolsCommandError.moduleDisabled) {
            try await serviceClient.activate(.hideDesktopIcons, until: nil)
        }
        await #expect(throws: DailyToolsCommandError.moduleDisabled) {
            try await serviceClient.deactivate(.keepAwake)
        }
        await #expect(throws: DailyToolsCommandError.moduleDisabled) {
            try await serviceClient.perform(DailyToolActionRequest(.sleepDisplay))
        }
        #expect(service.requests.count == 3)
    }

    @Test
    func aRestorationRefusalLeavesTheSwitchOnAndStillReleasesOtherTools() async throws {
        let refusal = RestoreRefusal()
        let service = DailyToolsServiceStub(states: [
            .keepAwake: .active(effect: .keepAwake(.system), until: nil),
            .hideDesktopIcons: .failed("Could not read cover", canRestore: true),
        ])
        service.deactivationErrors[.hideDesktopIcons] = refusal
        let fixture = try Fixture(service: service)
        defer { withExtendedLifetime(fixture) {} }

        do {
            try await fixture.commands.turnOffModule()
            Issue.record("A refused restore must not hide the module")
        } catch {
            #expect(error.localizedDescription.contains(refusal.localizedDescription))
        }

        #expect(fixture.model.isEnabled(.dailyTools))
        #expect(fixture.defaults.object(forKey: fixture.moduleKey) == nil)
        #expect(service.currentStates[.hideDesktopIcons]?.canRestore == true)
        #expect(service.currentStates[.keepAwake] == .inactive)
        service.deactivationErrors = [:]
        try await fixture.commands.turnOffModule()
        #expect(!fixture.model.isEnabled(.dailyTools))
        #expect(service.currentStates[.hideDesktopIcons] == .inactive)
    }

    @Test
    func aSuccessfulReturnWithoutConfirmedRestorationDoesNotTurnOffTheModule() async throws {
        let service = DailyToolsServiceStub(states: [
            .keepAwake: .active(effect: .keepAwake(.system), until: nil),
        ])
        service.updatesReadback = false
        let fixture = try Fixture(service: service)
        defer { withExtendedLifetime(fixture) {} }

        await #expect(throws: DailyToolsCommandError.self) { try await fixture.commands.turnOffModule() }

        #expect(service.requests == [.deactivate(.keepAwake)])
        #expect(fixture.model.isEnabled(.dailyTools))
        #expect(fixture.defaults.object(forKey: fixture.moduleKey) == nil)
    }

    @Test
    func incompleteReadbackDoesNotTurnOffTheModule() async throws {
        let service = DailyToolsServiceStub()
        service.currentStates[.cleanKeyboard] = nil
        let fixture = try Fixture(service: service)
        defer { withExtendedLifetime(fixture) {} }

        await #expect(throws: DailyToolsCommandError.stateUnavailable) {
            try await fixture.commands.turnOffModule()
        }
        #expect(fixture.model.isEnabled(.dailyTools))
        #expect(fixture.defaults.object(forKey: fixture.moduleKey) == nil)
    }

    @Test
    func moduleShutdownRejectsConcurrentStartsFromThePageAndHotkey() async throws {
        let service = DailyToolsServiceStub(states: [
            .hideDesktopIcons: .active(effect: .hideDesktopIcons, until: nil),
        ])
        let fixture = try Fixture(service: service)
        defer { withExtendedLifetime(fixture) {} }
        let entered = AsyncStream<Void>.makeStream()
        let release = AsyncStream<Void>.makeStream()
        service.beforeDeactivation = { _ in
            entered.continuation.yield(())
            var iterator = release.stream.makeAsyncIterator()
            _ = await iterator.next()
        }
        let shutdown = Task {
            defer { entered.continuation.finish() }
            try await fixture.commands.turnOffModule()
        }
        var entry = entered.stream.makeAsyncIterator()
        #expect(await entry.next() != nil)
        #expect(fixture.model.isEnabled(.dailyTools))
        let serviceClient: any DailyToolsService = fixture.commands
        await #expect(throws: DailyToolsCommandError.busy) {
            try await serviceClient.activate(.cleanKeyboard, until: nil)
        }
        await #expect(throws: DailyToolsCommandError.busy) {
            try await fixture.commands.toggleKeepAwake()
        }
        release.continuation.finish()
        try await shutdown.value

        #expect(service.requests == [.deactivate(.hideDesktopIcons)])
        #expect(!fixture.model.isEnabled(.dailyTools))
    }

    @Test
    func shutdownCannotHideAnEffectWhileItIsStarting() async throws {
        let service = DailyToolsServiceStub()
        let fixture = try Fixture(service: service)
        defer { withExtendedLifetime(fixture) {} }
        let entered = AsyncStream<Void>.makeStream()
        let release = AsyncStream<Void>.makeStream()
        service.beforeActivation = {
            entered.continuation.yield(())
            var iterator = release.stream.makeAsyncIterator()
            _ = await iterator.next()
        }
        let start = Task {
            defer { entered.continuation.finish() }
            try await fixture.commands.startKeepAwake(.system, minutes: nil)
        }
        var entry = entered.stream.makeAsyncIterator()
        #expect(await entry.next() != nil)
        await #expect(throws: DailyToolsCommandError.busy) {
            try await fixture.commands.turnOffModule()
        }
        #expect(fixture.model.isEnabled(.dailyTools))
        #expect(fixture.defaults.object(forKey: fixture.moduleKey) == nil)
        release.continuation.finish()
        try await start.value

        try await fixture.commands.turnOffModule()
        #expect(service.requests == [.activate(.keepAwake(.system), nil), .deactivate(.keepAwake)])
        #expect(service.currentStates[.keepAwake] == .inactive)
        #expect(!fixture.model.isEnabled(.dailyTools))
    }

    private struct RestoreRefusal: LocalizedError {
        var errorDescription: String? { "The desktop cover could not be released" }
    }

    @MainActor
    private struct Fixture {
        let isolatedDefaults: IsolatedDefaults
        let moduleKey = SettingsKey.moduleEnabled(.dailyTools)
        let defaults: UserDefaults
        let model: AppModel
        let commands: DailyToolsCommands

        init(service: DailyToolsServiceStub) throws {
            let isolatedDefaults = IsolatedDefaults(prefix: "halcyon.dailyToolsCommands")
            self.isolatedDefaults = isolatedDefaults
            let defaults = isolatedDefaults.defaults
            self.defaults = defaults
            let model = AppModel(settings: AppSettings(defaults: defaults))
            self.model = model
            commands = DailyToolsCommands(service: service, model: model, defaults: defaults)
        }

    }
}
