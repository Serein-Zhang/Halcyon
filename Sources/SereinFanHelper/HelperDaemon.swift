#if !APP_STORE
import Darwin
import Dispatch
import Foundation
import IOKit
import IOKit.pwr_mgt
import MistCore
import os

/// The resident root helper. Control is owned by the client connection that last applied it;
/// every mutable property is confined to `queue`.
final class HelperDaemon: NSObject, NSXPCListenerDelegate, @unchecked Sendable {
    // IOKit/IOMessage.h
    private static let canSystemSleep: UInt32 = 0xE000_0270
    private static let systemWillSleep: UInt32 = 0xE000_0280
    private static let systemHasPoweredOn: UInt32 = 0xE000_0300
    private static let wakeDelay: DispatchTimeInterval = .seconds(5)

    private let queue = DispatchQueue(label: "com.serein.fanfold.helper.control")
    private let clientRequirement: String
    private let log = Logger(subsystem: "com.serein.fanfold", category: "helper")

    private var controller: FanController?
    private var unavailableReason = "风扇控制不可用。"
    private var owner: ObjectIdentifier?
    private var resumeTargets: [Int: Int]?
    /// Counts sleeps so that a wake resume scheduled before a newer sleep is dropped.
    private var sleeps = 0
    private var timer: DispatchSourceTimer?
    private var signalSources: [DispatchSourceSignal] = []
    private var powerConnection: io_connect_t = 0
    private var powerPort: IONotificationPortRef?
    private var powerNotifier: io_object_t = 0
    private var listener: NSXPCListener?

    init(clientRequirement: String) {
        self.clientRequirement = clientRequirement
        super.init()
    }

    private var state: HelperControlState { controller?.state ?? .unsupported(unavailableReason) }

    private var controlledTargets: [Int: Int]? {
        switch state {
        case .applying(let targets), .holding(let targets): targets
        case .automatic, .fallback, .failed, .unsupported: nil
        }
    }

    func start() {
        queue.sync {
            do {
                let controller = try FanController.live()
                controller.recoverAtLaunch()
                if !controller.temperatureReadable { log.notice("temperature unavailable") }
                self.controller = controller
            } catch {
                unavailableReason = error.localizedDescription
            }
            record(from: .automatic)
            handleSignals()
            observePower()
            let listener = NSXPCListener(machServiceName: FanHelper.label)
            listener.delegate = self
            listener.resume()
            self.listener = listener
        }
    }

    func listener(_ listener: NSXPCListener, shouldAcceptNewConnection connection: NSXPCConnection) -> Bool {
        connection.setCodeSigningRequirement(clientRequirement)
        connection.exportedInterface = NSXPCInterface(with: FanHelperXPC.self)
        let id = ObjectIdentifier(connection)
        connection.exportedObject = HelperSession(daemon: self, id: id)
        connection.invalidationHandler = { @Sendable [self] in
            self.queue.async { self.connectionEnded(id) }
        }
        connection.resume()
        return true
    }

    fileprivate func serve(_ request: Data, from id: ObjectIdentifier, reply: @escaping @Sendable (Data) -> Void) {
        queue.async { [self] in
            let error: String?
            if let decoded = try? JSONDecoder().decode(HelperRequest.self, from: request) {
                error = handle(decoded, from: id)
            } else {
                error = "后台助手无法识别这个请求。"
            }
            let response = HelperReply(state: state, error: error)
            reply((try? JSONEncoder().encode(response)) ?? Data())
        }
    }

    private func handle(_ request: HelperRequest, from id: ObjectIdentifier) -> String? {
        let before = state
        defer { record(from: before) }
        switch request {
        case .status:
            return nil
        case .automatic:
            controller?.releaseAll(reason: nil)
            owner = nil
            resumeTargets = nil
            stopTimer()
            return nil
        case .fixed(let targets):
            guard let controller else { return unavailableReason }
            do {
                try controller.apply(targets)
            } catch {
                return error.localizedDescription
            }
            owner = id
            resumeTargets = nil
            startTimer()
            return nil
        }
    }

    private func connectionEnded(_ id: ObjectIdentifier) {
        guard id == owner else { return }
        owner = nil
        resumeTargets = nil
        guard controlledTargets != nil else { return }
        let before = state
        controller?.releaseAll(reason: nil)
        stopTimer()
        record(from: before)
    }

    private func startTimer() {
        guard timer == nil else { return }
        let interval = DispatchTimeInterval.milliseconds(Int(FanController.tickInterval / .milliseconds(1)))
        let timer = DispatchSource.makeTimerSource(queue: queue)
        timer.schedule(deadline: .now() + interval, repeating: interval)
        timer.setEventHandler { [self] in tick() }
        timer.resume()
        self.timer = timer
    }

    private func stopTimer() {
        timer?.cancel()
        timer = nil
    }

    private func tick() {
        guard let controller else { return }
        let before = controller.state
        controller.tick()
        record(from: before)
        if controlledTargets == nil {
            stopTimer()
            owner = nil
        }
    }

    private func handleSignals() {
        for number in [SIGTERM, SIGINT] {
            signal(number, SIG_IGN)
            let source = DispatchSource.makeSignalSource(signal: number, queue: queue)
            source.setEventHandler { [self] in
                let before = state
                controller?.releaseAll(reason: nil)
                record(from: before)
                exit(EXIT_SUCCESS)
            }
            source.resume()
            signalSources.append(source)
        }
    }

    private func observePower() {
        var port: IONotificationPortRef?
        var notifier: io_object_t = 0
        let connection = IORegisterForSystemPower(
            Unmanaged.passUnretained(self).toOpaque(), &port,
            { context, _, message, argument in
                guard let context else { return }
                Unmanaged<HelperDaemon>.fromOpaque(context).takeUnretainedValue()
                    .handlePower(message, argument: argument)
            }, &notifier)
        guard connection != 0, let port else {
            log.error("IORegisterForSystemPower failed")
            return
        }
        IONotificationPortSetDispatchQueue(port, queue)
        powerConnection = connection
        powerPort = port
        powerNotifier = notifier
    }

    private func handlePower(_ message: UInt32, argument: UnsafeMutableRawPointer?) {
        dispatchPrecondition(condition: .onQueue(queue))
        switch message {
        case Self.canSystemSleep:
            IOAllowPowerChange(powerConnection, Int(bitPattern: argument))
        case Self.systemWillSleep:
            sleeps += 1
            if let targets = controlledTargets {
                let before = state
                resumeTargets = owner == nil ? nil : targets
                controller?.releaseAll(reason: nil)
                stopTimer()
                record(from: before)
            }
            IOAllowPowerChange(powerConnection, Int(bitPattern: argument))
        case Self.systemHasPoweredOn:
            let sleeps = self.sleeps
            queue.asyncAfter(deadline: .now() + Self.wakeDelay) { [self] in resumeAfterWake(sleeps) }
        default:
            break
        }
    }

    private func resumeAfterWake(_ count: Int) {
        guard count == sleeps, let targets = resumeTargets else { return }
        resumeTargets = nil
        guard owner != nil, let controller else { return }
        let before = state
        do {
            try controller.apply(targets)
            startTimer()
        } catch {
            controller.markFallback("唤醒后未能恢复：\(error.localizedDescription)")
        }
        record(from: before)
    }

    private func record(from before: HelperControlState) {
        let after = state
        guard after != before else { return }
        switch after {
        case .applying(let targets):
            let text = targets.sorted { $0.key < $1.key }.map { "fan \($0.key) \($0.value) rpm" }
                .joined(separator: ", ")
            log.notice("apply \(text, privacy: .public)")
        case .holding:
            log.info("holding")
        case .automatic:
            log.notice("release")
        case .fallback(let reason):
            log.notice("fallback: \(reason, privacy: .public)")
        case .failed(let reason):
            log.error("failed: \(reason, privacy: .public)")
        case .unsupported(let reason):
            log.notice("unsupported: \(reason, privacy: .public)")
        }
    }
}

/// The object exported to one client connection; it only forwards to the daemon's queue.
private final class HelperSession: NSObject, FanHelperXPC {
    private let daemon: HelperDaemon
    private let id: ObjectIdentifier

    init(daemon: HelperDaemon, id: ObjectIdentifier) {
        self.daemon = daemon
        self.id = id
        super.init()
    }

    func perform(_ request: Data, withReply reply: @escaping @Sendable (Data) -> Void) {
        daemon.serve(request, from: id, reply: reply)
    }
}
#endif
