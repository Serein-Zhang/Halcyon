import Foundation
import Testing

@testable import HalcyonCore
import enum HalcyonPlatform.DailyToolsPlatformError
import struct HalcyonPlatform.DailyQuittableApplication
import struct HalcyonPlatform.DailyToolActionRequest
import protocol HalcyonPlatform.DailyToolsActionsSystem
import protocol HalcyonPlatform.DailyTemporaryEffectSystem
import protocol HalcyonPlatform.KeepAwakeSystem
import enum HalcyonPlatform.KeyboardCleaningDuration

@MainActor
@Suite
struct LiveDailyToolsServiceTests {
    @Test(arguments: [DailyToolEffect.keepAwake(.system), .keepAwake(.display), .hideDesktopIcons, .cleanKeyboard])
    func activationReadsBackActualEffectBeforeNotifyingIndependentSubscribers(_ effect: DailyToolEffect) async throws {
        let fixture = DailyToolsFixture()
        var first = fixture.service.states.makeAsyncIterator()
        var second = fixture.service.states.makeAsyncIterator()
        let requested = fixture.clock.now.addingTimeInterval(45)
        let actual = requested
        try await fixture.service.activate(effect, until: requested)
        let firstSnapshot = try #require(await first.next())
        #expect(Set(firstSnapshot.keys) == Set(DailyTool.allCases))
        #expect(firstSnapshot[effect.tool] == .active(effect: effect, until: actual))
        #expect(await second.next() == firstSnapshot)
        #expect(fixture.owns(effect))
    }

    @Test(arguments: [DailyToolEffect.keepAwake(.system), .keepAwake(.display), .hideDesktopIcons, .cleanKeyboard])
    func deadlineRestoresOnlyItsEffectWithNoOpenPage(_ effect: DailyToolEffect) async throws {
        let fixture = DailyToolsFixture()
        let deadline = fixture.clock.now.addingTimeInterval(11)
        try await fixture.service.activate(effect, until: deadline)
        fixture.clock.advance(seconds: 10)
        #expect(fixture.owns(effect))
        fixture.clock.advance(seconds: 1)
        #expect(!fixture.owns(effect))
        #expect(await fixture.state(of: effect.tool) == .inactive)
    }

    @Test
    func expiryPublishesTheRestoredReadbackToAnExistingPage() async throws {
        let fixture = DailyToolsFixture()
        try await fixture.service.activate(.hideDesktopIcons, until: fixture.clock.now.addingTimeInterval(3))
        var originalSubscription = fixture.service.states.makeAsyncIterator()
        fixture.clock.advance(seconds: 3)
        #expect(await originalSubscription.next()?[.hideDesktopIcons] == .inactive)
    }

    @Test(arguments: [DailyToolEffect.keepAwake(.system), .keepAwake(.display), .hideDesktopIcons, .cleanKeyboard])
    func manualRestoreLeavesOtherToolsRunning(_ effect: DailyToolEffect) async throws {
        let fixture = DailyToolsFixture()
        let unaffected: DailyToolEffect = effect.tool == .keepAwake ? .hideDesktopIcons : .keepAwake(.system)
        try await fixture.service.activate(unaffected, until: nil)
        try await fixture.service.activate(effect, until: nil)
        try await fixture.service.deactivate(effect.tool)
        #expect(!fixture.owns(effect))
        #expect(await fixture.state(of: effect.tool) == .inactive)
        #expect(await fixture.state(of: unaffected.tool) == .active(effect: unaffected, until: nil))
    }

    @Test
    func appTerminationRestoresEveryOwnedToolEvenWithNoViewer() async throws {
        let fixture = DailyToolsFixture()
        let effects: [DailyToolEffect] = [.keepAwake(.display), .hideDesktopIcons, .cleanKeyboard]
        for effect in effects { try await fixture.service.activate(effect, until: nil) }
        fixture.service.restoreForTermination()
        for effect in effects {
            #expect(!fixture.owns(effect))
            #expect(await fixture.state(of: effect.tool) == .inactive)
        }
        await #expect(throws: ModuleServiceError.unavailable) {
            try await fixture.service.activate(.hideDesktopIcons, until: nil)
        }
    }

    @Test(arguments: [DailyToolEffect.keepAwake(.system), .keepAwake(.display), .hideDesktopIcons, .cleanKeyboard])
    func permissionFailuresAreNotPresentedAsOffOrActive(_ effect: DailyToolEffect) async throws {
        let fixture = DailyToolsFixture()
        let permission: DailyToolsPermission? = effect == .cleanKeyboard ? .inputMonitoring : nil
        let error = DailyToolsPlatformError.permissionDenied("Fixture permission denied", permission)
        fixture.block(effect.tool, with: error)
        let unavailable = DailyToolState.unavailable(reason: "Fixture permission denied", permission: permission)
        #expect(await fixture.state(of: effect.tool) == unavailable)
        await #expect(throws: error) { try await fixture.service.activate(effect, until: nil) }
        #expect(!fixture.owns(effect))
        #expect(await fixture.state(of: effect.tool) == unavailable)
    }

    @Test
    func keyboardWithoutRequestedDeadlineStillStopsAfterThirtySeconds() async throws {
        let fixture = DailyToolsFixture()
        let expectedDeadline = fixture.clock.now.addingTimeInterval(30)
        try await fixture.service.activate(.cleanKeyboard, until: nil)
        #expect(await fixture.state(of: .cleanKeyboard) == .active(effect: .cleanKeyboard, until: expectedDeadline))
        fixture.clock.advance(seconds: 29)
        #expect(fixture.keyboard.hasResources)
        fixture.clock.advance(seconds: 1)
        #expect(!fixture.keyboard.hasResources)
        #expect(await fixture.state(of: .cleanKeyboard) == .inactive)
    }

    @Test
    func keyboardAcceptsFiveMinutesAndCapsOneHourAtTenMinutes() async throws {
        let fiveMinuteFixture = DailyToolsFixture()
        let fiveMinuteDeadline = fiveMinuteFixture.clock.now.addingTimeInterval(300)
        try await fiveMinuteFixture.service.activate(.cleanKeyboard, until: fiveMinuteDeadline)
        #expect(
            await fiveMinuteFixture.state(of: .cleanKeyboard)
                == .active(effect: .cleanKeyboard, until: fiveMinuteDeadline))

        let oneHourFixture = DailyToolsFixture()
        let tenMinuteDeadline = oneHourFixture.clock.now.addingTimeInterval(KeyboardCleaningDuration.maximum)
        try await oneHourFixture.service.activate(
            .cleanKeyboard, until: oneHourFixture.clock.now.addingTimeInterval(3_600))
        #expect(
            await oneHourFixture.state(of: .cleanKeyboard)
                == .active(effect: .cleanKeyboard, until: tenMinuteDeadline))
    }

    @Test
    func failedActivationStaysRestorableUntilItsPartialEffectIsReleased() async throws {
        let fixture = DailyToolsFixture()
        fixture.desktop.isObservable = false
        fixture.desktop.restoreError = .operationFailed("Restore refused")
        await #expect(throws: DailyToolsPlatformError.self) {
            try await fixture.service.activate(.hideDesktopIcons, until: nil)
        }
        #expect(await fixture.state(of: .hideDesktopIcons) == .failed("Restore refused", canRestore: true))
        #expect(fixture.desktop.hasResources)
        fixture.desktop.restoreError = nil
        fixture.clock.advance(seconds: 2)
        #expect(!fixture.desktop.hasResources)
        #expect(await fixture.state(of: .hideDesktopIcons) == .inactive)
    }

    @Test
    func anUnobservedOwnedEffectStillOffersRestorationAndReportsARefusal() async throws {
        let fixture = DailyToolsFixture()
        try await fixture.service.activate(.hideDesktopIcons, until: nil)
        fixture.desktop.isObservable = false

        let readback = await fixture.state(of: .hideDesktopIcons)
        guard case .failed(_, canRestore: true) = readback else {
            Issue.record("The partially visible cover must remain restorable: \(readback)")
            return
        }

        let refusal = DailyToolsPlatformError.operationFailed("Restore refused")
        fixture.desktop.restoreError = refusal
        await #expect(throws: refusal) { try await fixture.service.deactivate(.hideDesktopIcons) }
        #expect(await fixture.state(of: .hideDesktopIcons) == .failed("Restore refused", canRestore: true))

        fixture.desktop.restoreError = nil
        try await fixture.service.deactivate(.hideDesktopIcons)
        #expect(await fixture.state(of: .hideDesktopIcons) == .inactive)
    }


    @Test(arguments: DailyToolAction.allCases)
    func oneOffActionsKeepTheSystemsResultsAndFailuresForTheNextPage(_ action: DailyToolAction) async throws {
        let fixture = DailyToolsFixture()
        let outcome: DailyToolActionResult
        switch action {
        case .sleepDisplay, .lockScreen, .startScreenSaver:
            outcome = .completed
        case .pickColor:
            outcome = .clipboard(.pickedColor(hex: "#FFFFFF"))
        case .plainTextClipboard:
            outcome = .clipboard(.plainText(characters: 0))
        case .recognizeClipboardText:
            outcome = .clipboard(.recognizedText(characters: 0))
        case .clearClipboard:
            outcome = .clipboard(.cleared)
        case .undoClipboardChange:
            outcome = .clipboardRestored
        case .quitApplications:
            outcome = .quitApplications([])
        case .ejectExternalDisks:
            outcome = .ejectedExternalDisks([
                .init(id: "one", name: "Backup", outcome: .ejected),
                .init(id: "two", name: "Media", outcome: .failed("Disk is in use")),
            ])
        }
        fixture.actions.outcome = outcome
        let request = DailyToolActionRequest(action)
        #expect(try await fixture.service.perform(request) == outcome)
        #expect(fixture.service.actionProgress.results[action] == outcome)
        #expect(fixture.service.actionProgress.pending == nil)

        let error = DailyToolsPlatformError.operationFailed("System refused the operation")
        fixture.actions.failure = error
        await #expect(throws: error) { try await fixture.service.perform(request) }
        #expect(fixture.service.actionProgress.results[action] == nil)
        #expect(fixture.service.actionProgress.errors[action] == "System refused the operation")
    }

    @Test
    func quitActionPassesTheConfirmedApplicationSnapshotUnchanged() async throws {
        let fixture = DailyToolsFixture()
        let application = DailyQuittableApplication(
            id: 42, name: "Editor", bundleIdentifier: "com.example.editor",
            launchDate: Date(timeIntervalSince1970: 1_800_000_000))
        let request = DailyToolActionRequest(
            .quitApplications, confirmedApplications: [application])
        let result = DailyToolActionResult.quitApplications([])
        fixture.actions.outcome = result

        #expect(try await fixture.service.perform(request) == result)
        #expect(fixture.actions.invocations == [request])
        #expect(fixture.service.actionProgress.results[.quitApplications] == result)
        #expect(fixture.service.actionProgress.pending == nil)
    }

    @Test
    func keyboardCleaningAndScreenPickingAreMutuallyExclusive() async throws {
        let fixture = DailyToolsFixture()
        try await fixture.service.activate(.cleanKeyboard, until: nil)
        #expect(fixture.service.actionAvailability(.pickColor) != .ready)
        await #expect(throws: DailyToolsPlatformError.self) {
            try await fixture.service.perform(DailyToolActionRequest(.pickColor))
        }
        #expect(fixture.actions.invocations.isEmpty)
        try await fixture.service.deactivate(.cleanKeyboard)

        let entered = AsyncStream<Void>.makeStream()
        let release = AsyncStream<Void>.makeStream()
        fixture.actions.beforePerform = { _ in
            entered.continuation.yield(())
            var iterator = release.stream.makeAsyncIterator()
            _ = await iterator.next()
        }
        let pickColor = Task {
            try await fixture.service.perform(DailyToolActionRequest(.pickColor))
        }
        var entry = entered.stream.makeAsyncIterator()
        #expect(await entry.next() != nil)
        #expect(fixture.service.actionProgress.pending == .pickColor)
        await #expect(throws: DailyToolsPlatformError.self) {
            try await fixture.service.activate(.cleanKeyboard, until: nil)
        }
        release.continuation.finish()
        entered.continuation.finish()
        #expect(try await pickColor.value == .completed)
        #expect(fixture.actions.invocations == [DailyToolActionRequest(.pickColor)])
    }

    @Test
    func lockIsNotPostedWhenAuthorizationIsMissingOrKeyboardIsIntercepted() async throws {
        let fixture = DailyToolsFixture()
        fixture.actions.capability = .unavailable(reason: "Authorization required", permission: .accessibility)
        await #expect(throws: DailyToolsPlatformError.permissionDenied("Authorization required", .accessibility)) {
            try await fixture.service.perform(DailyToolActionRequest(.lockScreen))
        }
        fixture.actions.capability = .ready
        try await fixture.service.activate(.cleanKeyboard, until: nil)
        await #expect(throws: DailyToolsPlatformError.self) {
            try await fixture.service.perform(DailyToolActionRequest(.lockScreen))
        }
        #expect(fixture.actions.invocations.isEmpty)
        try await fixture.service.deactivate(.cleanKeyboard)
        #expect(try await fixture.service.perform(DailyToolActionRequest(.lockScreen)) == .completed)
    }
}

@MainActor
private final class DailyToolsFixture {
    let clock = ManualDailyToolsClock()
    let power = TestDailyToolsPower()
    let desktop = TestDailyTemporaryEffect()
    let keyboard = TestDailyTemporaryEffect()
    let actions = TestDailyToolsActions()
    lazy var service = LiveDailyToolsService(
        power: power, desktop: desktop, keyboard: keyboard, actions: actions, clock: clock)

    func state(of tool: DailyTool) async -> DailyToolState? {
        var stream = service.states.makeAsyncIterator()
        return await stream.next()?[tool]
    }

    func owns(_ effect: DailyToolEffect) -> Bool {
        switch effect {
        case .keepAwake(let mode): power.mode == mode
        case .hideDesktopIcons: desktop.hasResources
        case .cleanKeyboard: keyboard.hasResources
        }
    }

    func block(_ tool: DailyTool, with error: DailyToolsPlatformError) {
        switch tool {
        case .keepAwake: power.error = error
        case .hideDesktopIcons: desktop.error = error
        case .cleanKeyboard: keyboard.error = error
        }
    }
}

@MainActor
private final class ManualDailyToolsClock: DailyToolsClock {
    private var timer: (id: UUID, date: Date, action: @MainActor @Sendable () -> Void)?
    var now = Date(timeIntervalSince1970: 1_800_000_000)

    func schedule(
        at date: Date, _ action: @escaping @MainActor @Sendable () -> Void
    ) -> @MainActor () -> Void {
        let id = UUID()
        timer = (id, date, action)
        return { [weak self] in if self?.timer?.id == id { self?.timer = nil } }
    }

    func advance(seconds: TimeInterval) {
        let target = now.addingTimeInterval(seconds)
        while let current = timer, current.date <= target {
            now = current.date
            timer = nil
            current.action()
        }
        now = target
    }
}

@MainActor
private final class TestDailyToolsPower: KeepAwakeSystem {
    var mode: KeepAwakeMode?
    var error: DailyToolsPlatformError?
    var hasResources: Bool { mode != nil }

    func readMode() throws -> KeepAwakeMode? {
        if let error { throw error }
        return mode
    }

    func enable(_ mode: KeepAwakeMode, for seconds: TimeInterval?) throws {
        if let error { throw error }
        self.mode = mode
    }

    func disable() { mode = nil }
}

@MainActor
private final class TestDailyTemporaryEffect: DailyTemporaryEffectSystem {
    var hasResources = false
    var isObservable = true
    var error: DailyToolsPlatformError?
    var restoreError: DailyToolsPlatformError?

    func readIsActive() throws -> Bool {
        if let error { throw error }
        return hasResources && isObservable
    }

    func enable(for seconds: TimeInterval?) throws {
        if let error { throw error }
        hasResources = true
    }

    func disable() throws {
        if let restoreError { throw restoreError }
        hasResources = false
    }

    func refresh() throws {}
}

@MainActor
private final class TestDailyToolsActions: DailyToolsActionsSystem {
    var capability: DailyToolActionAvailability = .ready
    var outcome: DailyToolActionResult = .completed
    var failure: DailyToolsPlatformError?
    var beforePerform: (@MainActor (DailyToolActionRequest) async -> Void)?
    var invocations: [DailyToolActionRequest] = []

    func availability(for action: DailyToolAction) -> DailyToolActionAvailability { capability }
    func perform(_ request: DailyToolActionRequest) async throws -> DailyToolActionResult {
        invocations.append(request)
        await beforePerform?(request)
        if let failure { throw failure }
        return outcome
    }
}
