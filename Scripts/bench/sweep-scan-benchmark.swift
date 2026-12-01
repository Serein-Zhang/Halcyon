import Darwin
import Dispatch
import Foundation
import os

@main
struct SweepScanBenchmark {
    private static let dataPath = "/System/Volumes/Data"

    static func main() async {
        do {
            let args = CommandLine.arguments
            if args.count == 4, args[1] == "compare" {
                try compareSnapshots(baselinePath: args[2], productPath: args[3])
            } else {
                try await run()
            }
        } catch {
            FileHandle.standardError.write(Data("sweep-scan-benchmark: \(error)\n".utf8))
            exit(EXIT_FAILURE)
        }
    }

    @MainActor private static func run() async throws {
        let args = CommandLine.arguments
        guard args.count == 7 else { throw POSIXError(.EINVAL) }
        let command = args[1], scope = args[2], directory = args[3], mode = args[4]
        let data = try Volume.startup(dataPath, disk: args[5], readOnly: false)
        let work = URL(fileURLWithPath: FileManager.default.currentDirectoryPath, isDirectory: true)
        try requirePrivateDirectory(work, on: data)
        guard work.lastPathComponent.hasPrefix("sweep-scan-bench."),
              ProcessInfo.processInfo.environment["TMPDIR"] == work.path else {
            throw Failure("run this binary via sweep-scan-benchmark.sh")
        }

        let components: [Component]
        switch scope {
        case "folder":
            components = [Component(name: "folder", path: directory, volume: nil)]
        case "--startup-volume":
            components = [Component(name: "data", path: dataPath, volume: data)]
        case "--startup-group":
            let system = try Volume.startup("/", disk: args[6], readOnly: true)
            guard data.id != system.id else {
                throw Failure("--startup-group unsupported: System and Data do not have distinct filesystem IDs")
            }
            components = [
                Component(name: "system", path: "/", volume: system),
                Component(name: "data", path: dataPath, volume: data)
            ]
        default: throw POSIXError(.EINVAL)
        }
        print("scope=\(scope) pid=\(getpid()) fs_caches=not_flushed "
            + "component_order=\(components.map(\.name).joined(separator: ",")) total=summed_sequential_components")
        if command == "du" {
            print("clock=monotonic cpu=not_reported allocated_and_logical_unit=bytes")
        } else {
            print("clock=monotonic cpu=getrusage(RUSAGE_SELF) allocated_and_logical_unit=bytes")
        }
        if scope != "folder" { print("mount_boundaries=excluded_from_walk counts_may_include_boundary_entries=true") }

        switch command {
        case "fts":
            guard mode == "default" || mode == "nostat" else { throw POSIXError(.EINVAL) }
            print("workload=fts_physical_xdev directory_fsid_check=\(scope != "folder") "
                + "items_include_root_and_errors=true postorder_counted=false")
            var elapsed = Elapsed(), counts = FTSTotals()
            for component in components {
                let (time, observed) = try measureFTS(component, withAttributes: mode == "default")
                print("fts mode=\(mode) \(component.description) \(time.report) \(observed.report)")
                elapsed.add(time)
                counts.add(observed)
            }
            if components.count > 1 { print("fts mode=\(mode) component=total \(elapsed.report) \(counts.report)") }
        case "du":
            guard mode == "allocated" || mode == "apparent" else { throw POSIXError(.EINVAL) }
            let apparent = mode == "apparent"
            print("workload=du executable=/usr/bin/du traversal=physical_xdev "
                + "size_semantics=\(mode)_kib_converted_to_bytes errors=exit_status_nonzero")
            var wall: UInt64 = 0, bytes: UInt64 = 0
            var status: Int32 = 0
            var measured = 0
            for component in components {
                if component.name == "system",
                   try deviceNumber(component.path) == deviceNumber(dataPath) {
                    print("du mode=\(mode) \(component.description) unavailable=shared_system_data_st_dev")
                    continue
                }
                measured += 1
                let result = try measureDU(component, apparent: apparent)
                wall += result.wall
                bytes += result.bytes
                if status == 0 { status = result.status }
                print("du mode=\(mode) \(component.description) "
                    + "total_ms=\(milliseconds(result.wall)) bytes=\(result.bytes) exit_status=\(result.status)")
            }
            if components.count > 1, measured != components.count {
                print("du mode=\(mode) component=total unavailable=shared_system_data_st_dev")
            } else if components.count > 1 {
                print("du mode=\(mode) component=total total_ms=\(milliseconds(wall)) "
                    + "bytes=\(bytes) exit_status=\(status)")
            }
        case "scan":
            #if !SWEEP_BENCH_REUSE_INDEX
            guard scope == "folder" else {
                throw Failure("startup scanning is unsupported with the legacy scanner: it cannot isolate a filesystem sharing st_dev")
            }
            #endif
            if mode == "plain" {
                print("workload=scan_only index=disabled")
                let snapshotFile = try nodeSnapshotPath(mode: mode, components: components, work: work)
                try await measureScans(components, round: mode, workspace: false, work: work,
                                       snapshotFile: snapshotFile, snapshotVolume: data) { _ in
                    SweepScanner(runningBundlePaths: [])
                }
                return
            }
            guard mode == "cold" || mode == "warm" else { throw POSIXError(.EINVAL) }
            #if SWEEP_SCAN_INDEX
            let workspace = ProcessInfo.processInfo.environment["SWEEP_BENCH_WORKSPACE"] == "1"
            try await runIndexed(components, scope: scope, directory: directory, round: mode,
                                 workspace: workspace, work: work, data: data)
            #else
            throw Failure("this binary has no index support; use plain or compile the current scanner")
            #endif
        default: throw POSIXError(.EINVAL)
        }
    }

    private struct Failure: Error, CustomStringConvertible {
        let description: String
        init(_ description: String) { self.description = description }
    }

    private struct Volume {
        let id: (Int32, Int32)
        let disk: String

        static func startup(_ path: String, disk: String, readOnly: Bool) throws -> Self {
            let fd = open(path, O_RDONLY | O_DIRECTORY | O_NOFOLLOW | O_CLOEXEC)
            guard fd >= 0 else {
                throw Failure("startup mode unsupported: cannot open physical APFS mount \(path): \(posixFailure(errno))")
            }
            defer { close(fd) }
            var volume = statfs()
            var physical = [CChar](repeating: 0, count: Int(MAXPATHLEN))
            guard fstatfs(fd, &volume) == 0, volume.f_flags & UInt32(MNT_LOCAL) != 0,
                  (volume.f_flags & UInt32(MNT_RDONLY) != 0) == readOnly,
                  !readOnly || volume.f_flags & UInt32(MNT_ROOTFS) != 0,
                  field(&volume.f_fstypename) == "apfs", field(&volume.f_mntonname) == path,
                  field(&volume.f_mntfromname) == "/dev/" + disk,
                  fcntl(fd, F_GETPATH_NOFIRMLINK, &physical) == 0, physical.last == 0,
                  physical.withUnsafeBufferPointer({ String(validatingCString: $0.baseAddress!) }) == path else {
                throw Failure("startup mode unsupported: cannot verify physical APFS mount \(path)")
            }
            return Self(id: volume.f_fsid.val, disk: disk)
        }
        static func observed(_ path: String) throws -> Self {
            let fd = open(path, O_RDONLY | O_DIRECTORY | O_NOFOLLOW | O_CLOEXEC)
            guard fd >= 0 else { throw posixFailure(errno) }
            defer { close(fd) }
            var volume = statfs()
            guard fstatfs(fd, &volume) == 0, volume.f_flags & UInt32(MNT_LOCAL) != 0,
                  field(&volume.f_fstypename) == "apfs" else {
                throw Failure("node snapshot requires a local APFS path: \(path)")
            }
            return Self(id: volume.f_fsid.val, disk: field(&volume.f_mntfromname))
        }

        func matches(_ other: borrowing statfs) -> Bool { id == other.f_fsid.val }

        private static func field<T>(_ value: inout T) -> String {
            withUnsafeBytes(of: &value) { String(decoding: $0.prefix(while: { $0 != 0 }), as: UTF8.self) }
        }
    }

    private struct Component {
        let name: String
        let path: String
        let volume: Volume?

        // Use the verified path, never the product's fallback to `/` if Data disappears.
        var scope: SweepScope { .folder(URL(fileURLWithPath: path, isDirectory: true)) }

        var description: String {
            let root = "component=\(name) directory=\(path.debugDescription)"
            guard let volume else { return root }
            return root + " disk=\(volume.disk) fsid=\(volume.id.0):\(volume.id.1)"
        }
    }

    private static func requirePrivateDirectory(_ url: URL, on volume: Volume) throws {
        let fd = open(url.path, O_RDONLY | O_DIRECTORY | O_NOFOLLOW | O_CLOEXEC)
        guard fd >= 0 else { throw posixFailure(errno) }
        defer { close(fd) }
        var entry = stat(), mount = statfs()
        guard fstat(fd, &entry) == 0, entry.st_uid == geteuid(), entry.st_mode & 0o7777 == 0o700,
              fstatfs(fd, &mount) == 0, volume.matches(mount) else {
            throw Failure("expected a private directory on startup Data: \(url.path)")
        }
    }
    private static func nodeSnapshotPath(
        mode: String, components: [Component], work: URL
    ) throws -> String? {
        guard ProcessInfo.processInfo.environment["SWEEP_BENCH_NODE_SNAPSHOT"] == "1" else { return nil }
        guard mode == "plain", !components.isEmpty,
              let path = ProcessInfo.processInfo.environment["SWEEP_BENCH_NODE_SNAPSHOT_FILE"] else {
            throw Failure("node snapshots require scan plain and a private output path")
        }
        let prefix = work.path + "/node-snapshot."
        guard path.hasPrefix(prefix), path.utf8.count == prefix.utf8.count + 6,
              path.utf8.suffix(6).allSatisfy({ (48...57).contains($0) || (65...90).contains($0) || (97...122).contains($0) }) else {
            throw Failure("node snapshot path must be a reserved file directly inside OUTPUT")
        }
        var existing = stat()
        guard lstat(path, &existing) != 0, errno == ENOENT else {
            throw Failure("node snapshot path already exists or cannot be inspected")
        }
        return path
    }

    #if SWEEP_SCAN_INDEX
    @MainActor private static func runIndexed(
        _ components: [Component], scope: String, directory: String, round: String,
        workspace: Bool, work: URL, data: Volume
    ) async throws {
        let kind = workspace ? "workspace" : "scan-only"
        let indexes = work.appendingPathComponent("index-\(scope)-\(kind)", isDirectory: true)
        let marker = indexes.appendingPathComponent(".benchmark-scope")
        let markerPrefix = "\(scope):\(directory):"
        let markerContents = Data("\(markerPrefix)\(getpid())".utf8)
        if round == "cold", mkdir(indexes.path, 0o700) != 0 { throw posixFailure(errno) }
        try requirePrivateDirectory(indexes, on: data)
        var priorPID: pid_t?
        if round == "warm" {
            _ = try privateFile(marker, maximumSize: 64 * 1024)
            guard let stored = String(data: try Data(contentsOf: marker), encoding: .utf8),
                  stored.hasPrefix(markerPrefix),
                  let recordedPID = Int32(String(stored.dropFirst(markerPrefix.count))),
                  recordedPID != getpid() else {
                throw Failure("warm requires a completed cold run of this scope and workload from another process")
            }
            priorPID = recordedPID
        }
        let slots = components.map { indexes.appendingPathComponent($0.name, isDirectory: true) }
        var prior: [stat?] = []
        for slot in slots {
            if round == "cold", mkdir(slot.path, 0o700) != 0 { throw posixFailure(errno) }
            try requirePrivateDirectory(slot, on: data)
            prior.append(round == "warm" ? try privateFile(slot.appendingPathComponent("recent")) : nil)
        }
        print("workload=\(kind) index=\(indexes.path.debugDescription) "
            + "index_input=\(round == "cold" ? "empty" : "prior_process") "
            + "prior_pid=\(priorPID.map { String($0) } ?? "none")")

        #if SWEEP_BENCH_REUSE_INDEX
        let writer = DispatchQueue(label: "sweep-benchmark.deferred-index", qos: .utility)
        let stores = slots.map { SweepScanIndexStore(directory: $0, journal: SweepSystemJournal(indexDirectory: $0), writer: writer) }
        // Keep all slots unchanged until *both* walks and their optional owner lookups finish.
        // Their later writes remain ordinary FSEvents; nothing is filtered from the next walk.
        writer.suspend()
        var suspended = true
        defer { if suspended { writer.resume() } }
        #else
        let stores = slots.map { SweepScanIndexStore(directory: $0) }
        #endif
        try await measureScans(components, round: round, workspace: workspace) { index in
            if workspace { return await SweepScanner.live(indexStore: stores[index]) }
            return SweepScanner(runningBundlePaths: [], indexStore: stores[index])
        }
        #if SWEEP_BENCH_REUSE_INDEX
        let waiting = try Timing()
        writer.resume()
        suspended = false
        for store in stores { store.waitForPendingWrites() }
        print("index_write_wait round=\(round) timing=after_all_components \(try Timing().elapsed(since: waiting).report)")
        #else
        print("index_write_wait round=\(round) timing=legacy_inline_in_scan")
        #endif

        for (index, slot) in slots.enumerated() {
            try requirePrivateDirectory(slot, on: data)
            let recent = try privateFile(slot.appendingPathComponent("recent"))
            print("index_slot component=\(components[index].name) index_bytes=\(recent.st_size) "
                + "index_replaced=\(prior[index]?.st_ino != recent.st_ino)")
        }
        if round == "cold" { try markerContents.write(to: marker, options: .withoutOverwriting) }
    }

    private static func privateFile(_ url: URL, maximumSize: Int64 = .max) throws -> stat {
        var entry = stat()
        guard lstat(url.path, &entry) == 0, entry.st_mode & S_IFMT == S_IFREG,
              entry.st_mode & 0o7777 == 0o600, entry.st_uid == geteuid(), entry.st_nlink == 1,
              entry.st_size > 0, entry.st_size <= maximumSize else {
            throw Failure("missing or invalid private index state: \(url.path)")
        }
        return entry
    }
    #endif

    private struct Progress {
        var events = 0
        var first: (time: UInt64, items: Int)?
        var last: (time: UInt64, items: Int)?
        var cachedFirst = false

        mutating func record(_ event: SweepScanProgress) {
            let point = (time: DispatchTime.now().uptimeNanoseconds, items: event.items)
            if first == nil {
                first = point
                #if SWEEP_SCAN_INDEX
                cachedFirst = event.cachedAt != nil
                #endif
            }
            last = point
            events += 1
        }

        func report(from start: UInt64, to end: UInt64) -> String {
            #if SWEEP_SCAN_INDEX
            let cached = first == nil ? "none" : String(cachedFirst)
            #else
            let cached = "unavailable"
            #endif
            return "progress_events=\(events) cached_first=\(cached) "
                + "first_progress_ms=\(first.map { milliseconds($0.time - start) } ?? "none") "
                + "first_progress_items=\(first.map { String($0.items) } ?? "none") "
                + "last_progress_ms=\(last.map { milliseconds($0.time - start) } ?? "none") "
                + "last_progress_items=\(last.map { String($0.items) } ?? "none") "
                + "post_progress_ms=\(last.map { milliseconds(end - $0.time) } ?? "none")"
        }
    }

    @MainActor private static func measureScans(
        _ components: [Component], round: String, workspace: Bool, work: URL? = nil,
        snapshotFile: String? = nil, snapshotVolume: Volume? = nil,
        scanner: (Int) async -> SweepScanner
    ) async throws {
        var elapsed = Elapsed(), totals = ScanTotals()
        var snapshotWall: UInt64 = 0
        let snapshotBuffer = snapshotFile == nil ? nil : SnapshotBuffer()
        let snapshotEncoder = snapshotFile.map { _ in
            let encoder = JSONEncoder()
            encoder.outputFormatting = [.sortedKeys]
            return encoder
        }
        for (index, component) in components.enumerated() {
            let progress = OSAllocatedUnfairLock(initialState: Progress())
            let record: @Sendable (SweepScanProgress) -> Void = { event in progress.withLock { $0.record(event) } }
            let workspaceStart = workspace ? try Timing() : nil
            let ready = await scanner(index)
            let scanStart = try Timing()
            let inventory: SweepInventory
            #if SWEEP_SCAN_INDEX
            if workspace {
                inventory = try await ready.scanResolvingOwners(component.scope, progress: record)
            } else {
                inventory = try ready.scan(component.scope, progress: record)
            }
            #else
            inventory = try ready.scan(component.scope, progress: record)
            #endif
            let end = try Timing()
            let start = workspaceStart ?? scanStart
            let time = end.elapsed(since: start)
            let observed = ScanTotals(inventory)
            let progressState = progress.withLock { $0 }
            print("scan round=\(round) \(component.description) \(time.report) \(observed.report) "
                + progressState.report(from: start.wall, to: end.wall))
            if workspace {
                snapshotWall += scanStart.wall - start.wall
                print("workspace round=\(round) component=\(component.name) "
                    + "running_app_snapshot_ms=\(milliseconds(scanStart.wall - start.wall)) "
                    + "scan_and_owner_resolution_ms=\(milliseconds(end.wall - scanStart.wall))")
            }
            elapsed.add(time)
            totals.add(observed)
            if let snapshotBuffer, let snapshotEncoder {
                try appendNodeSnapshot(inventory, component: component,
                                       encoder: snapshotEncoder, to: snapshotBuffer)
            }
        }
        if components.count > 1 {
            print("scan round=\(round) component=total \(elapsed.report) \(totals.report)")
            if workspace {
                print("workspace round=\(round) component=total running_app_snapshot_ms=\(milliseconds(snapshotWall)) "
                    + "scan_and_owner_resolution_ms=\(milliseconds(elapsed.wall - snapshotWall))")
            }
        }
        var resources = rusage()
        if getrusage(RUSAGE_SELF, &resources) == 0 {
            print("scan_resources round=\(round) rss_peak_bytes=\(resources.ru_maxrss)")
        }
        if let snapshotFile {
            guard let work, let snapshotVolume, let snapshotBuffer else {
                throw Failure("node snapshot output requires the verified benchmark workspace")
            }
            try writeNodeSnapshot(snapshotBuffer.data, work: work, data: snapshotVolume,
                                  destination: snapshotFile)
        }
    }

    private struct ScanTotals {
        var items: UInt64 = 0
        var allocated: UInt64? = 0
        var logical: UInt64? = 0
        var complete = true
        var permissionDenied: UInt64 = 0
        var otherUnreadable: UInt64 = 0
        var skippedMounts: UInt64 = 0
        var candidates: UInt64 = 0
        var reusedSubtrees: UInt64? = 0
        var reusedItems: UInt64? = 0

        init() {}

        init(_ inventory: SweepInventory) {
            let root = inventory.root, coverage = inventory.coverage
            items = UInt64(root.itemCount)
            allocated = root.usage.map { UInt64($0.allocated) }
            logical = root.usage.map { UInt64($0.logical) }
            complete = root.isComplete
            permissionDenied = UInt64(coverage.permissionDenied)
            otherUnreadable = UInt64(coverage.otherUnreadable)
            skippedMounts = UInt64(coverage.skippedMounts)
            candidates = UInt64(inventory.candidates.count)
            #if SWEEP_BENCH_REUSE_INDEX
            reusedSubtrees = UInt64(inventory.reusedSubtrees)
            reusedItems = UInt64(inventory.reusedItems)
            #else
            reusedSubtrees = nil
            reusedItems = nil
            #endif
        }

        mutating func add(_ other: Self) {
            items += other.items
            allocated = allocated.flatMap { sum in other.allocated.map { sum + $0 } }
            logical = logical.flatMap { sum in other.logical.map { sum + $0 } }
            complete = complete && other.complete
            permissionDenied += other.permissionDenied
            otherUnreadable += other.otherUnreadable
            skippedMounts += other.skippedMounts
            candidates += other.candidates
            reusedSubtrees = reusedSubtrees.flatMap { sum in other.reusedSubtrees.map { sum + $0 } }
            reusedItems = reusedItems.flatMap { sum in other.reusedItems.map { sum + $0 } }
        }

        var report: String {
            "items=\(items) allocated=\(allocated.map { String($0) } ?? "none") "
                + "logical=\(logical.map { String($0) } ?? "none") complete=\(complete) "
                + "permission_denied=\(permissionDenied) other_unreadable=\(otherUnreadable) "
                + "skipped_mounts=\(skippedMounts) candidates=\(candidates) "
                + "reused_subtrees=\(reusedSubtrees.map { String($0) } ?? "unavailable") "
                + "reused_items=\(reusedItems.map { String($0) } ?? "unavailable")"
        }
    }

    private struct FTSTotals {
        var items = 0
        var errors = 0
        var permissionDenied = 0
        var skippedMounts = 0

        mutating func add(_ other: Self) {
            items += other.items
            errors += other.errors
            permissionDenied += other.permissionDenied
            skippedMounts += other.skippedMounts
        }

        var report: String {
            "items=\(items) errors=\(errors) permission_denied=\(permissionDenied) skipped_mounts_observed=\(skippedMounts)"
        }
    }

    private static func measureFTS(_ component: Component, withAttributes: Bool) throws -> (Elapsed, FTSTotals) {
        guard let path = strdup(component.path) else { throw posixFailure(errno) }
        defer { free(path) }
        var roots: [UnsafeMutablePointer<CChar>?] = [path, nil]
        let options = FTS_PHYSICAL | FTS_XDEV | (withAttributes ? 0 : FTS_NOSTAT)
        var counts = FTSTotals()
        let before = try Timing()
        try roots.withUnsafeMutableBufferPointer { buffer in
            guard let tree = fts_open(buffer.baseAddress, options, nil) else { throw posixFailure(errno) }
            var closed = false
            defer { if !closed { _ = fts_close(tree) } }
            while true {
                errno = 0
                guard let entry = fts_read(tree) else {
                    if errno != 0 { throw posixFailure(errno) }
                    break
                }
                let info = Int32(entry.pointee.fts_info)
                if info != FTS_DP { counts.items += 1 }
                if info == FTS_D, let volume = component.volume {
                    // FTS_XDEV sees st_dev only, which System and Data may share.
                    var observed = statfs()
                    if statfs(entry.pointee.fts_accpath, &observed) != 0 {
                        if errno == EACCES || errno == EPERM { counts.permissionDenied += 1 }
                        counts.errors += 1
                    } else if volume.matches(observed) {
                        continue
                    } else {
                        counts.skippedMounts += 1
                    }
                    guard fts_set(tree, entry, FTS_SKIP) == 0 else { throw posixFailure(errno) }
                } else if info == FTS_ERR || info == FTS_DNR || info == FTS_NS || info == FTS_DC {
                    counts.errors += 1
                    let entryErrno = entry.pointee.fts_errno
                    if entryErrno == EACCES || entryErrno == EPERM { counts.permissionDenied += 1 }
                }
            }
            closed = true
            guard fts_close(tree) == 0 else { throw posixFailure(errno) }
        }
        return (try Timing().elapsed(since: before), counts)
    }

    private static func deviceNumber(_ path: String) throws -> dev_t {
        var metadata = stat()
        guard lstat(path, &metadata) == 0 else { throw posixFailure(errno) }
        return metadata.st_dev
    }

    private static func measureDU(
        _ component: Component, apparent: Bool
    ) throws -> (wall: UInt64, bytes: UInt64, status: Int32) {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/usr/bin/du")
        process.arguments = ["-s", "-k", "-x"] + (apparent ? ["-A"] : []) + [component.path]
        let output = Pipe()
        process.standardOutput = output
        process.standardError = FileHandle.nullDevice

        let before = DispatchTime.now().uptimeNanoseconds
        try process.run()
        let data = output.fileHandleForReading.readDataToEndOfFile()
        process.waitUntilExit()
        let wall = DispatchTime.now().uptimeNanoseconds - before
        guard let tab = data.firstIndex(of: 0x09),
              let text = String(data: data[..<tab], encoding: .ascii),
              let kibibytes = UInt64(text), kibibytes <= UInt64.max / 1_024 else {
            throw Failure("/usr/bin/du did not return a byte count for \(component.path.debugDescription)")
        }
        return (wall, kibibytes * 1_024, process.terminationStatus)
    }

    private struct Timing {
        let wall = DispatchTime.now().uptimeNanoseconds
        let user: Int64
        let system: Int64

        init() throws {
            var usage = rusage()
            guard getrusage(RUSAGE_SELF, &usage) == 0 else { throw posixFailure(errno) }
            user = Int64(usage.ru_utime.tv_sec) * 1_000_000 + Int64(usage.ru_utime.tv_usec)
            system = Int64(usage.ru_stime.tv_sec) * 1_000_000 + Int64(usage.ru_stime.tv_usec)
        }

        func elapsed(since before: Self) -> Elapsed {
            Elapsed(wall: wall - before.wall, user: user - before.user, system: system - before.system)
        }
    }

    private struct Elapsed {
        var wall: UInt64 = 0
        var user: Int64 = 0
        var system: Int64 = 0

        mutating func add(_ other: Self) {
            wall += other.wall
            user += other.user
            system += other.system
        }

        var report: String {
            "total_ms=\(milliseconds(wall)) "
                + "user_cpu_ms=\(String(format: "%.3f", Double(user) / 1_000)) "
                + "system_cpu_ms=\(String(format: "%.3f", Double(system) / 1_000))"
        }
    }

    private static func milliseconds(_ nanoseconds: UInt64) -> String {
        String(format: "%.3f", Double(nanoseconds) / 1_000_000)
    }

    private static func posixFailure(_ code: Int32) -> POSIXError {
        POSIXError(POSIXErrorCode(rawValue: code) ?? .EIO)
    }
    private struct SnapshotScopeRecord: Codable, Equatable {
        var type = "scope"
        var schemaVersion = 1
        let component: String
        let volumeID: String
        let rootPath: String
        let itemCount: Int
        let allocatedBytes: Int64?
        let logicalBytes: Int64?
        let complete: Bool
        let permissionDenied: Int
        let otherUnreadable: Int
        let skippedMounts: Int
    }

    private struct SnapshotTopLevelRecord: Codable, Equatable {
        var type = "top_level"
        var schemaVersion = 1
        let component: String
        let volumeID: String
        let rootPath: String
        let path: String
        let name: String
        let itemCount: Int
        let allocatedBytes: Int64?
        let logicalBytes: Int64?
        let complete: Bool
    }

    private struct SnapshotNodeRecord: Codable, Equatable {
        var type = "node"
        var schemaVersion = 1
        let component: String
        let volumeID: String
        let path: String
        let parentPath: String
        let name: String
        let kind: String
        let itemCount: Int
        let allocatedBytes: Int64?
        let logicalBytes: Int64?
        let complete: Bool
        let isProtected: Bool
        let safety: String
        let category: String
        let ownerIdentifier: String?
        let ownerName: String?
        let ownerApplicationPath: String?
        let isTrashOnly: Bool
        let protectionReason: String?
    }

    private struct SnapshotEnvelope: Decodable {
        let type: String
        let schemaVersion: Int
    }

    private struct SnapshotScopeKey: Hashable {
        let component: String
        let volumeID: String
        let rootPath: String
    }

    private struct SnapshotTopLevelKey: Hashable {
        let component: String
        let volumeID: String
        let rootPath: String
        let path: String
    }

    private struct SnapshotNodeKey: Hashable {
        let component: String
        let volumeID: String
        let path: String
    }

    private struct SnapshotCollection {
        var scopes: [SnapshotScopeKey: SnapshotScopeRecord] = [:]
        var topLevels: [SnapshotTopLevelKey: SnapshotTopLevelRecord] = [:]
        var nodes: [SnapshotNodeKey: SnapshotNodeRecord] = [:]
    }
    private final class SnapshotBuffer {
        var data = Data()
    }

    private static func writeNodeSnapshot(
        _ contents: Data, work: URL, data: Volume, destination: String
    ) throws {
        guard !contents.isEmpty, destination.hasPrefix(work.path + "/node-snapshot.") else {
            throw Failure("node snapshot path escaped OUTPUT or contains no records")
        }
        let fd = open(destination, O_WRONLY | O_CREAT | O_EXCL | O_NOFOLLOW | O_CLOEXEC, 0o600)
        guard fd >= 0 else { throw posixFailure(errno) }
        let handle = FileHandle(fileDescriptor: fd, closeOnDealloc: true)
        defer { try? handle.close() }
        var entry = stat(), mount = statfs()
        guard fstat(fd, &entry) == 0, entry.st_uid == geteuid(), entry.st_mode & 0o7777 == 0o600,
              entry.st_nlink == 1, fstatfs(fd, &mount) == 0, data.matches(mount) else {
            throw Failure("node snapshot must be a private file on startup Data")
        }
        try handle.write(contentsOf: contents)
    }

    private static func appendNodeSnapshot(
        _ inventory: SweepInventory, component: Component, encoder: JSONEncoder, to buffer: SnapshotBuffer
    ) throws {
        let volume = try component.volume ?? Volume.observed(component.path)
        let volumeID = "\(volume.disk)|\(volume.id.0):\(volume.id.1)"
        let root = inventory.root
        let rootPath = root.url?.standardizedFileURL.path ?? URL(fileURLWithPath: component.path).standardizedFileURL.path
        try appendJSONLine(SnapshotScopeRecord(
            component: component.name, volumeID: volumeID, rootPath: rootPath,
            itemCount: root.itemCount, allocatedBytes: root.usage?.allocated,
            logicalBytes: root.usage?.logical, complete: root.isComplete,
            permissionDenied: inventory.coverage.permissionDenied,
            otherUnreadable: inventory.coverage.otherUnreadable,
            skippedMounts: inventory.coverage.skippedMounts
        ), to: buffer, encoder: encoder)
        for child in root.children {
            guard let url = child.url?.standardizedFileURL else { continue }
            try appendJSONLine(SnapshotTopLevelRecord(
                component: component.name, volumeID: volumeID, rootPath: rootPath,
                path: url.path, name: child.name, itemCount: child.itemCount,
                allocatedBytes: child.usage?.allocated, logicalBytes: child.usage?.logical,
                complete: child.isComplete
            ), to: buffer, encoder: encoder)
        }
        try appendNodeSnapshotTree(root, component: component.name, volumeID: volumeID,
                                   to: buffer, encoder: encoder)
    }

    private static func appendNodeSnapshotTree(
        _ node: SweepNode, component: String, volumeID: String,
        to buffer: SnapshotBuffer, encoder: JSONEncoder
    ) throws {
        if let url = node.url?.standardizedFileURL {
            let path = url.path
            let owner = node.owner
            try appendJSONLine(SnapshotNodeRecord(
                component: component, volumeID: volumeID, path: path,
                parentPath: url.deletingLastPathComponent().path, name: node.name,
                kind: nodeKindName(node.kind), itemCount: node.itemCount,
                allocatedBytes: node.usage?.allocated, logicalBytes: node.usage?.logical,
                complete: node.isComplete, isProtected: node.safety == .protectedReadOnly,
                safety: safetyName(node.safety), category: node.category.rawValue,
                ownerIdentifier: owner?.identifier, ownerName: owner?.name,
                ownerApplicationPath: owner?.applicationURL?.standardizedFileURL.path,
                isTrashOnly: node.isTrashOnly, protectionReason: protectionReasonName(node.protectionReason)
            ), to: buffer, encoder: encoder)
        }
        for child in node.children {
            try appendNodeSnapshotTree(child, component: component, volumeID: volumeID,
                                       to: buffer, encoder: encoder)
        }
    }

    private static func appendJSONLine<T: Encodable>(
        _ value: T, to buffer: SnapshotBuffer, encoder: JSONEncoder
    ) throws {
        buffer.data.append(try encoder.encode(value))
        buffer.data.append(0x0A)
    }

    private static func nodeKindName(_ kind: SweepNode.Kind) -> String {
        switch kind {
        case .folder: "folder"
        case .file: "file"
        case .symbolicLink: "symbolicLink"
        case .package: "package"
        case .aggregate: "aggregate"
        case .unavailable: "unavailable"
        }
    }

    private static func safetyName(_ safety: SweepSafety) -> String {
        switch safety {
        case .safe: "safe"
        case .resetsApplicationState: "resetsApplicationState"
        case .protectedReadOnly: "protectedReadOnly"
        }
    }

    private static func protectionReasonName(_ reason: SweepProtectionReason?) -> String? {
        switch reason {
        case .runningApplication: "runningApplication"
        case nil: nil
        }
    }

    private static func compareSnapshots(baselinePath: String, productPath: String) throws {
        let baseline = try readSnapshot(baselinePath)
        let product = try readSnapshot(productPath)
        print("snapshot_compare schema=1 baseline=\(baselinePath.debugDescription) product=\(productPath.debugDescription)")
        var policyChanges = 0
        var addedNodes = 0
        var removedNodes = 0
        var changedNodeMetrics = 0

        let scopeKeys = Set(baseline.scopes.keys).union(product.scopes.keys).sorted {
            snapshotScopeSortKey($0) < snapshotScopeSortKey($1)
        }
        for key in scopeKeys {
            let before = baseline.scopes[key], after = product.scopes[key]
            guard let before, let after else {
                if let record = before ?? after {
                    print("scope_change state=\(before == nil ? "added" : "removed") "
                        + "component=\(key.component) volume_id=\(key.volumeID) root=\(key.rootPath.debugDescription) "
                        + "items=\(record.itemCount) allocated_bytes=\(optionalInteger(record.allocatedBytes)) "
                        + "logical_bytes=\(optionalInteger(record.logicalBytes)) complete=\(record.complete) "
                        + "permission_denied=\(record.permissionDenied) other_unreadable=\(record.otherUnreadable) "
                        + "skipped_mounts=\(record.skippedMounts)")
                }
                continue
            }
            print("scope component=\(key.component) volume_id=\(key.volumeID) root=\(key.rootPath.debugDescription) "
                + "items=\(before.itemCount)->\(after.itemCount) delta=\(integerDelta(before.itemCount, after.itemCount)) "
                + "allocated_bytes=\(optionalInteger(before.allocatedBytes))->\(optionalInteger(after.allocatedBytes)) "
                + "allocated_delta=\(optionalDelta(before.allocatedBytes, after.allocatedBytes)) "
                + "logical_bytes=\(optionalInteger(before.logicalBytes))->\(optionalInteger(after.logicalBytes)) "
                + "logical_delta=\(optionalDelta(before.logicalBytes, after.logicalBytes)) "
                + "complete=\(before.complete)->\(after.complete) "
                + "permission_denied=\(before.permissionDenied)->\(after.permissionDenied) "
                + "other_unreadable=\(before.otherUnreadable)->\(after.otherUnreadable) "
                + "skipped_mounts=\(before.skippedMounts)->\(after.skippedMounts)")
        }

        let topKeys = Set(baseline.topLevels.keys).union(product.topLevels.keys).sorted {
            snapshotTopLevelSortKey($0) < snapshotTopLevelSortKey($1)
        }
        for key in topKeys {
            let before = baseline.topLevels[key], after = product.topLevels[key]
            guard let before, let after else {
                if let record = before ?? after {
                    print("top_level_change state=\(before == nil ? "added" : "removed") "
                        + "component=\(key.component) volume_id=\(key.volumeID) path=\(key.path.debugDescription) "
                        + "items=\(record.itemCount) allocated_bytes=\(optionalInteger(record.allocatedBytes)) "
                        + "logical_bytes=\(optionalInteger(record.logicalBytes)) complete=\(record.complete)")
                }
                continue
            }
            print("top_level component=\(key.component) volume_id=\(key.volumeID) path=\(key.path.debugDescription) "
                + "items=\(before.itemCount)->\(after.itemCount) "
                + "allocated_bytes=\(optionalInteger(before.allocatedBytes))->\(optionalInteger(after.allocatedBytes)) "
                + "allocated_delta=\(optionalDelta(before.allocatedBytes, after.allocatedBytes)) "
                + "logical_bytes=\(optionalInteger(before.logicalBytes))->\(optionalInteger(after.logicalBytes)) "
                + "logical_delta=\(optionalDelta(before.logicalBytes, after.logicalBytes)) "
                + "complete=\(before.complete)->\(after.complete)")
        }

        let nodeKeys = Set(baseline.nodes.keys).union(product.nodes.keys).sorted {
            snapshotNodeSortKey($0) < snapshotNodeSortKey($1)
        }
        var sharedNodes = 0
        for key in nodeKeys {
            let before = baseline.nodes[key], after = product.nodes[key]
            guard let before, let after else {
                if before == nil { addedNodes += 1 } else { removedNodes += 1 }
                continue
            }
            sharedNodes += 1
            if before.itemCount != after.itemCount
                || before.allocatedBytes != after.allocatedBytes
                || before.logicalBytes != after.logicalBytes {
                changedNodeMetrics += 1
            }
            let differences = nodePolicyDifferences(before, after)
            guard !differences.isEmpty else { continue }
            policyChanges += 1
            print("node_policy_change component=\(key.component) volume_id=\(key.volumeID) "
                + "path=\(key.path.debugDescription) fields=\(differences.joined(separator: ","))")
        }
        print("node_compare shared=\(sharedNodes) added_live_paths=\(addedNodes) "
            + "removed_live_paths=\(removedNodes) count_or_size_changes=\(changedNodeMetrics) "
            + "policy_changed_paths=\(policyChanges) live_path_changes=reported_not_fatal")
        if policyChanges > 0 {
            throw Failure("snapshot comparison found \(policyChanges) paths with policy-field changes")
        }
    }

    private static func readSnapshot(_ path: String) throws -> SnapshotCollection {
        var metadata = stat()
        guard lstat(path, &metadata) == 0, metadata.st_mode & S_IFMT == S_IFREG,
              metadata.st_size > 0 else {
            throw Failure("snapshot must be a nonempty regular JSONL file: \(path)")
        }
        let handle = try FileHandle(forReadingFrom: URL(fileURLWithPath: path))
        defer { try? handle.close() }
        var snapshot = SnapshotCollection()
        var pending: [UInt8] = []
        var lineNumber = 0
        let decoder = JSONDecoder()
        while let chunk = try handle.read(upToCount: 64 * 1_024), !chunk.isEmpty {
            var start = chunk.startIndex
            while let newline = chunk[start...].firstIndex(of: 0x0A) {
                pending.append(contentsOf: chunk[start..<newline])
                if !pending.isEmpty {
                    lineNumber += 1
                    try appendSnapshotLine(Data(pending), path: path, lineNumber: lineNumber,
                                           decoder: decoder, to: &snapshot)
                }
                pending.removeAll(keepingCapacity: true)
                start = chunk.index(after: newline)
            }
            pending.append(contentsOf: chunk[start..<chunk.endIndex])
        }
        if !pending.isEmpty {
            lineNumber += 1
            try appendSnapshotLine(Data(pending), path: path, lineNumber: lineNumber,
                                   decoder: decoder, to: &snapshot)
        }
        guard !snapshot.scopes.isEmpty else { throw Failure("snapshot has no scope records: \(path)") }
        return snapshot
    }

    private static func appendSnapshotLine(
        _ data: Data, path: String, lineNumber: Int, decoder: JSONDecoder,
        to snapshot: inout SnapshotCollection
    ) throws {
        do {
            let envelope = try decoder.decode(SnapshotEnvelope.self, from: data)
            guard envelope.schemaVersion == 1 else {
                throw Failure("unsupported snapshot schema on line \(lineNumber): \(path)")
            }
            switch envelope.type {
            case "scope":
                let record = try decoder.decode(SnapshotScopeRecord.self, from: data)
                guard record.itemCount >= 0, record.rootPath.hasPrefix("/"),
                      !record.volumeID.isEmpty else {
                    throw Failure("invalid scope record on line \(lineNumber): \(path)")
                }
                let key = SnapshotScopeKey(component: record.component, volumeID: record.volumeID,
                                           rootPath: record.rootPath)
                guard snapshot.scopes[key] == nil else {
                    throw Failure("duplicate scope record on line \(lineNumber): \(path)")
                }
                snapshot.scopes[key] = record
            case "top_level":
                let record = try decoder.decode(SnapshotTopLevelRecord.self, from: data)
                guard record.itemCount >= 0, record.path.hasPrefix("/"),
                      !record.volumeID.isEmpty else {
                    throw Failure("invalid top-level record on line \(lineNumber): \(path)")
                }
                let key = SnapshotTopLevelKey(component: record.component, volumeID: record.volumeID,
                                              rootPath: record.rootPath, path: record.path)
                guard snapshot.topLevels[key] == nil else {
                    throw Failure("duplicate top-level record on line \(lineNumber): \(path)")
                }
                snapshot.topLevels[key] = record
            case "node":
                let record = try decoder.decode(SnapshotNodeRecord.self, from: data)
                guard record.itemCount >= 0, record.path.hasPrefix("/"),
                      !record.volumeID.isEmpty else {
                    throw Failure("invalid node record on line \(lineNumber): \(path)")
                }
                let key = SnapshotNodeKey(component: record.component, volumeID: record.volumeID,
                                          path: record.path)
                guard snapshot.nodes[key] == nil else {
                    throw Failure("duplicate real path in snapshot on line \(lineNumber): \(path)")
                }
                snapshot.nodes[key] = record
            default:
                throw Failure("unknown snapshot record on line \(lineNumber): \(path)")
            }
        } catch let failure as Failure {
            throw failure
        } catch {
            throw Failure("invalid JSONL record on line \(lineNumber) in \(path): \(error)")
        }
    }

    private static func nodePolicyDifferences(
        _ before: SnapshotNodeRecord, _ after: SnapshotNodeRecord
    ) -> [String] {
        var differences: [String] = []
        if before.isProtected != after.isProtected { differences.append("protection") }
        if before.safety != after.safety { differences.append("safety") }
        if before.category != after.category { differences.append("category") }
        if before.ownerIdentifier != after.ownerIdentifier
            || before.ownerName != after.ownerName
            || before.ownerApplicationPath != after.ownerApplicationPath {
            differences.append("owner")
        }
        if before.isTrashOnly != after.isTrashOnly { differences.append("trash_only") }
        if before.protectionReason != after.protectionReason { differences.append("protection_reason") }
        if before.kind != after.kind { differences.append("kind") }
        return differences
    }

    private static func snapshotScopeSortKey(_ key: SnapshotScopeKey) -> String {
        "\(key.component)\u{0}\(key.volumeID)\u{0}\(key.rootPath)"
    }

    private static func snapshotTopLevelSortKey(_ key: SnapshotTopLevelKey) -> String {
        "\(key.component)\u{0}\(key.volumeID)\u{0}\(key.rootPath)\u{0}\(key.path)"
    }

    private static func snapshotNodeSortKey(_ key: SnapshotNodeKey) -> String {
        "\(key.component)\u{0}\(key.volumeID)\u{0}\(key.path)"
    }

    private static func integerDelta(_ before: Int, _ after: Int) -> String {
        guard let lhs = Int64(exactly: before), let rhs = Int64(exactly: after) else { return "overflow" }
        let result = rhs.subtractingReportingOverflow(lhs)
        return result.overflow ? "overflow" : String(result.partialValue)
    }

    private static func optionalInteger(_ value: Int64?) -> String {
        value.map(String.init) ?? "unknown"
    }

    private static func optionalDelta(_ before: Int64?, _ after: Int64?) -> String {
        guard let before, let after else { return "unknown" }
        let result = after.subtractingReportingOverflow(before)
        return result.overflow ? "overflow" : String(result.partialValue)
    }
}
