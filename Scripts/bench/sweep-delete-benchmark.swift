import Darwin
import Dispatch
import Foundation

enum BenchmarkMode: String {
    case direct
    case all
    case apfs
    case fat32
    case trash
}

enum FixtureShape: String, CaseIterable {
    case small
    case large
    case mixed
    case deep

    var smallFiles: Bool { self == .small || self == .mixed }
    var largeFiles: Bool { self == .large || self == .mixed }
}

struct Configuration {
    let volume: String
    let fixtureParent: URL
    let repetitions: Int
    let smallFileCount: Int
    let smallFileBytes: Int
    let smallDirectoryCount: Int
    let deepLevels: Int
    let largeFileMiB: Int
    let mode: BenchmarkMode
    let mountRoot: URL?
    let liveToolPath: String?
}

enum BenchmarkFailure: Error, CustomStringConvertible {
    case posix(Int32, String, String)
    case message(String)

    var description: String {
        switch self {
        case let .posix(code, operation, path):
            let reason = String(cString: strerror(code))
            return "\(operation):errno=\(code):\(reason):\(path)"
        case let .message(message):
            return message
        }
    }
}

struct Measurement {
    let visibleNanoseconds: UInt64
    let totalNanoseconds: UInt64
}

struct SampleResult {
    let row: CSVRow
    let shouldRunTrashDiagnostic: Bool
}

struct CSVRow {
    let volume: String
    let shape: String
    let method: String
    let trial: Int
    let status: String
    let visibleMilliseconds: String
    let totalMilliseconds: String
    let detail: String

    var line: String {
        [volume, shape, method, String(trial), status, visibleMilliseconds, totalMilliseconds, detail]
            .map(csvField)
            .joined(separator: ",")
    }
}

final class LockedFailure: @unchecked Sendable {
    private let lock = NSLock()
    private var storedMessage: String?

    func record(_ message: String) {
        lock.lock()
        if storedMessage == nil { storedMessage = message }
        lock.unlock()
    }

    var message: String? {
        lock.lock()
        defer { lock.unlock() }
        return storedMessage
    }
}

func csvField(_ value: String) -> String {
    let singleLine = value.replacingOccurrences(of: "\r", with: " ")
        .replacingOccurrences(of: "\n", with: " ")
    return "\"\(singleLine.replacingOccurrences(of: "\"", with: "\"\""))\""
}

func elapsedNanoseconds(since start: UInt64) -> UInt64 {
    DispatchTime.now().uptimeNanoseconds &- start
}

func milliseconds(_ nanoseconds: UInt64?) -> String {
    guard let nanoseconds else { return "" }
    return String(format: "%.3f", Double(nanoseconds) / 1_000_000.0)
}

func parseArguments() throws -> Configuration {
    let arguments = CommandLine.arguments
    guard arguments.count == 7 else {
        throw BenchmarkFailure.message(
            "usage: sweep-delete-benchmark <volume-label> <fixture-parent> <repetitions> <small-file-count> <large-file-mib> <direct|all|apfs|fat32|trash>"
        )
    }

    let volume = arguments[1]
    guard arguments[2].hasPrefix("/") else {
        throw BenchmarkFailure.message("fixture-parent must be absolute")
    }
    let parent = URL(fileURLWithPath: arguments[2], isDirectory: true).standardizedFileURL
    guard let repetitions = Int(arguments[3]), repetitions > 0,
          let smallCount = Int(arguments[4]), smallCount > 0,
          let largeMiB = Int(arguments[5]), largeMiB > 0,
          largeMiB <= Int.max / (1024 * 1024),
          let mode = BenchmarkMode(rawValue: arguments[6])
    else {
        throw BenchmarkFailure.message("invalid repetitions, fixture counts, large-file size, or mode")
    }

    let canonicalParent = try canonicalExistingDirectory(parent.path)
    guard canonicalParent == parent.path else {
        throw BenchmarkFailure.message("fixture-parent must be canonical and must not traverse symlinks")
    }
    let privateRoot = try validatePrivateWorkspaceRoot(canonicalParent)
    let parentInfo = try fileSystemInfo(at: canonicalParent)
    let mountRoot: URL?

    switch mode {
    case .direct:
        guard fileSystemType(parentInfo) == "apfs" else {
            throw BenchmarkFailure.message("direct mode requires the host APFS volume")
        }
        let privateInfo = try fileSystemInfo(at: privateRoot)
        guard sameFilesystem(parentInfo, privateInfo) else {
            throw BenchmarkFailure.message("direct mode fixture-parent must stay on the host volume")
        }
        mountRoot = nil
    case .all, .trash, .apfs, .fat32:
        let mountPath = try mountPath(for: parentInfo)
        let canonicalMount = try canonicalExistingDirectory(mountPath)
        guard canonicalMount != canonicalParent,
              isStrictDescendant(canonicalParent, of: canonicalMount),
              isStrictDescendant(canonicalMount, of: privateRoot)
        else {
            throw BenchmarkFailure.message("fixture-parent must be below a disposable image mount inside the private .build root")
        }
        let mountInfo = try fileSystemInfo(at: canonicalMount)
        guard sameFilesystem(parentInfo, mountInfo) else {
            throw BenchmarkFailure.message("fixture-parent is not on the detected image volume")
        }
        let outsideMount = URL(fileURLWithPath: canonicalMount).deletingLastPathComponent().path
        let outsideInfo = try fileSystemInfo(at: outsideMount)
        guard !sameFilesystem(mountInfo, outsideInfo) else {
            throw BenchmarkFailure.message("detected mount root is not a separate volume")
        }
        let expectedType: String
        switch mode {
        case .all: expectedType = "exfat"
        case .apfs, .trash: expectedType = "apfs"
        case .fat32: expectedType = "msdos"
        case .direct: throw BenchmarkFailure.message("direct mode is not an image volume")
        }
        guard fileSystemType(mountInfo) == expectedType else {
            throw BenchmarkFailure.message("\(mode.rawValue) mode requires a \(expectedType) image volume")
        }
        mountRoot = URL(fileURLWithPath: canonicalMount, isDirectory: true)
    }
    let smallFileBytes = try parseBenchmarkEnvironmentInteger("SWEEP_BENCH_SMALL_FILE_BYTES", defaultValue: 4096, maximum: 1_048_576)
    let smallDirectoryCount = try parseBenchmarkEnvironmentInteger("SWEEP_BENCH_SMALL_DIRECTORY_COUNT", defaultValue: 1000, maximum: 100_000)
    let deepLevels = try parseBenchmarkEnvironmentInteger("SWEEP_BENCH_DEEP_LEVELS", defaultValue: 10_000, maximum: 10_000)

    let liveToolPath = ProcessInfo.processInfo.environment["SWEEP_BENCH_LIVE_TOOL"]
        .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
        .flatMap { $0.isEmpty ? nil : $0 }
    return Configuration(
        volume: volume,
        fixtureParent: URL(fileURLWithPath: canonicalParent, isDirectory: true),
        repetitions: repetitions,
        smallFileCount: smallCount,
        smallFileBytes: smallFileBytes,
        smallDirectoryCount: smallDirectoryCount,
        deepLevels: deepLevels,
        largeFileMiB: largeMiB,
        mode: mode,
        mountRoot: mountRoot,
        liveToolPath: liveToolPath
    )
}

func parseBenchmarkEnvironmentInteger(_ name: String, defaultValue: Int, maximum: Int) throws -> Int {
    let rawValue = ProcessInfo.processInfo.environment[name] ?? String(defaultValue)
    guard let value = Int(rawValue), value > 0, value <= maximum else {
        throw BenchmarkFailure.message("\(name) must be between 1 and \(maximum)")
    }
    return value
}
func canonicalExistingDirectory(_ path: String) throws -> String {
    var info = stat()
    let result = path.withCString { lstat($0, &info) }
    guard result == 0 else { throw BenchmarkFailure.posix(errno, "lstat", path) }
    guard (info.st_mode & S_IFMT) == S_IFDIR else {
        throw BenchmarkFailure.message("expected a real directory: \(path)")
    }
    guard let resolved = path.withCString({ realpath($0, nil) }) else {
        throw BenchmarkFailure.posix(errno, "realpath", path)
    }
    defer { free(resolved) }
    guard let canonical = String(validatingCString: resolved) else {
        throw BenchmarkFailure.message("invalid UTF-8 path: \(path)")
    }
    return canonical
}

func validatePrivateWorkspaceRoot(_ path: String) throws -> String {
    let components = URL(fileURLWithPath: path).pathComponents
    guard let buildIndex = components.lastIndex(of: ".build"), buildIndex + 1 < components.count else {
        throw BenchmarkFailure.message("fixture-parent must be inside a private .build root")
    }
    let projectRoot = absolutePath(Array(components[..<buildIndex]))
    let privateRoot = absolutePath(Array(components[...(buildIndex + 1)]))
    guard FileManager.default.fileExists(atPath: URL(fileURLWithPath: projectRoot).appendingPathComponent("Package.swift").path) else {
        throw BenchmarkFailure.message(".build is not under the Halcyon worktree")
    }

    var info = stat()
    guard privateRoot.withCString({ lstat($0, &info) }) == 0 else {
        throw BenchmarkFailure.posix(errno, "lstat-private-root", privateRoot)
    }
    let permissions = info.st_mode & 0o777
    guard (info.st_mode & S_IFMT) == S_IFDIR,
          permissions & 0o077 == 0,
          permissions & 0o700 == 0o700,
          isStrictDescendant(path, of: privateRoot)
    else {
        throw BenchmarkFailure.message(".build work root must be a private 0700 directory: \(privateRoot)")
    }
    return privateRoot
}

func absolutePath(_ components: [String]) -> String {
    "/" + components.dropFirst().joined(separator: "/")
}

func isStrictDescendant(_ path: String, of root: String) -> Bool {
    path != root && path.hasPrefix(root.hasSuffix("/") ? root : root + "/")
}

func fileSystemInfo(at path: String) throws -> statfs {
    var info = statfs()
    guard path.withCString({ statfs($0, &info) }) == 0 else {
        throw BenchmarkFailure.posix(errno, "statfs", path)
    }
    return info
}

func tupleCString<T>(_ value: T) -> String {
    var copy = value
    return withUnsafeBytes(of: &copy) { bytes in
        guard let address = bytes.baseAddress?.assumingMemoryBound(to: CChar.self) else { return "" }
        return String(cString: address)
    }
}

func fileSystemType(_ info: statfs) -> String {
    tupleCString(info.f_fstypename).lowercased()
}

func mountPath(for info: statfs) throws -> String {
    let path = tupleCString(info.f_mntonname)
    guard !path.isEmpty else { throw BenchmarkFailure.message("statfs returned an empty mount path") }
    return path
}

func sameFilesystem(_ lhs: statfs, _ rhs: statfs) -> Bool {
    var leftFSID = lhs.f_fsid
    var rightFSID = rhs.f_fsid
    return withUnsafeBytes(of: &leftFSID) { left in
        withUnsafeBytes(of: &rightFSID) { right in
            left.count == right.count && left.elementsEqual(right)
        }
    }
}

func fileDevice(at path: String) throws -> dev_t {
    var info = stat()
    guard path.withCString({ stat($0, &info) }) == 0 else {
        throw BenchmarkFailure.posix(errno, "stat", path)
    }
    return info.st_dev
}

func ensureRemoved(_ path: String) throws {
    var info = stat()
    if path.withCString({ lstat($0, &info) }) == 0 {
        throw BenchmarkFailure.message("removal verification found a remaining path: \(path)")
    }
    let code = errno
    guard code == ENOENT || code == ENOTDIR else {
        throw BenchmarkFailure.posix(code, "verify-removed", path)
    }
}


func createFixture(shape: FixtureShape, at fixture: URL, config: Configuration) throws {
    try FileManager.default.createDirectory(
        at: fixture,
        withIntermediateDirectories: false,
        attributes: [.posixPermissions: 0o700]
    )

    if shape.smallFiles {
        let groupCount = min(config.smallDirectoryCount, config.smallFileCount)
        let fixturePath = fixture.path
        let payload = Data(repeating: 0x78, count: config.smallFileBytes)
        var directoryPaths: [String] = []
        directoryPaths.reserveCapacity(groupCount)
        for directoryIndex in 0..<groupCount {
            let path = "\(fixturePath)/dir-\(String(format: "%04d", directoryIndex))"
            try FileManager.default.createDirectory(
                atPath: path,
                withIntermediateDirectories: false,
                attributes: [.posixPermissions: 0o700]
            )
            directoryPaths.append(path)
        }
        for index in 0..<config.smallFileCount {
            let directoryIndex = index % groupCount
            let ordinal = index / groupCount
            let filePath = "\(directoryPaths[directoryIndex])/asset-\(String(format: "%05d", ordinal)).bin"
            try writeNewFile(at: filePath, data: payload)
        }
    }

    if shape == .deep {
        let chainDepth = min(config.deepLevels, 94)
        let sideDirectoryCount = config.deepLevels - chainDepth
        let branchBase = sideDirectoryCount / chainDepth
        let branchRemainder = sideDirectoryCount % chainDepth
        var directory = open(fixture.path, O_RDONLY | O_DIRECTORY | O_NOFOLLOW | O_CLOEXEC)
        guard directory >= 0 else { throw BenchmarkFailure.posix(errno, "open-deep-root", fixture.path) }
        defer { close(directory) }
        for level in 0..<chainDepth {
            let branchCount = branchBase + (level < branchRemainder ? 1 : 0)
            for branchIndex in 0..<branchCount {
                let branchName = "b\(branchIndex)"
                guard branchName.withCString({ mkdirat(directory, $0, 0o700) }) == 0 else {
                    throw BenchmarkFailure.posix(errno, "mkdirat-deep-branch", branchName)
                }
            }
            guard "d".withCString({ mkdirat(directory, $0, 0o700) }) == 0 else {
                throw BenchmarkFailure.posix(errno, "mkdirat-deep-chain", "d")
            }
            let child = "d".withCString { openat(directory, $0, O_RDONLY | O_DIRECTORY | O_NOFOLLOW | O_CLOEXEC) }
            guard child >= 0 else { throw BenchmarkFailure.posix(errno, "openat-deep-chain", "d") }
            close(directory)
            directory = child
        }
    }
    if shape.largeFiles {
        let fileCount = shape == .large ? 2 : 1
        let buffer = Data(repeating: 0xA5, count: 1024 * 1024)
        for index in 0..<fileCount {
            let fileURL = fixture.appendingPathComponent(String(format: "archive-%02d.bin", index))
            try writeLargeFile(at: fileURL.path, mebibytes: config.largeFileMiB, buffer: buffer)
        }
    }
}

func writeNewFile(at path: String, data: Data) throws {
    let descriptor = path.withCString { open($0, O_WRONLY | O_CREAT | O_EXCL | O_CLOEXEC, 0o600) }
    guard descriptor >= 0 else { throw BenchmarkFailure.posix(errno, "open-create", path) }
    var failure: Error?
    data.withUnsafeBytes { bytes in
        guard let base = bytes.baseAddress else { return }
        do { try writeAll(descriptor, base, bytes.count, path: path) }
        catch { failure = error }
    }
    let closeResult = close(descriptor)
    if let failure { throw failure }
    guard closeResult == 0 else { throw BenchmarkFailure.posix(errno, "close", path) }
}

func writeLargeFile(at path: String, mebibytes: Int, buffer: Data) throws {
    let descriptor = path.withCString { open($0, O_WRONLY | O_CREAT | O_EXCL | O_CLOEXEC, 0o600) }
    guard descriptor >= 0 else { throw BenchmarkFailure.posix(errno, "open-create", path) }
    var failure: Error?
    buffer.withUnsafeBytes { bytes in
        guard let base = bytes.baseAddress else { return }
        do {
            for _ in 0..<mebibytes { try writeAll(descriptor, base, bytes.count, path: path) }
        } catch {
            failure = error
        }
    }
    let closeResult = close(descriptor)
    if let failure { throw failure }
    guard closeResult == 0 else { throw BenchmarkFailure.posix(errno, "close", path) }
}

func writeAll(_ descriptor: Int32, _ buffer: UnsafeRawPointer, _ count: Int, path: String) throws {
    var offset = 0
    while offset < count {
        let written = write(descriptor, buffer.advanced(by: offset), count - offset)
        if written < 0 {
            if errno == EINTR { continue }
            throw BenchmarkFailure.posix(errno, "write", path)
        }
        guard written > 0 else { throw BenchmarkFailure.message("short write: \(path)") }
        offset += written
    }
}

func removeWithFileManager(_ path: String) throws {
    try FileManager.default.removeItem(atPath: path)
}

func removeWithRemovefile(_ path: String) throws {
    let result = path.withCString { removefile($0, nil, UInt32(REMOVEFILE_RECURSIVE)) }
    guard result == 0 else { throw BenchmarkFailure.posix(errno, "removefile-recursive", path) }
}

func removeWithFTS(_ root: String) throws {
    try ftsRemove(root)
}

func removeWithParallelFTS(_ root: String) throws {
    let names = try FileManager.default.contentsOfDirectory(atPath: root)
    let failures = LockedFailure()
    let group = DispatchGroup()
    let gate = DispatchSemaphore(value: 4)
    let queue = DispatchQueue.global(qos: .userInitiated)

    for name in names {
        let child = URL(fileURLWithPath: root, isDirectory: true).appendingPathComponent(name).path
        group.enter()
        queue.async {
            gate.wait()
            defer { gate.signal(); group.leave() }
            do { try ftsRemove(child) }
            catch { failures.record(String(describing: error)) }
        }
    }
    group.wait()
    if let message = failures.message { throw BenchmarkFailure.message(message) }
    guard root.withCString({ rmdir($0) }) == 0 else {
        throw BenchmarkFailure.posix(errno, "rmdir-parallel-root", root)
    }
}

func ftsRemove(_ root: String) throws {
    guard let rootCopy = strdup(root) else { throw BenchmarkFailure.message("strdup failed for FTS root") }
    defer { free(rootCopy) }
    var paths: [UnsafeMutablePointer<CChar>?] = [rootCopy, nil]
    guard let stream = fts_open(&paths, Int32(FTS_PHYSICAL | FTS_NOCHDIR), nil) else {
        throw BenchmarkFailure.posix(errno, "fts_open", root)
    }

    var walkError: Error?
    while walkError == nil {
        errno = 0
        guard let entry = fts_read(stream) else {
            if errno != 0 { walkError = BenchmarkFailure.posix(errno, "fts_read", root) }
            break
        }
        let info = Int32(entry.pointee.fts_info)
        let path = String(cString: entry.pointee.fts_path)
        let flags: Int32
        switch info {
        case Int32(FTS_D):
            continue
        case Int32(FTS_DP):
            flags = AT_REMOVEDIR
        case Int32(FTS_ERR), Int32(FTS_DNR), Int32(FTS_NS):
            let code = entry.pointee.fts_errno == 0 ? EIO : entry.pointee.fts_errno
            walkError = BenchmarkFailure.posix(code, "fts-entry", path)
            continue
        case Int32(FTS_DC):
            walkError = BenchmarkFailure.posix(ELOOP, "fts-cycle", path)
            continue
        default:
            flags = 0
        }
        guard unlinkat(AT_FDCWD, entry.pointee.fts_accpath, flags) == 0 else {
            walkError = BenchmarkFailure.posix(errno, "unlinkat-fts", path)
            continue
        }
    }

    let closeResult = fts_close(stream)
    if let walkError { throw walkError }
    guard closeResult == 0 else { throw BenchmarkFailure.posix(errno, "fts_close", root) }
}

func removeWithRM(_ path: String) throws {
    let process = Process()
    process.executableURL = URL(fileURLWithPath: "/bin/rm")
    process.arguments = ["-rf", "--", path]
    process.standardOutput = FileHandle.nullDevice
    process.standardError = FileHandle.nullDevice
    do { try process.run() }
    catch {
        let native = error as NSError
        throw BenchmarkFailure.message("/bin/rm launch failed: \(native.domain):code=\(native.code)")
    }
    process.waitUntilExit()
    guard process.terminationStatus == 0 else {
        throw BenchmarkFailure.message("/bin/rm exit=\(process.terminationStatus)")
    }
}

func removeWithHiddenRename(_ fixture: URL, attemptRoot: URL) throws -> Measurement {
    let hidden = attemptRoot.appendingPathComponent(".sweep-hidden", isDirectory: true)
    try FileManager.default.createDirectory(
        at: hidden,
        withIntermediateDirectories: false,
        attributes: [.posixPermissions: 0o700]
    )
    let destination = hidden.appendingPathComponent("payload", isDirectory: true)
    let totalStart = DispatchTime.now().uptimeNanoseconds
    let renameStart = DispatchTime.now().uptimeNanoseconds
    let renameResult = fixture.path.withCString { source in
        destination.path.withCString { target in renameat(AT_FDCWD, source, AT_FDCWD, target) }
    }
    guard renameResult == 0 else { throw BenchmarkFailure.posix(errno, "rename-hidden", fixture.path) }
    let visible = elapsedNanoseconds(since: renameStart)

    let failures = LockedFailure()
    let group = DispatchGroup()
    group.enter()
    DispatchQueue.global(qos: .utility).async {
        defer { group.leave() }
        do { try removeWithFileManager(destination.path) }
        catch { failures.record(String(describing: error)) }
    }
    group.wait()
    if let message = failures.message { throw BenchmarkFailure.message(message) }
    let total = elapsedNanoseconds(since: totalStart)
    try ensureRemoved(fixture.path)
    try ensureRemoved(destination.path)
    return Measurement(visibleNanoseconds: visible, totalNanoseconds: total)
}

func prepareTrashDirectory(for fixture: URL, mountRoot: URL) throws -> (URL, String) {
    let trashRoot = mountRoot.appendingPathComponent(".Trashes", isDirectory: true)
    let uidRoot = trashRoot.appendingPathComponent(String(getuid()), isDirectory: true)
    var initialized = false
    try ensureDirectoryPath(trashRoot.path, createMode: 0o755, wasCreated: &initialized)
    try ensureTrashDestination(trashRoot, mountRoot: mountRoot)
    try ensureDirectoryPath(uidRoot.path, createMode: 0o700, wasCreated: &initialized)
    try ensureTrashDestination(uidRoot, mountRoot: mountRoot)

    var uidInfo = stat()
    guard uidRoot.path.withCString({ lstat($0, &uidInfo) }) == 0 else {
        throw BenchmarkFailure.posix(errno, "lstat-trash-uid", uidRoot.path)
    }
    guard uidInfo.st_uid == getuid() else {
        throw BenchmarkFailure.message("image Trash directory is not owned by the current user")
    }

    let resolved = try FileManager.default.url(
        for: .trashDirectory,
        in: .userDomainMask,
        appropriateFor: fixture,
        create: false
    )
    try ensureTrashDestination(resolved, mountRoot: mountRoot)
    let expectedPath = try canonicalExistingDirectory(uidRoot.path)
    let resolvedPath = try canonicalExistingDirectory(resolved.path)
    guard resolvedPath == expectedPath else {
        throw BenchmarkFailure.message("FileManager resolved Trash outside the image's .Trashes/<UID>")
    }
    return (resolved, initialized ? "trash-directory=initialized" : "trash-directory=existing")
}

func runTrashItem(_ fixture: URL, config: Configuration) throws -> (Measurement, URL, String) {
    guard let mountRoot = config.mountRoot else {
        throw BenchmarkFailure.message("trashItem is forbidden outside a disposable image volume")
    }
    let (_, initializationDetail) = try prepareTrashDirectory(for: fixture, mountRoot: mountRoot)
    let totalStart = DispatchTime.now().uptimeNanoseconds
    var resultingURL: NSURL?
    do {
        try FileManager.default.trashItem(at: fixture, resultingItemURL: &resultingURL)
    } catch {
        let elapsed = elapsedNanoseconds(since: totalStart)
        throw TimedTrashFailure(error: error, elapsed: elapsed, detail: initializationDetail)
    }
    let elapsed = elapsedNanoseconds(since: totalStart)
    guard let resultingURL else {
        throw TimedTrashFailure(
            error: BenchmarkFailure.message("trashItem returned no resulting URL"),
            elapsed: elapsed,
            detail: initializationDetail
        )
    }
    let result = resultingURL as URL
    do {
        try ensureRemoved(fixture.path)
        try ensureTrashDestination(result, mountRoot: mountRoot)
    } catch {
        throw TimedTrashFailure(error: error, elapsed: elapsed, detail: initializationDetail)
    }
    return (Measurement(visibleNanoseconds: elapsed, totalNanoseconds: elapsed), result, initializationDetail)
}

struct TimedTrashFailure: Error {
    let error: Error
    let elapsed: UInt64
    let detail: String
}

func ensureTrashDestination(_ destination: URL, mountRoot: URL) throws {
    let canonical = try canonicalExistingPath(destination.path)
    guard isStrictDescendant(canonical, of: mountRoot.path) else {
        throw BenchmarkFailure.message("trashItem destination escaped the disposable image: \(destination.path)")
    }
    let rootDevice = try fileDevice(at: mountRoot.path)
    let destinationDevice = try fileDevice(at: canonical)
    guard rootDevice == destinationDevice else {
        throw BenchmarkFailure.message("trashItem destination is not on the image volume: \(destination.path)")
    }
}

func canonicalExistingPath(_ path: String) throws -> String {
    guard let resolved = path.withCString({ realpath($0, nil) }) else {
        throw BenchmarkFailure.posix(errno, "realpath", path)
    }
    defer { free(resolved) }
    guard let canonical = String(validatingCString: resolved) else {
        throw BenchmarkFailure.message("invalid UTF-8 path: \(path)")
    }
    return canonical
}

func runTrashDiagnostic(_ shape: FixtureShape, trial: Int, config: Configuration) -> CSVRow {
    let method = "diagnostic.Trashes-UID"
    let sampleRoot = config.fixtureParent.appendingPathComponent("sample-\(UUID().uuidString)", isDirectory: true)
    var attemptMade = false
    var visible: UInt64?
    var total: UInt64?
    var detail = ""
    var status = "ok"
    var createdTrashRoot = false
    var createdUIDRoot = false
    var destination: URL?

    do {
        try FileManager.default.createDirectory(
            at: sampleRoot,
            withIntermediateDirectories: false,
            attributes: [.posixPermissions: 0o700]
        )
        attemptMade = true
        let fixture = sampleRoot.appendingPathComponent("payload", isDirectory: true)
        try createFixture(shape: shape, at: fixture, config: config)
        guard let mountRoot = config.mountRoot else {
            throw BenchmarkFailure.message("diagnostic requires a disposable image volume")
        }

        let trashRoot = mountRoot.appendingPathComponent(".Trashes", isDirectory: true)
        try ensureDirectoryPath(trashRoot.path, createMode: 0o755, wasCreated: &createdTrashRoot)
        try ensureTrashDestination(trashRoot, mountRoot: mountRoot)
        let uidRoot = trashRoot.appendingPathComponent(String(getuid()), isDirectory: true)
        try ensureDirectoryPath(uidRoot.path, createMode: 0o700, wasCreated: &createdUIDRoot)
        try ensureTrashDestination(uidRoot, mountRoot: mountRoot)
        var uidInfo = stat()
        guard uidRoot.path.withCString({ lstat($0, &uidInfo) }) == 0 else {
            throw BenchmarkFailure.posix(errno, "lstat-trash-uid", uidRoot.path)
        }
        guard uidInfo.st_uid == getuid() else {
            throw BenchmarkFailure.message("diagnostic UID directory is not owned by the current user")
        }
        let target = uidRoot.appendingPathComponent("sweep-bench-\(UUID().uuidString)", isDirectory: true)
        destination = target
        let visibleStart = DispatchTime.now().uptimeNanoseconds
        let moveResult = fixture.path.withCString { source in
            target.path.withCString { destination in renameat(AT_FDCWD, source, AT_FDCWD, destination) }
        }
        let moveError = moveResult == 0 ? 0 : errno
        if moveResult != 0 {
            visible = elapsedNanoseconds(since: visibleStart)
            total = visible
            throw BenchmarkFailure.posix(moveError, "rename-Trashes-diagnostic", fixture.path)
        }
        let renameElapsed = elapsedNanoseconds(since: visibleStart)
        visible = renameElapsed
        try ensureTrashDestination(target, mountRoot: mountRoot)

        let deletionStart = DispatchTime.now().uptimeNanoseconds
        try removeWithFileManager(target.path)
        let deletionElapsed = elapsedNanoseconds(since: deletionStart)
        total = renameElapsed &+ deletionElapsed
        try ensureRemoved(target.path)
        try ensureRemoved(fixture.path)
    } catch {
        status = "error"
        if let timed = error as? TimedTrashFailure {
            detail = errorDescription(timed.error)
            visible = timed.elapsed
            total = timed.elapsed
        } else {
            detail = errorDescription(error)
            if total == nil { total = visible }
        }
    }

    if let destination, pathExists(destination.path) {
        do { try removeWithFileManager(destination.path) }
        catch { detail = appendDetail(detail, "diagnostic-cleanup=\(errorDescription(error))"); status = "error" }
    }
    if createdUIDRoot { _ = uidRootPath(config: config).withCString { rmdir($0) } }
    if createdTrashRoot, let mountRoot = config.mountRoot {
        _ = mountRoot.appendingPathComponent(".Trashes", isDirectory: true).path.withCString { rmdir($0) }
    }
    if attemptMade { try? FileManager.default.removeItem(at: sampleRoot) }

    return CSVRow(
        volume: config.volume,
        shape: shape.rawValue,
        method: method,
        trial: trial,
        status: status,
        visibleMilliseconds: milliseconds(visible),
        totalMilliseconds: milliseconds(total),
        detail: detail
    )
}

func uidRootPath(config: Configuration) -> String {
    guard let mountRoot = config.mountRoot else { return "" }
    return mountRoot.appendingPathComponent(".Trashes", isDirectory: true)
        .appendingPathComponent(String(getuid()), isDirectory: true).path
}

func ensureDirectoryPath(_ path: String, createMode: mode_t, wasCreated: inout Bool) throws {
    var info = stat()
    if path.withCString({ lstat($0, &info) }) == 0 {
        guard (info.st_mode & S_IFMT) == S_IFDIR else {
            throw BenchmarkFailure.message("diagnostic directory is not a real directory: \(path)")
        }
        return
    }
    let code = errno
    guard code == ENOENT else { throw BenchmarkFailure.posix(code, "lstat", path) }
    guard path.withCString({ mkdir($0, createMode) }) == 0 else {
        throw BenchmarkFailure.posix(errno, "mkdir", path)
    }
    wasCreated = true
    var createdInfo = stat()
    guard path.withCString({ lstat($0, &createdInfo) }) == 0,
          (createdInfo.st_mode & S_IFMT) == S_IFDIR
    else {
        throw BenchmarkFailure.message("diagnostic directory creation did not produce a directory: \(path)")
    }
}

func pathExists(_ path: String) -> Bool {
    var info = stat()
    return path.withCString { lstat($0, &info) } == 0
}

func appendDetail(_ detail: String, _ next: String) -> String {
    detail.isEmpty ? next : detail + ";" + next
}

func errorDescription(_ error: Error) -> String {
    if let failure = error as? BenchmarkFailure { return failure.description }
    if let timed = error as? TimedTrashFailure { return errorDescription(timed.error) }
    let native = error as NSError
    return "\(native.domain):code=\(native.code):\(native.localizedDescription)"
}

func millisecondsToNanoseconds(_ value: String) throws -> UInt64 {
    let trimmed = value.trimmingCharacters(in: .whitespacesAndNewlines)
    guard let milliseconds = Double(trimmed),
          milliseconds.isFinite,
          milliseconds >= 0,
          milliseconds <= Double(UInt64.max) / 1_000_000
    else {
        throw BenchmarkFailure.message("live tool emitted an invalid millisecond value: \(trimmed)")
    }
    return UInt64((milliseconds * 1_000_000).rounded())
}

func runLiveTool(_ toolPath: String, method: String, fixture: URL) throws -> (Measurement, String) {
    let process = Process()
    process.executableURL = URL(fileURLWithPath: toolPath)
    process.arguments = [method, fixture.path]
    let output = Pipe()
    process.standardOutput = output
    process.standardError = FileHandle.nullDevice
    do { try process.run() }
    catch {
        let native = error as NSError
        throw BenchmarkFailure.message("live tool launch failed: \(native.domain):code=\(native.code)")
    }
    let data = output.fileHandleForReading.readDataToEndOfFile()
    process.waitUntilExit()
    guard process.terminationStatus == 0 else {
        throw BenchmarkFailure.message("live tool \(method) exit=\(process.terminationStatus)")
    }
    guard let line = String(data: data, encoding: .utf8)?
        .trimmingCharacters(in: .whitespacesAndNewlines)
    else {
        throw BenchmarkFailure.message("live tool \(method) emitted non-UTF-8 output")
    }
    let fields = line.split(separator: ",", omittingEmptySubsequences: false)
    guard fields.count == 2 || fields.count == 3 else {
        throw BenchmarkFailure.message("live tool \(method) must emit visible_ms,total_ms[,detail]")
    }
    let visible = try millisecondsToNanoseconds(String(fields[0]))
    let total = try millisecondsToNanoseconds(String(fields[1]))
    guard total >= visible else {
        throw BenchmarkFailure.message("live tool \(method) total_ms is less than visible_ms")
    }
    return (Measurement(visibleNanoseconds: visible, totalNanoseconds: total), fields.count == 3 ? String(fields[2]) : "")
}

func runSample(shape: FixtureShape, method: String, trial: Int, config: Configuration) -> SampleResult {
    let sampleRoot = config.fixtureParent.appendingPathComponent("sample-\(UUID().uuidString)", isDirectory: true)
    let fixture = sampleRoot.appendingPathComponent("payload", isDirectory: true)
    var visible: UInt64?
    var total: UInt64?
    var status = "ok"
    var detail = ""
    var shouldDiagnose = false
    var trashResult: URL?
    var sampleRootCreated = false

    do {
        try FileManager.default.createDirectory(
            at: sampleRoot,
            withIntermediateDirectories: false,
            attributes: [.posixPermissions: 0o700]
        )
        sampleRootCreated = true
        try createFixture(shape: shape, at: fixture, config: config)

        switch method {
        case "FileManager.removeItem":
            let start = DispatchTime.now().uptimeNanoseconds
            try removeWithFileManager(fixture.path)
            let elapsed = elapsedNanoseconds(since: start)
            visible = elapsed
            total = elapsed
            try ensureRemoved(fixture.path)
        case "removefile.REMOVEFILE_RECURSIVE":
            let start = DispatchTime.now().uptimeNanoseconds
            try removeWithRemovefile(fixture.path)
            let elapsed = elapsedNanoseconds(since: start)
            visible = elapsed
            total = elapsed
            try ensureRemoved(fixture.path)
        case "fts.unlinkat":
            let start = DispatchTime.now().uptimeNanoseconds
            try removeWithFTS(fixture.path)
            let elapsed = elapsedNanoseconds(since: start)
            visible = elapsed
            total = elapsed
            try ensureRemoved(fixture.path)
        case "fts.parallel4":
            let start = DispatchTime.now().uptimeNanoseconds
            try removeWithParallelFTS(fixture.path)
            let elapsed = elapsedNanoseconds(since: start)
            visible = elapsed
            total = elapsed
            try ensureRemoved(fixture.path)
        case "/bin/rm -rf":
            let start = DispatchTime.now().uptimeNanoseconds
            try removeWithRM(fixture.path)
            let elapsed = elapsedNanoseconds(since: start)
            visible = elapsed
            total = elapsed
            try ensureRemoved(fixture.path)
        case "rename+background":
            let measurement = try removeWithHiddenRename(fixture, attemptRoot: sampleRoot)
            visible = measurement.visibleNanoseconds
            total = measurement.totalNanoseconds
        case "sweepDirect", "sweepTrashValidation":
            guard let toolPath = config.liveToolPath else {
                throw BenchmarkFailure.message("SWEEP_BENCH_LIVE_TOOL is not set")
            }
            let (measurement, phaseDetail) = try runLiveTool(toolPath, method: method, fixture: fixture)
            detail = phaseDetail
            visible = measurement.visibleNanoseconds
            total = measurement.totalNanoseconds
            try ensureRemoved(fixture.path)
        case "FileManager.trashItem":
            do {
                let (measurement, result, initializationDetail) = try runTrashItem(fixture, config: config)
                visible = measurement.visibleNanoseconds
                total = measurement.totalNanoseconds
                trashResult = result
                detail = initializationDetail
            } catch let timed as TimedTrashFailure {
                visible = timed.elapsed
                total = timed.elapsed
                detail = appendDetail(detail, timed.detail)
                shouldDiagnose = config.mode == .all
                throw timed.error
            } catch {
                shouldDiagnose = config.mode == .all
                throw error
            }
        default:
            throw BenchmarkFailure.message("unknown method: \(method)")
        }
    } catch {
        status = "error"
        detail = appendDetail(detail, errorDescription(error))
        if total == nil { total = visible }
    }

    if let trashResult {
        do { try removeWithFileManager(trashResult.path) }
        catch {
            status = "error"
            detail = appendDetail(detail, "trash-result-cleanup=\(errorDescription(error))")
        }
    }
    if sampleRootCreated {
        do { try FileManager.default.removeItem(at: sampleRoot) }
        catch {
            status = "error"
            detail = appendDetail(detail, "fixture-cleanup=\(errorDescription(error))")
        }
    }

    let row = CSVRow(
        volume: config.volume,
        shape: shape.rawValue,
        method: method,
        trial: trial,
        status: status,
        visibleMilliseconds: milliseconds(visible),
        totalMilliseconds: milliseconds(total),
        detail: detail
    )
    return SampleResult(row: row, shouldRunTrashDiagnostic: shouldDiagnose)
}

func methods(for mode: BenchmarkMode, includeLiveTool: Bool) -> [String] {
    var result: [String]
    switch mode {
    case .direct:
        result = [
            "FileManager.removeItem",
            "removefile.REMOVEFILE_RECURSIVE",
            "fts.unlinkat",
            "fts.parallel4",
            "/bin/rm -rf",
            "rename+background"
        ]
    case .all, .apfs, .fat32:
        result = [
            "FileManager.removeItem",
            "removefile.REMOVEFILE_RECURSIVE",
            "fts.unlinkat",
            "fts.parallel4",
            "/bin/rm -rf",
            "rename+background",
            "FileManager.trashItem"
        ]
    case .trash:
        result = ["FileManager.trashItem"]
    }
    if includeLiveTool, mode != .trash {
        result.append(contentsOf: ["sweepDirect", "sweepTrashValidation"])
    }
    return result
}

func run() throws {
    let config = try parseArguments()
    let environment = ProcessInfo.processInfo.environment
    let available = methods(for: config.mode, includeLiveTool: config.liveToolPath != nil)
    let requested = environment["SWEEP_BENCH_METHODS"].map { Set($0.split(separator: ",").map(String.init)) }
    if let requested {
        let known = Set(methods(for: .all, includeLiveTool: true))
        guard !requested.isEmpty, requested.isSubset(of: known) else {
            throw BenchmarkFailure.message("invalid SWEEP_BENCH_METHODS")
        }
    }
    let sampleMethods = requested.map { requested in available.filter { requested.contains($0) } } ?? available
    guard !sampleMethods.isEmpty else { return }
    let shapes: [FixtureShape]
    if let name = environment["SWEEP_BENCH_SHAPE"] {
        let requestedShapes = name.split(separator: ",")
        guard !requestedShapes.isEmpty else { throw BenchmarkFailure.message("invalid SWEEP_BENCH_SHAPE") }
        var selectedShapes: [FixtureShape] = []
        for name in requestedShapes {
            guard let shape = FixtureShape(rawValue: String(name)) else {
                throw BenchmarkFailure.message("invalid SWEEP_BENCH_SHAPE")
            }
            selectedShapes.append(shape)
        }
        shapes = selectedShapes
    } else {
        shapes = FixtureShape.allCases
    }
    for shape in shapes {
        for trial in 1...config.repetitions {
            let rotation = (trial - 1) % sampleMethods.count
            let orderedMethods = Array(sampleMethods[rotation...]) + Array(sampleMethods[..<rotation])
            for method in orderedMethods {
                let result = runSample(shape: shape, method: method, trial: trial, config: config)
                FileHandle.standardOutput.write(Data((result.row.line + "\n").utf8))
                if result.shouldRunTrashDiagnostic {
                    let diagnostic = runTrashDiagnostic(shape, trial: trial, config: config)
                    FileHandle.standardOutput.write(Data((diagnostic.line + "\n").utf8))
                }
            }
        }
    }
}

do {
    try run()
} catch {
    fputs("sweep-delete-benchmark: \(errorDescription(error))\n", stderr)
    exit(64)
}
