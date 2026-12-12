import Foundation
import HalcyonCore
import HalcyonPlatform
import HalcyonTestSupport
import Testing

@testable import HalcyonApp

@Suite @MainActor
struct ExtensionsSchedulingTests {
    @Test func fiveInitialRunsRespectTheGlobalLimitAndDrainTheQueue() async throws {
        let specifications = (0..<5).map { index in
            SchedulingFixtureSpecification(id: "initial-\(index)", blockedRuns: [1])
        }
        try await withModel(specifications: specifications) { context, fixtures in
            context.model.setActive(true)
            // The entry script counts a run before it blocks on the gate, so only the 4 started runs count.
            guard await waitFor({
                context.model.extensions.count == fixtures.count
                    && fixtures.filter { $0.runCount == 1 }.count == 4
                    && context.model.extensions.filter { $0.state == .enabled(.running) }.count == 4
                    && context.model.extensions.filter { $0.activity.isQueued }.count == 1
            }, message: "等待 4 个初始运行和 1 个排队项") else { return }

            let running = context.model.extensions.filter { $0.state == .enabled(.running) }
            #expect(running.count == 4)
            #expect(running.allSatisfy { $0.activity.runReason == .initial })

            let queuedRecord = try #require(context.model.extensions.first { $0.activity.isQueued })
            let queuedFixture = try #require(fixtures.first {
                $0.source.standardizedFileURL.path == queuedRecord.candidate.source.standardizedFileURL.path
            })
            #expect(queuedRecord.state != .enabled(.running))
            #expect(queuedRecord.activity.runReason == nil)
            #expect(queuedFixture.runCount == 0)

            for fixture in fixtures { try fixture.releaseGate() }
            guard await waitFor({
                fixtures.allSatisfy { fixture in
                    fixture.runCount == 1
                        && record(at: fixture.source, in: context.model).map(isSucceeded) == true
                }
            }, message: "等待排队的初始运行成功") else { return }

            let finishedQueuedRecord = try #require(record(at: queuedFixture.source, in: context.model))
            #expect(isSucceeded(finishedQueuedRecord))
            #expect(queuedFixture.runCount == 1)
        }
    }

    @Test func disablingAQueuedExtensionPreventsItsRun() async throws {
        let specifications = (0..<5).map { index in
            SchedulingFixtureSpecification(id: "disable-queued-\(index)", blockedRuns: [1])
        }
        try await withModel(specifications: specifications) { context, fixtures in
            context.model.setActive(true)
            guard await waitFor({
                context.model.extensions.count == fixtures.count
                    && fixtures.filter { $0.runCount == 1 }.count == 4
                    && context.model.extensions.filter { $0.state == .enabled(.running) }.count == 4
                    && context.model.extensions.filter { $0.activity.isQueued }.count == 1
            }, message: "等待排队状态") else { return }

            let queuedRecord = try #require(context.model.extensions.first { $0.activity.isQueued })
            let queuedFixture = try #require(fixtures.first {
                $0.source.standardizedFileURL.path == queuedRecord.candidate.source.standardizedFileURL.path
            })
            let others = fixtures.filter { $0.id != queuedFixture.id }
            try await context.model.setEnabled(false, at: queuedFixture.source)

            let disabled = try #require(record(at: queuedFixture.source, in: context.model))
            #expect(disabled.state == .disabled)
            #expect(disabled.activity == .none)

            for fixture in others { try fixture.releaseGate() }
            guard await waitFor({
                others.allSatisfy { fixture in
                    record(at: fixture.source, in: context.model).map(isSucceeded) == true
                }
            }, message: "等待其余运行完成") else { return }

            let stillDisabled = try #require(record(at: queuedFixture.source, in: context.model))
            #expect(stillDisabled.state == .disabled)
            #expect(stillDisabled.activity == .none)
            #expect(queuedFixture.runCount == 0)
        }
    }

    @Test func nextRunActivityTracksIntervalsAndClearsWhenDisabledOrInactive() async throws {
        let specifications = [
            SchedulingFixtureSpecification(id: "interval-positive", interval: 30),
            SchedulingFixtureSpecification(id: "interval-manual", interval: 0),
        ]
        try await withModel(specifications: specifications) { context, fixtures in
            let activatedAt = Date()
            context.model.setActive(true)
            guard await waitFor({
                fixtures.allSatisfy { fixture in
                    fixture.runCount == 1
                        && record(at: fixture.source, in: context.model).map(isSucceeded) == true
                }
            }, message: "等待间隔测试扩展的初次运行完成") else { return }

            let scheduledFixture = try #require(fixtures.first { $0.id == "interval-positive" })
            let manualFixture = try #require(fixtures.first { $0.id == "interval-manual" })
            let completionObservedAt = Date()
            let scheduledRecord = try #require(record(at: scheduledFixture.source, in: context.model))
            let nextRunAt = try #require(scheduledRecord.activity.nextRunAt)
            // The next run is scheduled from the run's start, which lies between activation and completion.
            #expect(nextRunAt >= activatedAt.addingTimeInterval(30 - 1))
            #expect(nextRunAt <= completionObservedAt.addingTimeInterval(30 + 1))

            let manualRecord = try #require(record(at: manualFixture.source, in: context.model))
            #expect(manualRecord.activity.nextRunAt == nil)

            try await context.model.setEnabled(false, at: scheduledFixture.source)
            let disabledRecord = try #require(record(at: scheduledFixture.source, in: context.model))
            #expect(disabledRecord.state == .disabled)
            #expect(disabledRecord.activity.nextRunAt == nil)

            try await context.model.setEnabled(true, at: scheduledFixture.source)
            guard await waitFor({
                record(at: scheduledFixture.source, in: context.model).map(isSucceeded) == true
            }, message: "等待重新启用后的运行完成") else { return }
            let reenabledRecord = try #require(record(at: scheduledFixture.source, in: context.model))
            #expect(reenabledRecord.activity.nextRunAt != nil)

            context.model.setActive(false)
            let inactiveRecord = try #require(record(at: scheduledFixture.source, in: context.model))
            #expect(inactiveRecord.activity == .none)
            #expect(inactiveRecord.activity.nextRunAt == nil)
        }
    }

    @Test func manualRunKeepsThePreviousSuccessOnlyWhileRunning() async throws {
        let specification = SchedulingFixtureSpecification(id: "manual-previous", blockedRuns: [2])
        try await withModel(specifications: [specification]) { context, fixtures in
            let fixture = try #require(fixtures.first)
            context.model.setActive(true)
            guard await waitFor({
                fixture.runCount == 1
                    && record(at: fixture.source, in: context.model).map(isSucceeded) == true
            }, message: "等待初次成功") else { return }

            let firstRecord = try #require(record(at: fixture.source, in: context.model))
            guard case let .enabled(.succeeded(firstOutput, _, _)) = firstRecord.state else {
                Issue.record("初次运行没有成功输出")
                return
            }
            #expect(firstOutput.summary == "run-1")

            let manualRun = Task { try await context.model.runNow(at: fixture.source) }
            guard await waitFor({
                guard let record = record(at: fixture.source, in: context.model) else { return false }
                return fixture.runCount == 2
                    && record.state == .enabled(.running)
                    && record.activity.runReason == .manual
                    && hasPreviousSuccess(record.activity)
            }, message: "等待手动运行并保留上次成功结果") else {
                try fixture.releaseGate()
                _ = await manualRun.result
                return
            }

            let runningRecord = try #require(record(at: fixture.source, in: context.model))
            #expect(runningRecord.activity.runReason == .manual)
            guard case let .some(.succeeded(previousOutput, _, _)) = runningRecord.activity.previous else {
                Issue.record("运行期间没有保留首轮成功输出")
                return
            }
            #expect(previousOutput == firstOutput)

            try fixture.releaseGate()
            let manualOutput = try await manualRun.value
            #expect(manualOutput.summary == "run-2")

            let finishedRecord = try #require(record(at: fixture.source, in: context.model))
            guard case let .enabled(.succeeded(finishedOutput, _, _)) = finishedRecord.state else {
                Issue.record("完成后的记录没有保存成功输出")
                return
            }
            #expect(finishedOutput == manualOutput)
            #expect(finishedRecord.activity.previous == nil)
        }
    }

    @Test func untrustedExtensionHasNoActivity() async throws {
        try await withModel(
            specifications: [SchedulingFixtureSpecification(id: "untrusted-activity")],
            trustAndEnable: false
        ) { context, fixtures in
            let fixture = try #require(fixtures.first)
            context.model.setActive(true)
            guard await waitFor({ context.model.extensions.count == 1 }, message: "等待未信任记录") else {
                return
            }

            let untrusted = try #require(record(at: fixture.source, in: context.model))
            #expect(untrusted.state == .untrusted)
            #expect(untrusted.activity == .none)
            #expect(fixture.runCount == 0)
        }
    }

    private func withModel(
        specifications: [SchedulingFixtureSpecification],
        trustAndEnable: Bool = true,
        _ body: @MainActor (SchedulingContext, [SchedulingFixture]) async throws -> Void
    ) async throws {
        let supportDirectory = FileManager.default.temporaryDirectory
            .appendingPathComponent("HalcyonExtensionsSchedulingTests-\(UUID().uuidString)", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: supportDirectory) }
        let extensionRoot = supportDirectory.appendingPathComponent("Extensions", isDirectory: true)
        try FileManager.default.createDirectory(
            at: extensionRoot, withIntermediateDirectories: true)

        let fixtures = try specifications.map {
            try SchedulingFixture(
                specification: $0, extensionRoot: extensionRoot, supportDirectory: supportDirectory)
        }
        let isolatedDefaults = IsolatedDefaults(prefix: "halcyon.tests.extensions-scheduling")
        let paths = ExtensionPaths(supportDirectory: supportDirectory)
        if trustAndEnable {
            let candidates = try ExtensionCatalog.scan(paths: paths, locale: .current)
            let definitions = candidates.compactMap(\.definition)
            guard definitions.count == fixtures.count else { throw SchedulingFixtureError.invalidScan }
            let trusted = Dictionary(uniqueKeysWithValues: definitions.map {
                ($0.manifest.id, $0.fingerprint)
            })
            isolatedDefaults.defaults.set(trusted, forKey: SettingsKey.extensionsTrusted)
            isolatedDefaults.defaults.set(trusted.keys.sorted(), forKey: SettingsKey.extensionsEnabled)
        }
        let model = ExtensionsModel(defaults: isolatedDefaults.defaults, paths: paths)
        let context = SchedulingContext(isolatedDefaults: isolatedDefaults, model: model)

        do {
            try await body(context, fixtures)
        } catch {
            context.model.setActive(false)
            await context.model.stopAndWait()
            throw error
        }
        context.model.setActive(false)
        await context.model.stopAndWait()
    }

    private func waitFor(
        _ condition: @MainActor () -> Bool, message: String
    ) async -> Bool {
        for _ in 0..<500 {
            if condition() { return true }
            try? await Task.sleep(for: .milliseconds(20))
        }
        guard condition() else {
            Issue.record("等待超时：\(message)")
            return false
        }
        return true
    }

    private func record(at source: URL, in model: ExtensionsModel) -> ExtensionRecord? {
        model.extensions.first {
            $0.candidate.source.standardizedFileURL.path == source.standardizedFileURL.path
        }
    }

    private func isSucceeded(_ record: ExtensionRecord) -> Bool {
        if case .enabled(.succeeded(_, _, _)) = record.state { return true }
        return false
    }

    private func hasPreviousSuccess(_ activity: ExtensionActivity) -> Bool {
        guard let previous = activity.previous else { return false }
        if case .succeeded(_, _, _) = previous { return true }
        return false
    }
}

@MainActor
private struct SchedulingContext {
    let isolatedDefaults: IsolatedDefaults
    let model: ExtensionsModel
}

private struct SchedulingFixtureSpecification {
    let id: String
    var interval = 0
    var blockedRuns: Set<Int> = []
}

private struct SchedulingFixture {
    let id: String
    let source: URL
    let runCountURL: URL
    let gateURL: URL

    init(
        specification: SchedulingFixtureSpecification,
        extensionRoot: URL,
        supportDirectory: URL
    ) throws {
        id = specification.id
        source = extensionRoot.appendingPathComponent(id, isDirectory: true)
        let directory = supportDirectory
            .appendingPathComponent("ExtensionFixtureFiles", isDirectory: true)
            .appendingPathComponent(id, isDirectory: true)
        let manifestURL = directory.appendingPathComponent("manifest.json")
        let entryURL = directory.appendingPathComponent("run.sh")
        let dataDirectory = supportDirectory
            .appendingPathComponent("ExtensionData", isDirectory: true)
            .appendingPathComponent(id, isDirectory: true)
        runCountURL = dataDirectory.appendingPathComponent("run-count")
        gateURL = dataDirectory.appendingPathComponent("gate")

        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        try FileManager.default.createDirectory(at: dataDirectory, withIntermediateDirectories: true)
        try FileManager.default.createSymbolicLink(at: source, withDestinationURL: directory)

        let manifest: [String: Any] = [
            "schema": 1,
            "id": id,
            "name": "Extension \(id)",
            "version": "1.0",
            "entry": "run.sh",
            "interval": specification.interval,
            "timeout": 10,
        ]
        try JSONSerialization.data(withJSONObject: manifest, options: [.sortedKeys])
            .write(to: manifestURL, options: .atomic)

        let blockingConditions = specification.blockedRuns.sorted().map {
            "[ \"$count\" -eq \($0) ]"
        }.joined(separator: " || ")
        let gateWait = blockingConditions.isEmpty ? "" : """
            if \(blockingConditions); then
                while [ ! -f "$HALCYON_EXTENSION_DATA_DIR/gate" ]; do
                    sleep 0.02
                done
            fi
            """
        let script = """
            #!/bin/sh
            set -eu
            mkdir -p "$HALCYON_EXTENSION_DATA_DIR"
            counter="$HALCYON_EXTENSION_DATA_DIR/run-count"
            count=0
            if [ -f "$counter" ]; then
                count=$(cat "$counter")
            fi
            count=$((count + 1))
            printf '%s' "$count" > "$counter"
            \(gateWait)
            printf '{"schema":1,"summary":"run-%s"}\\n' "$count"
            """
        try Data(script.utf8).write(to: entryURL, options: .atomic)
        try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: entryURL.path)
    }

    var runCount: Int {
        guard let content = try? String(contentsOf: runCountURL, encoding: .utf8) else { return 0 }
        return Int(content) ?? 0
    }

    func releaseGate() throws {
        try Data().write(to: gateURL, options: .atomic)
    }
}

private enum SchedulingFixtureError: Error {
    case invalidScan
}
