import Foundation
import HalcyonCore
import HalcyonPlatform
import HalcyonTestSupport
import Testing

@testable import HalcyonApp

@Suite @MainActor
struct ExtensionsModelTests {
    @Test func anUntrustedExtensionIsNotExecuted() async throws {
        try await withModel { context in
            let fixture = try ExtensionTestFixture(
                id: "untrusted", extensionRoot: context.extensionRoot,
                supportDirectory: context.supportDirectory)
            await start(context)

            let record = try record(at: fixture.source, in: context.model)
            #expect(record.state.isUntrusted)
            #expect(fixture.runCount == 0)
        }
    }

    @Test func approvingAnExtensionAllowsManualExecution() async throws {
        try await withModel { context in
            let fixture = try ExtensionTestFixture(
                id: "approved", extensionRoot: context.extensionRoot,
                supportDirectory: context.supportDirectory)
            await start(context)

            let untrusted = try record(at: fixture.source, in: context.model)
            let definition = try #require(untrusted.candidate.definition)
            try await context.model.approve(definition)
            #expect(fixture.runCount == 1)

            let countBeforeManualRun = fixture.runCount
            let _: ExtensionOutput = try await context.model.runNow(at: untrusted.candidate.source)

            #expect(fixture.runCount == countBeforeManualRun + 1)
            #expect(try record(at: fixture.source, in: context.model).state.isEnabledAndSucceeded)
        }
    }

    @Test func changingTheEntryInvalidatesTrustAndBlocksExecution() async throws {
        try await assertChangedFileCannotRun(.entry, id: "changed-entry")
    }

    @Test func changingTheManifestInvalidatesTrustAndBlocksExecution() async throws {
        try await assertChangedFileCannotRun(.manifest, id: "changed-manifest")
    }

    @Test func reconfirmationRestoresOnlyThePreviouslyEnabledExtension() async throws {
        try await withModel { context in
            let wasEnabled = try ExtensionTestFixture(
                id: "was-enabled", extensionRoot: context.extensionRoot,
                supportDirectory: context.supportDirectory)
            let wasDisabled = try ExtensionTestFixture(
                id: "was-disabled", extensionRoot: context.extensionRoot,
                supportDirectory: context.supportDirectory)
            await start(context)

            let enabledDefinition = try #require(
                record(at: wasEnabled.source, in: context.model).candidate.definition)
            let disabledDefinition = try #require(
                record(at: wasDisabled.source, in: context.model).candidate.definition)
            try await context.model.approve(enabledDefinition)
            try await context.model.approve(disabledDefinition)
            #expect(wasEnabled.runCount == 1)
            #expect(wasDisabled.runCount == 1)

            try await context.model.setEnabled(false, at: wasDisabled.source)
            #expect(try record(at: wasDisabled.source, in: context.model).state.isDisabled)
            try await context.model.setEnabled(false, at: wasEnabled.source)
            #expect(try record(at: wasEnabled.source, in: context.model).state.isDisabled)
            try await context.model.setEnabled(true, at: wasEnabled.source)
            #expect(try record(at: wasEnabled.source, in: context.model).state.isEnabled)
            #expect(wasEnabled.runCount == 2)

            let enabledCountBeforeChange = wasEnabled.runCount
            let disabledCountBeforeChange = wasDisabled.runCount
            context.model.setActive(false)
            await context.model.stopAndWait()
            try wasEnabled.change(.entry)
            try wasDisabled.change(.manifest)
            context.model.setActive(true)
            await context.model.reload()

            #expect(try record(at: wasEnabled.source, in: context.model).state.isChanged)
            #expect(try record(at: wasDisabled.source, in: context.model).state.isChanged)
            await expectRunRejected(wasEnabled, by: context.model)
            await expectRunRejected(wasDisabled, by: context.model)
            #expect(wasEnabled.runCount == enabledCountBeforeChange)
            #expect(wasDisabled.runCount == disabledCountBeforeChange)

            let changedEnabledDefinition = try #require(
                record(at: wasEnabled.source, in: context.model).candidate.definition)
            let changedDisabledDefinition = try #require(
                record(at: wasDisabled.source, in: context.model).candidate.definition)
            try await context.model.approve(changedEnabledDefinition)
            try await context.model.approve(changedDisabledDefinition)
            #expect(wasEnabled.runCount == enabledCountBeforeChange + 1)

            #expect(try record(at: wasEnabled.source, in: context.model).state.isEnabled)
            #expect(try record(at: wasDisabled.source, in: context.model).state.isDisabled)
            #expect(wasDisabled.runCount == disabledCountBeforeChange)

            let countBeforeEnabledRun = wasEnabled.runCount
            let _: ExtensionOutput = try await context.model.runNow(at: wasEnabled.source)
            #expect(wasEnabled.runCount == countBeforeEnabledRun + 1)
            #expect(wasDisabled.runCount == disabledCountBeforeChange)
        }
    }

    private func withModel(
        _ body: @MainActor (ExtensionTestContext) async throws -> Void
    ) async throws {
        let context = try makeContext()
        defer { try? FileManager.default.removeItem(at: context.supportDirectory) }

        do {
            try await body(context)
        } catch {
            context.model.setActive(false)
            await context.model.stopAndWait()
            throw error
        }

        context.model.setActive(false)
        await context.model.stopAndWait()
    }

    private func makeContext() throws -> ExtensionTestContext {
        let supportDirectory = FileManager.default.temporaryDirectory
            .appendingPathComponent("HalcyonExtensionsModelTests-\(UUID().uuidString)", isDirectory: true)
        let extensionRoot = supportDirectory.appendingPathComponent("Extensions", isDirectory: true)

        do {
            try FileManager.default.createDirectory(
                at: extensionRoot, withIntermediateDirectories: true)
        } catch {
            try? FileManager.default.removeItem(at: supportDirectory)
            throw error
        }

        let isolatedDefaults = IsolatedDefaults(prefix: "halcyon.tests.extensions-model")
        let model = ExtensionsModel(
            defaults: isolatedDefaults.defaults,
            paths: ExtensionPaths(supportDirectory: supportDirectory))
        return ExtensionTestContext(
            supportDirectory: supportDirectory,
            extensionRoot: extensionRoot,
            isolatedDefaults: isolatedDefaults,
            model: model)
    }

    private func start(_ context: ExtensionTestContext) async {
        context.model.setActive(true)
        await context.model.reload()
    }

    private func record(at source: URL, in model: ExtensionsModel) throws -> ExtensionRecord {
        try #require(
            model.extensions.first {
                $0.candidate.source.standardizedFileURL.path == source.standardizedFileURL.path
            })
    }

    private func assertChangedFileCannotRun(_ file: ExtensionFileToChange, id: String) async throws {
        try await withModel { context in
            let fixture = try ExtensionTestFixture(
                id: id, extensionRoot: context.extensionRoot,
                supportDirectory: context.supportDirectory)
            await start(context)

            let original = try record(at: fixture.source, in: context.model)
            let definition = try #require(original.candidate.definition)
            try await context.model.approve(definition)

            let countBeforeManualRun = fixture.runCount
            let _: ExtensionOutput = try await context.model.runNow(at: original.candidate.source)
            #expect(fixture.runCount == countBeforeManualRun + 1)

            let runCountBeforeChange = fixture.runCount
            try fixture.change(file)
            #expect(try record(at: fixture.source, in: context.model).state.isEnabled)
            await expectRunRejected(fixture, by: context.model)
            #expect(try record(at: fixture.source, in: context.model).state.isChanged)
            #expect(fixture.runCount == runCountBeforeChange)
        }
    }

    private func expectRunRejected(_ fixture: ExtensionTestFixture, by model: ExtensionsModel) async {
        let countBeforeAttempt = fixture.runCount
        do {
            let _: ExtensionOutput = try await model.runNow(at: fixture.source)
            Issue.record("A blocked extension unexpectedly ran.")
        } catch {
            // The untrusted, changed, or disabled state is expected to reject manual execution.
        }
        #expect(fixture.runCount == countBeforeAttempt)
    }
}

@MainActor
private struct ExtensionTestContext {
    let supportDirectory: URL
    let extensionRoot: URL
    let isolatedDefaults: IsolatedDefaults
    let model: ExtensionsModel
}

private enum ExtensionFileToChange {
    case entry
    case manifest
}

private struct ExtensionTestFixture {
    let id: String
    let source: URL
    let manifestURL: URL
    let entryURL: URL
    let runCountURL: URL

    init(id: String, extensionRoot: URL, supportDirectory: URL) throws {
        self.id = id
        source = extensionRoot.appendingPathComponent(id, isDirectory: true)
        let target = supportDirectory
            .appendingPathComponent("ExtensionFixtures", isDirectory: true)
            .appendingPathComponent(id, isDirectory: true)
        manifestURL = target.appendingPathComponent("manifest.json")
        entryURL = target.appendingPathComponent("run.sh")
        runCountURL = supportDirectory
            .appendingPathComponent("ExtensionData", isDirectory: true)
            .appendingPathComponent(id, isDirectory: true)
            .appendingPathComponent("run-count")

        try FileManager.default.createDirectory(at: target, withIntermediateDirectories: true)
        try FileManager.default.createSymbolicLink(at: source, withDestinationURL: target)
        try writeManifest(version: "1.0")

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
            printf '{"schema":1,"summary":"run-%s"}\\n' "$count"
            """
        try Data(script.utf8).write(to: entryURL, options: .atomic)
        try FileManager.default.setAttributes(
            [.posixPermissions: 0o755], ofItemAtPath: entryURL.path)
    }

    var runCount: Int {
        guard let content = try? String(contentsOf: runCountURL, encoding: .utf8) else { return 0 }
        return Int(content) ?? 0
    }

    func change(_ file: ExtensionFileToChange) throws {
        switch file {
        case .entry:
            let file = try FileHandle(forWritingTo: entryURL)
            defer { try? file.close() }
            try file.seekToEnd()
            try file.write(contentsOf: Data("\n# changed\n".utf8))
        case .manifest:
            try writeManifest(version: "2.0")
        }
    }

    private func writeManifest(version: String) throws {
        let manifest: [String: Any] = [
            "schema": 1,
            "id": id,
            "name": "Extension \(id)",
            "version": version,
            "entry": "run.sh",
            "interval": 0,
        ]
        let data = try JSONSerialization.data(withJSONObject: manifest, options: [.sortedKeys])
        try data.write(to: manifestURL, options: .atomic)
    }
}

fileprivate extension ExtensionState {
    var isUntrusted: Bool {
        if case .untrusted = self { return true }
        return false
    }

    var isChanged: Bool {
        if case .changed = self { return true }
        return false
    }

    var isDisabled: Bool {
        if case .disabled = self { return true }
        return false
    }

    var isEnabled: Bool {
        if case .enabled = self { return true }
        return false
    }

    var isEnabledAndSucceeded: Bool {
        if case .enabled(.succeeded(_, _, _)) = self { return true }
        return false
    }
}
