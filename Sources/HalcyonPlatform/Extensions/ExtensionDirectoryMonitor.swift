import CoreServices
import Foundation

/// Owns the FSEvents stream without exposing its CoreServices lifetime to callers.
package final class ExtensionDirectoryMonitor: Sendable {
    private let state: ExtensionDirectoryMonitorState

    package init(directory: URL, onChange: @escaping @Sendable () -> Void) throws {
        guard directory.isFileURL else {
            throw ExtensionDirectoryMonitorState.streamError(path: directory.absoluteString)
        }

        // Standardize path components, but do not resolve symlinks. FSEvents cannot
        // guarantee events for an extension symlink's target outside this watched tree.
        let path = directory.absoluteURL.standardizedFileURL.path
        let state = ExtensionDirectoryMonitorState(directoryPath: path, onChange: onChange)
        do {
            try state.start()
        } catch {
            state.stop()
            throw error
        }
        self.state = state
    }

    package func stop() {
        state.stop()
    }

    deinit {
        state.stop()
    }
}

/// The owner is immutable; this state capsule protects mutable stream/timer state with `lock`.
/// FSEvents and debounce work run on private queues, never on the caller's or main queue.
private final class ExtensionDirectoryMonitorState: @unchecked Sendable {
    private static let debounceInterval = DispatchTimeInterval.milliseconds(500)
    private static let debounceLeeway = DispatchTimeInterval.milliseconds(50)
    private static let rootChangedFlag = UInt32(kFSEventStreamEventFlagRootChanged)

    private let directoryPath: String
    private let onChange: @Sendable () -> Void
    private let eventQueue = DispatchQueue(label: "com.serein.halcyon.extensions.directory-monitor.events", qos: .utility)
    private let deliveryQueue = DispatchQueue(label: "com.serein.halcyon.extensions.directory-monitor.changes", qos: .utility)
    private let lock = NSLock()

    // All mutable properties below are accessed under `lock`.
    private var stream: FSEventStreamRef?
    private var debounceTimer: DispatchSourceTimer?
    private var callbackContext: ExtensionDirectoryMonitorCallbackContext?
    private var isStopped = false
    private var streamReady = false
    private var rootReplacementPending = false

    init(directoryPath: String, onChange: @escaping @Sendable () -> Void) {
        self.directoryPath = directoryPath
        self.onChange = onChange
    }

    func start() throws {
        let context = ExtensionDirectoryMonitorCallbackContext(state: self)
        lock.lock()
        callbackContext = context
        lock.unlock()

        let stream = try makeStartedStream(context: context)
        lock.lock()
        guard !isStopped else {
            lock.unlock()
            Self.stopAndRelease(stream)
            throw Self.streamError(path: directoryPath)
        }
        self.stream = stream
        streamReady = true
        let shouldRestart = rootReplacementPending
        lock.unlock()

        if shouldRestart {
            eventQueue.async { [weak self] in
                self?.restartAfterRootReplacement()
            }
        }
    }

    func stop() {
        let timer: DispatchSourceTimer?
        lock.lock()
        guard !isStopped else {
            lock.unlock()
            return
        }
        isStopped = true
        timer = debounceTimer
        debounceTimer = nil
        lock.unlock()

        timer?.cancel()
        eventQueue.async { [self] in
            stopStreamOnEventQueue()
        }
    }

    /// Called by the FSEvents callback. Do not filter to ordinary item flags: dropped
    /// history and `MustScanSubDirs` records also mean the catalogue must be rescanned.
    func receive(count: Int, flags: UnsafePointer<UInt32>) {
        guard count > 0 else { return }

        var rootChanged = false
        for index in 0..<count where flags[index] & Self.rootChangedFlag != 0 {
            rootChanged = true
            break
        }

        lock.lock()
        guard !isStopped else {
            lock.unlock()
            return
        }
        if rootChanged {
            rootReplacementPending = true
        }
        scheduleDebounceLocked()
        lock.unlock()
    }

    private func scheduleDebounceLocked() {
        let deadline = DispatchTime.now() + Self.debounceInterval
        if let debounceTimer {
            debounceTimer.schedule(deadline: deadline, repeating: .never, leeway: Self.debounceLeeway)
            return
        }

        let timer = DispatchSource.makeTimerSource(queue: eventQueue)
        timer.setEventHandler { [weak self] in
            self?.debounceFired()
        }
        timer.schedule(deadline: deadline, repeating: .never, leeway: Self.debounceLeeway)
        debounceTimer = timer
        timer.resume()
    }

    private func debounceFired() {
        let timer: DispatchSourceTimer?
        let shouldRestart: Bool
        lock.lock()
        timer = debounceTimer
        debounceTimer = nil
        guard !isStopped else {
            lock.unlock()
            timer?.cancel()
            return
        }
        shouldRestart = rootReplacementPending
        lock.unlock()

        timer?.cancel()
        if shouldRestart {
            restartAfterRootReplacement()
        }
        deliveryQueue.async { [weak self] in
            self?.deliverIfActive()
        }
    }

    private func deliverIfActive() {
        lock.lock()
        let shouldDeliver = !isStopped
        lock.unlock()
        if shouldDeliver {
            onChange()
        }
    }

    /// A watched root can be renamed or replaced. Re-create the stream on the serial
    /// event queue so later changes under the replacement are observed as well.
    private func restartAfterRootReplacement() {
        let context: ExtensionDirectoryMonitorCallbackContext
        lock.lock()
        guard !isStopped, streamReady, rootReplacementPending, let callbackContext else {
            lock.unlock()
            return
        }
        context = callbackContext
        lock.unlock()

        guard let replacement = try? makeStartedStream(context: context) else { return }

        lock.lock()
        guard !isStopped else {
            lock.unlock()
            Self.stopAndRelease(replacement)
            return
        }
        let previous = stream
        stream = replacement
        rootReplacementPending = false
        lock.unlock()

        if let previous {
            Self.stopAndRelease(previous)
        }
    }

    private func stopStreamOnEventQueue() {
        lock.lock()
        let stream = self.stream
        self.stream = nil
        lock.unlock()

        if let stream {
            Self.stopAndRelease(stream)
        }
    }

    private func makeStartedStream(context: ExtensionDirectoryMonitorCallbackContext) throws -> FSEventStreamRef {
        var streamContext = FSEventStreamContext(
            version: 0,
            info: Unmanaged.passUnretained(context).toOpaque(),
            retain: nil,
            release: nil,
            copyDescription: nil
        )
        let flags = UInt32(
            kFSEventStreamCreateFlagFileEvents
                | kFSEventStreamCreateFlagWatchRoot
                | kFSEventStreamCreateFlagNoDefer
        )
        guard let stream = FSEventStreamCreate(
            nil,
            { _, info, count, _, flags, _ in
                guard let info else { return }
                Unmanaged<ExtensionDirectoryMonitorCallbackContext>.fromOpaque(info)
                    .takeUnretainedValue()
                    .receive(count: count, flags: flags)
            },
            &streamContext,
            [directoryPath] as CFArray,
            FSEventStreamEventId(kFSEventStreamEventIdSinceNow),
            0.05,
            flags
        ) else {
            throw Self.streamError(path: directoryPath)
        }

        FSEventStreamSetDispatchQueue(stream, eventQueue)
        guard FSEventStreamStart(stream) else {
            FSEventStreamInvalidate(stream)
            FSEventStreamRelease(stream)
            throw Self.streamError(path: directoryPath)
        }
        return stream
    }

    private static func stopAndRelease(_ stream: FSEventStreamRef) {
        FSEventStreamStop(stream)
        FSEventStreamInvalidate(stream)
        FSEventStreamRelease(stream)
    }

    static func streamError(path: String) -> NSError {
        NSError(domain: NSCocoaErrorDomain, code: NSFileReadUnknownError, userInfo: [NSFilePathErrorKey: path])
    }
}

/// The stream's raw `info` pointer is unretained, but the state keeps this context alive
/// until asynchronous stream teardown completes. The weak back-reference avoids a cycle.
private final class ExtensionDirectoryMonitorCallbackContext: @unchecked Sendable {
    private weak var state: ExtensionDirectoryMonitorState?

    init(state: ExtensionDirectoryMonitorState) {
        self.state = state
    }

    func receive(count: Int, flags: UnsafePointer<UInt32>) {
        state?.receive(count: count, flags: flags)
    }
}
