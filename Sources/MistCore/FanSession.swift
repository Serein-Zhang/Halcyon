internal import CSMC
import Darwin
import Dispatch
import Foundation
import Security
import os

package enum FanControlStatus: Sendable {
    case unavailable(String)
    case ready
    case overriding(remaining: Duration)
    case recovering(String)
}

package actor FanControlClient {
    private enum Phase {
        case idle
        case authorizing(SessionAttempt)
        case canceling(SessionAttempt)
        case waitingForWorker(SessionAttempt, SessionChannel)
        case starting(SessionChannel, replyBy: ContinuousClock.Instant, expires: ContinuousClock.Instant)
        case active(SessionChannel, replyBy: ContinuousClock.Instant, expires: ContinuousClock.Instant)
        case stopping(SessionChannel, reason: String, replyBy: ContinuousClock.Instant?)
        case lost(String)
    }

    private let executable: URL
    private let authorization = makeFanAuthorizationSession()
    private var phase: Phase = .idle
    private var probe: (at: ContinuousClock.Instant, status: FanControlStatus)?
    private var applying: CheckedContinuation<Void, any Error>?
    private var restoring: [CheckedContinuation<Void, any Error>] = []

    package init(executable: URL) {
        self.executable = executable
    }

    package func status() -> FanControlStatus {
        switch phase {
        case .idle:
            let now = ContinuousClock.now
            if let probe, now - probe.at < .seconds(5) { return probe.status }
            let status: FanControlStatus
            do {
                _ = try workerPath()
                try FanOverride.probe()
                status = .ready
            } catch {
                status = .unavailable(error.localizedDescription)
            }
            probe = (now, status)
            return status
        case .authorizing, .waitingForWorker:
            return .unavailable("正在等待管理员授权及风扇助手就绪。")
        case .canceling:
            return .unavailable("本次请求已撤回，正在等待系统授权流程结束。")
        case .starting:
            return .recovering("正在等待风扇目标回读和实际转速确认。")
        case let .active(_, _, expires):
            return .overriding(remaining: max(.zero, expires - .now))
        case let .stopping(_, reason, _), let .lost(reason):
            return .recovering(reason)
        }
    }

    package func apply(_ speeds: [Int: Int]) async throws {
        guard case .idle = phase else {
            throw SessionError("上一次风扇控制尚未结束，不能开始新的控制。")
        }
        let start = try SessionWire.start(speeds)
        let path: String
        do {
            path = try workerPath()
            try Task.checkCancellation()
        } catch {
            authorization.invalidate()
            throw error
        }
        try FanOverride.probe()
        let values = speeds.sorted { $0.key < $1.key }.map { "风扇 \($0.key + 1)：\($0.value) RPM" }
        let prompt = (["允许听岚临时控制本机风扇（最长 5 分钟）？"] + values).joined(separator: "\n")
        let attempt = SessionAttempt()
        let deadline = ContinuousClock.now + SessionWire.authorizationTime
        let onCancel: @Sendable () -> Void = {
            attempt.cancel()
            Task { await self.cancel(attempt) }
        }
        try await withTaskCancellationHandler(operation: {
            try await self.begin(attempt, path: path, prompt: prompt, start: start, deadline: deadline)
        }, onCancel: onCancel)
    }

    private func begin(_ attempt: SessionAttempt, path: String, prompt: String, start: Data,
                       deadline: ContinuousClock.Instant) async throws {
        try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<Void, any Error>) in
            guard case .idle = phase else {
                continuation.resume(throwing: SessionError("另一次风扇控制已开始。"))
                return
            }
            do {
                try attempt.check(until: deadline)
            } catch {
                continuation.resume(throwing: error)
                return
            }
            phase = .authorizing(attempt)
            applying = continuation
            let expiration = Task {
                do { try await Task.sleep(until: deadline, clock: .continuous) }
                catch { return }
                cancelBeforeStart(attempt, reason: SessionWire.timeout)
            }
            Task {
                await prepare(attempt, path: path, prompt: prompt, start: start, deadline: deadline)
                expiration.cancel()
            }
        }
    }

    package func restore() async throws {
        try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<Void, any Error>) in
            switch phase {
            case .idle, .canceling:
                continuation.resume()
            case let .authorizing(attempt), let .waitingForWorker(attempt, _):
                cancelBeforeStart(attempt, reason: SessionWire.canceled)
                continuation.resume()
            case let .starting(channel, _, _), let .active(channel, _, _):
                restoring.append(continuation)
                requestStop(channel, reason: "正在将风扇控制交回系统。")
            case let .stopping(channel, reason, deadline):
                restoring.append(continuation)
                if deadline == nil {
                    phase = .stopping(channel, reason: reason, replyBy: .now + SessionWire.recoveryTime)
                }
            case let .lost(reason):
                continuation.resume(throwing: SessionError(reason))
            }
        }
    }

    /// Called after quit restoration; never waits for an outstanding system authorization.
    package func releaseAuthorizationForQuit() async {
        switch phase {
        case let .authorizing(attempt), let .canceling(attempt), let .waitingForWorker(attempt, _):
            attempt.cancel()
        default:
            break
        }
        authorization.close()
    }

    private func prepare(_ attempt: SessionAttempt, path: String, prompt: String, start: Data,
                         deadline: ContinuousClock.Instant) async {
        do {
            let authorization = self.authorization
            let channel: SessionChannel = try await withCheckedThrowingContinuation { continuation in
                DispatchQueue.global(qos: .userInitiated).async {
                    continuation.resume(with: Result {
                        try launchWorker(path: path, prompt: prompt, attempt: attempt, deadline: deadline,
                                         authorization: authorization)
                    })
                }
            }
            guard case let .authorizing(current) = phase, current === attempt else {
                channel.disconnect()
                if case let .canceling(current) = phase, current === attempt {
                    authorization.invalidate()
                    reset()
                }
                return
            }
            try attempt.check(until: deadline)
            phase = .waitingForWorker(attempt, channel)
            let ready = try await channel.next(until: min(deadline, .now + SessionWire.handshakeTime))
            guard case let .waitingForWorker(current, _) = phase, current === attempt else { return }
            if ready.kind == .rejected {
                authorization.invalidate()
                throw SessionError(ready.detail)
            }
            guard ready.kind == .ready, ready.payload.isEmpty else {
                authorization.invalidate()
                throw SessionWire.invalid
            }
            try attempt.check(until: deadline)

            // Commit on the actor, not the authorization queue: before here, sleep/quit can
            // abandon the worker knowing it has no request. One complete frame commits it.
            let now = ContinuousClock.now
            try channel.send(start, until: min(deadline, now + SessionWire.writeTime))
            phase = .starting(channel, replyBy: now + SessionWire.handshakeTime, expires: now + SessionWire.lease)
            Task { await self.observe(channel) }
        } catch {
            switch phase {
            case let .authorizing(current) where current === attempt:
                authorization.invalidate()
                finishApply(.failure(error))
                reset()
            case let .canceling(current) where current === attempt:
                authorization.invalidate()
                reset()
            case let .waitingForWorker(current, channel) where current === attempt:
                if let failure = error as? SessionError,
                   failure == SessionWire.canceled || failure == SessionWire.timeout {
                    authorization.invalidate()
                }
                channel.disconnect()
                finishApply(.failure(error))
                reset()
            default:
                break
            }
        }
    }

    private func workerPath() throws -> String {
        let bundle = Bundle.main
        guard executable.isFileURL, bundle.bundleIdentifier == "com.serein.mistwhisper",
            bundle.bundleURL.pathExtension.lowercased() == "app",
            let bundled = bundle.executableURL, bundled.lastPathComponent == "SereinFan"
        else { throw SessionError("风扇控制只能从已签名的听岚应用启动。") }
        let path = bundled.resolvingSymlinksInPath().path
        let expected = bundle.bundleURL.resolvingSymlinksInPath().path + "/Contents/MacOS/SereinFan"
        guard path.hasPrefix("/"), path == expected, executable.resolvingSymlinksInPath().path == path,
            geteuid() != 0
        else { throw SessionError("风扇控制需要未提权的听岚应用及其固定的可执行文件。") }
        return path
    }

    private func cancel(_ attempt: SessionAttempt) {
        switch phase {
        case let .starting(channel, _, _), let .active(channel, _, _):
            guard channel.attempt === attempt else { return }
            authorization.invalidate()
            requestStop(channel, reason: SessionWire.canceled.message)
        default:
            cancelBeforeStart(attempt, reason: SessionWire.canceled)
        }
    }

    private func cancelBeforeStart(_ attempt: SessionAttempt, reason: SessionError) {
        switch phase {
        case let .authorizing(current) where current === attempt:
            attempt.cancel()
            phase = .canceling(attempt)
            finishApply(.failure(reason))
        case let .waitingForWorker(current, channel) where current === attempt:
            attempt.cancel()
            channel.disconnect()
            authorization.invalidate()
            finishApply(.failure(reason))
            reset()
        default:
            break
        }
    }

    private func finishApply(_ result: Result<Void, any Error>) {
        applying?.resume(with: result)
        applying = nil
    }

    private func finishRestores(_ result: Result<Void, any Error>) {
        for waiter in restoring { waiter.resume(with: result) }
        restoring.removeAll(keepingCapacity: true)
    }

    private func reset() {
        phase = .idle
        probe = nil
    }

    private func requestStop(_ channel: SessionChannel, reason: String) {
        let deadline = ContinuousClock.now + SessionWire.recoveryTime
        phase = .stopping(channel, reason: reason, replyBy: deadline)
        finishApply(.failure(SessionError(reason)))
        // Close only the writing half even if stop cannot be delivered. EOF is a stop as well;
        // keep the receiving half so the same worker can confirm its restoration.
        do { try channel.send(SessionWire.stop, until: .now + SessionWire.writeTime) }
        catch { phase = .stopping(channel, reason: "\(reason) \(error.localizedDescription)", replyBy: deadline) }
        if let error = channel.shutdownCommands() { loseWorker(channel, detail: error.localizedDescription) }
    }

    private func observe(_ channel: SessionChannel) async {
        while let deadline = responseDeadline(for: channel) {
            let reply: SessionWire.Frame
            do {
                reply = try await channel.next(until: deadline)
            } catch let error as SessionError where error == SessionWire.timeout {
                updateTimeout(for: channel)
                continue
            } catch {
                if responseDeadline(for: channel) != nil { loseWorker(channel, detail: error.localizedDescription) }
                return
            }
            guard responseDeadline(for: channel) != nil else { return }
            // Do not accept a late activation/heartbeat after its phase deadline. Restoration
            // acknowledgements remain useful even after the caller stopped waiting for them.
            if reply.kind == .engaged || reply.kind == .heartbeat { updateTimeout(for: channel) }
            guard responseDeadline(for: channel) != nil else { return }
            switch (reply.kind, phase) {
            case (.engaged, .starting(_, _, let expires)) where reply.payload.isEmpty:
                do { try channel.attempt.check(until: expires) } catch {
                    requestStop(channel, reason: error.localizedDescription)
                    continue
                }
                phase = .active(channel, replyBy: .now + SessionWire.heartbeatTime, expires: expires)
                finishApply(.success(()))
            case (.heartbeat, .active(_, _, let expires)) where reply.payload.isEmpty:
                phase = .active(channel, replyBy: .now + SessionWire.heartbeatTime, expires: expires)
            case (.engaged, .stopping), (.heartbeat, .stopping):
                break  // In flight before the stop request; only a restoration reply can clear it.
            case (.recovering, _):
                let reason = "\(reply.detail) 若持续无法恢复，请重新启动 Mac。"
                phase = .stopping(channel, reason: reason, replyBy: nil)
                finishApply(.failure(SessionError(reason)))
                finishRestores(.failure(SessionError(reason)))
            case (.restored, _):
                finishApply(.failure(SessionError(reply.detail.isEmpty ? "风扇已交回系统。" : reply.detail)))
                finishRestores(.success(()))
                channel.disconnect()
                reset()
                return
            case (.failed, _):
                loseWorker(channel, detail: reply.detail)
                return
            default:
                loseWorker(channel, detail: SessionWire.invalid.localizedDescription)
                return
            }
        }
    }

    private func responseDeadline(for channel: SessionChannel) -> ContinuousClock.Instant? {
        let tick = ContinuousClock.now + SessionWire.statusTick
        switch phase {
        case let .starting(current, replyBy, expires), let .active(current, replyBy, expires):
            return current === channel ? min(tick, replyBy, expires) : nil
        case let .stopping(current, _, replyBy):
            return current === channel ? min(tick, replyBy ?? tick) : nil
        default:
            return nil
        }
    }

    private func updateTimeout(for channel: SessionChannel) {
        let now = ContinuousClock.now
        switch phase {
        case let .starting(current, replyBy, expires), let .active(current, replyBy, expires):
            guard current === channel else { return }
            if now >= expires {
                requestStop(channel, reason: "本次风扇控制已到期，正在交回系统。")
            } else if now >= replyBy {
                requestStop(channel, reason: "风扇助手未及时响应，正在交回系统。")
            }
        case let .stopping(current, reason, replyBy):
            guard current === channel, let replyBy, now >= replyBy else { return }
            let hint = "尚无恢复确认；若持续无法恢复，请重新启动 Mac。"
            let failure = reason.hasSuffix(hint) ? reason : "\(reason) \(hint)"
            phase = .stopping(channel, reason: failure, replyBy: nil)
            finishRestores(.failure(SessionError(failure)))
        default:
            break
        }
    }

    private func loseWorker(_ channel: SessionChannel, detail: String) {
        let previous: String
        if case let .stopping(_, reason, _) = phase { previous = "\(reason) " } else { previous = "" }
        let reason = "\(previous)\(detail) 无法确认风扇已交回系统，请重新启动 Mac。"
        phase = .lost(reason)
        sessionLog.error("Fan restoration unconfirmed: \(reason, privacy: .public)")
        let failure = SessionError(reason)
        finishApply(.failure(failure))
        finishRestores(.failure(failure))
        channel.disconnect()
    }
}

package enum FanControlWorker {
    private enum Stop: LocalizedError {
        case requested
        var errorDescription: String? { "已收到交回系统的请求。" }
    }

    package static func run() -> Int32 {
        guard geteuid() == 0 else { return EX_NOPERM }
        let descriptor = STDIN_FILENO
        guard CSMCFanPrepareChannel(descriptor) == 0 else { return EX_NOPERM }
        let verification = CSMCFanVerifyWorker()
        guard verification == errAuthorizationSuccess else {
            try? report(.rejected, authorizationError("风扇助手未收到有效的系统授权", verification).message,
                        to: descriptor)
            return EX_NOPERM
        }
        let signalError = CSMCFanInstallSignalHandlers()
        guard signalError == 0 else {
            try? report(.rejected, posixError("安装风扇助手的退出处理器", signalError).message, to: descriptor)
            return EX_OSERR
        }

        let lock: Int32
        do { lock = try acquireLock() }
        catch {
            try? report(.rejected, error.localizedDescription, to: descriptor)
            return EX_TEMPFAIL
        }
        defer { _ = close(lock) }

        do {
            try checkSignal()
            try report(.ready, to: descriptor)
        } catch {
            try? report(.rejected, error.localizedDescription, to: descriptor)
            return EX_IOERR
        }
        return runSession(descriptor: descriptor) { try FanOverride(targets: $0) }
    }

    /// Serves one prepared channel; the live caller holds the authorization and worker lock.
    internal static func runSession(
        descriptor: Int32, makeTransaction: ([Int: Int]) throws -> FanOverride
    ) -> Int32 {
        var input = SessionWire.Reader(descriptor: descriptor, worker: true)
        let waitingSince = (ContinuousClock.now, SuspendingClock.now)
        let startBy = waitingSince.0 + SessionWire.handshakeTime
        let transaction: FanOverride
        let started: (ContinuousClock.Instant, SuspendingClock.Instant)
        do {
            let frame = try input.next(until: startBy)
            try checkTiming(since: waitingSince, until: startBy, expiry: SessionWire.timeout)
            if frame.kind == .stop { try requireStop(frame) }
            started = (ContinuousClock.now, SuspendingClock.now)
            let request = try SessionWire.targets(frame)
            transaction = try makeTransaction(request)
            // Detect a stop, trailing request, or EOF already queued before the first write.
            try checkTiming(since: waitingSince, until: startBy, expiry: SessionWire.timeout)
            if let frame = try input.available(until: startBy) { try requireStop(frame) }
            guard !input.hasPartialFrame else { throw SessionWire.invalid }
        } catch Stop.requested {
            do { try report(.restored, to: descriptor) } catch { return EX_IOERR }
            return EXIT_SUCCESS
        } catch {
            // The start was rejected before any mutation. Report that explicitly even when
            // the app sent a complete frame and is already waiting for a restoration result.
            try? report(.restored, error.localizedDescription, to: descriptor)
            return EX_DATAERR
        }

        do {
            try supervise(transaction, input: &input, descriptor: descriptor, started: started)
        } catch Stop.requested {
            return restore(transaction, reason: "", descriptor: descriptor)
        } catch {
            return restore(transaction, reason: error.localizedDescription, descriptor: descriptor)
        }
    }

    private static func acquireLock() throws -> Int32 {
        // /var/run is root-owned. Never unlink the inode: another worker can already have it open.
        _ = umask(0o077)
        let lock = open("/var/run/com.serein.mistwhisper.fan.lock",
                        O_CREAT | O_RDWR | O_NOFOLLOW | O_CLOEXEC | O_NONBLOCK, mode_t(0o600))
        guard lock >= 0 else { throw posixError("打开风扇控制锁") }
        var retained = false
        defer { if !retained { _ = close(lock) } }
        var data = stat()
        guard fstat(lock, &data) == 0 else { throw posixError("验证风扇控制锁") }
        guard data.st_uid == 0, data.st_nlink == 1,
            data.st_mode & mode_t(S_IFMT) == mode_t(S_IFREG), data.st_mode & 0o777 == 0o600
        else { throw SessionError("风扇控制锁的所有者、类型或权限无效。") }
        guard flock(lock, LOCK_EX | LOCK_NB) == 0 else {
            if errno == EWOULDBLOCK { throw SessionError("另一个听岚风扇助手仍持有控制权。") }
            throw posixError("锁定风扇控制")
        }
        retained = true
        return lock
    }

    private static func supervise(
        _ transaction: FanOverride, input: inout SessionWire.Reader, descriptor: Int32,
        started: (ContinuousClock.Instant, SuspendingClock.Instant)
    ) throws -> Never {
        let leaseEnds = started.0 + SessionWire.lease
        let confirmationEnds = min(leaseEnds, started.0 + SessionWire.handshakeTime)
        var lastCycle = started.0
        var confirmed = false

        func checkpoint(_ input: inout SessionWire.Reader) throws {
            let deadline = confirmed ? leaseEnds : confirmationEnds
            try checkTiming(since: started, until: deadline,
                            expiry: confirmed ? SessionWire.expired : SessionWire.timeout,
                            lastCycle: lastCycle)
            if let frame = try input.available(until: deadline) { try requireStop(frame) }
            guard !input.hasPartialFrame else { throw SessionWire.invalid }
        }

        try transaction.engage { try checkpoint(&input) }
        while true {
            let cycleStarted = ContinuousClock.now
            let progress = try transaction.check { try checkpoint(&input) }
            lastCycle = cycleStarted
            let next: ContinuousClock.Instant
            switch progress {
            case .pending(let remaining):
                next = min(confirmationEnds, .now + min(remaining, SessionWire.verificationTick))
            case .active:
                let deadline = confirmed ? leaseEnds : confirmationEnds
                let status = confirmed ? SessionWire.heartbeat : SessionWire.engaged
                try SessionWire.send(status, descriptor: descriptor,
                                     until: min(deadline, .now + SessionWire.writeTime)) {
                    try checkpoint(&input)
                }
                confirmed = true
                next = min(leaseEnds, .now + SessionWire.statusTick)
            }
            do {
                try requireStop(input.next(until: next))
            } catch let error as SessionError where error == SessionWire.timeout {
                guard !input.hasPartialFrame else { throw SessionWire.invalid }
            }
        }
    }

    private static func requireStop(_ frame: SessionWire.Frame) throws -> Never {
        guard frame.kind == .stop, frame.payload.isEmpty else { throw SessionWire.invalid }
        throw Stop.requested
    }

    private static func checkTiming(
        since anchor: (ContinuousClock.Instant, SuspendingClock.Instant),
        until: ContinuousClock.Instant, expiry: SessionError,
        lastCycle: ContinuousClock.Instant? = nil
    ) throws {
        try checkSignal()
        let now = ContinuousClock.now
        guard now < until else { throw expiry }
        let elapsed = now - anchor.0
        let awake = SuspendingClock.now - anchor.1
        let stalled = lastCycle.map { now - $0 > .seconds(3) } ?? false
        if elapsed - awake > .milliseconds(750) || stalled {
            throw SessionError("检测到睡眠或风扇助手暂停，正在交回系统。")
        }
    }

    private static func restore(_ transaction: FanOverride, reason: String, descriptor: Int32) -> Int32 {
        let deadline = ContinuousClock.now + SessionWire.recoveryTime
        var detail = reason
        var announced = false
        repeat {
            do {
                try transaction.restore()
                do {
                    try report(.restored, reason, to: descriptor)
                    if !reason.isEmpty { sessionLog.notice("Fan control restored: \(reason, privacy: .public)") }
                    return EXIT_SUCCESS
                } catch {
                    sessionLog.error("Restoration completed, but notification failed: \(error.localizedDescription, privacy: .public)")
                    return EX_IOERR
                }
            } catch {
                let failure = error.localizedDescription
                detail = reason.isEmpty ? failure : "\(reason)；\(failure)"
                if !announced {
                    announced = true
                    // Failure to report (including EOF) never aborts recovery in this process.
                    try? report(.recovering, detail, to: descriptor)
                }
            }
            if ContinuousClock.now < deadline { _ = poll(nil, 0, 500) }
        } while ContinuousClock.now < deadline

        sessionLog.error("Could not confirm fan restoration: \(detail, privacy: .public)")
        try? report(.failed, detail, to: descriptor)
        return EX_IOERR
    }

    private static func report(_ kind: SessionWire.Kind, _ detail: String = "", to descriptor: Int32) throws {
        try SessionWire.send(SessionWire.frame(kind, payload: Data(detail.utf8.prefix(SessionWire.maxPayload))),
                             descriptor: descriptor, until: .now + SessionWire.writeTime)
    }
}

private let sessionLog = Logger(subsystem: "com.serein.mistwhisper", category: "fan-control")

private struct SessionError: LocalizedError, Equatable, Sendable {
    let message: String
    var errorDescription: String? { message }

    init(_ message: String) { self.message = message }
}

private func authorizationError(_ operation: String, _ code: OSStatus) -> SessionError {
    let detail = SecCopyErrorMessageString(code, nil) as String? ?? "OSStatus \(code)"
    return SessionError("\(operation)：\(detail) (\(code))")
}

private func posixError(_ operation: String, _ code: Int32 = errno) -> SessionError {
    let detail = POSIXErrorCode(rawValue: code).map { POSIXError($0).localizedDescription } ?? "errno \(code)"
    return SessionError("\(operation)：\(detail) (\(code))")
}

private func checkSignal() throws {
    let signal = CSMCFanStopSignal()
    if signal != 0 { throw SessionError("风扇助手收到退出信号 \(signal)。") }
}

private final class SessionAttempt: Sendable {
    private let canceled = OSAllocatedUnfairLock(initialState: false)

    func cancel() { canceled.withLock { $0 = true } }

    func check(until deadline: ContinuousClock.Instant) throws {
        if canceled.withLock({ $0 }) { throw SessionWire.canceled }
        guard ContinuousClock.now < deadline else { throw SessionWire.timeout }
    }
}

private func makeFanAuthorizationSession() -> FanAuthorizationSession<AuthorizationRef> {
    FanAuthorizationSession(operations: .init(
        identity: { path in
            try withUnsafeTemporaryAllocation(of: UInt8.self, capacity: Int(CSMC_FAN_CODE_IDENTITY_MAX_SIZE)) { bytes in
                var length = 0
                let status = CSMCFanValidateExecutable(path, bytes.baseAddress!, bytes.count, &length)
                guard status == errSecSuccess else {
                    throw authorizationError("无法验证听岚可执行文件的签名", status)
                }
                return Data(bytes: bytes.baseAddress!, count: length)
            }
        },
        create: {
            var reference: AuthorizationRef?
            let status = AuthorizationCreate(nil, nil, [], &reference)
            guard status == errAuthorizationSuccess else {
                if let reference { _ = AuthorizationFree(reference, [.destroyRights]) }
                throw authorizationError("无法创建管理员授权", status)
            }
            guard let reference else { throw SessionError("系统未返回管理员授权引用。") }
            return reference
        },
        authorize: { reference, path, prompt in
            let status = CSMCFanAuthorize(reference, path, prompt)
            guard status == errAuthorizationSuccess else { throw authorizationError("管理员授权未完成", status) }
        },
        destroy: { reference in
            _ = AuthorizationFree(reference, [.destroyRights])
        }
    ))
}

private func launchWorker(path: String, prompt: String, attempt: SessionAttempt,
                          deadline: ContinuousClock.Instant,
                          authorization: FanAuthorizationSession<AuthorizationRef>) throws -> SessionChannel {
    try authorization.withAuthorization(path: path, prompt: prompt, check: {
        try attempt.check(until: deadline)
    }) { reference in
        var pipe: UnsafeMutablePointer<FILE>?
        let status = CSMCFanLaunchWorker(reference, path, &pipe)
        guard status == errAuthorizationSuccess else {
            if let pipe { _ = fclose(pipe) }
            throw authorizationError("无法启动授权的风扇助手", status)
        }
        guard let pipe else { throw SessionError("系统未返回风扇助手的连接。") }
        var adopted = false
        defer { if !adopted { _ = fclose(pipe) } }
        let descriptor = fileno(pipe)
        let channelError = CSMCFanPrepareChannel(descriptor)
        guard channelError == 0 else { throw posixError("配置风扇助手连接", channelError) }
        let channel = SessionChannel(pipe: pipe, descriptor: descriptor, attempt: attempt)
        adopted = true
        return channel
    }
}

/// One descriptor and reader for one worker. shutdown may race nonblocking socket I/O;
/// the numeric descriptor stays open until the last in-flight operation releases this object.
private final class SessionChannel: @unchecked Sendable {
    let attempt: SessionAttempt
    private let pipe: UnsafeMutablePointer<FILE>
    private let descriptor: Int32
    private var reader: SessionWire.Reader  // only the serial read queue accesses it
    private let readQueue = DispatchQueue(label: "com.serein.mistwhisper.fan-replies")

    init(pipe: UnsafeMutablePointer<FILE>, descriptor: Int32, attempt: SessionAttempt) {
        self.pipe = pipe
        self.descriptor = descriptor
        self.attempt = attempt
        reader = SessionWire.Reader(descriptor: descriptor, worker: false)
    }

    deinit {
        _ = fclose(pipe)
    }

    func send(_ data: Data, until deadline: ContinuousClock.Instant) throws {
        try SessionWire.send(data, descriptor: descriptor, until: deadline)
    }

    func shutdownCommands() -> SessionError? {
        if shutdown(descriptor, SHUT_WR) == 0 || errno == ENOTCONN { return nil }
        return posixError("停止向风扇助手发送命令")
    }

    func disconnect() {
        _ = shutdown(descriptor, SHUT_RDWR)
    }

    func next(until deadline: ContinuousClock.Instant) async throws -> SessionWire.Frame {
        try await withCheckedThrowingContinuation { continuation in
            readQueue.async { [self] in
                continuation.resume(with: Result { try reader.next(until: deadline) })
            }
        }
    }
}

private enum SessionWire {
    static let maxPayload = 1_024
    static let lease: Duration = .seconds(300)
    static let authorizationTime: Duration = .seconds(120)
    static let handshakeTime: Duration = .seconds(8)
    static let recoveryTime: Duration = .seconds(12)
    static let writeTime: Duration = .milliseconds(250)
    static let verificationTick: Duration = .milliseconds(250)
    static let statusTick: Duration = .seconds(1)
    static let heartbeatTime: Duration = .seconds(4)
    static let canceled = SessionError("本次风扇控制请求已撤回。")
    static let expired = SessionError("本次风扇控制已到期。")
    static let timeout = SessionError("风扇助手响应超时。")
    static let invalid = SessionError("风扇助手收到了无效的会话消息。")
    static let eof = SessionError("风扇助手的会话连接已关闭。")

    enum Kind: UInt8 {
        case ready = 1, start, stop, engaged, rejected, recovering, restored, failed, heartbeat
    }

    static let stop = frame(.stop)
    static let engaged = frame(.engaged)
    static let heartbeat = frame(.heartbeat)

    struct Frame: Sendable {
        let kind: Kind
        let payload: Data
        var detail: String { String(decoding: payload, as: UTF8.self) }
    }

    static func frame(_ kind: Kind, payload: Data = Data()) -> Data {
        var data = Data(capacity: 4 + payload.count)
        data.append(contentsOf: [1, kind.rawValue, UInt8(payload.count >> 8), UInt8(truncatingIfNeeded: payload.count)])
        data.append(payload)
        return data
    }

    static func start(_ speeds: [Int: Int]) throws -> Data {
        guard (1...10).contains(speeds.count) else { throw invalid }
        var payload = Data(capacity: speeds.count * 3)
        for (id, rpm) in speeds {
            guard (0..<10).contains(id), (1...Int(UInt16.max)).contains(rpm) else { throw invalid }
            payload.append(contentsOf: [UInt8(id), UInt8(rpm >> 8), UInt8(truncatingIfNeeded: rpm)])
        }
        return frame(.start, payload: payload)
    }

    static func targets(_ frame: Frame) throws -> [Int: Int] {
        let bytes = frame.payload
        guard frame.kind == .start, (3...30).contains(bytes.count), bytes.count % 3 == 0 else { throw invalid }
        var targets: [Int: Int] = [:]
        targets.reserveCapacity(bytes.count / 3)
        for index in stride(from: bytes.startIndex, to: bytes.endIndex, by: 3) {
            let id = Int(bytes[index])
            let rpm = (Int(bytes[index + 1]) << 8) | Int(bytes[index + 2])
            guard id < 10, rpm > 0, targets.updateValue(rpm, forKey: id) == nil else { throw invalid }
        }
        return targets
    }

    // A small frame is written by one nonblocking call. Never finish a partial start after
    // its deadline: a truncated start is deliberately rejected without touching SMC.
    static func send(
        _ data: Data, descriptor: Int32, until deadline: ContinuousClock.Instant,
        checkpoint: () throws -> Void = {}
    ) throws {
        while true {
            guard try wait(descriptor, for: POLLOUT, until: deadline, worker: false) else { throw timeout }
            try checkpoint()
            guard ContinuousClock.now < deadline else { throw timeout }
            let result = data.withUnsafeBytes { Darwin.write(descriptor, $0.baseAddress, $0.count) }
            if result == data.count { return }
            if result < 0 {
                if errno == EINTR || errno == EAGAIN || errno == EWOULDBLOCK { continue }
                throw posixError("发送风扇助手消息")
            }
            throw SessionError("风扇助手消息未完整发送。")
        }
    }

    private static func wait(_ descriptor: Int32, for events: Int32, until deadline: ContinuousClock.Instant,
                             worker: Bool) throws -> Bool {
        var interest = pollfd(fd: descriptor, events: Int16(events), revents: 0)
        while true {
            if worker { try checkSignal() }
            let remaining = deadline - ContinuousClock.now
            guard remaining > .zero else { return false }
            let parts = remaining.components
            let millis = parts.seconds * 1_000 + (parts.attoseconds + 999_999_999_999_999) / 1_000_000_000_000_000
            // Check for a stop signal on worker even when POSIX delivered it to another thread.
            let timeout = worker ? Int32(clamping: min(millis, 250)) : Int32(clamping: millis)
            interest.revents = 0
            switch poll(&interest, 1, timeout) {
            case 1:
                if interest.revents & Int16(POLLNVAL) != 0 { throw eof }
                return true  // A following read/write distinguishes queued bytes, EOF and errors.
            case 0:
                continue
            default:
                if errno != EINTR { throw posixError("等待风扇助手消息") }
            }
        }
    }

    struct Reader {
        private let descriptor: Int32
        private let worker: Bool
        private var storage = [UInt8](repeating: 0, count: 4 + maxPayload)
        private var used = 0
        var hasPartialFrame: Bool { used != 0 }

        init(descriptor: Int32, worker: Bool) {
            self.descriptor = descriptor
            self.worker = worker
        }

        mutating func next(until deadline: ContinuousClock.Instant) throws -> Frame {
            while try wait(descriptor, for: POLLIN, until: deadline, worker: worker) {
                if let result = try available(until: deadline) { return result }
            }
            throw timeout
        }

        mutating func available(until deadline: ContinuousClock.Instant) throws -> Frame? {
            while true {
                if worker { try checkSignal() }
                guard ContinuousClock.now < deadline else { throw timeout }
                var needed = 4
                if used >= needed {
                    guard storage[0] == 1, let kind = Kind(rawValue: storage[1]) else { throw invalid }
                    let length = (Int(storage[2]) << 8) | Int(storage[3])
                    guard length <= maxPayload else { throw invalid }
                    needed += length
                    if used == needed {
                        used = 0
                        return Frame(kind: kind, payload: length == 0 ? Data() : Data(storage[4..<needed]))
                    }
                }
                let offset = used
                let amount = storage.withUnsafeMutableBytes {
                    Darwin.read(descriptor, $0.baseAddress?.advanced(by: offset), needed - offset)
                }
                if amount > 0 {
                    used += amount
                } else if amount == 0 {
                    throw eof
                } else if errno == EAGAIN || errno == EWOULDBLOCK {
                    return nil
                } else if errno != EINTR {
                    throw posixError("读取风扇助手消息")
                }
            }
        }
    }
}
