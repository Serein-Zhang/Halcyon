import Foundation
import HalcyonCore
import HalcyonPlatform
import Testing

@testable import HalcyonApp

@MainActor
@Suite
struct DailyToolsViewModelTests {
    @Test
    func externalClipboardWriteInvalidatesUndoOnNextBoundedCheck() async {
        let scheduler = ManualClipboardUndoScheduler()
        var changeCount = 11
        let service = DailyToolsServiceStub()
        service.performResult = .clipboard(.cleared)
        service.actionAvailabilityProvider = { action in
            guard action == .undoClipboardChange else { return .ready }
            return .ready
        }
        let model = DailyToolsViewModel(
            clipboardUndoNow: { scheduler.now },
            pasteboardChangeCount: { changeCount },
            scheduleClipboardUndoRefresh: { deadline, action in
                scheduler.schedule(at: deadline, action: action)
            })
        let observation = Task { await model.observe(service) }
        defer {
            model.stop()
            observation.cancel()
        }

        model.perform(DailyToolActionRequest(.clearClipboard), service: service)
        await scheduler.waitForFirstSchedule()
        #expect(model.actionAvailabilities[.undoClipboardChange] == .ready)
        #expect(scheduler.pendingCount == 1)

        changeCount += 1
        scheduler.advance(by: .seconds(1))

        #expect(
            model.actionAvailabilities[.undoClipboardChange]
                == .unavailable(reason: "剪贴板已有新内容，无法撤销。"))
        #expect(scheduler.pendingCount == 0)
        #expect(scheduler.scheduleCount == 1)
    }

    @Test
    func undoAvailabilityRefreshesAtTheTwoMinuteDeadline() async {
        let scheduler = ManualClipboardUndoScheduler()
        let deadline = scheduler.now.advanced(by: .seconds(120))
        let service = DailyToolsServiceStub()
        service.performResult = .clipboard(.cleared)
        service.actionAvailabilityProvider = { action in
            guard action == .undoClipboardChange else { return .ready }
            return scheduler.now < deadline
                ? .ready
                : .unavailable(reason: "没有可撤销的剪贴板改动。")
        }
        let model = DailyToolsViewModel(
            clipboardUndoNow: { scheduler.now },
            pasteboardChangeCount: { 17 },
            scheduleClipboardUndoRefresh: { due, action in
                scheduler.schedule(at: due, action: action)
            })
        let observation = Task { await model.observe(service) }
        defer {
            model.stop()
            observation.cancel()
        }

        model.perform(DailyToolActionRequest(.clearClipboard), service: service)
        await scheduler.waitForFirstSchedule()
        scheduler.advance(by: .seconds(119))

        #expect(model.actionAvailabilities[.undoClipboardChange] == .ready)
        #expect(scheduler.pendingCount == 1)
        #expect(scheduler.scheduleCount == 120)

        scheduler.advance(by: .seconds(1))

        #expect(
            model.actionAvailabilities[.undoClipboardChange]
                == .unavailable(reason: "没有可撤销的剪贴板改动。"))
        #expect(scheduler.pendingCount == 0)
        #expect(scheduler.scheduleCount == 120)
    }

    @Test
    func leavingThePageCancelsUndoPolling() async {
        let scheduler = ManualClipboardUndoScheduler()
        var changeCount = 23
        let service = DailyToolsServiceStub()
        service.performResult = .clipboard(.cleared)
        let model = DailyToolsViewModel(
            clipboardUndoNow: { scheduler.now },
            pasteboardChangeCount: { changeCount },
            scheduleClipboardUndoRefresh: { due, action in
                scheduler.schedule(at: due, action: action)
            })
        let observation = Task { await model.observe(service) }
        defer { observation.cancel() }

        model.perform(DailyToolActionRequest(.clearClipboard), service: service)
        await scheduler.waitForFirstSchedule()
        model.stop()
        #expect(scheduler.pendingCount == 0)

        changeCount += 1
        scheduler.advance(by: .seconds(5))

        #expect(scheduler.scheduleCount == 1)
        #expect(model.actionAvailabilities[.undoClipboardChange] == .ready)
    }

    @Test
    func sensitiveClipboardClearExplainsWhyItCannotBeUndone() async {
        let scheduler = ManualClipboardUndoScheduler()
        let service = DailyToolsServiceStub()
        service.performResult = .clipboard(.clearedWithoutBackup)
        service.actionAvailabilityProvider = { action in
            action == .undoClipboardChange
                ? .unavailable(reason: "没有可撤销的剪贴板改动。")
                : .ready
        }
        let model = DailyToolsViewModel(
            clipboardUndoNow: { scheduler.now },
            pasteboardChangeCount: { 31 },
            scheduleClipboardUndoRefresh: { due, action in
                scheduler.schedule(at: due, action: action)
            })

        model.perform(DailyToolActionRequest(.clearClipboard), service: service)
        for _ in 0..<100 {
            if model.pendingAction == nil { break }
            await Task.yield()
        }

        #expect(model.actionResults[.clearClipboard] == .clipboard(.clearedWithoutBackup))
        #expect(
            model.actionFeedbacks[.clearClipboard]
                == "已清空；敏感内容不保留备份，无法撤销")
        #expect(model.actionAvailabilities[.undoClipboardChange] == .unavailable(reason: "没有可撤销的剪贴板改动。"))
        #expect(scheduler.pendingCount == 0)
    }
}

@MainActor
private final class ManualClipboardUndoScheduler {
    private struct Entry {
        let id: UUID
        let deadline: ContinuousClock.Instant
        let action: @MainActor () -> Void
    }

    private var entries: [UUID: Entry] = [:]
    private(set) var now = ContinuousClock().now
    private(set) var scheduleCount = 0

    var pendingCount: Int { entries.count }

    func schedule(
        at deadline: ContinuousClock.Instant,
        action: @escaping @MainActor () -> Void
    ) -> @MainActor () -> Void {
        let id = UUID()
        entries[id] = Entry(id: id, deadline: deadline, action: action)
        scheduleCount += 1
        return { [weak self] in
            _ = self?.entries.removeValue(forKey: id)
        }
    }

    func waitForFirstSchedule() async {
        for _ in 0..<100 {
            if !entries.isEmpty { return }
            await Task.yield()
        }
    }

    func advance(by duration: Duration) {
        let target = now.advanced(by: duration)
        while let entry = entries.values
            .filter({ $0.deadline <= target })
            .min(by: { $0.deadline < $1.deadline })
        {
            now = entry.deadline
            entries[entry.id] = nil
            entry.action()
        }
        now = target
    }
}
