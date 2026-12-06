import Darwin
import Dispatch
import Foundation
import HalcyonCore
import HalcyonPlatform

// SweepGrouping is compiled without the SwiftUI presentation file, so provide
// its localized category-title dependency for this standalone benchmark.
extension SweepCategory {
    var title: String {
        switch self {
        case .cache: String(localized: "缓存文件")
        case .log: String(localized: "日志")
        case .application: String(localized: "应用程序")
        case .applicationData: String(localized: "应用数据")
        case .developerArtifact: String(localized: "开发产物")
        case .download: String(localized: "下载项")
        case .largeFile: String(localized: "大文件")
        case .other: String(localized: "其他")
        }
    }
}

// The standalone benchmark also excludes SweepPresentation.swift.
extension SweepNode {
    var displayName: String {
        if case .aggregate = id {
            guard let directItemCount, directItemCount > 0 else { return "其余项目" }
            return "其余 \(directItemCount) 项"
        }
        return name.isEmpty ? "未命名项目" : name
    }
}


@main
struct SweepServiceBenchmark {
    private static let dataPath = "/System/Volumes/Data"
    private static let rssBucketNanoseconds: UInt64 = 250_000_000
    private static let maximumRSSSamples = 32

    static func main() async {
        do {
            try await run()
        } catch {
            FileHandle.standardError.write(Data("sweep-service-benchmark: \(error)\n".utf8))
            exit(EXIT_FAILURE)
        }
    }

    @MainActor private static func run() async throws {
        let args = CommandLine.arguments
        guard args.count == 8, args[1] == "service" else { throw POSIXError(.EINVAL) }
        let scopeName = args[2], directory = args[3], mode = args[4]
        guard mode == "plain" || mode == "cold" || mode == "warm",
              let mainBusyMilliseconds = Int(args[5]), [4, 16, 32].contains(mainBusyMilliseconds) else {
            throw POSIXError(.EINVAL)
        }
        let environment = ProcessInfo.processInfo.environment
        let requestedFocusPath = environment["SWEEP_BENCH_FOCUS_PATH"]
        let focusDelayMilliseconds: Int?
        if let rawDelay = environment["SWEEP_BENCH_FOCUS_DELAY_MS"] {
            guard let delay = Int(rawDelay), delay >= 0 else {
                throw Failure("SWEEP_BENCH_FOCUS_DELAY_MS must be a nonnegative integer")
            }
            focusDelayMilliseconds = delay
        } else {
            focusDelayMilliseconds = nil
        }
        guard focusDelayMilliseconds == nil || requestedFocusPath != nil else {
            throw Failure("SWEEP_BENCH_FOCUS_DELAY_MS requires SWEEP_BENCH_FOCUS_PATH")
        }
        let data = try Volume.startup(dataPath, disk: args[6], readOnly: false)
        let work = URL(fileURLWithPath: FileManager.default.currentDirectoryPath, isDirectory: true)
        try requirePrivateDirectory(work, on: data)
        guard work.lastPathComponent.hasPrefix("sweep-scan-bench."),
              ProcessInfo.processInfo.environment["TMPDIR"] == work.path else {
            throw Failure("run this binary via sweep-scan-benchmark.sh")
        }

        let components: [Component]
        switch scopeName {
        case "folder":
            try requireDataVolume(directory, data)
            components = [Component(name: "folder", path: directory,
                                    scope: .folder(URL(fileURLWithPath: directory, isDirectory: true)),
                                    volume: data, readOnly: false)]
        case "--startup-volume":
            guard directory == dataPath else { throw Failure("--startup-volume requires the physical startup Data path") }
            components = [Component(name: "data", path: dataPath, scope: .startupVolume,
                                    volume: data, readOnly: false)]
        case "--startup-group":
            guard directory == dataPath else { throw Failure("--startup-group requires the physical startup Data path") }
            let system = try Volume.startup("/", disk: args[7], readOnly: true)
            guard data.id != system.id else {
                throw Failure("--startup-group unsupported: System and Data do not have distinct filesystem IDs")
            }
            components = [
                Component(name: "system", path: "/",
                          scope: .folder(URL(fileURLWithPath: "/", isDirectory: true)),
                          volume: system, readOnly: true),
                Component(name: "data", path: dataPath,
                          scope: .folder(URL(fileURLWithPath: dataPath, isDirectory: true)),
                          volume: data, readOnly: false),
            ]
        default:
            throw POSIXError(.EINVAL)
        }
        let focusTarget: URL?
        if let requestedFocusPath {
            let requested = URL(fileURLWithPath: requestedFocusPath, isDirectory: true).standardizedFileURL
            if scopeName == "--startup-volume",
               requested.path.hasPrefix("/"),
               !requested.path.hasPrefix(dataPath + "/") {
                focusTarget = URL(fileURLWithPath: dataPath + requested.path, isDirectory: true).standardizedFileURL
            } else {
                focusTarget = requested
            }
        } else {
            focusTarget = nil
        }


        let indexed = mode != "plain"
        let indexRoot = work.appendingPathComponent("service-index-\(scopeName)", isDirectory: true)
        let marker = indexRoot.appendingPathComponent(".benchmark-scope")
        let markerPrefix = "\(scopeName):\(directory):busy=\(mainBusyMilliseconds):"
        let indexedComponents = components.filter { !$0.readOnly }
        var priorIndexes: [String: stat] = [:]
        var priorPID: Int32?
        if indexed {
            if mode == "cold" {
                guard mkdir(indexRoot.path, 0o700) == 0 else { throw posixFailure(errno) }
                try requirePrivateDirectory(indexRoot, on: data)
                for component in indexedComponents {
                    let slot = indexRoot.appendingPathComponent(component.name, isDirectory: true)
                    guard mkdir(slot.path, 0o700) == 0 else { throw posixFailure(errno) }
                    try requirePrivateDirectory(slot, on: data)
                }
            } else {
                try requirePrivateDirectory(indexRoot, on: data)
                _ = try privateFile(marker, maximumSize: 64 * 1_024)
                guard let stored = String(data: try Data(contentsOf: marker), encoding: .utf8),
                      stored.hasPrefix(markerPrefix),
                      let recordedPID = Int32(String(stored.dropFirst(markerPrefix.count))),
                      recordedPID != getpid() else {
                    throw Failure("warm requires a completed cold service run of the same scope and main-thread delay from another process")
                }
                priorPID = recordedPID
                for component in indexedComponents {
                    let slot = indexRoot.appendingPathComponent(component.name, isDirectory: true)
                    try requirePrivateDirectory(slot, on: data)
                    priorIndexes[component.name] = try privateFile(slot.appendingPathComponent("recent"))
                }
            }
        }

        let writer = indexed ? DispatchQueue(label: "sweep-service-benchmark.index", qos: .utility) : nil
        if indexed { writer?.suspend() }
        var writerSuspended = indexed
        defer { if writerSuspended { writer?.resume() } }
        var stores: [String: SweepScanIndexStore] = [:]
        if let writer {
            for component in indexedComponents {
                let slot = indexRoot.appendingPathComponent(component.name, isDirectory: true)
                #if SWEEP_BENCH_JOURNAL_DIAGNOSTICS
                let name = component.name
                stores[name] = SweepScanIndexStore.benchmark(directory: slot, writer: writer, journalDiagnostic: {
                    print("service_journal component=\(name) status=\($0)")
                })
                #else
                stores[component.name] = SweepScanIndexStore.benchmark(directory: slot, writer: writer)
                #endif
            }
        }

        let indexInput = mode == "cold" ? "empty" : mode == "warm" ? "prior_process" : "disabled"
        print("workload=LiveSweepService.scan event_stream=real scope=\(scopeName) mode=\(mode) "
            + "main_busy_requested_ms=\(mainBusyMilliseconds) main_busy=busy_spin_on_main_thread "
            + "rss_sample_bucket_ms=\(milliseconds(rssBucketNanoseconds)) rss_sample_limit=\(maximumRSSSamples) "
            + "fs_caches=not_flushed component_order=\(components.map(\.name).joined(separator: ",")) "
            + "total=summed_sequential_components")
        print("index_location=\(indexed ? indexRoot.path.debugDescription : "disabled") "
            + "index_input=\(indexInput) prior_pid=\(priorPID.map { String($0) } ?? "none") "
            + "index_scope=private_output_only system_snapshot_index=not_applicable_read_only")

        var componentReports: [ScanReport] = []
        var overallScanNanoseconds: UInt64 = 0
        var overallItems: UInt64 = 0
        var overallProgress: UInt64 = 0
        var overallPermissionDenied: UInt64 = 0
        var overallOtherUnreadable: UInt64 = 0
        var overallSkippedMounts: UInt64 = 0
        var overallAllocatedBytes: Int64? = 0
        var overallLogicalBytes: Int64? = 0
        var overallComplete = true
        for component in components {
            let report = try await measure(component, indexStore: stores[component.name],
                                           busyMilliseconds: mainBusyMilliseconds,
                                           focusTarget: focusTarget,
                                           focusDelayMilliseconds: focusDelayMilliseconds)
            overallScanNanoseconds += report.finishedAt - report.startedAt
            if environment["SWEEP_BENCH_UI_DATA"] == "1" {
                componentReports.append(report)
            }
            overallItems += UInt64(report.items)
            overallComplete = overallComplete && report.complete
            overallProgress += UInt64(report.progress.count)
            overallPermissionDenied += UInt64(report.permissionDenied)
            overallOtherUnreadable += UInt64(report.otherUnreadable)
            overallSkippedMounts += UInt64(report.skippedMounts)
            if let allocated = overallAllocatedBytes, let current = report.allocatedBytes {
                let sum = allocated.addingReportingOverflow(current)
                overallAllocatedBytes = sum.overflow ? nil : sum.partialValue
            } else {
                overallAllocatedBytes = nil
            }
            if let logical = overallLogicalBytes, let current = report.logicalBytes {
                let sum = logical.addingReportingOverflow(current)
                overallLogicalBytes = sum.overflow ? nil : sum.partialValue
            } else {
                overallLogicalBytes = nil
            }
            report.emit(for: component, round: mode, busyMilliseconds: mainBusyMilliseconds)
        }
        if environment["SWEEP_BENCH_UI_DATA"] == "1" {
            guard scopeName == "--startup-group" else {
                throw Failure("SWEEP_BENCH_UI_DATA=1 requires --startup-group")
            }
            try benchmarkUIData(componentReports)
        }
        let overallPeakRSSBytes = peakRSSBytes()
        let totals = [
            "service_total round=\(mode) total_ms=\(milliseconds(overallScanNanoseconds))",
            "items=\(overallItems) allocated=\(overallAllocatedBytes.map(String.init) ?? "none")",
            "logical=\(overallLogicalBytes.map(String.init) ?? "none") complete=\(overallComplete)",
            "permission_denied=\(overallPermissionDenied) other_unreadable=\(overallOtherUnreadable)",
            "unreadable=\(overallPermissionDenied + overallOtherUnreadable) skipped_mounts=\(overallSkippedMounts)",
            "progress_events=\(overallProgress) rss_peak_bytes=\(overallPeakRSSBytes.map(String.init) ?? "unavailable")",
            "completed_by=finished",
        ]
        print(totals.joined(separator: " "))

        if let writer {
            let waitStart = DispatchTime.now().uptimeNanoseconds
            writer.resume()
            writerSuspended = false
            for store in stores.values { store.waitForPendingWrites() }
            print("index_write_wait round=\(mode) timing=after_all_streams_eof total_ms=\(milliseconds(DispatchTime.now().uptimeNanoseconds - waitStart))")
            for component in indexedComponents {
                let slot = indexRoot.appendingPathComponent(component.name, isDirectory: true)
                try requirePrivateDirectory(slot, on: data)
                let recent = try privateFile(slot.appendingPathComponent("recent"))
                let replaced = priorIndexes[component.name].map { $0.st_ino != recent.st_ino } ?? true
                print("index_slot component=\(component.name) index_bytes=\(recent.st_size) index_replaced=\(replaced)")
            }
            if mode == "cold" {
                let markerContents = Data("\(markerPrefix)\(getpid())".utf8)
                try markerContents.write(to: marker, options: .withoutOverwriting)
            }
        } else {
            print("index_write_wait round=plain timing=not_applicable")
        }
        var resources = rusage()
        if getrusage(RUSAGE_SELF, &resources) == 0 {
            print("service_resources rss_peak_bytes=\(resources.ru_maxrss)")
        } else {
            print("service_resources rss_peak_bytes=unavailable")
        }
    }

    @MainActor private static func measure(
        _ component: Component, indexStore: SweepScanIndexStore?, busyMilliseconds: Int,
        focusTarget: URL?, focusDelayMilliseconds: Int?
    ) async throws -> ScanReport {
        guard pthread_main_np() != 0 else { throw Failure("event consumer is not running on the main thread") }
        let timings = TimingCollector()
        let service = LiveSweepService(indexStore: indexStore, timings: { timings.append($0) })
        let start = DispatchTime.now().uptimeNanoseconds
#if SWEEP_BENCH_HAS_SCAN_STAGE
        let focusTask: Task<UInt64?, Never>?
        if let focusTarget, let focusDelayMilliseconds {
            focusTask = Task { @MainActor in
                do {
                    try await ContinuousClock().sleep(for: .milliseconds(Int64(focusDelayMilliseconds)))
                } catch {
                    return nil
                }
                let requestedAt = DispatchTime.now().uptimeNanoseconds
                service.focusScan(on: focusTarget)
                return requestedAt - start
            }
        } else {
            focusTask = nil
        }
#else
        let focusTask: Task<UInt64?, Never>? = nil
#endif
        var progress = ProgressStats()
        var finishedResult: SweepScanResult?
        var finishedAt: UInt64?
        for try await event in service.scan(component.scope) {
            guard pthread_main_np() != 0 else { throw Failure("event consumer left the main thread") }
            switch event {
            case .progress(let value):
                let receivedAt = DispatchTime.now().uptimeNanoseconds
                progress.record(value, elapsed: receivedAt - start, focusTarget: focusTarget)
                progress.sampleRSS(elapsed: receivedAt - start, items: value.items)
                progress.mainBusyNanoseconds += try occupyMainThread(milliseconds: busyMilliseconds)
            case .finished(let result):
                guard finishedResult == nil else { throw Failure("scan emitted more than one finished event") }
                finishedAt = DispatchTime.now().uptimeNanoseconds
                finishedResult = result
            }
        }
        let streamEndedAt = DispatchTime.now().uptimeNanoseconds
        focusTask?.cancel()
        let focusRequestedAt: UInt64?
        if let focusTask {
            focusRequestedAt = await focusTask.value
        } else {
            focusRequestedAt = nil
        }
        guard let result = finishedResult, let finishedAt else {
            throw Failure("scan stream ended without a finished event")
        }
        let stageValues = timings.snapshot()
        let verify = stageValues.first { $0.stage == "index_verify" }
        let maxRSS = peakRSSBytes()
        if ProcessInfo.processInfo.environment["SWEEP_BENCH_UI_DATA"] == "1",
           component.name == "data" {
            try await benchmarkDeepExpansion(service: service, result: result)
        }
        return ScanReport(
            startedAt: start, finishedAt: finishedAt, streamEndedAt: streamEndedAt,
            root: result.root,
            items: result.root.itemCount, allocatedBytes: result.root.usage?.allocated,
            logicalBytes: result.root.usage?.logical, complete: result.root.isComplete,
            permissionDenied: result.coverage.permissionDenied,
            otherUnreadable: result.coverage.otherUnreadable,
            skippedMounts: result.coverage.skippedMounts,
            reusedSubtrees: verify.map { String($0.reusedSubtrees) } ?? "unavailable",
            reusedItems: verify.map { String($0.reusedItems) } ?? "unavailable",
            timings: stageValues, progress: progress, peakRSSBytes: maxRSS,
            focusTarget: focusTarget, focusRequestedAt: focusRequestedAt)
    }

    @MainActor private static func occupyMainThread(milliseconds: Int) throws -> UInt64 {
        guard pthread_main_np() != 0 else { throw Failure("main-thread busy interval ran off the main thread") }
        let start = DispatchTime.now().uptimeNanoseconds
        let duration = UInt64(milliseconds) * 1_000_000
        let deadline = start &+ duration
        while DispatchTime.now().uptimeNanoseconds < deadline { _ = mach_absolute_time() }
        guard pthread_main_np() != 0 else { throw Failure("main-thread busy interval changed threads") }
        return DispatchTime.now().uptimeNanoseconds - start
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

        func matches(_ other: statfs) -> Bool { id == other.f_fsid.val }

        private static func field<T>(_ value: inout T) -> String {
            withUnsafeBytes(of: &value) { String(decoding: $0.prefix(while: { $0 != 0 }), as: UTF8.self) }
        }
    }

    private struct Component {
        let name: String
        let path: String
        let scope: HalcyonCore.SweepScope
        let volume: Volume?
        let readOnly: Bool

        var description: String {
            let root = "component=\(name) directory=\(path.debugDescription)"
            guard let volume else { return root }
            return root + " disk=\(volume.disk) fsid=\(volume.id.0):\(volume.id.1)"
        }
    }

    private struct RSSSample {
        let elapsed: UInt64
        let items: Int
        let residentBytes: UInt64?
    }

    private struct ProgressStats {
        var count = 0
        var rootCount = 0
        var first: (time: UInt64, items: Int)?
        var last: (time: UInt64, items: Int)?
        var firstPartialRoot: (time: UInt64, children: Int)?
        var firstScreen: UInt64?
        var firstDeepStage: UInt64?
        var focusTargetComplete: UInt64?
        var focusTargetSeen: UInt64?
        var shallowChildren = 0
        var shallowNameBytes = 0
        var rssReads = 0
        var rssSamples: [RSSSample] = []
        var lastRSSBucket: UInt64?
        var rssSamplesCapped = false
        var mainBusyNanoseconds: UInt64 = 0

        mutating func record(_ event: SweepScanProgress, elapsed: UInt64, focusTarget: URL?) {
            let point = (time: elapsed, items: event.items)
            if first == nil { first = point }
            last = point
            count += 1
            #if SWEEP_BENCH_HAS_SCAN_STAGE
            if firstDeepStage == nil, event.stage == .deep { firstDeepStage = elapsed }
            #endif
            guard let root = event.partialRoot else { return }
            rootCount += 1
            if firstPartialRoot == nil {
                firstPartialRoot = (time: elapsed, children: root.children.count)
            }
            if firstScreen == nil, root.children.count >= 5 { firstScreen = elapsed }
            if let focusTarget, let targetNode = Self.node(at: focusTarget, in: root) {
                if focusTargetSeen == nil { focusTargetSeen = elapsed }
                if targetNode.isComplete, focusTargetComplete == nil { focusTargetComplete = elapsed }
            }
            shallowChildren = root.children.count
            shallowNameBytes = root.name.utf8.count
            for child in root.children.prefix(8) { shallowNameBytes &+= child.name.utf8.count }
        }
        private static func node(at target: URL, in root: SweepNode) -> SweepNode? {
            let targetPath = target.standardizedFileURL.path
            if let node = node(atPath: targetPath, in: root) { return node }
            let dataPrefix = SweepServiceBenchmark.dataPath + "/"
            if targetPath.hasPrefix(dataPrefix) {
                return node(atPath: String(targetPath.dropFirst(SweepServiceBenchmark.dataPath.count)), in: root)
            }
            if targetPath.hasPrefix("/") {
                return node(atPath: SweepServiceBenchmark.dataPath + targetPath, in: root)
            }
            return nil
        }

        private static func node(atPath targetPath: String, in root: SweepNode) -> SweepNode? {
            let rootPath = path(of: root)
            if rootPath == targetPath { return root }
            let prefix = rootPath == "/" ? "/" : rootPath + "/"
            guard targetPath.hasPrefix(prefix) else { return nil }
            var node = root
            var path = rootPath
            for component in targetPath.dropFirst(prefix.count).split(separator: "/") {
                path = path == "/" ? "/\(component)" : "\(path)/\(component)"
                guard let child = node.children.first(where: { Self.path(of: $0) == path }) else {
                    return nil
                }
                node = child
            }
            return node
        }

        private static func path(of node: SweepNode) -> String {
            switch node.id {
            case .item(let url): return url.standardizedFileURL.path
            case .aggregate(let parent): return parent.standardizedFileURL.path
            }
        }

        mutating func sampleRSS(elapsed: UInt64, items: Int) {
            rssReads += 1
            let bucket = elapsed / SweepServiceBenchmark.rssBucketNanoseconds
            let residentBytes = SweepServiceBenchmark.currentRSSBytes()
            if rssSamples.count < 4 {
                rssSamples.append(RSSSample(elapsed: elapsed, items: items, residentBytes: residentBytes))
                lastRSSBucket = bucket
                return
            }
            guard lastRSSBucket != bucket else { return }
            guard rssSamples.count < SweepServiceBenchmark.maximumRSSSamples else {
                rssSamplesCapped = true
                return
            }
            rssSamples.append(RSSSample(elapsed: elapsed, items: items, residentBytes: residentBytes))
            lastRSSBucket = bucket
        }
    }

    private struct ScanReport {
        let startedAt: UInt64
        let finishedAt: UInt64
        let streamEndedAt: UInt64
        let root: SweepNode
        let items: Int
        let allocatedBytes: Int64?
        let logicalBytes: Int64?
        let complete: Bool
        let permissionDenied: Int
        let otherUnreadable: Int
        let skippedMounts: Int
        let reusedSubtrees: String
        let reusedItems: String
        let timings: [SweepScanTiming]
        let progress: ProgressStats
        let peakRSSBytes: UInt64?
        let focusTarget: URL?
        let focusRequestedAt: UInt64?

        func emit(for component: Component, round: String, busyMilliseconds: Int) {
            let duration = finishedAt - startedAt
            let firstProgress = progress.first.map { SweepServiceBenchmark.milliseconds($0.time) } ?? "none"
            let lastProgress = progress.last.map { SweepServiceBenchmark.milliseconds($0.time) } ?? "none"
            let firstPartialRoot = progress.firstPartialRoot.map { SweepServiceBenchmark.milliseconds($0.time) } ?? "none"
            let firstPartialRootChildren = progress.firstPartialRoot.map { String($0.children) } ?? "none"
            let firstScreen = progress.firstScreen.map(SweepServiceBenchmark.milliseconds) ?? "none"
            #if SWEEP_BENCH_HAS_SCAN_STAGE
            let firstDeepStageFallback = "none"
            #else
            let firstDeepStageFallback = "unavailable"
            #endif
            let firstDeepStage = progress.firstDeepStage.map(SweepServiceBenchmark.milliseconds)
                ?? firstDeepStageFallback
            let focusTargetPath = focusTarget?.path.debugDescription ?? "none"
            let focusRequested = focusRequestedAt.map(SweepServiceBenchmark.milliseconds) ?? "none"
            let focusComplete = progress.focusTargetComplete.map(SweepServiceBenchmark.milliseconds) ?? "none"
            let focusSeen = progress.focusTargetSeen.map(SweepServiceBenchmark.milliseconds) ?? "none"
            Swift.print("service_finished round=\(round) \(component.description) event=finished "
                + "end_to_end_ms=\(SweepServiceBenchmark.milliseconds(duration)) finished_ms=\(SweepServiceBenchmark.milliseconds(duration)) "
                + "stream_eof_ms=\(SweepServiceBenchmark.milliseconds(streamEndedAt - startedAt)) "
                + "items=\(items) allocated=\(allocatedBytes.map { String($0) } ?? "none") "
                + "logical=\(logicalBytes.map { String($0) } ?? "none") complete=\(complete) "
                + "permission_denied=\(permissionDenied) other_unreadable=\(otherUnreadable) skipped_mounts=\(skippedMounts) "
                + "reused_subtrees=\(reusedSubtrees) reused_items=\(reusedItems)")
            Swift.print("service_progress round=\(round) component=\(component.name) events=\(progress.count) "
                + "partial_root_events=\(progress.rootCount) "
                + "first_progress_ms=\(firstProgress) first_progress_items=\(progress.first.map { String($0.items) } ?? "none") "
                + "first_partial_root_ms=\(firstPartialRoot) first_partial_root_children=\(firstPartialRootChildren) "
                + "first_screen_ms=\(firstScreen) first_deep_stage_ms=\(firstDeepStage) "
                + "finished_ms=\(SweepServiceBenchmark.milliseconds(duration)) "
                + "focus_target=\(focusTargetPath) focus_requested_ms=\(focusRequested) "
                + "focus_target_seen_ms=\(focusSeen) focus_target_complete_ms=\(focusComplete) "
                + "last_progress_ms=\(lastProgress) last_progress_items=\(progress.last.map { String($0.items) } ?? "none") "
                + "partial_root_shallow_children=\(progress.shallowChildren) shallow_name_bytes=\(progress.shallowNameBytes) "
                + "consumer=MainActor main_thread=true busy_requested_ms=\(busyMilliseconds) "
                + "busy_total_ms=\(SweepServiceBenchmark.milliseconds(progress.mainBusyNanoseconds)) "
                + "rss_reads=\(progress.rssReads) rss_samples=\(progress.rssSamples.count) rss_samples_capped=\(progress.rssSamplesCapped)")
            for (index, sample) in progress.rssSamples.enumerated() {
                Swift.print("service_rss_sample component=\(component.name) index=\(index + 1) "
                    + "elapsed_ms=\(SweepServiceBenchmark.milliseconds(sample.elapsed)) items=\(sample.items) "
                    + "resident_bytes=\(sample.residentBytes.map { String($0) } ?? "unavailable")")
            }
            for timing in timings {
                let reused = timing.stage == "index_verify"
                    ? " reused_subtrees=\(timing.reusedSubtrees) reused_items=\(timing.reusedItems)" : ""
                Swift.print("service_stage component=\(component.name) stage=\(timing.stage) "
                    + "stage_ms=\(SweepServiceBenchmark.milliseconds(timing.nanoseconds))\(reused)")
            }
            Swift.print("service_resources component=\(component.name) rss_peak_bytes=\(peakRSSBytes.map { String($0) } ?? "unavailable")")
        }
    }

    private final class TimingCollector: @unchecked Sendable {
        private let lock = NSLock()
        private var values: [SweepScanTiming] = []

        func append(_ timing: SweepScanTiming) {
            lock.lock()
            values.append(timing)
            lock.unlock()
        }

        func snapshot() -> [SweepScanTiming] {
            lock.lock()
            defer { lock.unlock() }
            return values
        }
    }

    private static func requireDataVolume(_ path: String, _ volume: Volume) throws {
        let fd = open(path, O_RDONLY | O_DIRECTORY | O_NOFOLLOW | O_CLOEXEC)
        guard fd >= 0 else { throw posixFailure(errno) }
        defer { close(fd) }
        var observed = statfs()
        guard fstatfs(fd, &observed) == 0, volume.matches(observed) else {
            throw Failure("folder scopes must be on the physical startup Data volume: \(path)")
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

    private static func privateFile(_ url: URL, maximumSize: Int64 = .max) throws -> stat {
        var entry = stat()
        guard lstat(url.path, &entry) == 0, entry.st_mode & S_IFMT == S_IFREG,
              entry.st_mode & 0o7777 == 0o600, entry.st_uid == geteuid(), entry.st_nlink == 1,
              entry.st_size > 0, entry.st_size <= maximumSize else {
            throw Failure("missing or invalid private index state: \(url.path)")
        }
        return entry
    }

    private static func peakRSSBytes() -> UInt64? {
        var resources = rusage()
        guard getrusage(RUSAGE_SELF, &resources) == 0 else { return nil }
        return UInt64(max(0, resources.ru_maxrss))
    }

    private static func currentRSSBytes() -> UInt64? {
        var info = proc_taskinfo()
        let size = Int32(MemoryLayout<proc_taskinfo>.size)
        guard proc_pidinfo(getpid(), PROC_PIDTASKINFO, 0, &info, size) == size else { return nil }
        return UInt64(info.pti_resident_size)
    }

    /// Mirrors SweepViewModel.setSelected's basket update; excludes Combine publication and layout.
    private static let selectionLimit = 1_024

    private struct BenchmarkSelectedItem {
        let id: URL
        let name: String
        let usage: SweepUsage?
        let isComplete: Bool
        let safety: SweepSafety
        let category: SweepCategory
        let owner: SweepOwner?
        let isTrashOnly: Bool

        init(_ node: SweepNode, url: URL) {
            id = url
            name = node.name
            usage = node.usage
            isComplete = node.isComplete
            safety = node.safety
            category = node.category
            owner = node.owner
            isTrashOnly = node.isTrashOnly
        }
    }

    private struct BenchmarkBasket {
        var paths: Set<URL> = []
        var items: [BenchmarkSelectedItem] = []
        var keys: Set<String> = []
    }

    private static func benchmarkDeepExpansion(
        service: LiveSweepService, result: SweepScanResult
    ) async throws {
        guard let target = deepestExpansionTarget(in: result.root) else {
            Swift.print("ui_deep_expand unavailable= no_complete_deep_folder_with_children")
            return
        }
        var samples: [UInt64] = []
        for sample in 1...3 {
            let start = DispatchTime.now().uptimeNanoseconds
            let branch = try await service.expandDirectory(scanID: result.id, node: target.node)
            let elapsed = DispatchTime.now().uptimeNanoseconds - start
            samples.append(elapsed)
            Swift.print("ui_deep_expand sample=\(sample) depth=\(target.depth) "
                + "path=\(target.node.url?.path.debugDescription ?? "none") "
                + "elapsed_ms=\(milliseconds(elapsed)) children=\(branch.root.children.count) "
                + "items=\(branch.root.itemCount)")
        }
        Swift.print("ui_deep_expand_summary samples=\(samples.count) "
            + "median_ms=\(milliseconds(median(samples)))")
    }

    private static func deepestExpansionTarget(
        in root: SweepNode
    ) -> (node: SweepNode, depth: Int)? {
        var stack = root.children.reversed().map { (node: $0, depth: 1) }
        var target: (node: SweepNode, depth: Int)?
        while let (node, depth) = stack.popLast() {
            guard node.kind != .aggregate else { continue }
            if node.kind == .folder, depth >= 2, node.children.isEmpty,
               node.itemCount > 1, node.canClean,
               target.map({ depth > $0.depth }) ?? true {
                target = (node, depth)
            }
            for child in node.children.reversed() {
                stack.append((child, depth + 1))
            }
        }
        return target
    }

    private static func benchmarkUIData(_ reports: [ScanReport]) throws {
        var itemCount = 0
        for report in reports {
            let sum = itemCount.addingReportingOverflow(report.items)
            itemCount = sum.overflow ? .max : sum.partialValue
        }
        let root = SweepNode(
            id: .aggregate(parent: URL(fileURLWithPath: "/")),
            name: "startup-group", kind: .folder, usage: nil,
            isComplete: reports.allSatisfy(\.complete), itemCount: itemCount,
            children: reports.map(\.root), safety: .protectedReadOnly)
        Swift.print("ui_data_input components=\(reports.map { $0.root.name }.joined(separator: ",")) "
            + "items=\(itemCount) complete=\(root.isComplete)")

        for (name, mode) in [("owner", SweepGroupingMode.owner), ("category", .category)] {
            var samples: [UInt64] = []
            var groupCount = 0
            var memberCount = 0
            for sample in 1...3 {
                let start = DispatchTime.now().uptimeNanoseconds
                let result = SweepGrouping.compute(root: root, mode: mode)
                let elapsed = DispatchTime.now().uptimeNanoseconds - start
                samples.append(elapsed)
                groupCount = result.groups.count
                memberCount = result.groups.reduce(0) { $0 + $1.nodes.count }
                Swift.print("ui_group sample=\(sample) mode=\(name) elapsed_ms=\(milliseconds(elapsed)) "
                    + "groups=\(groupCount) members=\(memberCount) mapped_groups=\(result.map.measuredCount)")
            }
            Swift.print("ui_group_summary mode=\(name) samples=\(samples.count) "
                + "median_ms=\(milliseconds(median(samples))) groups=\(groupCount) members=\(memberCount)")
        }

        let candidates = selectableFiles(in: root, limit: selectionLimit)
        Swift.print("ui_selection_input candidate_files=\(candidates.count) limit=\(selectionLimit) "
            + "algorithm=mirrors_SweepViewModel.setSelected")
        if let node = candidates.first {
            let cycles = 1_000
            var selectSamples: [UInt64] = []
            for sample in 1...3 {
                var basket = BenchmarkBasket()
                let start = DispatchTime.now().uptimeNanoseconds
                for _ in 0..<cycles {
                    updateSelection(true, nodes: [node], basket: &basket)
                    updateSelection(false, nodes: [node], basket: &basket)
                }
                let elapsed = DispatchTime.now().uptimeNanoseconds - start
                selectSamples.append(elapsed / UInt64(cycles * 2))
                Swift.print("ui_selection_single sample=\(sample) cycles=\(cycles) "
                    + "ns_per_toggle=\(selectSamples.last!) final_selected=\(basket.paths.count)")
            }
            Swift.print("ui_selection_single_summary median_ns_per_toggle=\(median(selectSamples))")
        } else {
            Swift.print("ui_selection_single unavailable=no_selectable_file_nodes")
        }
        if !candidates.isEmpty {
            var selectSamples: [UInt64] = []
            var deselectSamples: [UInt64] = []
            for sample in 1...3 {
                var basket = BenchmarkBasket()
                let start = DispatchTime.now().uptimeNanoseconds
                updateSelection(true, nodes: candidates, basket: &basket)
                let selectedAt = DispatchTime.now().uptimeNanoseconds
                updateSelection(false, nodes: candidates, basket: &basket)
                let finishedAt = DispatchTime.now().uptimeNanoseconds
                selectSamples.append(selectedAt - start)
                deselectSamples.append(finishedAt - selectedAt)
                Swift.print("ui_selection_batch sample=\(sample) candidate_files=\(candidates.count) "
                    + "select_ms=\(milliseconds(selectSamples.last!)) "
                    + "deselect_ms=\(milliseconds(deselectSamples.last!)) final_selected=\(basket.paths.count)")
            }
            Swift.print("ui_selection_batch_summary candidate_files=\(candidates.count) "
                + "select_median_ms=\(milliseconds(median(selectSamples))) "
                + "deselect_median_ms=\(milliseconds(median(deselectSamples)))")
        } else {
            Swift.print("ui_selection_batch unavailable=no_selectable_file_nodes")
        }
        guard let dataRoot = reports.first(where: { $0.root.url?.path == dataPath })?.root else {
            throw Failure("startup-group UI data pass did not include the Data volume")
        }
        benchmarkCleanupSuggestions(in: dataRoot)
        try benchmarkDuplicateScanning()
    }

    private static func benchmarkCleanupSuggestions(in root: SweepNode) {
        let home = FileManager.default.homeDirectoryForCurrentUser
        let now = Date()
        let fileDates: @Sendable (URL) -> Date? = { url in
            var information = stat()
            let status = url.withUnsafeFileSystemRepresentation { path -> Int32 in
                guard let path else { return -1 }
                return Darwin.lstat(path, &information)
            }
            guard status == 0 else { return nil }
            return Date(
                timeIntervalSince1970: TimeInterval(information.st_mtimespec.tv_sec)
                    + TimeInterval(information.st_mtimespec.tv_nsec) / 1_000_000_000)
        }
        let isDataless: @Sendable (URL) -> Bool? = { url in
            var information = stat()
            let status = url.withUnsafeFileSystemRepresentation { path -> Int32 in
                guard let path else { return -1 }
                return Darwin.lstat(path, &information)
            }
            guard status == 0 else { return nil }
            return UInt32(information.st_flags) & UInt32(SF_DATALESS) != 0
        }

        var samples: [UInt64] = []
        Swift.print("ui_smart_clean_suggestion_begin")
        fflush(stdout)
        for sample in 1...3 {
            let start = DispatchTime.now().uptimeNanoseconds
#if SWEEP_BENCH_LEGACY_CLEANUP_ADVISOR
            let suggestions = SweepCleanupAdvisor.suggestions(
                in: root, home: home, now: now, fileDates: fileDates, isCancelled: { false })
#else
            let suggestions = SweepCleanupAdvisor.suggestions(
                in: root, home: home, now: now, fileDates: fileDates,
                isDataless: isDataless, isCancelled: { false })
#endif
            let elapsed = DispatchTime.now().uptimeNanoseconds - start
            samples.append(elapsed)
            let nodeCount = suggestions.reduce(0) { $0 + $1.nodes.count }
            let categories = suggestions.map { $0.category.rawValue }.sorted().joined(separator: ",")
            Swift.print("ui_smart_clean_suggestion sample=\(sample) elapsed_ms=\(milliseconds(elapsed)) "
                + "suggestions=\(suggestions.count) nodes=\(nodeCount) categories=\(categories)")
        }
        Swift.print("ui_smart_clean_suggestion_end")
        fflush(stdout)
        Swift.print("ui_smart_clean_suggestion_summary samples=\(samples.count) "
            + "median_ms=\(milliseconds(median(samples)))")
    }

    private static func benchmarkDuplicateScanning() throws {
        let fileManager = FileManager.default
        let root = try makeDuplicateFixture()
        var fixtureRemoved = false
        defer {
            if !fixtureRemoved { try? fileManager.removeItem(at: root) }
        }

        Swift.print("ui_duplicate_fixture files=20000 small_files=19984 duplicate_files=16 expected_groups=8 "
            + "root=\(root.path.debugDescription)")
        var samples: [UInt64] = []
        for sample in 1...3 {
            let start = DispatchTime.now().uptimeNanoseconds
            guard let report = SweepDuplicateScanner.scan(
                root: root, home: fileManager.homeDirectoryForCurrentUser,
                options: SweepDuplicateOptions(), progress: { _ in }, isCancelled: { false }) else {
                throw Failure("duplicate fixture scan was cancelled")
            }
            let elapsed = DispatchTime.now().uptimeNanoseconds - start
            guard report.filesExamined == 20_000,
                  report.candidateFiles == 16, report.groups.count == 8, !report.isTruncated else {
                throw Failure("duplicate fixture results differ from its expected 20000 files, 16 candidates and 8 groups")
            }
            samples.append(elapsed)
            Swift.print("ui_duplicate_scan sample=\(sample) elapsed_ms=\(milliseconds(elapsed)) "
                + "files_examined=\(report.filesExamined) candidates=\(report.candidateFiles) "
                + "groups=\(report.groups.count) truncated=\(report.isTruncated)")
        }
        try fileManager.removeItem(at: root)
        fixtureRemoved = true
        guard !fileManager.fileExists(atPath: root.path) else {
            throw Failure("duplicate fixture remained after cleanup")
        }
        Swift.print("ui_duplicate_fixture_cleanup=removed")
        Swift.print("ui_duplicate_scan_summary samples=\(samples.count) "
            + "median_ms=\(milliseconds(median(samples)))")
    }

    private static func makeDuplicateFixture() throws -> URL {
        let fileManager = FileManager.default
        let root = URL(
            fileURLWithPath: "/private/tmp/halcyon-SweepResume.ScanAfter-duplicates-\(UUID().uuidString)",
            isDirectory: true)
        try fileManager.createDirectory(
            at: root, withIntermediateDirectories: false, attributes: [.posixPermissions: 0o700])
        do {
            var directories: [URL] = []
            directories.reserveCapacity(100)
            for index in 0..<100 {
                let directory = root.appendingPathComponent(
                    String(format: "dir-%03d", index), isDirectory: true)
                try fileManager.createDirectory(
                    at: directory, withIntermediateDirectories: false,
                    attributes: [.posixPermissions: 0o700])
                directories.append(directory)
            }

            let smallPayload = Data(repeating: 0x5a, count: 4 * 1_024)
            for index in 0..<19_984 {
                let directory = directories[index % directories.count]
                let file = directory.appendingPathComponent(String(format: "small-%05d.bin", index))
                try smallPayload.write(to: file)
            }

            for group in 0..<8 {
                let payload = Data(repeating: UInt8(group + 1), count: 1_060_000)
                for copy in 0..<2 {
                    let directory = directories[(group * 2 + copy) % directories.count]
                    let file = directory.appendingPathComponent(
                        String(format: "duplicate-g%02d-c%d.bin", group, copy))
                    try payload.write(to: file)
                }
            }
            return root
        } catch {
            try? fileManager.removeItem(at: root)
            throw error
        }
    }

    private static func selectableFiles(in root: SweepNode, limit: Int) -> [SweepNode] {
        var nodes: [SweepNode] = []
        var stack = root.children.reversed().map { $0 }
        while let node = stack.popLast(), nodes.count < limit {
            guard node.kind != .aggregate else { continue }
            if (node.kind == .file || node.kind == .symbolicLink), node.canClean {
                nodes.append(node)
                continue
            }
            for child in node.children.reversed() { stack.append(child) }
        }
        return nodes
    }

    private static func updateSelection(
        _ selected: Bool, nodes: [SweepNode], basket: inout BenchmarkBasket
    ) {
        var updated = basket
        var changed = false
        for node in nodes {
            guard let url = node.url, node.canClean else { continue }
            if selected {
                guard updated.paths.count < selectionLimit, !updated.paths.contains(url),
                      !hasAncestor(in: updated.keys, of: url) else { continue }
                let key = pathKey(url)
                if node.kind == .folder {
                    let prefix = key.hasSuffix("/") ? key : key + "/"
                    let keys = updated.keys.filter { $0.hasPrefix(prefix) }
                    if !keys.isEmpty {
                        updated.items.removeAll { item in
                            guard keys.contains(pathKey(item.id)) else { return false }
                            updated.paths.remove(item.id)
                            return true
                        }
                        updated.keys.subtract(keys)
                    }
                }
                updated.paths.insert(url)
                updated.keys.insert(key)
                updated.items.append(BenchmarkSelectedItem(node, url: url))
            } else {
                guard updated.paths.remove(url) != nil else { continue }
                updated.keys.remove(pathKey(url))
                updated.items.removeAll { $0.id == url }
            }
            changed = true
        }
        if changed { basket = updated }
    }

    private static func pathKey(_ url: URL) -> String {
        url.standardizedFileURL.path
    }

    private static func hasAncestor(in paths: Set<String>, of url: URL) -> Bool {
        guard !paths.isEmpty else { return false }
        let path = pathKey(url)
        if path != "/", paths.contains("/") { return true }
        for boundary in path.indices.dropFirst() where path[boundary] == "/" {
            if paths.contains(String(path[..<boundary])) { return true }
        }
        return false
    }

    private static func median(_ samples: [UInt64]) -> UInt64 {
        samples.sorted()[samples.count / 2]
    }

    private static func milliseconds(_ nanoseconds: UInt64) -> String {
        String(format: "%.3f", Double(nanoseconds) / 1_000_000)
    }

    private static func posixFailure(_ code: Int32) -> POSIXError {
        POSIXError(POSIXErrorCode(rawValue: code) ?? .EIO)
    }
}
