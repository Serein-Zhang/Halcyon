import Combine
import Foundation
import HalcyonCore
import HalcyonPlatform
import HalcyonTestSupport
import Testing

@testable import HalcyonApp

@Suite @MainActor
struct ExtensionsScheduledQueueTests {
    @Test
    func scheduledRunQueuesBehindManualRunsAndStartsOnceWhenASlotOpens() async throws {
        try await withOccupiedManualSlots { scenario in
            let queued = try await queueTargetAtDeadline(scenario)
            #expect(queued.activity.isQueued)
            #expect(summary(queued) == "initial-\(scenario.target.id)")
            let callsWhileQueued = await scenario.executor.calls()
            #expect(callsWhileQueued.filter { $0.extensionID == scenario.target.id }.count == 1)
            #expect(!callsWhileQueued.contains {
                $0.extensionID == scenario.target.id && $0.trigger == "schedule"
            })

            let firstBlocker = scenario.blockers[0]
            try await scenario.executor.release(
                extensionID: firstBlocker.id, ordinal: 2,
                summary: "manual-finished-\(firstBlocker.id)")
            _ = try await scenario.manualRuns[0].value

            let runningTarget = try #require(record(for: scenario.target, in: scenario.model))
            try #require(runningTarget.state == .enabled(.running))
            try #require(runningTarget.activity.runReason == .schedule)
            let scheduledCall = await scenario.executor.waitForInvocation(
                extensionID: scenario.target.id, ordinal: 2)
            #expect(scheduledCall.trigger == "schedule")

            let runningRecords = scenario.model.extensions
            #expect(runningRecords.filter(isRunning).count == 4)
            for blocker in scenario.blockers.dropFirst() {
                let record = try #require(record(for: blocker, in: scenario.model))
                #expect(record.state == .enabled(.running))
                #expect(record.activity.runReason == .manual)
            }
            if let previous = runningTarget.activity.previous,
               case .succeeded(let output, _, _) = previous {
                #expect(output.summary == "initial-\(scenario.target.id)")
            } else {
                Issue.record("定时运行开始后应保留目标原有的成功结果")
            }

            let callsAfterStart = await scenario.executor.calls()
            #expect(callsAfterStart.filter { $0.extensionID == scenario.target.id }.count == 2)
            #expect(callsAfterStart.filter { $0.extensionID == scenario.target.id }.last?.trigger == "schedule")

            try await scenario.executor.release(
                extensionID: scenario.target.id, ordinal: 2,
                summary: "scheduled-\(scenario.target.id)")
            for index in 1..<scenario.blockers.count {
                let blocker = scenario.blockers[index]
                try await scenario.executor.release(
                    extensionID: blocker.id, ordinal: 2,
                    summary: "manual-finished-\(blocker.id)")
                _ = try await scenario.manualRuns[index].value
            }
            let finished = await waitForRecords(in: scenario.model) { records in
                guard let target = record(in: records, for: scenario.target) else { return false }
                return summary(target) == "scheduled-\(scenario.target.id)"
            }
            let finishedTarget = try #require(record(in: finished, for: scenario.target))
            #expect(summary(finishedTarget) == "scheduled-\(scenario.target.id)")
            await scenario.model.stopAndWait()
            let finalCalls = await scenario.executor.calls()
            #expect(finalCalls.filter {
                $0.extensionID == scenario.target.id && $0.trigger == "schedule"
            }.count == 1)
        }
    }

    @Test
    func invalidatingQueuedTargetPreventsManualAndLaterScheduledRuns() async throws {
        for invalidation in [QueuedTargetInvalidation.disabled, .changed] {
            try await withOccupiedManualSlots { scenario in
                let queued = try await queueTargetAtDeadline(scenario)
                #expect(queued.activity.isQueued)
                let originalFingerprint = try #require(
                    scenario.initialFingerprints[scenario.target.id])
                let expectedState: ExtensionState
                let expectedFingerprint: String

                switch invalidation {
                case .disabled:
                    try await scenario.model.setEnabled(false, at: scenario.target.source)
                    expectedState = .disabled
                    expectedFingerprint = originalFingerprint
                case .changed:
                    try scenario.target.changeExecutable()
                    await scenario.model.reload()
                    expectedState = .changed
                    let changed = try #require(record(for: scenario.target, in: scenario.model))
                    expectedFingerprint = try #require(changed.candidate.definition?.fingerprint)
                    #expect(expectedFingerprint != originalFingerprint)
                    let trust = scenario.defaults.defaults.dictionary(
                        forKey: SettingsKey.extensionsTrusted) as? [String: String]
                    #expect(trust?[scenario.target.id] == originalFingerprint)
                }

                let invalidTarget = try #require(record(for: scenario.target, in: scenario.model))
                #expect(invalidTarget.state == expectedState)
                #expect(invalidTarget.activity == .none)
                let callsBeforeManualAttempt = await scenario.executor.calls()
                await expectManualRunRejected(for: scenario.target, by: scenario.model)
                let callsAfterManualAttempt = await scenario.executor.calls()
                #expect(callsAfterManualAttempt == callsBeforeManualAttempt)

                try await releaseManualRuns(scenario)
                let reclaimed = scenario.model.extensions
                #expect(reclaimed.filter(isRunning).isEmpty)
                #expect(record(for: scenario.target, in: scenario.model)?.state == expectedState)
                #expect(record(for: scenario.target, in: scenario.model)?.activity == ExtensionActivity.none)
                for blocker in scenario.blockers {
                    let record = try #require(record(for: blocker, in: scenario.model))
                    #expect(summary(record) == "manual-finished-\(blocker.id)")
                }

                let requests = await scenario.clock.waitForSleepRequestCount(2)
                let nextDeadline = try #require(requests.dropFirst().first)
                #expect(nextDeadline == scenario.deadline.advanced(by: .seconds(ScheduledQueueFixture.interval)))
                scenario.clock.advance(to: nextDeadline)
                #expect(scenario.clock.instant == nextDeadline)
                let nextRequest = await scenario.clock.waitForSleepRequestCount(3)
                #expect(nextRequest.count == 3)
                let targetAfterDeadline = try #require(record(for: scenario.target, in: scenario.model))
                #expect(targetAfterDeadline.state == expectedState)
                #expect(targetAfterDeadline.activity == .none)

                // Stop waits for any already-created scheduled calls; the executor logs before
                // observing cancellation, so the final history also catches a late target start.
                await scenario.model.stopAndWait()
                let calls = await scenario.executor.calls()
                #expect(calls.count == scenario.fixtures.count + scenario.blockers.count * 2)
                for blocker in scenario.blockers {
                    #expect(calls.contains {
                        $0.extensionID == blocker.id && $0.ordinal == 3 && $0.trigger == "schedule"
                    })
                }
                let targetCalls = calls.filter { $0.extensionID == scenario.target.id }
                #expect(targetCalls.count == 1)
                #expect(targetCalls.allSatisfy {
                    $0.trigger == "manual" && $0.fingerprint == originalFingerprint
                })
                #expect(!targetCalls.contains { $0.fingerprint == expectedFingerprint && invalidation == .changed })
            }
        }
    }

    private func withOccupiedManualSlots(
        _ body: @MainActor (QueueScenario) async throws -> Void
    ) async throws {
        let support = FileManager.default.temporaryDirectory
            .appendingPathComponent("HalcyonScheduledQueue-\(UUID().uuidString)", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: support) }
        try FileManager.default.createDirectory(at: support, withIntermediateDirectories: true)
        let paths = ExtensionPaths(supportDirectory: support)
        try FileManager.default.createDirectory(
            at: paths.rootDirectory, withIntermediateDirectories: true)
        let fixtures = try [
            "queue-blocker-a", "queue-blocker-b", "queue-blocker-c", "queue-blocker-d", "queue-target",
        ].map { try ScheduledQueueFixture(id: $0, paths: paths, support: support) }
        let definitions = try ExtensionCatalog.scan(paths: paths, locale: .current).compactMap(\.definition)
        guard definitions.count == fixtures.count else { throw ScheduledQueueFixtureError.invalidCatalog }
        let trusted = Dictionary(uniqueKeysWithValues: definitions.map {
            ($0.manifest.id, $0.fingerprint)
        })
        let defaults = IsolatedDefaults(prefix: "halcyon.tests.extensions-scheduled-queue")
        defer { defaults.remove() }
        defaults.defaults.set(trusted, forKey: SettingsKey.extensionsTrusted)
        defaults.defaults.set(fixtures.map(\.id).sorted(), forKey: SettingsKey.extensionsEnabled)

        let clock = ScheduledQueueClock(start: ContinuousClock().now)
        let executor = ScheduledQueueExecutor()
        let model = ExtensionsModel(
            defaults: defaults.defaults,
            paths: paths,
            timing: ExtensionsModel.Timing(
                now: { clock.instant },
                sleepUntil: { try await clock.sleepUntil($0) }),
            execute: { definition, paths, request in
                try await executor.run(definition, paths: paths, request: request)
            })
        let blockers = Array(fixtures.prefix(4))
        let target = fixtures[4]
        let origin = clock.instant
        model.setActive(true)

        for fixture in fixtures {
            let initialCall = await executor.waitForInvocation(extensionID: fixture.id, ordinal: 1)
            #expect(initialCall.trigger == "manual")
        }
        let initial = await waitForRecords(in: model) { records in
            records.count == fixtures.count && fixtures.allSatisfy { fixture in
                guard let record = Self.record(in: records, for: fixture) else { return false }
                return summary(record) == "initial-\(fixture.id)"
            }
        }
        #expect(initial.count == fixtures.count)
        let requests = await clock.waitForSleepRequestCount(1)
        let deadline = try #require(requests.first)
        #expect(deadline == origin.advanced(by: .seconds(ScheduledQueueFixture.interval)))

        let manualSources = blockers.map(\.source)
        let manualRuns = manualSources.map { source in
            Task { try await model.runNow(at: source) }
        }
        for blocker in blockers {
            let manualCall = await executor.waitForInvocation(extensionID: blocker.id, ordinal: 2)
            #expect(manualCall.trigger == "manual")
        }
        let occupied = model.extensions
        #expect(occupied.filter(isRunning).count == 4)
        #expect(blockers.allSatisfy {
            record(in: occupied, for: $0)?.activity.runReason == .manual
        })
        #expect(clock.instant < deadline)

        let scenario = QueueScenario(
            model: model, defaults: defaults, clock: clock, executor: executor,
            fixtures: fixtures, blockers: blockers, target: target, manualRuns: manualRuns,
            initialFingerprints: trusted, deadline: deadline)
        do {
            try await body(scenario)
        } catch {
            await model.stopAndWait()
            throw error
        }
        await model.stopAndWait()
    }

    private func queueTargetAtDeadline(_ scenario: QueueScenario) async throws -> ExtensionRecord {
        #expect(scenario.clock.instant < scenario.deadline)
        scenario.clock.advance(to: scenario.deadline)
        #expect(scenario.clock.instant == scenario.deadline)
        _ = await scenario.clock.waitForSleepRequestCount(2)
        let records = scenario.model.extensions
        let target = try #require(record(in: records, for: scenario.target))
        try #require(target.activity.isQueued)
        #expect(target.activity.runReason == nil)
        #expect(target.state != .enabled(.running))
        #expect(summary(target) == "initial-\(scenario.target.id)")
        #expect(records.filter(isRunning).count == 4)
        #expect(scenario.blockers.allSatisfy {
            record(in: records, for: $0)?.activity.runReason == .manual
        })
        return target
    }

    private func releaseManualRuns(_ scenario: QueueScenario) async throws {
        for (index, blocker) in scenario.blockers.enumerated() {
            try await scenario.executor.release(
                extensionID: blocker.id, ordinal: 2,
                summary: "manual-finished-\(blocker.id)")
            _ = try await scenario.manualRuns[index].value
        }
    }

    private func expectManualRunRejected(
        for fixture: ScheduledQueueFixture, by model: ExtensionsModel
    ) async {
        do {
            _ = try await model.runNow(at: fixture.source)
            Issue.record("未启用或指纹已变化的排队目标不应接受手动运行")
        } catch ExtensionsModelError.notEnabled {
        } catch {
            Issue.record("手动运行应因权限被拒绝，实际错误：\(error)")
        }
    }

    private func waitForRecords(
        in model: ExtensionsModel,
        until predicate: @MainActor ([ExtensionRecord]) -> Bool
    ) async -> [ExtensionRecord] {
        if predicate(model.extensions) { return model.extensions }
        let (updates, continuation) = AsyncStream.makeStream(
            of: [ExtensionRecord].self, bufferingPolicy: .bufferingNewest(1))
        let observation = model.$extensions.sink { _ = continuation.yield($0) }
        defer { observation.cancel() }
        for await records in updates where predicate(records) {
            return records
        }
        return model.extensions
    }

    private func record(for fixture: ScheduledQueueFixture, in model: ExtensionsModel) -> ExtensionRecord? {
        Self.record(in: model.extensions, for: fixture)
    }

    private static func record(in records: [ExtensionRecord], for fixture: ScheduledQueueFixture) -> ExtensionRecord? {
        records.first {
            $0.candidate.source.standardizedFileURL.path == fixture.source.standardizedFileURL.path
        }
    }

    private func record(in records: [ExtensionRecord], for fixture: ScheduledQueueFixture) -> ExtensionRecord? {
        Self.record(in: records, for: fixture)
    }

    private func summary(_ record: ExtensionRecord) -> String? {
        guard case .enabled(.succeeded(let output, _, _)) = record.state else { return nil }
        return output.summary
    }

    private func isRunning(_ record: ExtensionRecord) -> Bool {
        record.state == .enabled(.running)
    }
}

@MainActor
private struct QueueScenario {
    let model: ExtensionsModel
    let defaults: IsolatedDefaults
    let clock: ScheduledQueueClock
    let executor: ScheduledQueueExecutor
    let fixtures: [ScheduledQueueFixture]
    let blockers: [ScheduledQueueFixture]
    let target: ScheduledQueueFixture
    let manualRuns: [Task<ExtensionOutput, any Error>]
    let initialFingerprints: [String: String]
    let deadline: ContinuousClock.Instant
}

private struct ScheduledQueueFixture {
    static let interval = 30
    let id: String
    let source: URL
    private let executable: URL

    init(id: String, paths: ExtensionPaths, support: URL) throws {
        self.id = id
        source = paths.rootDirectory.appendingPathComponent(id, isDirectory: true)
        let directory = support.appendingPathComponent("ExtensionFiles", isDirectory: true)
            .appendingPathComponent(id, isDirectory: true)
        executable = directory.appendingPathComponent("run.sh")
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        try FileManager.default.createSymbolicLink(at: source, withDestinationURL: directory)
        let manifest: [String: Any] = [
            "schema": 1, "id": id, "name": "Queue fixture \(id)", "version": "1.0",
            "entry": "run.sh", "interval": Self.interval, "timeout": 10,
        ]
        let manifestURL = directory.appendingPathComponent("manifest.json")
        try JSONSerialization.data(withJSONObject: manifest, options: [.sortedKeys])
            .write(to: manifestURL, options: .atomic)
        try writeExecutable("#!/bin/sh\nexit 0\n")
    }

    func changeExecutable() throws {
        try writeExecutable("#!/bin/sh\nprintf changed\n")
    }

    private func writeExecutable(_ contents: String) throws {
        try Data(contents.utf8).write(to: executable, options: .atomic)
        try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: executable.path)
    }
}

@MainActor
private final class ScheduledQueueClock {
    private struct Sleeper {
        let deadline: ContinuousClock.Instant
        let continuation: CheckedContinuation<Void, any Error>
    }
    private struct Waiter {
        let count: Int
        let continuation: CheckedContinuation<[ContinuousClock.Instant], Never>
    }

    private(set) var instant: ContinuousClock.Instant
    private var requests: [ContinuousClock.Instant] = []
    private var waiters: [Waiter] = []
    private var sleepers: [UUID: Sleeper] = [:]

    init(start: ContinuousClock.Instant) { instant = start }

    func sleepUntil(_ deadline: ContinuousClock.Instant) async throws {
        let id = UUID()
        try await withTaskCancellationHandler {
            try await withCheckedThrowingContinuation {
                (continuation: CheckedContinuation<Void, any Error>) in
                if Task.isCancelled {
                    continuation.resume(throwing: CancellationError())
                } else if instant >= deadline {
                    continuation.resume()
                } else {
                    requests.append(deadline)
                    resumeWaiters()
                    sleepers[id] = .init(deadline: deadline, continuation: continuation)
                }
            }
        } onCancel: {
            Task { @MainActor [weak self] in
                self?.sleepers.removeValue(forKey: id)?.continuation.resume(throwing: CancellationError())
            }
        }
    }

    func waitForSleepRequestCount(_ count: Int) async -> [ContinuousClock.Instant] {
        if requests.count >= count { return Array(requests.prefix(count)) }
        return await withCheckedContinuation { waiters.append(.init(count: count, continuation: $0)) }
    }

    func advance(to next: ContinuousClock.Instant) {
        precondition(next >= instant)
        instant = next
        let ready = sleepers.filter { $0.value.deadline <= next }
        for (id, sleeper) in ready {
            sleepers.removeValue(forKey: id)
            sleeper.continuation.resume()
        }
    }

    private func resumeWaiters() {
        var remaining: [Waiter] = []
        for waiter in waiters {
            if requests.count >= waiter.count {
                waiter.continuation.resume(returning: Array(requests.prefix(waiter.count)))
            } else {
                remaining.append(waiter)
            }
        }
        waiters = remaining
    }
}

private actor ScheduledQueueExecutor {
    struct Invocation: Sendable, Equatable {
        let sequence: Int
        let extensionID: String
        let fingerprint: String
        let ordinal: Int
        let trigger: String
    }
    private struct Waiter {
        let extensionID: String
        let ordinal: Int
        let continuation: CheckedContinuation<Invocation, Never>
    }

    private var counts: [String: Int] = [:]
    private var history: [Invocation] = []
    private var waiters: [Waiter] = []
    private var gates: [Int: CheckedContinuation<ExtensionOutput, any Error>] = [:]

    func run(
        _ definition: ExtensionDefinition, paths _: ExtensionPaths, request: ExtensionRequest
    ) async throws -> ExtensionOutput {
        let id = definition.manifest.id
        let ordinal = (counts[id] ?? 0) + 1
        counts[id] = ordinal
        let invocation = Invocation(
            sequence: history.count, extensionID: id, fingerprint: definition.fingerprint,
            ordinal: ordinal, trigger: request.trigger.rawValue)
        history.append(invocation)
        if ordinal == 1 {
            resumeWaiters()
            return try Self.output("initial-\(id)")
        }
        return try await withTaskCancellationHandler {
            try await withCheckedThrowingContinuation {
                (continuation: CheckedContinuation<ExtensionOutput, any Error>) in
                if Task.isCancelled { continuation.resume(throwing: CancellationError()) }
                else { gates[invocation.sequence] = continuation }
                resumeWaiters()
            }
        } onCancel: {
            Task { await self.cancel(invocation.sequence) }
        }
    }

    func waitForInvocation(extensionID: String, ordinal: Int) async -> Invocation {
        if let call = history.first(where: { $0.extensionID == extensionID && $0.ordinal == ordinal }) {
            return call
        }
        return await withCheckedContinuation {
            waiters.append(.init(extensionID: extensionID, ordinal: ordinal, continuation: $0))
        }
    }

    func calls() -> [Invocation] { history }

    func release(extensionID: String, ordinal: Int, summary: String) throws {
        guard let call = history.first(where: { $0.extensionID == extensionID && $0.ordinal == ordinal }),
              let gate = gates.removeValue(forKey: call.sequence) else {
            throw ScheduledQueueExecutorError.gateUnavailable
        }
        gate.resume(returning: try Self.output(summary))
    }

    private func cancel(_ sequence: Int) {
        gates.removeValue(forKey: sequence)?.resume(throwing: CancellationError())
    }

    private func resumeWaiters() {
        var remaining: [Waiter] = []
        for waiter in waiters {
            if let call = history.first(where: {
                $0.extensionID == waiter.extensionID && $0.ordinal == waiter.ordinal
            }) {
                waiter.continuation.resume(returning: call)
            } else {
                remaining.append(waiter)
            }
        }
        waiters = remaining
    }

    private static func output(_ summary: String) throws -> ExtensionOutput {
        try ExtensionOutput.parse(Data(#"{"schema":1,"summary":"\#(summary)"}"#.utf8))
    }
}

private enum QueuedTargetInvalidation: Equatable {
    case disabled
    case changed
}
private enum ScheduledQueueFixtureError: Error { case invalidCatalog }
private enum ScheduledQueueExecutorError: Error { case gateUnavailable }
