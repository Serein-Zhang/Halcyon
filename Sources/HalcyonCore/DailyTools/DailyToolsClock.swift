import Foundation

@MainActor
package protocol DailyToolsClock {
    var now: Date { get }
    /// Schedule once, returning a cancellation operation. The callback is never inline.
    func schedule(
        at date: Date, _ action: @escaping @MainActor @Sendable () -> Void
    ) -> @MainActor () -> Void
}

@MainActor
struct DailyToolsWallClock: DailyToolsClock {
    var now: Date { Date() }

    func schedule(
        at date: Date, _ action: @escaping @MainActor @Sendable () -> Void
    ) -> @MainActor () -> Void {
        let timer = Timer(fire: date, interval: 0, repeats: false) { _ in
            MainActor.assumeIsolated { action() }
        }
        RunLoop.main.add(timer, forMode: .common)
        return { timer.invalidate() }
    }
}
