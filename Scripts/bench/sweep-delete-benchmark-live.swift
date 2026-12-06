import Darwin
import Foundation
func canonicalDirectory(_ path: String) throws -> String {
    var info = stat()
    guard path.withCString({ lstat($0, &info) }) == 0,
          info.st_mode & S_IFMT == S_IFDIR,
          let resolved = path.withCString({ realpath($0, nil) })
    else { throw POSIXError(.init(rawValue: errno) ?? .EIO) }
    defer { free(resolved) }
    return String(cString: resolved)
}

func ensureTrashDirectory(for fixture: URL) throws -> URL {
    var volume = statfs()
    guard fixture.path.withCString({ statfs($0, &volume) }) == 0 else {
        throw POSIXError(.init(rawValue: errno) ?? .EIO)
    }
    var mountName = volume.f_mntonname
    let mountPath = withUnsafeBytes(of: &mountName) { bytes -> String in
        guard let address = bytes.baseAddress?.assumingMemoryBound(to: CChar.self) else { return "" }
        return String(cString: address)
    }
    guard !mountPath.isEmpty else { throw POSIXError(.EINVAL) }
    let mountRoot = URL(fileURLWithPath: mountPath, isDirectory: true).standardizedFileURL
    let canonicalMount = try canonicalDirectory(mountRoot.path)
    guard canonicalMount == mountRoot.path,
          fixture.path.hasPrefix(canonicalMount.hasSuffix("/") ? canonicalMount : canonicalMount + "/")
    else { throw POSIXError(.EPERM) }

    let trashRoot = mountRoot.appendingPathComponent(".Trashes", isDirectory: true)
    let uidRoot = trashRoot.appendingPathComponent(String(getuid()), isDirectory: true)
    for (directory, mode) in [(trashRoot, mode_t(0o755)), (uidRoot, mode_t(0o700))] {
        var info = stat()
        if directory.path.withCString({ lstat($0, &info) }) == 0 {
            guard info.st_mode & S_IFMT == S_IFDIR else { throw POSIXError(.ENOTDIR) }
        } else {
            let code = errno
            guard code == ENOENT,
                  directory.path.withCString({ mkdir($0, mode) }) == 0
            else { throw POSIXError(.init(rawValue: errno) ?? .EIO) }
        }
    }
    let expectedPath = try canonicalDirectory(uidRoot.path)
    var uidInfo = stat()
    guard uidRoot.path.withCString({ lstat($0, &uidInfo) }) == 0,
          uidInfo.st_uid == getuid()
    else { throw POSIXError(.EPERM) }

    let resolved = try FileManager.default.url(
        for: .trashDirectory, in: .userDomainMask, appropriateFor: fixture, create: false
    )
    guard try canonicalDirectory(resolved.path) == expectedPath else { throw POSIXError(.EPERM) }
    var mountInfo = stat(), trashInfo = stat()
    guard mountRoot.path.withCString({ stat($0, &mountInfo) }) == 0,
          expectedPath.withCString({ stat($0, &trashInfo) }) == 0,
          mountInfo.st_dev == trashInfo.st_dev
    else { throw POSIXError(.EXDEV) }
    return resolved
}

func requireRemoved(_ path: String) throws {
    var info = stat()
    if path.withCString({ lstat($0, &info) }) == 0 { throw POSIXError(.EEXIST) }
    guard errno == ENOENT || errno == ENOTDIR else { throw POSIXError(.init(rawValue: errno) ?? .EIO) }
}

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
        let trashDirectory: URL?
        if args[1] == "sweepTrashValidation" {
            trashDirectory = try ensureTrashDirectory(for: url)
        } else {
            trashDirectory = nil
        }
        let actions = SweepFileActions(runningBundlePaths: [], supportsTrash: { _ in nil }, trashItem: { from in
            var resultingURL: NSURL?
            try FileManager.default.trashItem(at: from, resultingItemURL: &resultingURL)
            guard let resultingURL else { throw POSIXError(.EIO) }
            return resultingURL as URL
        })
        let start = DispatchTime.now().uptimeNanoseconds
        var removalStarted: UInt64?
        var trashRecord: SweepTrashRecord?
        var sampleProcess: Process?
        var sampleError: String?
        switch args[1] {
        case "sweepDirect":
            #if SWEEP_BENCH_PHASES
            let result = try actions.deleteImmediately(candidate, checkCancellation: {}, beforeRemoval: {
                removalStarted = DispatchTime.now().uptimeNanoseconds
                if let sampleOutput = ProcessInfo.processInfo.environment["SWEEP_BENCH_SAMPLE_OUTPUT"] {
                    let sampler = Process()
                    sampler.executableURL = URL(fileURLWithPath: "/usr/bin/sample")
                    sampler.arguments = [String(getpid()), "5", "1", "-file", sampleOutput]
                    sampler.standardOutput = FileHandle.nullDevice
                    sampler.standardError = FileHandle.nullDevice
                    do {
                        try sampler.run()
                        sampleProcess = sampler
                    } catch {
                        sampleError = String(describing: error)
                    }
                }
            })
            #else
            let result = try actions.deleteImmediately(candidate, checkCancellation: {})
            #endif
            if let failure = result.failure { throw failure }
            guard result.deletedCount > 0 else { throw POSIXError(.EIO) }
        case "sweepTrashValidation":
            guard let trashDirectory else { throw POSIXError(.EINVAL) }
            trashRecord = try actions.trash(candidate, checkCancellation: {})
            guard let trashRecord,
                  trashRecord.trashURL.path.hasPrefix(trashDirectory.path.hasSuffix("/") ? trashDirectory.path : trashDirectory.path + "/")
            else { throw POSIXError(.EPERM) }
        default:
            throw POSIXError(.EINVAL)
        }
        let stop = DispatchTime.now().uptimeNanoseconds
        let milliseconds = Double(stop - start) / 1_000_000
        let sampleDetail: String
        if let sampleProcess {
            sampleProcess.waitUntilExit()
            sampleDetail = "sample_exit=\(sampleProcess.terminationStatus)"
        } else if let sampleError {
            sampleDetail = "sample_error=\(sampleError)"
        } else {
            sampleDetail = ""
        }
        if let trashRecord {
            try FileManager.default.removeItem(at: trashRecord.trashURL)
            try requireRemoved(trashRecord.trashURL.path)
            print("\(milliseconds),\(milliseconds),operation=product-trash;destination=volume-Trashes;cleanup=passed")
        } else if let removalStarted {
            let validation = Double(removalStarted - start) / 1_000_000
            let removal = Double(stop - removalStarted) / 1_000_000
            let profileSuffix = sampleDetail.isEmpty ? "" : ";\(sampleDetail)"
            print("\(milliseconds),\(milliseconds),validation_ms=\(validation);unlink_phase_ms=\(removal)\(profileSuffix)")
        } else {
            print("\(milliseconds),\(milliseconds)")
        }
    }
}
