import Foundation
import os

/// Nonblocking, per-scan focus state shared by the service and traversal scheduler.
package final class SweepScanControl: Sendable {
    struct Snapshot: Sendable {
        let generation: UInt64
        let path: String?
    }

    private struct State {
        var generation: UInt64 = 0
        var path: String?
    }

    private let state = OSAllocatedUnfairLock(initialState: State())

    package init() {}

    /// The control of the scan running in the current task, read when the traversal starts.
    @TaskLocal package static var current: SweepScanControl?

    package func focusScan(on directory: URL?) {
        let path = directory?.standardizedFileURL.path
        state.withLock { state in
            guard state.path != path else { return }
            state.path = path
            state.generation &+= 1
        }
    }

    func snapshot() -> Snapshot {
        state.withLock { Snapshot(generation: $0.generation, path: $0.path) }
    }
}
