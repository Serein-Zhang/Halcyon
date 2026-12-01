import AppKit
import Combine

@MainActor
package final class DailyToolsSystemLifecycle {
    private var observations: Set<AnyCancellable> = []

    package init(
        refresh: @escaping @MainActor @Sendable () -> Void,
        terminate: @escaping @MainActor @Sendable () -> Void
    ) {
        let local = NotificationCenter.default
        let workspace = NSWorkspace.shared.notificationCenter
        for (center, event) in [
            (local, NSApplication.didBecomeActiveNotification),
            (local, NSApplication.didChangeScreenParametersNotification),
            (workspace, NSWorkspace.activeSpaceDidChangeNotification),
            (workspace, NSWorkspace.didWakeNotification),
        ] {
            center.publisher(for: event).sink { @Sendable _ in
                Task { @MainActor in refresh() }
            }.store(in: &observations)
        }
        // AppKit delivers this on the main thread. The process can exit as soon as it returns.
        local.publisher(for: NSApplication.willTerminateNotification).sink { @Sendable _ in
            MainActor.assumeIsolated { terminate() }
        }.store(in: &observations)
    }
}
