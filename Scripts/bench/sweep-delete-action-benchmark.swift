import Darwin
import Dispatch
import Foundation
import HalcyonCore
import HalcyonPlatform

@main
struct SweepDeleteActionBenchmark {
    private static let defaultWideItems = 235_070
    private static let defaultMultiRoots = 512
    private static let defaultFilesPerRoot = 5
    private static let defaultDeepLevels = 94

    private struct Options {
        let workspace: URL
        let shape: String
        let phase: String
        let autodeskRoot: URL?
        let wideItems: Int
        let multiRoots: Int
        let filesPerRoot: Int
        let deepLevels: Int
    }

    private struct Fixture {
        let runRoot: URL
        let scope: URL
        let proxyTrash: URL
        let selected: [URL]
        let expectedRoots: Int
        let expectedEntries: Int
        let shape: String
    }

    private struct Failure: Error, CustomStringConvertible {
        let description: String
        init(_ description: String) { self.description = description }
    }

    static func main() async {
        do {
            try await run()
        } catch {
            FileHandle.standardError.write(Data("sweep-delete-action-benchmark: \(error)\n".utf8))
            exit(EXIT_FAILURE)
        }
    }

    private static func run() async throws {
        let options = try parseOptions()
        try validateWorkspace(options.workspace)
        let recount = ProcessInfo.processInfo.environment["SWEEP_BENCH_RECOUNT_MODE"] ?? "serial"
        print("benchmark=sweep-delete-action source_api=LiveSweepService uptime_s=\(seconds(ProcessInfo.processInfo.systemUptime)) recount=\(recount) shape=\(options.shape) phase=\(options.phase)")

        if let autodeskRoot = options.autodeskRoot {
            try diagnoseAutodesk(autodeskRoot)
        }

        let phases = options.phase == "all" ? ["combined"] : [options.phase]
        for phase in phases {
            let fixture = try createFixture(options)
            defer { removeFixture(fixture.runRoot) }
            print("fixture shape=\(fixture.shape) root=\(fixture.runRoot.path.debugDescription) selected_roots=\(fixture.expectedRoots) expected_entries=\(fixture.expectedEntries) proxy_trash=\(fixture.proxyTrash.path.debugDescription) trash_is_system_trash=false")
            try await runPhase(phase, fixture: fixture)
        }
    }

    private static func parseOptions() throws -> Options {
        let args = Array(CommandLine.arguments.dropFirst())
        guard args.count >= 3 else {
            throw Failure("usage: <workspace> <wide|multi|deep> <prepare|trash-undo|direct-clean|combined|all> [--diagnose-autodesk PATH] [--wide-items N] [--multi-roots N] [--files-per-root N] [--deep-levels N]")
        }
        let workspace = URL(fileURLWithPath: args[0], isDirectory: true).standardizedFileURL
        let shape = args[1]
        let phase = args[2]
        guard ["wide", "multi", "deep"].contains(shape),
              ["prepare", "trash-undo", "direct-clean", "combined", "all"].contains(phase) else {
            throw Failure("invalid shape or phase")
        }
        var autodeskRoot: URL?
        var wideItems = defaultWideItems
        var multiRoots = defaultMultiRoots
        var filesPerRoot = defaultFilesPerRoot
        var deepLevels = defaultDeepLevels
        var index = 3
        while index < args.count {
            guard index + 1 < args.count else { throw Failure("missing option value") }
            let value = args[index + 1]
            switch args[index] {
            case "--diagnose-autodesk":
                autodeskRoot = URL(fileURLWithPath: value, isDirectory: true).standardizedFileURL
            case "--wide-items":
                wideItems = try positiveInteger(value, "wide-items")
            case "--multi-roots":
                multiRoots = try positiveInteger(value, "multi-roots")
            case "--files-per-root":
                filesPerRoot = try positiveInteger(value, "files-per-root")
            case "--deep-levels":
                deepLevels = try positiveInteger(value, "deep-levels")
            default:
                throw Failure("unknown option: \(args[index])")
            }
            index += 2
        }
        guard wideItems > 1, wideItems <= 500_000,
              multiRoots <= 1_024, multiRoots * (filesPerRoot + 1) <= 20_000,
              deepLevels <= 94 else {
            throw Failure("fixture counts exceed safe benchmark limits")
        }
        return Options(workspace: workspace, shape: shape, phase: phase, autodeskRoot: autodeskRoot,
                       wideItems: wideItems, multiRoots: multiRoots, filesPerRoot: filesPerRoot, deepLevels: deepLevels)
    }

    private static func positiveInteger(_ value: String, _ label: String) throws -> Int {
        guard let result = Int(value), result > 0 else { throw Failure("\(label) must be a positive integer") }
        return result
    }

    private static func diagnoseAutodesk(_ root: URL) throws {
        let physicalRoot = try canonicalDirectory(root.path)
        let home = ProcessInfo.processInfo.environment["HOME"] ?? ""
        let expectedPath = URL(fileURLWithPath: home, isDirectory: true)
            .appendingPathComponent("Library", isDirectory: true)
            .appendingPathComponent("Application Support", isDirectory: true)
            .appendingPathComponent("Autodesk", isDirectory: true).standardizedFileURL.path
        guard physicalRoot == (try canonicalDirectory(expectedPath)),
              root.lastPathComponent == "Autodesk",
              root.deletingLastPathComponent().lastPathComponent == "Application Support" else {
            throw Failure("read-only diagnostic accepts only the physical ~/Library/Application Support/Autodesk root")
        }
        try SweepFileActions.benchmarkReadOnlyRecount(path: physicalRoot)
        print("autodesk_safety clean_called=false system_trash_called=false direct_delete_called=false")
    }

    private static func finishScan(_ service: LiveSweepService, scope: SweepScope) async throws -> SweepScanResult {
        var finished: SweepScanResult?
        for try await event in service.scan(scope) {
            if case .finished(let result) = event {
                guard finished == nil else { throw Failure("scan emitted more than one finished result") }
                finished = result
            }
        }
        guard let finished else { throw Failure("scan stream ended without a finished result") }
        return finished
    }

    private static func createFixture(_ options: Options) throws -> Fixture {
        let fixturesRoot = options.workspace.appendingPathComponent("fixtures", isDirectory: true)
        if !FileManager.default.fileExists(atPath: fixturesRoot.path) { try createPrivateDirectory(fixturesRoot) }
        try requireDescendant(fixturesRoot, of: options.workspace)
        let runRoot = fixturesRoot.appendingPathComponent("run-\(UUID().uuidString)", isDirectory: true)
        try createPrivateDirectory(runRoot)
        try requireDescendant(runRoot, of: options.workspace)
        let marker = runRoot.appendingPathComponent(".sweep-delete-action-owned", isDirectory: false)
        try Data("sweep-delete-action-v1\n".utf8).write(to: marker, options: .withoutOverwriting)
        let scope = runRoot.appendingPathComponent("scope", isDirectory: true)
        let proxyTrash = runRoot.appendingPathComponent("proxy-trash", isDirectory: true)
        try createPrivateDirectory(scope)
        try createPrivateDirectory(proxyTrash)

        let start = DispatchTime.now().uptimeNanoseconds
        let fixture: Fixture
        switch options.shape {
        case "wide":
            let root = scope.appendingPathComponent("wide-root", isDirectory: true)
            try createPrivateDirectory(root)
            let fd = try openDirectory(root)
            defer { close(fd) }
            for index in 0..<(options.wideItems - 1) {
                try createEmptyFile(fd, name: "f-\(index)")
            }
            fixture = Fixture(runRoot: runRoot, scope: scope, proxyTrash: proxyTrash, selected: [root],
                              expectedRoots: 1, expectedEntries: options.wideItems, shape: options.shape)
        case "multi":
            let scopeFD = try openDirectory(scope)
            defer { close(scopeFD) }
            var selected: [URL] = []
            selected.reserveCapacity(options.multiRoots)
            let batchCount = (options.multiRoots + 255) / 256
            for batchIndex in 0..<batchCount {
                let batchName = "batch-\(batchIndex)"
                try createDirectory(scopeFD, name: batchName)
                let batchFD = try openDirectory(at: batchName, in: scopeFD)
                let rootsInBatch = min(256, options.multiRoots - batchIndex * 256)
                let partCount = (rootsInBatch + 15) / 16
                for partIndex in 0..<partCount {
                    let partName = "part-\(partIndex)"
                    try createDirectory(batchFD, name: partName)
                    let partFD = try openDirectory(at: partName, in: batchFD)
                    let rootsInPart = min(16, rootsInBatch - partIndex * 16)
                    for slotIndex in 0..<rootsInPart {
                        let rootName = "root-\(slotIndex)"
                        try createDirectory(partFD, name: rootName)
                        let rootFD = try openDirectory(at: rootName, in: partFD)
                        for fileIndex in 0..<options.filesPerRoot {
                            try createEmptyFile(rootFD, name: "item-\(fileIndex)")
                        }
                        close(rootFD)
                        selected.append(
                            scope.appendingPathComponent(batchName, isDirectory: true)
                                .appendingPathComponent(partName, isDirectory: true)
                                .appendingPathComponent(rootName, isDirectory: true)
                        )
                    }
                    close(partFD)
                }
                close(batchFD)
            }
            fixture = Fixture(runRoot: runRoot, scope: scope, proxyTrash: proxyTrash, selected: selected,
                              expectedRoots: options.multiRoots,
                              expectedEntries: options.multiRoots * (options.filesPerRoot + 1), shape: options.shape)
        default:
            let rootName = "deep-root"
            let scopeFD = try openDirectory(scope)
            try createDirectory(scopeFD, name: rootName)
            close(scopeFD)
            let root = scope.appendingPathComponent(rootName, isDirectory: true)
            var fd = try openDirectory(root)
            for index in 0..<options.deepLevels {
                let name = "d\(index)"
                let chain = (0...index).map { "d\($0)" }.joined(separator: "/")
                guard root.appendingPathComponent(chain, isDirectory: true).path.utf8.count < Int(MAXPATHLEN) - 32 else {
                    close(fd)
                    throw Failure("deep fixture would exceed the platform path limit")
                }
                try createDirectory(fd, name: name)
                let next = try openDirectory(at: name, in: fd)
                close(fd)
                fd = next
            }
            try createEmptyFile(fd, name: "leaf")
            close(fd)
            fixture = Fixture(runRoot: runRoot, scope: scope, proxyTrash: proxyTrash, selected: [root],
                              expectedRoots: 1, expectedEntries: options.deepLevels + 2, shape: options.shape)
        }
        try verifySameFilesystem(scope, proxyTrash)
        try requireLocalAPFS(scope)
        let scopeEntries = try FileManager.default.contentsOfDirectory(atPath: scope.path).count
        logStage("fixture_create", start: start,
                 detail: "scope_entries=\(scopeEntries) generated_selected_roots=\(fixture.expectedRoots) selected_item_count=\(fixture.expectedEntries) fixture_setup=outside_action_timing")
        return fixture
    }

    private static func runPhase(_ phase: String, fixture: Fixture) async throws {
        let service = LiveSweepService.benchmark(proxyTrash: fixture.proxyTrash)
        let scanStart = DispatchTime.now().uptimeNanoseconds
        let scan = try await finishScan(service, scope: .folder(fixture.scope))
        logStage("scan", start: scanStart,
                 detail: "shape=\(fixture.shape) scope_items=\(scan.root.itemCount) complete=\(scan.root.isComplete) unreadable=\(scan.coverage.permissionDenied + scan.coverage.otherUnreadable) skipped_mounts=\(scan.coverage.skippedMounts)")

        let selectStart = DispatchTime.now().uptimeNanoseconds
        let selection = try await service.prepareSelection(scanID: scan.id, paths: Set(fixture.selected))
        guard selection.count == fixture.expectedRoots, selection.paths.count == fixture.expectedRoots else {
            throw Failure("prepareSelection count mismatch: expected=\(fixture.expectedRoots) actual=\(selection.count)")
        }
        logStage("prepareSelection", start: selectStart,
                 detail: "selection_roots=\(selection.count) scan_scope=\(fixture.scope.path.debugDescription) logical_bytes=\(selection.usage.logical) allocated_bytes=\(selection.usage.allocated)")

        let prepareStart = DispatchTime.now().uptimeNanoseconds
        let confirmation = try await service.prepareDirectDeletion(selection)
        let prepareStop = DispatchTime.now().uptimeNanoseconds
        guard confirmation.itemCount == fixture.expectedEntries else {
            throw Failure("prepareDirectDeletion count mismatch: expected=\(fixture.expectedEntries) actual=\(confirmation.itemCount)")
        }
        logStage("prepareDirectDeletion", start: prepareStart, stop: prepareStop,
                 detail: "result=prepared selection_roots=\(selection.count) item_count=\(confirmation.itemCount) logical_bytes=\(confirmation.usage.logical) allocated_bytes=\(confirmation.usage.allocated)")

        switch phase {
        case "prepare":
            print("phase=prepare clean_called=false undo_called=false correctness=passed")
        case "trash-undo", "combined":
            let cleanStart = DispatchTime.now().uptimeNanoseconds
            let cleaned = try await service.clean(selection, using: .trash).result()
            let cleanStop = DispatchTime.now().uptimeNanoseconds
            let moved = cleaned.items.filter { $0.outcome == .trashed }.count
            guard cleaned.items.count == fixture.expectedRoots, moved == fixture.expectedRoots,
                  cleaned.undoReceipt != nil,
                  fixture.selected.allSatisfy({ !FileManager.default.fileExists(atPath: $0.path) }) else {
                throw Failure("injected trash move verification failed: batch=\(cleaned.items.count) trashed=\(moved)")
            }
            let proxyItems = try FileManager.default.contentsOfDirectory(atPath: fixture.proxyTrash.path).count
            logStage("clean_trash_injected_move", start: cleanStart, stop: cleanStop,
                     detail: "selected_roots=\(fixture.expectedRoots) trashed_roots=\(moved) proxy_items=\(proxyItems) system_trash=false same_volume=true")

            guard let receipt = cleaned.undoReceipt else { throw Failure("trash clean did not issue an undo receipt") }
            let undoStart = DispatchTime.now().uptimeNanoseconds
            let undone = try await service.undo(receipt).result()
            let undoStop = DispatchTime.now().uptimeNanoseconds
            let restored = undone.items.filter { $0.outcome == .restored }.count
            guard undone.items.count == fixture.expectedRoots, restored == fixture.expectedRoots,
                  fixture.selected.allSatisfy({ FileManager.default.fileExists(atPath: $0.path) }) else {
                throw Failure("undo verification failed: batch=\(undone.items.count) restored=\(restored)")
            }
            let remaining = try FileManager.default.contentsOfDirectory(atPath: fixture.proxyTrash.path).count
            logStage("undo_injected_move", start: undoStart, stop: undoStop,
                     detail: "selected_roots=\(fixture.expectedRoots) restored_roots=\(restored) proxy_remaining=\(remaining) same_volume=true")
            if phase == "trash-undo" {
                print("phase=trash-undo correctness=passed actual_system_trash=false")
            } else {
                let secondPrepareStart = DispatchTime.now().uptimeNanoseconds
                let secondConfirmation = try await service.prepareDirectDeletion(selection)
                let secondPrepareStop = DispatchTime.now().uptimeNanoseconds
                guard secondConfirmation.itemCount == fixture.expectedEntries else {
                    throw Failure("post-undo direct recount mismatch: expected=\(fixture.expectedEntries) actual=\(secondConfirmation.itemCount)")
                }
                logStage("prepareDirectDeletion_after_undo", start: secondPrepareStart, stop: secondPrepareStop,
                         detail: "selection_roots=\(selection.count) item_count=\(secondConfirmation.itemCount)")

                let directStart = DispatchTime.now().uptimeNanoseconds
                let deleted = try await service.clean(selection, using: .direct(secondConfirmation)).result()
                let directStop = DispatchTime.now().uptimeNanoseconds
                let removed = deleted.items.filter { $0.outcome == .deleted }.count
                guard deleted.items.count == fixture.expectedRoots, removed == fixture.expectedRoots,
                      fixture.selected.allSatisfy({ !FileManager.default.fileExists(atPath: $0.path) }) else {
                    throw Failure("combined direct clean verification failed: batch=\(deleted.items.count) deleted=\(removed)")
                }
                logStage("clean_direct_fixture_only", start: directStart, stop: directStop,
                         detail: "selected_roots=\(fixture.expectedRoots) deleted_roots=\(removed) outside_fixture_touched=false")
                print("phase=combined correctness=passed actual_system_trash=false fixture_only_direct_delete=true")
            }
        case "direct-clean":
            let cleanStart = DispatchTime.now().uptimeNanoseconds
            let deleted = try await service.clean(selection, using: .direct(confirmation)).result()
            let cleanStop = DispatchTime.now().uptimeNanoseconds
            let removed = deleted.items.filter { $0.outcome == .deleted }.count
            guard deleted.items.count == fixture.expectedRoots, removed == fixture.expectedRoots,
                  fixture.selected.allSatisfy({ !FileManager.default.fileExists(atPath: $0.path) }) else {
                throw Failure("direct clean verification failed: batch=\(deleted.items.count) deleted=\(removed)")
            }
            logStage("clean_direct_fixture_only", start: cleanStart, stop: cleanStop,
                     detail: "selected_roots=\(fixture.expectedRoots) deleted_roots=\(removed) outside_fixture_touched=false")
            print("phase=direct-clean correctness=passed fixture_only=true")
        default:
            throw Failure("internal phase error: \(phase)")
        }
    }

    private static func logStage(_ name: String, start: UInt64, stop: UInt64 = DispatchTime.now().uptimeNanoseconds, detail: String) {
        let elapsed = Double(stop &- start) / 1_000_000
        let now = DispatchTime.now().uptimeNanoseconds
        let endUptime = ProcessInfo.processInfo.systemUptime - Double(now &- stop) / 1_000_000_000
        print("stage=\(name) start_uptime_s=\(seconds(endUptime - elapsed / 1_000)) end_uptime_s=\(seconds(endUptime)) elapsed_ms=\(String(format: "%.3f", elapsed)) \(detail)")
    }

    private static func seconds(_ value: Double) -> String { String(format: "%.3f", value) }

    private static func createPrivateDirectory(_ url: URL) throws {
        try FileManager.default.createDirectory(at: url, withIntermediateDirectories: false,
                                                attributes: [.posixPermissions: 0o700])
        var info = stat()
        guard lstat(url.path, &info) == 0, info.st_mode & S_IFMT == S_IFDIR,
              info.st_uid == geteuid(), info.st_mode & 0o077 == 0 else {
            throw Failure("created directory failed private ownership validation: \(url.path)")
        }
    }

    private static func validateWorkspace(_ url: URL) throws {
        let path = try canonicalDirectory(url.path)
        let buildRoot = url.deletingLastPathComponent()
        let projectRoot = buildRoot.deletingLastPathComponent()
        let projectPath = try canonicalDirectory(projectRoot.path)
        var workspaceInfo = stat()
        var buildInfo = stat()
        let packageManifest = projectRoot.appendingPathComponent("Package.swift")
        var manifestInfo = stat()
        guard path == url.path, url.lastPathComponent.hasPrefix("sweep-delete-action."),
              buildRoot.lastPathComponent == ".build",
              lstat(buildRoot.path, &buildInfo) == 0, buildInfo.st_mode & S_IFMT == S_IFDIR,
              lstat(packageManifest.path, &manifestInfo) == 0, manifestInfo.st_mode & S_IFMT == S_IFREG,
              projectPath == projectRoot.path,
              lstat(path, &workspaceInfo) == 0, workspaceInfo.st_mode & S_IFMT == S_IFDIR,
              workspaceInfo.st_uid == geteuid(), workspaceInfo.st_mode & 0o077 == 0 else {
            throw Failure("workspace must be a canonical private directory directly under Halcyon .build")
        }
    }

    private static func canonicalDirectory(_ path: String) throws -> String {
        var info = stat()
        guard lstat(path, &info) == 0, info.st_mode & S_IFMT == S_IFDIR,
              let resolved = realpath(path, nil) else { throw Failure("not a physical directory: \(path)") }
        defer { free(resolved) }
        guard let value = String(validatingCString: resolved) else { throw Failure("invalid UTF-8 directory path") }
        return value
    }

    private static func requireDescendant(_ child: URL, of parent: URL) throws {
        let childPath = try canonicalDirectory(child.path)
        let parentPath = try canonicalDirectory(parent.path)
        guard childPath.hasPrefix(parentPath.hasSuffix("/") ? parentPath : parentPath + "/") else {
            throw Failure("fixture path escapes private workspace: \(child.path)")
        }
    }

    private static func verifySameFilesystem(_ left: URL, _ right: URL) throws {
        var leftInfo = stat(), rightInfo = stat()
        guard lstat(left.path, &leftInfo) == 0, lstat(right.path, &rightInfo) == 0,
              leftInfo.st_dev == rightInfo.st_dev else {
            throw Failure("fixture and proxy move directory must be on the same filesystem")
        }
    }

    private static func requireLocalAPFS(_ url: URL) throws {
        let fd = try openDirectory(url)
        defer { close(fd) }
        var info = statfs()
        guard fstatfs(fd, &info) == 0, info.f_flags & UInt32(MNT_LOCAL) != 0,
              filesystemType(info) == "apfs" else {
            throw Failure("fixtures require the local APFS filesystem")
        }
    }

    private static func filesystemType(_ info: statfs) -> String {
        var type = info.f_fstypename
        return withUnsafeBytes(of: &type) {
            String(decoding: $0.prefix(while: { $0 != 0 }), as: UTF8.self)
        }
    }

    private static func openDirectory(_ url: URL) throws -> Int32 {
        let fd = open(url.path, O_RDONLY | O_DIRECTORY | O_NOFOLLOW | O_CLOEXEC)
        guard fd >= 0 else { throw POSIXError(.init(rawValue: errno) ?? .EIO) }
        return fd
    }

    private static func openDirectory(at name: String, in parent: Int32) throws -> Int32 {
        let fd = name.withCString { openat(parent, $0, O_RDONLY | O_DIRECTORY | O_NOFOLLOW | O_CLOEXEC) }
        guard fd >= 0 else { throw POSIXError(.init(rawValue: errno) ?? .EIO) }
        return fd
    }

    private static func createDirectory(_ parent: Int32, name: String) throws {
        guard name.withCString({ mkdirat(parent, $0, 0o700) }) == 0 else {
            throw POSIXError(.init(rawValue: errno) ?? .EIO)
        }
    }

    private static func createEmptyFile(_ parent: Int32, name: String) throws {
        let fd = name.withCString { openat(parent, $0, O_WRONLY | O_CREAT | O_EXCL | O_NOFOLLOW | O_CLOEXEC, 0o600) }
        guard fd >= 0 else { throw POSIXError(.init(rawValue: errno) ?? .EIO) }
        guard close(fd) == 0 else { throw POSIXError(.init(rawValue: errno) ?? .EIO) }
    }

    private static func removeFixture(_ root: URL) {
        do {
            let fixtures = root.deletingLastPathComponent()
            let workspace = fixtures.deletingLastPathComponent()
            var info = stat()
            let marker = root.appendingPathComponent(".sweep-delete-action-owned")
            guard root.lastPathComponent.hasPrefix("run-"), fixtures.lastPathComponent == "fixtures",
                  workspace.lastPathComponent.hasPrefix("sweep-delete-action."),
                  try requireMarker(marker), lstat(root.path, &info) == 0,
                  info.st_mode & S_IFMT == S_IFDIR, info.st_uid == geteuid() else {
                throw Failure("refusing cleanup outside an owned fixture")
            }
            try FileManager.default.removeItem(at: root)
            print("fixture_cleanup path=\(root.path.debugDescription) result=removed")
        } catch {
            FileHandle.standardError.write(Data("fixture_cleanup path=\(root.path.debugDescription) result=failed error=\(error)\n".utf8))
        }
    }

    private static func requireMarker(_ url: URL) throws -> Bool {
        guard let data = try? Data(contentsOf: url), String(data: data, encoding: .utf8) == "sweep-delete-action-v1\n" else {
            return false
        }
        return true
    }
}
