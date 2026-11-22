import Foundation
import MistCore
import Testing

@testable import SereinFan

@Test(arguments: [false, true]) @MainActor
func restoreCanCancelAPendingApplyAndRejectsDuplicates(quitting: Bool) async throws {
    let client = ControlledFanClient(expecting: [.apply, .restore])
    let state = PanelState(client: client)
    await state.refreshControlStatus()
    let apply = try #require(state.apply([0: 3000], preset: nil))
    await client.waitForCall(.apply)
    #expect(!state.allowsApply)
    #expect(state.allowsRestore)

    let restore = try #require(quitting ? state.restoreForQuit() : state.restore())
    #expect(apply.isCancelled)
    #expect(!state.allowsApply)
    #expect(!state.allowsRestore)
    #expect(state.restore() == nil)
    await client.waitForCall(.restore)

    // Canceling the request can finish apply before the client confirms restoration.
    await client.finish(.apply, status: .recovering("正在将风扇控制交回系统。"), error: .canceled)
    await apply.value
    #expect(!state.allowsApply)
    #expect(!state.allowsRestore)
    #expect(state.apply([0: 3000], preset: nil) == nil)
    #expect(state.error == nil)

    await client.finish(.restore, status: .ready)
    let failure = await restore.value
    let calls = await client.calls
    #expect(failure == nil)
    #expect(calls == [.apply, .restore])
    #expect(state.allowsApply == !quitting)
    #expect(!state.allowsRestore)
}

@Test @MainActor
func lateApplyStatusCannotOverwriteFailedRestoration() async throws {
    let client = ControlledFanClient(expecting: [.apply, .restore, .restore])
    let state = PanelState(client: client)
    await state.refreshControlStatus()
    let apply = try #require(state.apply([0: 3000], preset: nil))
    await client.waitForCall(.apply)
    await client.holdNextStatus()
    await client.finish(.apply, status: .overriding)
    await client.waitForHeldStatus()
    #expect(state.allowsRestore)

    let restore = try #require(state.restore())
    await client.waitForCall(.restore)
    let detail = ControlFailure.unconfirmed.localizedDescription
    await client.finish(.restore, status: .recovering(detail), error: .unconfirmed)
    let failure = await restore.value
    let recoveryError = state.error
    #expect(failure == detail)
    #expect(recoveryError?.contains(detail) == true)
    #expect(state.controlMessage == detail)
    #expect(!state.allowsApply)
    #expect(state.allowsRestore)

    // An old status read and a successful apply result must not erase the failed restore.
    await client.releaseHeldStatus()
    await apply.value
    #expect(state.error == recoveryError)
    #expect(state.controlMessage == detail)
    #expect(!state.allowsApply)
    #expect(state.allowsRestore)

    let retry = try #require(state.restore())
    await client.waitForCall(.restore)
    #expect(!state.allowsRestore)
    await client.finish(.restore, status: .ready)
    let retryFailure = await retry.value
    #expect(retryFailure == nil)
    #expect(state.error == nil)
    #expect(state.allowsApply)
}

@Test(arguments: [false, true]) @MainActor
func quitJoinsPendingRestoreAndLocksControls(restoreFails: Bool) async throws {
    let client = ControlledFanClient(status: .overriding, expecting: [.restore])
    let state = PanelState(client: client)
    await state.refreshControlStatus()
    let restore = try #require(state.restore())
    await client.waitForCall(.restore)
    let quitting = try #require(state.restoreForQuit())
    #expect(state.restoreForQuit() == nil)
    #expect(state.restore() == nil)
    #expect(!state.allowsApply)
    #expect(!state.allowsRestore)

    let detail = ControlFailure.unconfirmed.localizedDescription
    await client.finish(.restore, status: restoreFails ? .recovering(detail) : .ready,
                        error: restoreFails ? .unconfirmed : nil)
    let quitFailure = await quitting.value
    let restoreFailure = await restore.value
    let calls = await client.calls
    #expect(quitFailure == (restoreFails ? detail : nil))
    #expect(restoreFailure == quitFailure)
    #expect(calls == [.restore])
    #expect(!state.allowsApply)
    #expect(!state.allowsRestore)
    if restoreFails {
        #expect(state.controlMessage.contains(detail))
        state.keepOpenAfterFailedQuit()
        #expect(!state.allowsApply)
        #expect(state.allowsRestore)
    }
}

@Test(arguments: [false, true]) @MainActor
func restoreCancelsApplyBeforeItReachesClient(quitting: Bool) async throws {
    let client = ControlledFanClient(expecting: [.restore])
    let state = PanelState(client: client)
    await state.refreshControlStatus()
    let apply = try #require(state.apply([0: 3000], preset: nil))
    // No suspension on the main actor between queuing the apply and requesting the stop.
    let restore = try #require(quitting ? state.restoreForQuit() : state.restore())
    #expect(apply.isCancelled)
    await apply.value
    await client.waitForCall(.restore)
    await client.finish(.restore, status: .ready)
    let failure = await restore.value
    let calls = await client.calls
    #expect(failure == nil)
    #expect(calls == [.restore])
}

private enum ControlFailure: LocalizedError {
    case canceled, unconfirmed, unexpectedCall

    var errorDescription: String? {
        switch self {
        case .canceled: return "本次风扇控制请求已撤回。"
        case .unconfirmed: return "尚无恢复确认；若持续无法恢复，请重新启动 Mac。"
        case .unexpectedCall: return "Unexpected test client call"
        }
    }
}

private actor ControlledFanClient: PanelControlClient {
    enum Operation: Hashable, Sendable { case apply, restore }

    private(set) var calls: [Operation] = []
    private var currentStatus: FanControlStatus
    private var expectedCalls: ArraySlice<Operation>
    private var pending: [Operation: CheckedContinuation<Void, any Error>] = [:]
    private var callObservers: [Operation: CheckedContinuation<Void, Never>] = [:]
    private var holdStatus = false
    private var heldStatus: (FanControlStatus, CheckedContinuation<FanControlStatus, Never>)?
    private var statusObserver: CheckedContinuation<Void, Never>?

    init(status: FanControlStatus = .ready, expecting calls: [Operation]) {
        currentStatus = status
        expectedCalls = calls[...]
    }

    func apply(_ speeds: [Int: Int]) async throws { try await suspend(.apply) }
    func restore() async throws { try await suspend(.restore) }

    func status() async -> FanControlStatus {
        let observed = currentStatus
        guard holdStatus else { return observed }
        holdStatus = false
        return await withCheckedContinuation { continuation in
            heldStatus = (observed, continuation)
            statusObserver?.resume()
            statusObserver = nil
        }
    }

    func waitForCall(_ operation: Operation) async {
        guard pending[operation] == nil else { return }
        await withCheckedContinuation { callObservers[operation] = $0 }
    }

    func finish(_ operation: Operation, status: FanControlStatus, error: ControlFailure? = nil) {
        guard let completion = pending.removeValue(forKey: operation) else {
            preconditionFailure("No pending \(operation) to finish")
        }
        currentStatus = status
        if let error { completion.resume(throwing: error) } else { completion.resume() }
    }

    func holdNextStatus() { holdStatus = true }

    func waitForHeldStatus() async {
        guard heldStatus == nil else { return }
        await withCheckedContinuation { statusObserver = $0 }
    }

    func releaseHeldStatus() {
        guard let (observed, continuation) = heldStatus else {
            preconditionFailure("No held status to release")
        }
        heldStatus = nil
        continuation.resume(returning: observed)
    }

    private func suspend(_ operation: Operation) async throws {
        calls.append(operation)
        guard expectedCalls.first == operation, pending[operation] == nil else {
            throw ControlFailure.unexpectedCall
        }
        expectedCalls.removeFirst()
        try await withCheckedThrowingContinuation { continuation in
            pending[operation] = continuation
            callObservers.removeValue(forKey: operation)?.resume()
        }
    }
}
