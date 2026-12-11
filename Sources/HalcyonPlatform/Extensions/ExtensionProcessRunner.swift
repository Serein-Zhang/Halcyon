import Darwin
import Foundation

package struct ExtensionProcessInvocation: Sendable {
    let executable: URL
    let arguments: [String]
    let directory: URL
    let dataDirectory: URL
    let id: String
    let timeout: Int
    let locale: String
    let version: String
    let trigger: String
    let action: String?
    let input: Data

    package init(
        executable: URL, arguments: [String], directory: URL, dataDirectory: URL,
        id: String, timeout: Int, locale: String, version: String, trigger: String,
        action: String?, input: Data
    ) {
        self.executable = executable
        self.arguments = arguments
        self.directory = directory
        self.dataDirectory = dataDirectory
        self.id = id
        self.timeout = timeout
        self.locale = locale
        self.version = version
        self.trigger = trigger
        self.action = action
        self.input = input
    }
}

package struct ExtensionProcessResult: Sendable {
    package let stdout: Data
    package let stderrTail: String
}

package enum ExtensionProcessError: LocalizedError, Sendable {
    case timedOut
    case outputLimit
    case exited(code: Int32, stderrTail: String)

    package var errorDescription: String? {
        switch self {
        case .timedOut: String(localized: "扩展运行超时。")
        case .outputLimit: String(localized: "扩展的标准输出超过 256 KiB。")
        case .exited(let code, let stderr):
            stderr.isEmpty ? String(localized: "扩展退出，状态码为 \(code)。")
                : "\(String(localized: "扩展退出，状态码为 \(code)。"))\n\(stderr)"
        }
    }
}

package enum ExtensionProcessRunner {
    private static let outputLimit = 256 * 1024
    private static let errorTailLimit = 8 * 1024

    package static func run(_ invocation: ExtensionProcessInvocation) async throws -> ExtensionProcessResult {
        try await run(preparing: { invocation })
    }

    package static func run(
        preparing prepare: @escaping @Sendable () throws -> ExtensionProcessInvocation
    ) async throws -> ExtensionProcessResult {
        let cancellation = RunCancellation()
        return try await withTaskCancellationHandler {
            try await withCheckedThrowingContinuation { continuation in
                DispatchQueue.global(qos: .utility).async {
                    continuation.resume(with: Result {
                        if cancellation.isCancelled { throw CancellationError() }
                        return try execute(prepare(), cancellation: cancellation)
                    })
                }
            }
        } onCancel: {
            cancellation.cancel()
        }
    }

    private static func execute(
        _ invocation: ExtensionProcessInvocation, cancellation: RunCancellation
    ) throws -> ExtensionProcessResult {
        // Use a socket for stdin so writing after the child closes stdin cannot raise SIGPIPE
        // in Halcyon. stdout and stderr are independently drained without blocking either writer.
        var input = try Channel(input: true)
        defer { input.closeBoth() }
        var output = try Channel()
        defer { output.closeBoth() }
        var errors = try Channel()
        defer { errors.closeBoth() }
        if cancellation.isCancelled { throw CancellationError() }
        let pid = try spawn(invocation, stdin: input.child, stdout: output.child, stderr: errors.child)
        input.closeChild()
        output.closeChild()
        errors.closeChild()

        var childStatus: Int32?
        var cleanupStarted = false
        var groupGone = false
        // WNOWAIT leaves the group leader's PID reserved until all group signalling is complete.
        defer {
            if !groupGone { _ = kill(-pid, SIGKILL) }
            while waitpid(pid, nil, 0) == -1 && errno == EINTR {}
        }
        let clock = ContinuousClock()
        let timeout = clock.now.advanced(by: .seconds(invocation.timeout))
        var escalation: ContinuousClock.Instant?
        var failure: (any Error)?
        var bytesWritten = 0
        var stdout = Data()
        var stderr = Data()
        var buffer = [UInt8](repeating: 0, count: 32 * 1024)
        var descriptors = [
            pollfd(fd: input.parent, events: Int16(POLLOUT), revents: 0),
            pollfd(fd: output.parent, events: Int16(POLLIN), revents: 0),
            pollfd(fd: errors.parent, events: Int16(POLLIN), revents: 0),
        ]
        if invocation.input.isEmpty { input.closeParent() }

        while true {
            if childStatus == nil { childStatus = try exitedStatus(of: pid) }
            let now = clock.now
            if failure == nil {
                if cancellation.isCancelled { failure = CancellationError() }
                else if childStatus == nil, now >= timeout { failure = ExtensionProcessError.timedOut }
            }
            if !cleanupStarted, failure != nil || childStatus != nil {
                cleanupStarted = true
                input.closeParent()
                _ = kill(-pid, SIGTERM)
                escalation = now.advanced(by: .seconds(2))
            }
            if cleanupStarted, !groupGone { groupGone = !hasLiveMember(in: pid) }
            if let escalation, now >= escalation {
                if !groupGone { _ = kill(-pid, SIGKILL) }
                break
            }

            descriptors[0].fd = input.parent
            descriptors[1].fd = output.parent
            descriptors[2].fd = errors.parent
            let ready = poll(&descriptors, nfds_t(descriptors.count), groupGone ? 0 : 50)
            if ready < 0 {
                if errno == EINTR { continue }
                throw ExtensionFiles.posixError(errno)
            }
            if ready == 0 {
                if groupGone { break }
                continue
            }
            // One bounded read per descriptor keeps stderr flooding from starving stdout, stdin,
            // or the deadline check. POSIX counts bytes, not Unicode characters.
            if descriptors[1].revents != 0 {
                let count = try read(into: &buffer, channel: &output)
                if count > outputLimit - stdout.count {
                    failure = failure ?? ExtensionProcessError.outputLimit
                    output.closeParent()
                } else if count > 0 {
                    stdout.append(contentsOf: buffer.prefix(count))
                }
            }
            if descriptors[2].revents != 0 {
                let count = try read(into: &buffer, channel: &errors)
                if count >= errorTailLimit {
                    stderr.removeAll(keepingCapacity: true)
                    stderr.append(contentsOf: buffer[(count - errorTailLimit)..<count])
                } else if count > 0 {
                    let discarded = stderr.count + count - errorTailLimit
                    if discarded > 0 { stderr.removeFirst(discarded) }
                    stderr.append(contentsOf: buffer.prefix(count))
                }
            }
            if descriptors[0].revents != 0, input.parent >= 0 {
                let count = invocation.input.withUnsafeBytes { bytes in
                    Darwin.write(input.parent, bytes.baseAddress!.advanced(by: bytesWritten),
                                 bytes.count - bytesWritten)
                }
                if count > 0 {
                    bytesWritten += count
                    if bytesWritten == invocation.input.count { input.closeParent() }
                } else if count == 0 || (errno != EINTR && errno != EAGAIN) {
                    let code = errno
                    input.closeParent()
                    // The protocol permits an extension not to read its request.
                    if count < 0, code != EPIPE, code != ECONNRESET {
                        throw ExtensionFiles.posixError(code)
                    }
                }
            }
        }
        if let failure { throw failure }
        if cancellation.isCancelled { throw CancellationError() }
        guard let childStatus else { throw ExtensionProcessError.timedOut }
        let stderrTail = String(decoding: stderr, as: UTF8.self)
        guard childStatus == 0 else { throw ExtensionProcessError.exited(code: childStatus, stderrTail: stderrTail) }
        return ExtensionProcessResult(stdout: stdout, stderrTail: stderrTail)
    }

    private static func read(into buffer: inout [UInt8], channel: inout Channel) throws -> Int {
        let count = buffer.withUnsafeMutableBytes { Darwin.read(channel.parent, $0.baseAddress, $0.count) }
        if count == 0 { channel.closeParent() }
        if count >= 0 { return count }
        let code = errno
        if code == EAGAIN || code == EINTR { return 0 }
        throw ExtensionFiles.posixError(code)
    }

    private static func exitedStatus(of pid: pid_t) throws -> Int32? {
        var info = siginfo_t()
        while waitid(P_PID, id_t(pid), &info, WEXITED | WNOHANG | WNOWAIT) != 0 {
            if errno != EINTR { throw ExtensionFiles.posixError(errno) }
        }
        guard info.si_pid == pid else { return nil }
        return info.si_code == CLD_EXITED ? info.si_status : 128 + info.si_status
    }

    private static func hasLiveMember(in group: pid_t) -> Bool {
        // kill(-group, 0) can see the unreaped leader. Query states so the zombie itself
        // does not turn every successful invocation into a two-second grace wait.
        var name = [CTL_KERN, KERN_PROC, KERN_PROC_PGRP, group]
        var size = 0
        guard sysctl(&name, u_int(name.count), nil, &size, nil, 0) == 0 else { return true }
        if size == 0 { return false }
        let entrySize = MemoryLayout<kinfo_proc>.stride
        return withUnsafeTemporaryAllocation(of: kinfo_proc.self, capacity: size / entrySize + 4) { entries in
            size = entries.count * entrySize
            guard sysctl(&name, u_int(name.count), entries.baseAddress, &size, nil, 0) == 0
            else { return true } // If the group grew or could not be inspected, err toward cleanup.
            return entries.prefix(size / entrySize).contains {
                $0.kp_proc.p_stat != SZOMB && $0.kp_proc.p_pid > 0
            }
        }
    }

    private static func spawn(
        _ invocation: ExtensionProcessInvocation, stdin: Int32, stdout: Int32, stderr: Int32
    ) throws -> pid_t {
        var actions: posix_spawn_file_actions_t?
        var attributes: posix_spawnattr_t?
        func check(_ code: Int32) throws {
            if code != 0 { throw ExtensionFiles.posixError(code) }
        }
        try check(posix_spawn_file_actions_init(&actions))
        defer { posix_spawn_file_actions_destroy(&actions) }
        try check(posix_spawnattr_init(&attributes))
        defer { posix_spawnattr_destroy(&attributes) }
        if #available(macOS 26.0, *) {
            try check(posix_spawn_file_actions_addchdir(&actions, invocation.directory.path))
        } else {
            try check(posix_spawn_file_actions_addchdir_np(&actions, invocation.directory.path))
        }
        try check(posix_spawn_file_actions_adddup2(&actions, stdin, STDIN_FILENO))
        try check(posix_spawn_file_actions_adddup2(&actions, stdout, STDOUT_FILENO))
        try check(posix_spawn_file_actions_adddup2(&actions, stderr, STDERR_FILENO))
        for descriptor in [stdin, stdout, stderr] {
            try check(posix_spawn_file_actions_addclose(&actions, descriptor))
        }
        try check(posix_spawnattr_setpgroup(&attributes, 0))
        var signalMask = sigset_t()
        sigemptyset(&signalMask)
        try check(posix_spawnattr_setsigmask(&attributes, &signalMask))
        var defaultSignals = sigset_t()
        sigfillset(&defaultSignals)
        try check(posix_spawnattr_setsigdefault(&attributes, &defaultSignals))
        try check(posix_spawnattr_setflags(&attributes, Int16(
            POSIX_SPAWN_SETPGROUP | POSIX_SPAWN_SETSIGMASK | POSIX_SPAWN_SETSIGDEF
                | POSIX_SPAWN_RESETIDS | POSIX_SPAWN_CLOEXEC_DEFAULT)))

        let executablePath = invocation.executable.path
        let home = FileManager.default.homeDirectoryForCurrentUser.path
        let user = NSUserName()
        let language = invocation.locale == "zh-Hans" ? "zh_CN.UTF-8" : "en_US.UTF-8"
        var environment = [
            "PATH=/usr/bin:/bin:/usr/sbin:/sbin:/opt/homebrew/bin:/usr/local/bin",
            "HOME=\(home)", "USER=\(user)", "LOGNAME=\(user)", "TMPDIR=\(NSTemporaryDirectory())",
            "LANG=\(language)", "HALCYON_VERSION=\(invocation.version)", "HALCYON_LOCALE=\(invocation.locale)",
            "HALCYON_EXTENSION_ID=\(invocation.id)", "HALCYON_EXTENSION_DIR=\(invocation.directory.path)",
            "HALCYON_EXTENSION_DATA_DIR=\(invocation.dataDirectory.path)", "HALCYON_TRIGGER=\(invocation.trigger)",
        ]
        if invocation.trigger == "action", let action = invocation.action { environment.append("HALCYON_ACTION=\(action)") }
        var argv = try cStrings([executablePath] + invocation.arguments)
        defer { for pointer in argv { free(pointer) } }
        var envp = try cStrings(environment)
        defer { for pointer in envp { free(pointer) } }
        var pid: pid_t = 0
        try argv.withUnsafeMutableBufferPointer { argv in
            try envp.withUnsafeMutableBufferPointer { envp in
                try check(posix_spawn(&pid, executablePath, &actions, &attributes, argv.baseAddress!, envp.baseAddress!))
            }
        }
        return pid
    }

    private static func cStrings(_ strings: [String]) throws -> [UnsafeMutablePointer<CChar>?] {
        var pointers: [UnsafeMutablePointer<CChar>?] = []
        pointers.reserveCapacity(strings.count + 1)
        for string in strings {
            guard let pointer = strdup(string) else {
                for pointer in pointers { free(pointer) }
                throw ExtensionFiles.posixError(ENOMEM)
            }
            pointers.append(pointer)
        }
        pointers.append(nil)
        return pointers
    }
}

private struct Channel {
    private(set) var parent: Int32
    private(set) var child: Int32

    init(input: Bool = false) throws {
        var descriptors = [Int32](repeating: -1, count: 2)
        let result = input ? socketpair(AF_UNIX, SOCK_STREAM, 0, &descriptors) : pipe(&descriptors)
        guard result == 0 else { throw ExtensionFiles.posixError(errno) }
        do {
            for index in descriptors.indices {
                if descriptors[index] < 3 {
                    let descriptor = fcntl(descriptors[index], F_DUPFD_CLOEXEC, 3)
                    guard descriptor >= 0 else { throw ExtensionFiles.posixError(errno) }
                    close(descriptors[index])
                    descriptors[index] = descriptor
                } else if fcntl(descriptors[index], F_SETFD, FD_CLOEXEC) < 0 {
                    throw ExtensionFiles.posixError(errno)
                }
            }
            let parent = descriptors[0]
            if fcntl(parent, F_SETFL, O_NONBLOCK) < 0 { throw ExtensionFiles.posixError(errno) }
            if input {
                var enabled: Int32 = 1
                if setsockopt(parent, SOL_SOCKET, SO_NOSIGPIPE, &enabled, socklen_t(MemoryLayout<Int32>.size)) != 0 {
                    throw ExtensionFiles.posixError(errno)
                }
            }
            self.parent = parent
            self.child = descriptors[1]
        } catch {
            for descriptor in descriptors { close(descriptor) }
            throw error
        }
    }

    mutating func closeParent() {
        if parent >= 0 { close(parent); parent = -1 }
    }

    mutating func closeChild() {
        if child >= 0 { close(child); child = -1 }
    }

    mutating func closeBoth() {
        closeParent()
        closeChild()
    }
}

private final class RunCancellation: @unchecked Sendable {
    private let lock = NSLock()
    private var cancelled = false

    var isCancelled: Bool { lock.withLock { cancelled } }
    func cancel() { lock.withLock { cancelled = true } }
}
