import HalcyonTestSupport
import Combine
import Foundation
import HalcyonPlatform
import Testing

@testable import HalcyonApp
@testable import HalcyonCore

@MainActor
@Suite(.timeLimit(.minutes(1)))
struct DailyToolsCompactEntryTests {
    @Test func enableAndStopFollowReadback() async throws {
        let service = DailyToolsServiceStub()
        let model = DailyToolsCompactModel()
        let (readbacks, continuation) = AsyncStream<DailyToolsCompactModel.Readback>.makeStream()
        let subscription = model.$readback.sink { _ = continuation.yield($0) }
        let observation = Task { await model.observe(service) }
        defer {
            observation.cancel()
            subscription.cancel()
            continuation.finish()
        }
        var updates = readbacks.makeAsyncIterator()
        #expect(await updates.next() == .reading)
        #expect(await updates.next() == .snapshot(service.currentStates))
        #expect(model.status(isModuleEnabled: true, availability: service.availability) == .ready)

        let now = Date(timeIntervalSince1970: 1_800_000_000)
        let deadline = now.addingTimeInterval(3_600)
        await model.request(.enableKeepAwake, isModuleEnabled: true, service: service, now: now)
        #expect(service.requests == [.activate(.keepAwake(.system), deadline)])
        #expect(await updates.next() == .snapshot(service.currentStates))
        #expect(model.status(isModuleEnabled: true, availability: service.availability)
            == .active(.keepAwake, until: deadline, additional: 0))

        service.updatesReadback = false
        await model.request(.stop(.keepAwake), isModuleEnabled: true, service: service)
        #expect(model.status(isModuleEnabled: true, availability: service.availability).action == .stop(.keepAwake))

        service.deactivationErrors[.keepAwake] = TestFailure.denied
        await model.request(.stop(.keepAwake), isModuleEnabled: true, service: service, onlyActive: true)
        #expect(model.requestError == TestFailure.denied.localizedDescription)
        #expect(model.status(isModuleEnabled: true, availability: service.availability, onlyActive: true)
            == .active(.keepAwake, until: deadline, additional: 0))
        service.deactivationErrors[.keepAwake] = nil

        service.updatesReadback = true
        await model.request(.stop(.keepAwake), isModuleEnabled: true, service: service, onlyActive: true)
        #expect(await updates.next() == .snapshot(service.currentStates))
        #expect(model.status(isModuleEnabled: true, availability: service.availability) == .ready)
        #expect(model.status(isModuleEnabled: true, availability: service.availability, onlyActive: true) == .hidden)
        #expect(model.requestError == nil)
        #expect(service.requests == [
            .activate(.keepAwake(.system), deadline), .deactivate(.keepAwake),
            .deactivate(.keepAwake), .deactivate(.keepAwake),
        ])
    }

    @Test func recoveryTakesPriorityAndAnUnconfirmedRestoreRemainsActionable() async {
        let service = DailyToolsServiceStub(states: [
            .cleanKeyboard: .failed("未确认恢复", canRestore: true),
            .hideDesktopIcons: .active(effect: .hideDesktopIcons, until: nil),
        ])
        let model = DailyToolsCompactModel(initialStates: service.currentStates)
        #expect(model.status(isModuleEnabled: true, availability: service.availability).action == .restore(.cleanKeyboard))
        #expect(model.status(isModuleEnabled: true, availability: service.availability, onlyActive: true).action
            == .stop(.hideDesktopIcons))

        service.deactivationErrors[.cleanKeyboard] = TestFailure.denied
        await model.request(.restore(.cleanKeyboard), isModuleEnabled: true, service: service)
        #expect(model.requestError == TestFailure.denied.localizedDescription)
        #expect(model.status(isModuleEnabled: true, availability: service.availability).action == .restore(.cleanKeyboard))

        service.deactivationErrors[.cleanKeyboard] = nil
        let (readbacks, continuation) = AsyncStream<DailyToolsCompactModel.Readback>.makeStream()
        let subscription = model.$readback.sink { _ = continuation.yield($0) }
        let observation = Task { await model.observe(service) }
        defer {
            observation.cancel()
            subscription.cancel()
            continuation.finish()
        }
        var updates = readbacks.makeAsyncIterator()
        #expect(await updates.next() == .snapshot(service.currentStates))
        #expect(await updates.next() == .reading)
        #expect(await updates.next() == .snapshot(service.currentStates))
        await model.request(.restore(.cleanKeyboard), isModuleEnabled: true, service: service)
        #expect(await updates.next() == .snapshot(service.currentStates))
        #expect(model.requestError == nil)
        #expect(model.status(isModuleEnabled: true, availability: service.availability).action == .stop(.hideDesktopIcons))
        #expect(service.requests == [.deactivate(.cleanKeyboard), .deactivate(.cleanKeyboard)])
    }

    @Test func missingReadbackFailuresAndDisabledModuleDoNotOfferQuickActivation() async {
        let service = DailyToolsServiceStub()
        let model = DailyToolsCompactModel()
        #expect(model.status(isModuleEnabled: true, availability: service.availability) == .reading)
        await model.request(.enableKeepAwake, isModuleEnabled: true, service: service)
        #expect(service.requests.isEmpty)

        service.activationError = TestFailure.denied
        let ready = DailyToolsCompactModel(initialStates: service.currentStates)
        await ready.request(.enableKeepAwake, isModuleEnabled: true, service: service)
        #expect(ready.requestError == TestFailure.denied.localizedDescription)
        #expect(ready.status(isModuleEnabled: true, availability: service.availability) == .ready)

        service.currentStates[.keepAwake] = .failed("未确认启用")
        let failed = DailyToolsCompactModel(initialStates: service.currentStates)
        #expect(failed.status(isModuleEnabled: true, availability: service.availability)
            == .failed(.keepAwake, reason: "未确认启用", canRestore: false))
        #expect(failed.status(isModuleEnabled: true, availability: service.availability, onlyActive: true) == .hidden)
        await failed.request(.enableKeepAwake, isModuleEnabled: true, service: service)

        service.currentStates[.keepAwake] = .active(effect: .keepAwake(.system), until: nil)
        let active = DailyToolsCompactModel(initialStates: service.currentStates)
        #expect(active.status(isModuleEnabled: false, availability: service.availability) == .hidden)
        #expect(active.status(isModuleEnabled: false, availability: service.availability, onlyActive: true) == .hidden)
        await active.request(.stop(.keepAwake), isModuleEnabled: false, service: service, onlyActive: true)
        #expect(service.requests.count == 1)
    }

    @Test func keyboardCleaningIsFirstWhenMultipleToolsAreActive() {
        let deadline = Date(timeIntervalSince1970: 1_800_000_000)
        let service = DailyToolsServiceStub(states: [
            .keepAwake: .active(effect: .keepAwake(.system), until: nil),
            .cleanKeyboard: .active(effect: .cleanKeyboard, until: deadline),
        ])
        let model = DailyToolsCompactModel(initialStates: service.currentStates)
        #expect(model.status(isModuleEnabled: true, availability: service.availability)
            == .active(.cleanKeyboard, until: deadline, additional: 1))
    }

    @Test
    func keyboardCleaningUsesTheSavedDurationAndCapsItsDeadline() async throws {
        let isolatedDefaults = IsolatedDefaults(prefix: "halcyon.dailyToolsCompact")
        defer { isolatedDefaults.remove() }
        let defaults = isolatedDefaults.defaults

        let now = Date(timeIntervalSince1970: 1_800_000_000)
        defaults.set(90, forKey: DailyToolsPreferences.keyboardCleaningSecondsKey)
        let service = DailyToolsServiceStub()
        let model = DailyToolsCompactModel(initialStates: service.currentStates)
        await model.requestKeyboardCleaning(
            isModuleEnabled: true, service: service, now: now, defaults: defaults)
        #expect(service.requests == [.activate(.cleanKeyboard, now.addingTimeInterval(90))])
        model.cancelFeedback()

        defaults.set(900, forKey: DailyToolsPreferences.keyboardCleaningSecondsKey)
        #expect(DailyToolsPreferences.keyboardCleaningSeconds(in: defaults) == KeyboardCleaningDuration.maximum)
        let cappedService = DailyToolsServiceStub()
        let cappedModel = DailyToolsCompactModel(initialStates: cappedService.currentStates)
        await cappedModel.requestKeyboardCleaning(
            isModuleEnabled: true, service: cappedService, now: now, defaults: defaults)
        #expect(cappedService.requests == [
            .activate(.cleanKeyboard, now.addingTimeInterval(KeyboardCleaningDuration.maximum)),
        ])
        cappedModel.cancelFeedback()
    }

    @Test
    func quickActionFailureIsReported() async {
        let service = DailyToolsServiceStub()
        let model = DailyToolsCompactModel()
        service.performError = TestFailure.denied

        await model.request(.lockScreen, isModuleEnabled: true, service: service)

        #expect(service.requests == [.perform(DailyToolActionRequest(.lockScreen))])
        #expect(model.requestError == TestFailure.denied.localizedDescription)
    }

    @Test
    func quickActionsIgnoreRequestsWhileAnotherRequestIsPending() async {
        let service = DailyToolsServiceStub()
        let model = DailyToolsCompactModel()
        let entered = AsyncStream<Void>.makeStream()
        let release = AsyncStream<Void>.makeStream()
        service.beforePerform = { _ in
            entered.continuation.yield(())
            var iterator = release.stream.makeAsyncIterator()
            _ = await iterator.next()
        }
        let request = Task {
            defer { entered.continuation.finish() }
            await model.request(.lockScreen, isModuleEnabled: true, service: service)
        }
        var entry = entered.stream.makeAsyncIterator()
        #expect(await entry.next() != nil)

        await model.request(.sleepDisplay, isModuleEnabled: true, service: service)
        #expect(model.pending)
        #expect(service.requests == [.perform(DailyToolActionRequest(.lockScreen))])

        release.continuation.finish()
        await request.value
        #expect(service.requests == [.perform(DailyToolActionRequest(.lockScreen))])
        model.cancelFeedback()
    }

    private enum TestFailure: LocalizedError {
        case denied
        var errorDescription: String? { "测试替身拒绝操作" }
    }
}
