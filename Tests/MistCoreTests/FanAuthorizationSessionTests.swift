import Dispatch
import Foundation
import Testing

@testable import MistCore

private final class AuthorizationRig: @unchecked Sendable {
    enum Fault: Error, Equatable { case denied, canceled, invalidSignature, creation, launch }

    struct Worker: Equatable {
        let id: Int
        let authorization: Int
    }

    var hash = Data([1])
    var signatureValid = true
    var createFailure = false
    var authorizationFailure: Fault?
    var launchFailure = false
    var hashAfterAuthorization: Data?
    var onAuthorization: (() -> Void)?
    var identities: [Data] = []
    var created: [Int] = []
    var authorized: [Int] = []
    var destroyed: [Int] = []
    var rights: Set<Int> = []
    var workers: Set<Int> = []
    var nextWorker = 0

    func session() -> FanAuthorizationSession<Int> {
        FanAuthorizationSession(operations: .init(
            identity: { [self] _ in
                guard signatureValid else { throw Fault.invalidSignature }
                identities.append(hash)
                return hash
            },
            create: { [self] in
                if createFailure { throw Fault.creation }
                let reference = (created.last ?? 0) + 1
                created.append(reference)
                return reference
            },
            authorize: { [self] reference, _, _ in
                authorized.append(reference)
                onAuthorization?()
                if let authorizationFailure { throw authorizationFailure }
                rights.insert(reference)
                if let hashAfterAuthorization { hash = hashAfterAuthorization }
            },
            destroy: { [self] reference in
                destroyed.append(reference)
                rights.remove(reference)
            }
        ))
    }

    func start(_ session: FanAuthorizationSession<Int>,
               path: String = "/Applications/Mistwhisper.app/Contents/MacOS/SereinFan",
               check: () throws -> Void = {}) throws -> Worker {
        try session.withAuthorization(path: path, prompt: "Test", check: check) { reference in
            if launchFailure { throw Fault.launch }
            guard rights.contains(reference) else { throw Fault.denied }
            nextWorker += 1
            workers.insert(nextWorker)
            return Worker(id: nextWorker, authorization: reference)
        }
    }

    func restore(_ worker: Worker) {
        workers.remove(worker.id)
    }
}

private final class CancellationFlag: @unchecked Sendable {
    private let lock = NSLock()
    private var canceled = false

    func cancel() {
        lock.lock()
        canceled = true
        lock.unlock()
    }

    func check() throws {
        lock.lock()
        let value = canceled
        lock.unlock()
        if value { throw AuthorizationRig.Fault.canceled }
    }
}

private final class AuthorizationResult: @unchecked Sendable {
    private let lock = NSLock()
    private var result: Result<AuthorizationRig.Worker, any Error>?

    func set(_ value: Result<AuthorizationRig.Worker, any Error>) {
        lock.lock()
        result = value
        lock.unlock()
    }

    func get() -> Result<AuthorizationRig.Worker, any Error>? {
        lock.lock()
        defer { lock.unlock() }
        return result
    }
}

@Suite struct FanAuthorizationSessionTests {
    @Test func reusesAuthorizationAcrossRestoredWorkersAndDestroysItOnOwnerRelease() throws {
        let rig = AuthorizationRig()
        do {
            let session = rig.session()
            let first = try rig.start(session)
            rig.restore(first)
            let second = try rig.start(session)
            rig.restore(second)

            #expect(first.id != second.id)
            #expect(first.authorization == second.authorization)
            #expect(rig.created == [first.authorization])
            #expect(rig.authorized == [first.authorization, first.authorization])
            #expect(rig.identities == [Data([1]), Data([1]), Data([1]), Data([1])])
            #expect(rig.destroyed.isEmpty)
            #expect(rig.workers.isEmpty)
            #expect(rig.rights == [first.authorization])
        }
        #expect(rig.destroyed == [1])
        #expect(rig.rights.isEmpty)
    }

    @Test func changedIdentityOrPathRequiresNewAuthorization() throws {
        let rig = AuthorizationRig()
        let session = rig.session()
        let first = try rig.start(session)
        rig.restore(first)

        rig.hash = Data([2])
        let updated = try rig.start(session)
        #expect(updated.authorization != first.authorization)
        #expect(rig.destroyed == [first.authorization])
        #expect(rig.identities == [Data([1]), Data([1]), Data([2]), Data([2])])
        rig.restore(updated)

        let relocated = try rig.start(session, path: "/Applications/Other.app/Contents/MacOS/SereinFan")
        #expect(relocated.authorization != updated.authorization)
        #expect(rig.destroyed == [first.authorization, updated.authorization])
        #expect(rig.authorized == [first.authorization, updated.authorization, relocated.authorization])
        rig.restore(relocated)
    }

    @Test func changedIdentityDuringAuthorizationRejectsLaunchAndDiscardsReference() throws {
        let rig = AuthorizationRig()
        let session = rig.session()
        let first = try rig.start(session)
        rig.restore(first)
        rig.hashAfterAuthorization = Data([2])

        #expect(throws: (any Error).self) { try rig.start(session) }
        #expect(rig.destroyed == [first.authorization])
        #expect(rig.workers.isEmpty)
        #expect(rig.nextWorker == 1)
        #expect(rig.identities == [Data([1]), Data([1]), Data([1]), Data([2])])

        rig.hashAfterAuthorization = nil
        let next = try rig.start(session)
        #expect(next.authorization != first.authorization)
        #expect(Array(rig.identities.suffix(2)) == [Data([2]), Data([2])])
        rig.restore(next)
    }

    @Test func invalidSignatureNeverReusesCachedReference() throws {
        let rig = AuthorizationRig()
        let session = rig.session()
        let first = try rig.start(session)
        rig.restore(first)
        rig.signatureValid = false

        #expect(throws: AuthorizationRig.Fault.invalidSignature) { try rig.start(session) }
        #expect(rig.authorized == [first.authorization])
        #expect(rig.destroyed == [first.authorization])
        rig.signatureValid = true
        let next = try rig.start(session)
        #expect(next.authorization != first.authorization)
        rig.restore(next)
    }

    @Test func denialCreationAndLaunchFailuresDoNotCacheReferences() throws {
        let rig = AuthorizationRig()
        let session = rig.session()
        rig.createFailure = true
        #expect(throws: AuthorizationRig.Fault.creation) { try rig.start(session) }
        #expect(rig.created.isEmpty)

        rig.createFailure = false
        rig.authorizationFailure = .denied
        #expect(throws: AuthorizationRig.Fault.denied) { try rig.start(session) }
        #expect(rig.destroyed == [1])

        rig.authorizationFailure = nil
        let first = try rig.start(session)
        rig.restore(first)
        rig.authorizationFailure = .denied
        #expect(throws: AuthorizationRig.Fault.denied) { try rig.start(session) }
        #expect(rig.destroyed == [1, first.authorization])

        rig.authorizationFailure = nil
        rig.launchFailure = true
        #expect(throws: AuthorizationRig.Fault.launch) { try rig.start(session) }
        #expect(rig.destroyed == [1, first.authorization, 3])
        rig.launchFailure = false
        let next = try rig.start(session)
        #expect(next.authorization == 4)
        rig.restore(next)
    }

    @Test func cancellationDuringAuthorizationAndConcurrentInvalidationFreeOnce() throws {
        let rig = AuthorizationRig()
        let session = rig.session()
        let flag = CancellationFlag()
        let entered = DispatchSemaphore(value: 0)
        let resume = DispatchSemaphore(value: 0)
        let finished = DispatchSemaphore(value: 0)
        let invalidatorStarted = DispatchSemaphore(value: 0)
        let invalidated = DispatchSemaphore(value: 0)
        let result = AuthorizationResult()
        rig.onAuthorization = {
            entered.signal()
            resume.wait()
        }
        DispatchQueue.global().async {
            result.set(Result { try rig.start(session, check: flag.check) })
            finished.signal()
        }
        entered.wait()
        flag.cancel()
        DispatchQueue.global().async {
            invalidatorStarted.signal()
            session.invalidate()
            invalidated.signal()
        }
        invalidatorStarted.wait()
        resume.signal()
        finished.wait()
        invalidated.wait()

        switch result.get() {
        case .some(.failure(let error)): #expect(error as? AuthorizationRig.Fault == .canceled)
        default: Issue.record("Canceled authorization unexpectedly launched a worker")
        }
        #expect(rig.created == [1])
        #expect(rig.destroyed == [1])
        #expect(rig.workers.isEmpty)
        rig.onAuthorization = nil
        let next = try rig.start(session)
        #expect(next.authorization == 2)
        rig.restore(next)
    }

    @Test func closeWhileIdleDestroysAuthorizationAndRejectsRequests() throws {
        let rig = AuthorizationRig()
        let session = rig.session()
        let worker = try rig.start(session)
        rig.restore(worker)
        let identities = rig.identities

        session.close()
        #expect(rig.destroyed == [worker.authorization])
        #expect(rig.rights.isEmpty)
        #expect(throws: (any Error).self) { try rig.start(session) }
        #expect(rig.identities == identities)
        #expect(rig.destroyed == [worker.authorization])
    }

    @Test func closeDoesNotWaitForPendingAuthorizationAndPreventsLaunch() throws {
        let rig = AuthorizationRig()
        let session = rig.session()
        let previous = try rig.start(session)
        rig.restore(previous)
        let entered = DispatchSemaphore(value: 0)
        let resume = DispatchSemaphore(value: 0)
        let finished = DispatchSemaphore(value: 0)
        let closed = DispatchSemaphore(value: 0)
        let result = AuthorizationResult()
        rig.onAuthorization = {
            entered.signal()
            resume.wait()
        }
        DispatchQueue.global().async {
            result.set(Result { try rig.start(session) })
            finished.signal()
        }
        entered.wait()
        DispatchQueue.global().async {
            session.close()
            closed.signal()
        }
        let returnedBeforePrompt = closed.wait(timeout: .now() + .seconds(3)) == .success
        if returnedBeforePrompt {
            // The authorization call is still using this reference.
            #expect(rig.destroyed.isEmpty)
            #expect(rig.rights == [previous.authorization])
        }
        resume.signal()
        if !returnedBeforePrompt { closed.wait() }
        finished.wait()

        #expect(returnedBeforePrompt)
        switch result.get() {
        case .some(.failure(_)): break
        default: Issue.record("Shutdown unexpectedly launched a worker")
        }
        #expect(rig.destroyed == [previous.authorization])
        #expect(rig.rights.isEmpty)
        #expect(rig.nextWorker == 1)
        #expect(throws: (any Error).self) { try rig.start(session) }
        #expect(rig.destroyed == [previous.authorization])
    }
}
