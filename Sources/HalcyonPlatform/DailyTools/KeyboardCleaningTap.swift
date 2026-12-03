import ApplicationServices
import CoreGraphics
import Foundation
import os

@MainActor
package final class KeyboardCleaningTap: DailyTemporaryEffectSystem {
    private var session: Session?

    package init() {}

    deinit {
        if let session {
            session.state.stop()
            // Keep the C callback context alive until its source is invalidated on the main run loop.
            Task { @MainActor in session.invalidate() }
        }
    }

    package var hasResources: Bool { session != nil }

    package func readIsActive() throws -> Bool {
        try Self.checkPermissions()
        return session?.isActive == true
    }

    package func enable(for seconds: TimeInterval?) throws {
        guard let seconds, seconds.isFinite, seconds > 0 else {
            throw DailyToolsPlatformError.operationFailed(String(localized: "键盘清洁需要设置有限的清洁时长。"))
        }
        try Self.checkPermissions()
        disable()

        let deadline = ProcessInfo.processInfo.systemUptime + min(seconds, KeyboardCleaningDuration.maximum)
        let state = KeyboardCleaningState(deadline: deadline)
        let keyboardEvents = (CGEventMask(1) << CGEventType.keyDown.rawValue)
            | (CGEventMask(1) << CGEventType.keyUp.rawValue)
            | (CGEventMask(1) << CGEventType.flagsChanged.rawValue)
        guard let port = CGEvent.tapCreate(
            tap: .cgSessionEventTap,
            place: .headInsertEventTap,
            options: .defaultTap,
            eventsOfInterest: keyboardEvents,
            callback: filterKeyboardCleaningEvent,
            userInfo: Unmanaged.passUnretained(state).toOpaque()
        ) else {
            throw Self.startFailed
        }
        guard let source = CFMachPortCreateRunLoopSource(nil, port, 0) else {
            CFMachPortInvalidate(port)
            throw Self.startFailed
        }
        CFRunLoopAddSource(CFRunLoopGetMain(), source, .commonModes)
        let session = Session(port: port, source: source, state: state)
        guard session.isActive else {
            session.invalidate()
            throw Self.startFailed
        }
        self.session = session
    }

    package func disable() {
        session?.invalidate()
        session = nil
    }

    package func refresh() throws {
        guard let session else { return }
        guard session.isActive else {
            disable()
            return
        }
        do {
            try Self.checkPermissions()
        } catch {
            disable()
            throw error
        }
    }

    private static func checkPermissions() throws {
        guard AXIsProcessTrusted() else {
            throw DailyToolsPlatformError.permissionDenied(
                String(localized: "键盘清洁需要辅助功能权限。"), .accessibility
            )
        }
        guard CGPreflightListenEventAccess() else {
            throw DailyToolsPlatformError.permissionDenied(
                String(localized: "键盘清洁需要输入监控权限。"), .inputMonitoring
            )
        }
    }

    private static var startFailed: DailyToolsPlatformError {
        .operationFailed(String(localized: "无法启动键盘清洁。"))
    }

    @MainActor
    private final class Session {
        let port: CFMachPort
        let source: CFRunLoopSource
        nonisolated let state: KeyboardCleaningState

        init(port: CFMachPort, source: CFRunLoopSource, state: KeyboardCleaningState) {
            self.port = port
            self.source = source
            self.state = state
        }

        var isActive: Bool {
            state.isFiltering && CFMachPortIsValid(port) && CFRunLoopSourceIsValid(source)
                && CGEvent.tapIsEnabled(tap: port)
        }

        func invalidate() {
            state.stop()
            CFRunLoopSourceInvalidate(source)
            CFMachPortInvalidate(port)
        }
    }
}

private final class KeyboardCleaningState: Sendable {
    private let deadline: TimeInterval
    private let stopped = OSAllocatedUnfairLock(initialState: false)

    init(deadline: TimeInterval) {
        self.deadline = deadline
    }

    var isFiltering: Bool {
        ProcessInfo.processInfo.systemUptime < deadline && stopped.withLock { !$0 }
    }

    func stop() {
        stopped.withLock { $0 = true }
    }
}

private func filterKeyboardCleaningEvent(
    _: CGEventTapProxy, _ type: CGEventType, _ event: CGEvent, _ context: UnsafeMutableRawPointer?
) -> Unmanaged<CGEvent>? {
    guard let context else { return Unmanaged.passUnretained(event) }
    let state = Unmanaged<KeyboardCleaningState>.fromOpaque(context).takeUnretainedValue()
    switch type {
    case .tapDisabledByTimeout, .tapDisabledByUserInput:
        state.stop()
    case .keyDown, .keyUp, .flagsChanged:
        if state.isFiltering { return nil }
    default:
        break
    }
    return Unmanaged.passUnretained(event)
}
