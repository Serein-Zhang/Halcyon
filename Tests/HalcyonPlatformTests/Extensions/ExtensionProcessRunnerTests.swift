import Darwin
import Foundation
import Testing

@testable import HalcyonPlatform

private let extensionRunnerAllowedPath = "/usr/bin:/bin:/usr/sbin:/sbin:/opt/homebrew/bin:/usr/local/bin"

@Test func extensionProcessRunnerPreservesInputEOFWorkingDirectoryAndRawArguments() async throws {
    let directory = try makeTemporaryDirectory()
    defer { try? FileManager.default.removeItem(at: directory) }

    let captureURL = directory.appendingPathComponent("stdin.bin")
    let injectedMarkerURL = directory.appendingPathComponent("injected-marker")
    let script = try writeExecutableScript(
        """
        #!/bin/sh
        /bin/cat > "$1"
        shift
        printf 'CWD\\000%s\\000' "$(pwd -P)"
        for argument do
            printf '%s\\000' "$argument"
        done
        """,
        named: "capture.sh",
        in: directory)
    let input = Data([0x00, 0x01, 0x7F, 0x80, 0xFF, 0x0A, 0x00])
    let arguments = [
        "",
        "two words",
        "semi;colon",
        "quote'\"and\\backslash",
        "line one\nline two",
        "雪",
        "$(/usr/bin/touch '\(injectedMarkerURL.path)')",
        "; /usr/bin/touch '\(injectedMarkerURL.path)'; #",
        "*",
        "-leading-dash",
    ]

    let result = try await ExtensionProcessRunner.run(makeInvocation(
        executable: script,
        arguments: [captureURL.path] + arguments,
        directory: directory,
        input: input))

    let physicalPath = try #require(realpath(directory.path, nil))
    defer { free(physicalPath) }
    var expectedOutput = Data("CWD\u{0}\(String(cString: physicalPath))\u{0}".utf8)
    for argument in arguments {
        expectedOutput.append(contentsOf: argument.utf8)
        expectedOutput.append(0)
    }

    #expect(try Data(contentsOf: captureURL) == input)
    #expect(result.stdout == expectedOutput)
    #expect(result.stderrTail.isEmpty)
    #expect(!FileManager.default.fileExists(atPath: injectedMarkerURL.path))
}

@Test func extensionProcessRunnerUsesOnlyAllowedEnvironmentAndSetsActionOnlyForActions() async throws {
    let directory = try makeTemporaryDirectory()
    defer { try? FileManager.default.removeItem(at: directory) }

    let environmentEntry = directory.appendingPathComponent("env-dump")
    try FileManager.default.createSymbolicLink(
        at: environmentEntry,
        withDestinationURL: URL(fileURLWithPath: "/usr/bin/env"))
    let dataDirectory = directory.appendingPathComponent("extension-data", isDirectory: true)

    let manualResult = try await ExtensionProcessRunner.run(makeInvocation(
        executable: environmentEntry,
        directory: directory,
        dataDirectory: dataDirectory,
        trigger: "manual"))
    let manualEnvironment = try parseEnvironment(manualResult.stdout)
    expectAllowedEnvironment(
        manualEnvironment,
        directory: directory,
        dataDirectory: dataDirectory,
        trigger: "manual",
        action: nil)
    #expect(manualResult.stderrTail.isEmpty)

    let actionResult = try await ExtensionProcessRunner.run(makeInvocation(
        executable: environmentEntry,
        directory: directory,
        dataDirectory: dataDirectory,
        trigger: "action",
        action: "clear-cache"))
    let actionEnvironment = try parseEnvironment(actionResult.stdout)
    expectAllowedEnvironment(
        actionEnvironment,
        directory: directory,
        dataDirectory: dataDirectory,
        trigger: "action",
        action: "clear-cache")
    #expect(actionResult.stderrTail.isEmpty)
}

@Test func extensionProcessRunnerRejectsStdoutAbove256KiB() async throws {
    let directory = try makeTemporaryDirectory()
    defer { try? FileManager.default.removeItem(at: directory) }

    let script = try writeExecutableScript(
        """
        #!/bin/sh
        printf '%262145s' ''
        """,
        named: "large-stdout.sh",
        in: directory)

    do {
        _ = try await ExtensionProcessRunner.run(makeInvocation(
            executable: script,
            directory: directory))
        Issue.record("Expected ExtensionProcessError.outputLimit.")
    } catch let error as ExtensionProcessError {
        guard case .outputLimit = error else {
            Issue.record("Expected .outputLimit, got \(error).")
            return
        }
    }
}

@Test func extensionProcessRunnerKeepsOnlyStderrTailAndReportsExitCode() async throws {
    let directory = try makeTemporaryDirectory()
    defer { try? FileManager.default.removeItem(at: directory) }

    let script = try writeExecutableScript(
        """
        #!/bin/sh
        printf 'discarded-prefix\\n' >&2
        printf '%9000s' '' >&2
        printf 'retained-tail\\n' >&2
        exit 23
        """,
        named: "stderr-and-exit.sh",
        in: directory)

    do {
        _ = try await ExtensionProcessRunner.run(makeInvocation(
            executable: script,
            directory: directory))
        Issue.record("Expected a nonzero exit error.")
    } catch let error as ExtensionProcessError {
        guard case let .exited(code: code, stderrTail: stderrTail) = error else {
            Issue.record("Expected .exited, got \(error).")
            return
        }
        #expect(code == 23)
        #expect(stderrTail.utf8.count == 8 * 1024)
        #expect(!stderrTail.contains("discarded-prefix"))
        #expect(stderrTail.hasSuffix("retained-tail\n"))
    }
}

@Test func extensionProcessRunnerTimeoutTerminatesGrandchildWithTerm() async throws {
    let directory = try makeTemporaryDirectory()
    defer { try? FileManager.default.removeItem(at: directory) }

    let holdFIFO = directory.appendingPathComponent("hold.fifo")
    let readyFIFO = directory.appendingPathComponent("ready.fifo")
    let termMarker = directory.appendingPathComponent("grandchild-term-marker")
    try createFIFO(at: holdFIFO)
    try createFIFO(at: readyFIFO)

    let grandchild = try writeExecutableScript(
        """
        #!/bin/sh
        exec 3< "$1"
        trap 'printf "terminated\\n" > "$3"; exit 0' TERM
        printf 'ready\\n' > "$2"
        /bin/cat <&3 >/dev/null
        """,
        named: "term-trap-child.sh",
        in: directory)
    let parent = try writeExecutableScript(
        """
        #!/bin/sh
        "$1" "$2" "$3" "$4" &
        child=$!
        exec 5> "$2"
        IFS= read -r ready < "$3"
        trap '' TERM
        wait "$child"
        """,
        named: "term-trap-parent.sh",
        in: directory)

    try await expectTimedOut(makeInvocation(
        executable: parent,
        arguments: [grandchild.path, holdFIFO.path, readyFIFO.path, termMarker.path],
        directory: directory,
        timeout: 2))

    #expect(try Data(contentsOf: termMarker) == Data("terminated\n".utf8))
    try await waitForNoFIFOReader(at: holdFIFO)
}

@Test func extensionProcessRunnerKillsGrandchildThatIgnoresTermWithinFiniteTime() async throws {
    let directory = try makeTemporaryDirectory()
    defer { try? FileManager.default.removeItem(at: directory) }

    let holdFIFO = directory.appendingPathComponent("hold.fifo")
    let readyFIFO = directory.appendingPathComponent("ready.fifo")
    let lateMarker = directory.appendingPathComponent("late-marker")
    try createFIFO(at: holdFIFO)
    try createFIFO(at: readyFIFO)

    let grandchild = try writeExecutableScript(
        """
        #!/bin/sh
        exec 3< "$1"
        trap '' TERM
        printf 'ready\\n' > "$2"
        IFS= read -r ignored <&3
        printf 'late\\n' > "$3"
        """,
        named: "ignore-term-child.sh",
        in: directory)
    let parent = try writeExecutableScript(
        """
        #!/bin/sh
        "$1" "$2" "$3" "$4" &
        child=$!
        exec 5> "$2"
        IFS= read -r ready < "$3"
        trap '' TERM
        wait "$child"
        """,
        named: "ignore-term-parent.sh",
        in: directory)

    let clock = ContinuousClock()
    let started = clock.now
    try await expectTimedOut(makeInvocation(
        executable: parent,
        arguments: [grandchild.path, holdFIFO.path, readyFIFO.path, lateMarker.path],
        directory: directory,
        timeout: 2))
    try await waitForNoFIFOReader(at: holdFIFO)

    let elapsed = started.duration(to: clock.now)
    #expect(elapsed < .seconds(8))
    #expect(!FileManager.default.fileExists(atPath: lateMarker.path))
}

@Test func extensionProcessRunnerCancellationCleansUpTheProcessGroup() async throws {
    let directory = try makeTemporaryDirectory()
    defer { try? FileManager.default.removeItem(at: directory) }

    let holdFIFO = directory.appendingPathComponent("hold.fifo")
    let readyMarker = directory.appendingPathComponent("grandchild-ready")
    let lateMarker = directory.appendingPathComponent("late-marker")
    try createFIFO(at: holdFIFO)

    let grandchild = try writeExecutableScript(
        """
        #!/bin/sh
        exec 3< "$1"
        printf 'ready\\n' > "$2"
        IFS= read -r ignored <&3
        printf 'late\\n' > "$3"
        """,
        named: "cancel-child.sh",
        in: directory)
    let parent = try writeExecutableScript(
        """
        #!/bin/sh
        "$1" "$2" "$3" "$4" &
        child=$!
        exec 5> "$2"
        wait "$child"
        """,
        named: "cancel-parent.sh",
        in: directory)
    let invocation = makeInvocation(
        executable: parent,
        arguments: [grandchild.path, holdFIFO.path, readyMarker.path, lateMarker.path],
        directory: directory,
        timeout: 15)
    let runningTask = Task {
        try await ExtensionProcessRunner.run(invocation)
    }
    defer { runningTask.cancel() }

    do {
        try await waitForFile(readyMarker)
    } catch {
        runningTask.cancel()
        _ = try? await runningTask.value
        throw error
    }

    let readerWasReady = try fifoHasReader(at: holdFIFO)
    #expect(readerWasReady)
    runningTask.cancel()

    do {
        _ = try await runningTask.value
        Issue.record("Expected task cancellation to throw CancellationError.")
    } catch is CancellationError {
        // Expected cancellation.
    } catch {
        Issue.record("Expected CancellationError, got \(error).")
    }

    try await waitForNoFIFOReader(at: holdFIFO)
    #expect(!FileManager.default.fileExists(atPath: lateMarker.path))
}

private func makeTemporaryDirectory() throws -> URL {
    let directory = FileManager.default.temporaryDirectory
        .appendingPathComponent("ExtensionProcessRunnerTests-\(UUID().uuidString)", isDirectory: true)
    try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: false)
    return directory
}

private func writeExecutableScript(_ contents: String, named name: String, in directory: URL) throws -> URL {
    let script = directory.appendingPathComponent(name, isDirectory: false)
    try Data(contents.utf8).write(to: script)
    try FileManager.default.setAttributes(
        [.posixPermissions: NSNumber(value: 0o755)],
        ofItemAtPath: script.path)
    return script
}

private func makeInvocation(
    executable: URL,
    arguments: [String] = [],
    directory: URL,
    dataDirectory: URL? = nil,
    id: String = "runner-test",
    timeout: Int = 5,
    locale: String = "zh-Hans",
    version: String = "1.2.3",
    trigger: String = "manual",
    action: String? = nil,
    input: Data = Data()
) -> ExtensionProcessInvocation {
    ExtensionProcessInvocation(
        executable: executable,
        arguments: arguments,
        directory: directory,
        dataDirectory: dataDirectory ?? directory.appendingPathComponent("extension-data", isDirectory: true),
        id: id,
        timeout: timeout,
        locale: locale,
        version: version,
        trigger: trigger,
        action: action,
        input: input)
}

private func parseEnvironment(_ data: Data) throws -> [String: String] {
    guard let output = String(data: data, encoding: .utf8) else {
        throw ExtensionProcessRunnerTestError.invalidEnvironmentOutput
    }

    var environment: [String: String] = [:]
    for line in output.split(separator: "\n") where !line.isEmpty {
        guard let separator = line.firstIndex(of: "=") else {
            throw ExtensionProcessRunnerTestError.malformedEnvironmentLine(String(line))
        }
        let key = String(line[..<separator])
        let value = String(line[line.index(after: separator)...])
        guard environment.updateValue(value, forKey: key) == nil else {
            throw ExtensionProcessRunnerTestError.duplicateEnvironmentKey(key)
        }
    }
    return environment
}

private func expectAllowedEnvironment(
    _ environment: [String: String],
    directory: URL,
    dataDirectory: URL,
    trigger: String,
    action: String?
) {
    var expectedKeys: Set<String> = [
        "PATH", "HOME", "USER", "LOGNAME", "TMPDIR", "LANG",
        "HALCYON_VERSION", "HALCYON_LOCALE", "HALCYON_EXTENSION_ID",
        "HALCYON_EXTENSION_DIR", "HALCYON_EXTENSION_DATA_DIR", "HALCYON_TRIGGER",
    ]
    if action != nil {
        expectedKeys.insert("HALCYON_ACTION")
    }

    #expect(Set(environment.keys) == expectedKeys)
    #expect(environment["PATH"] == extensionRunnerAllowedPath)
    #expect(environment["HOME"] != nil)
    #expect(environment["USER"] != nil)
    #expect(environment["LOGNAME"] != nil)
    #expect(environment["TMPDIR"] != nil)
    #expect(environment["LANG"] == "zh_CN.UTF-8")
    #expect(environment["HALCYON_VERSION"] == "1.2.3")
    #expect(environment["HALCYON_LOCALE"] == "zh-Hans")
    #expect(environment["HALCYON_EXTENSION_ID"] == "runner-test")
    #expect(environment["HALCYON_EXTENSION_DIR"] == directory.path)
    #expect(environment["HALCYON_EXTENSION_DATA_DIR"] == dataDirectory.path)
    #expect(environment["HALCYON_TRIGGER"] == trigger)
    #expect(environment["HALCYON_ACTION"] == action)
}

private func createFIFO(at url: URL) throws {
    let result = url.path.withCString { path in
        Darwin.mkfifo(path, mode_t(0o600))
    }
    guard result == 0 else {
        throw NSError(domain: NSPOSIXErrorDomain, code: Int(errno))
    }
}

private func fifoHasReader(at url: URL) throws -> Bool {
    let descriptor = url.path.withCString { path in
        Darwin.open(path, O_WRONLY | O_NONBLOCK)
    }
    guard descriptor >= 0 else {
        let openError = errno
        guard openError == ENXIO else {
            throw NSError(domain: NSPOSIXErrorDomain, code: Int(openError))
        }
        return false
    }
    Darwin.close(descriptor)
    return true
}

private func waitForFile(_ url: URL, timeout: Duration = .seconds(5)) async throws {
    let clock = ContinuousClock()
    let deadline = clock.now.advanced(by: timeout)
    while !FileManager.default.fileExists(atPath: url.path) {
        guard clock.now < deadline else {
            throw ExtensionProcessRunnerTestError.markerDidNotAppear(url.lastPathComponent)
        }
        try await clock.sleep(for: .milliseconds(10))
    }
}

private func waitForNoFIFOReader(at url: URL, timeout: Duration = .seconds(2)) async throws {
    let clock = ContinuousClock()
    let deadline = clock.now.advanced(by: timeout)
    while try fifoHasReader(at: url) {
        guard clock.now < deadline else {
            throw ExtensionProcessRunnerTestError.processGroupStillHasFIFOReader(url.lastPathComponent)
        }
        try await clock.sleep(for: .milliseconds(10))
    }
}

private func expectTimedOut(_ invocation: ExtensionProcessInvocation) async throws {
    do {
        _ = try await ExtensionProcessRunner.run(invocation)
        Issue.record("Expected ExtensionProcessError.timedOut.")
    } catch let error as ExtensionProcessError {
        guard case .timedOut = error else {
            Issue.record("Expected .timedOut, got \(error).")
            return
        }
    }
}

private enum ExtensionProcessRunnerTestError: Error {
    case invalidEnvironmentOutput
    case malformedEnvironmentLine(String)
    case duplicateEnvironmentKey(String)
    case markerDidNotAppear(String)
    case processGroupStillHasFIFOReader(String)
}
