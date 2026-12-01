import Darwin
import Foundation

@main
struct SweepDeletionBenchmark {
    static func main() {
        do {
            try run()
        } catch {
            FileHandle.standardError.write(Data("\(error)\n".utf8))
            exit(EXIT_FAILURE)
        }
    }

    private static func run() throws {
        let args = CommandLine.arguments
        guard args.count == 3, args[1] == "sweepDirect" || args[1] == "sweepTrashValidation",
              let root = ProcessInfo.processInfo.environment["SWEEP_BENCH_PRIVATE_ROOT"],
              let physicalRoot = realpath(root, nil),
              let physicalFixture = realpath(args[2], nil)
        else { throw POSIXError(.EINVAL) }
        defer { free(physicalRoot); free(physicalFixture) }
        let path = String(cString: physicalFixture)
        let url = URL(fileURLWithPath: path, isDirectory: true)
        let parent = url.deletingLastPathComponent()
        var rootInfo = stat()
        var fixtureInfo = stat()
        guard root == String(cString: physicalRoot), root.contains("/.build/"),
              path == args[2], parent.path.hasPrefix(root + "/"),
              lstat(root, &rootInfo) == 0, rootInfo.st_uid == geteuid(), rootInfo.st_mode & 0o077 == 0,
              lstat(path, &fixtureInfo) == 0, fixtureInfo.st_mode & S_IFMT == S_IFDIR
        else { throw POSIXError(.EPERM) }

        let scanner = SweepScanner(runningBundlePaths: [])
        let inventory = try scanner.scan(.folder(parent), progress: { _ in })
        guard let candidate = inventory.candidates[url] else { throw SweepFailure.notScanned }
        // The injected final move never touches the startup volume's real Trash. The
        // benchmark runner measures Foundation's real trash separately on disk images.
        let proxyTrash = parent.appendingPathComponent(".benchmark-trash-\(UUID().uuidString)", isDirectory: true)
        let actions = SweepFileActions(runningBundlePaths: [], supportsTrash: { _ in nil }, trashItem: { from in
            try FileManager.default.moveItem(at: from, to: proxyTrash)
            return proxyTrash
        })
        let start = DispatchTime.now().uptimeNanoseconds
        var removalStarted: UInt64?
        switch args[1] {
        case "sweepDirect":
            #if SWEEP_BENCH_PHASES
            let result = try actions.deleteImmediately(candidate, checkCancellation: {}, beforeRemoval: {
                removalStarted = DispatchTime.now().uptimeNanoseconds
            })
            #else
            let result = try actions.deleteImmediately(candidate, checkCancellation: {})
            #endif
            if let failure = result.failure { throw failure }
            guard result.deletedCount > 0 else { throw POSIXError(.EIO) }
        case "sweepTrashValidation":
            _ = try actions.trash(candidate, checkCancellation: {})
        default:
            throw POSIXError(.EINVAL)
        }
        let stop = DispatchTime.now().uptimeNanoseconds
        let milliseconds = Double(stop - start) / 1_000_000
        if args[1] == "sweepTrashValidation" { try FileManager.default.removeItem(at: proxyTrash) }
        if let removalStarted {
            let validation = Double(removalStarted - start) / 1_000_000
            let removal = Double(stop - removalStarted) / 1_000_000
            print("\(milliseconds),\(milliseconds),validation_ms=\(validation);unlink_phase_ms=\(removal)")
        } else {
            print("\(milliseconds),\(milliseconds)")
        }
    }
}
