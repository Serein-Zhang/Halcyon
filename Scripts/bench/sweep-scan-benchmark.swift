import Darwin
import Dispatch
import Foundation
import os

@main
struct SweepScanBenchmark {
    static func main() async {
        do {
            try await run()
        } catch {
            FileHandle.standardError.write(Data("sweep-scan-benchmark: \(error)\n".utf8))
            exit(EXIT_FAILURE)
        }
    }

    @MainActor private static func run() async throws {
        let args = CommandLine.arguments
        #if SWEEP_SCAN_INDEX
        guard args.count == 3 else { throw POSIXError(.EINVAL) }
        let indexDirectory = URL(fileURLWithPath: args[2], isDirectory: true)
        let store = SweepScanIndexStore(directory: indexDirectory)
        let scanner = SweepScanner(runningBundlePaths: [], indexStore: store)
        #else
        guard args.count == 2 else { throw POSIXError(.EINVAL) }
        let scanner = SweepScanner(runningBundlePaths: [])
        #endif
        let directory = URL(fileURLWithPath: args[1], isDirectory: true)
        print("directory=\(directory.path.debugDescription)")
        #if SWEEP_SCAN_INDEX
        print("index=\(indexDirectory.path.debugDescription)")
        #endif
        try measureScan(scanner, directory: directory, round: "cold")
        try measureScan(scanner, directory: directory, round: "warm")
        try measureFTS(directory, withAttributes: false)
        try measureFTS(directory, withAttributes: true)
        #if SWEEP_SCAN_INDEX
        if ProcessInfo.processInfo.environment["SWEEP_BENCH_WORKSPACE"] == "1" {
            let began = try Timing()
            let first = OSAllocatedUnfairLock(initialState: (time: UInt64?.none, cached: false))
            let live = await SweepScanner.live(indexStore: store)
            let inventory = try await live.scanResolvingOwners(.folder(directory)) { progress in
                first.withLock { if $0.time == nil { $0 = (DispatchTime.now().uptimeNanoseconds, progress.cachedAt != nil) } }
            }
            let after = try Timing()
            let event = first.withLock { $0 }
            print("workspace round=warm \(after.report(since: began)) items=\(inventory.root.itemCount) "
                + "first_progress_ms=\(event.time.map { milliseconds($0 - began.wall) } ?? "none") cached_first=\(event.cached)")
        }
        #endif
    }

    private static func measureScan(_ scanner: SweepScanner, directory: URL, round: String) throws {
        var eventCount = 0
        var firstEvent: (time: UInt64, items: Int)?
        var lastEvent: (time: UInt64, items: Int)?
        let before = try Timing()
        let inventory = try scanner.scan(.folder(directory)) { progress in
            let event = (time: DispatchTime.now().uptimeNanoseconds, items: progress.items)
            if firstEvent == nil { firstEvent = event }
            lastEvent = event
            eventCount += 1
        }
        let after = try Timing()
        let root = inventory.root
        let allocated = root.usage.map { String($0.allocated) } ?? "none"
        let logical = root.usage.map { String($0.logical) } ?? "none"
        let coverage = inventory.coverage
        let firstMilliseconds = firstEvent.map { milliseconds($0.time - before.wall) } ?? "none"
        let lastMilliseconds = lastEvent.map { milliseconds($0.time - before.wall) } ?? "none"
        print("scan round=\(round) \(after.report(since: before)) items=\(root.itemCount) "
            + "allocated=\(allocated) logical=\(logical) complete=\(root.isComplete) "
            + "permission_denied=\(coverage.permissionDenied) other_unreadable=\(coverage.otherUnreadable) "
            + "skipped_mounts=\(coverage.skippedMounts) candidates=\(inventory.candidates.count) "
            + "progress_events=\(eventCount) first_progress_ms=\(firstMilliseconds) "
            + "first_progress_items=\(firstEvent.map { String($0.items) } ?? "none") "
            + "last_progress_ms=\(lastMilliseconds) last_progress_items=\(lastEvent.map { String($0.items) } ?? "none")")
    }

    private static func measureFTS(_ directory: URL, withAttributes: Bool) throws {
        guard let path = strdup(directory.path) else { throw posixFailure(errno) }
        defer { free(path) }
        var roots: [UnsafeMutablePointer<CChar>?] = [path, nil]
        let options = FTS_PHYSICAL | FTS_XDEV | (withAttributes ? 0 : FTS_NOSTAT)
        var items = 0
        var errors = 0
        var permissionDenied = 0
        let before = try Timing()
        try roots.withUnsafeMutableBufferPointer { buffer in
            guard let tree = fts_open(buffer.baseAddress, options, nil) else { throw posixFailure(errno) }
            errno = 0
            while let entry = fts_read(tree) {
                let info = Int32(entry.pointee.fts_info)
                if info != FTS_DP { items += 1 }
                if info == FTS_ERR || info == FTS_DNR || info == FTS_NS || info == FTS_DC {
                    errors += 1
                    let entryErrno = entry.pointee.fts_errno
                    if entryErrno == EACCES || entryErrno == EPERM { permissionDenied += 1 }
                }
            }
            let readError = errno
            let closed = fts_close(tree)
            if readError != 0 { throw posixFailure(readError) }
            if closed != 0 { throw posixFailure(errno) }
        }
        let after = try Timing()
        print("fts mode=\(withAttributes ? "default" : "nostat") \(after.report(since: before)) "
            + "items=\(items) errors=\(errors) permission_denied=\(permissionDenied)")
    }

    private struct Timing {
        let wall: UInt64
        let user: Int64
        let system: Int64

        init() throws {
            wall = DispatchTime.now().uptimeNanoseconds
            var usage = rusage()
            guard getrusage(RUSAGE_SELF, &usage) == 0 else { throw posixFailure(errno) }
            user = Int64(usage.ru_utime.tv_sec) * 1_000_000 + Int64(usage.ru_utime.tv_usec)
            system = Int64(usage.ru_stime.tv_sec) * 1_000_000 + Int64(usage.ru_stime.tv_usec)
        }

        func report(since before: Self) -> String {
            "total_ms=\(milliseconds(wall - before.wall)) "
                + "user_cpu_ms=\(String(format: "%.3f", Double(user - before.user) / 1_000)) "
                + "system_cpu_ms=\(String(format: "%.3f", Double(system - before.system) / 1_000))"
        }
    }

    private static func milliseconds(_ nanoseconds: UInt64) -> String {
        String(format: "%.3f", Double(nanoseconds) / 1_000_000)
    }

    private static func posixFailure(_ code: Int32) -> POSIXError {
        POSIXError(POSIXErrorCode(rawValue: code) ?? .EIO)
    }
}
