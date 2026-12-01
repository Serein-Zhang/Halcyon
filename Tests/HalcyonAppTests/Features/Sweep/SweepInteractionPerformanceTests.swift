import AppKit
import Combine
import Darwin
import Foundation
import SwiftUI
import Testing

@testable import HalcyonApp
@testable import HalcyonCore
@testable import HalcyonPlatform

/// Opt-in in-process sampling with a bounded representative tree and fake services only:
/// no disk scan, cleanup, visible window, or desktop interaction is performed.
///
/// Run: `mkdir -p /tmp/halcyon-perf; lockf -k /tmp/halcyon-perf/bench.lock env HALCYON_SWEEP_INTERACTION_PROBE=1 HALCYON_SWEEP_INTERACTION_PROBE_OUTPUT=/tmp/sweep-interaction.json swift test --filter SweepInteractionPerformanceTests`
/// Repeat the command in separate processes with a distinct output path for each sample set.
@Suite(.serialized)
struct SweepInteractionPerformanceTests {
    @Test(.enabled(
        if: ProcessInfo.processInfo.environment["HALCYON_SWEEP_INTERACTION_PROBE"] == "1"
            && ProcessInfo.processInfo.environment["HALCYON_SWEEP_INTERACTION_PROBE_OUTPUT"] != nil
    ))
    @MainActor
    func measureSweepInteractions() async throws {
        let environment = ProcessInfo.processInfo.environment
        let output = URL(
            filePath: try #require(environment["HALCYON_SWEEP_INTERACTION_PROBE_OUTPUT"]),
            directoryHint: .notDirectory)
        let sampleCount = 3
        let progressEventCount = 8
        func flushMainQueue() async {
            await withCheckedContinuation { (continuation: CheckedContinuation<Void, Never>) in
                DispatchQueue.main.async { continuation.resume() }
            }
        }
        var measurements = SweepInteractionMeasurements()
        var memorySamples: [SweepInteractionMemorySample] = []
        func record(_ name: String, _ duration: Duration) {
            measurements.append(name, unit: "ms", value: Self.milliseconds(duration))
        }
        func sampleMemory(_ stage: String) {
            if let bytes = Self.residentBytes() {
                memorySamples.append(SweepInteractionMemorySample(stage: stage, bytes: bytes))
            }
        }

        let fixture = Self.representativeResult()
        let nodes = Self.flattened(fixture.root)
        let rowNodes = Self.levelWithMostChildren(in: fixture.root)
        let drillTarget = try #require(
            fixture.root.children.first { $0.kind == .folder && !$0.children.isEmpty })
        let selectableNode = try #require(fixture.root.children.first { $0.canClean })
        #expect(fixture.root.itemCount == 5_270_000)
        #expect(Self.maximumDepth(of: fixture.root) == 3)
        #expect(nodes.allSatisfy { $0.children.count <= 21 })
        sampleMemory("fixture-created")

        let mainThreadProbe = SweepInteractionMainThreadProbe()
        defer { _ = mainThreadProbe.finish() }
        for _ in 0..<sampleCount {
            let model = SweepViewModel()
            let service = SweepInteractionProgressService()
            let surface = SweepInteractionProbeSurface(model: model, service: service)
            defer { surface.close() }
            let scan = model.start(.startupVolume, service: service)
            defer {
                model.cancelScan()
                service.finish()
            }
            surface.layout()
            await flushMainQueue()

            let started = ContinuousClock.now
            service.send(.finished(fixture))
            await scan.value
            await flushMainQueue()
            surface.layout()
            surface.layout()
            let elapsed = started.duration(to: .now)
            let result = try #require(model.scanResult)
            #expect(result.id == fixture.id)
            #expect(result.root.itemCount == 5_270_000)
            record("scan_completion_to_host_layout", elapsed)
        }

        for _ in 0..<sampleCount {
            let instant = ContinuousClock.now
            let model = SweepViewModel(now: { instant })
            let service = SweepInteractionProgressService()
            let surface = SweepInteractionProbeSurface(model: model, service: service)
            defer { surface.close() }
            let (progressEvents, progressSignal) = AsyncStream<Int>.makeStream()
            var progressIterator = progressEvents.makeAsyncIterator()
            let observation = model.$scanProgress.sink { progress in
                if let progress { progressSignal.yield(progress.items) }
            }
            defer {
                observation.cancel()
                progressSignal.finish()
            }
            let scan = model.start(.startupVolume, service: service)
            defer {
                model.cancelScan()
                service.finish()
            }
            surface.layout()
            await flushMainQueue()
            let batchStart = ContinuousClock.now
            for index in 1...progressEventCount {
                let started = ContinuousClock.now
                service.send(.progress(SweepScanProgress(
                    usage: SweepUsage(allocated: Int64(index) * 1_000_000,
                                      logical: Int64(index) * 1_000_000),
                    items: index, partialRoot: fixture.root,
                    currentPath: "/probe/branch-\(index)")))
                let received = await progressIterator.next()
                await flushMainQueue()
                let layoutStart = ContinuousClock.now
                surface.layout()
                surface.layout()
                record(
                    index == 1 ? "progress_first_tree_refresh_sync_layout" : "progress_throttled_tree_sync_layout",
                    layoutStart.duration(to: .now))
                let elapsed = started.duration(to: .now)
                #expect(received == index)
                #expect(model.scanProgress?.items == index)
                let preview = try #require(model.scanPreview)
                #expect(preview.root.id == fixture.root.id)
                #expect(preview.generation == 1)
                record(
                    index == 1 ? "progress_first_tree_refresh_host_layout" : "progress_throttled_tree_host_layout",
                    elapsed)
            }
            let progressElapsed = batchStart.duration(to: .now)
            measurements.append(
                "progress_events_per_second", unit: "events/s",
                value: Double(progressEventCount) / (Self.milliseconds(progressElapsed) / 1_000))
            service.send(.finished(fixture))
            await scan.value
            #expect(model.scanResult?.id == fixture.id)
            await flushMainQueue()
            surface.layout()
            surface.layout()
            record("scan_with_progress_host_layout", batchStart.duration(to: .now))
        }

        let interactionModel = SweepViewModel()
        let displayService = FakeSweepService()
        displayService.scanEvents = [.finished(fixture)]
        await interactionModel.start(.startupVolume, service: displayService).value
        let scanResult = try #require(interactionModel.scanResult)
        sampleMemory("scan-completed")

        let surfaceStart = ContinuousClock.now
        let surface = SweepInteractionProbeSurface(model: interactionModel, service: displayService)
        defer { surface.close() }
        record("mode_cold_space_initial_layout", surfaceStart.duration(to: .now))
        sampleMemory("initial-space-layout")

        let coldGroupedModes: [(SweepViewModel.ExplorerMode, SweepGroupingMode)] = [
            (.owner, .owner),
            (.category, .category),
        ]
        for _ in 0..<sampleCount {
            for (mode, groupMode) in coldGroupedModes {
                interactionModel.groupingCache.invalidate()
                let transitionStart = ContinuousClock.now
                interactionModel.explorerMode = mode
                surface.layout()
                record("mode_cold_\(mode.rawValue)_sync_action", transitionStart.duration(to: .now))
                await flushMainQueue()
                surface.layout()
                record("mode_cold_\(mode.rawValue)_initial_layout", transitionStart.duration(to: .now))

                let groupingStart = ContinuousClock.now
                let key = SweepGroupingCache.Key(
                    scanID: scanResult.id, revision: interactionModel.resultTreeRevision, mode: groupMode)
                let groupingTask = interactionModel.groupingCache.request(
                    root: scanResult.root, scanID: scanResult.id,
                    revision: interactionModel.resultTreeRevision, mode: groupMode)
                await groupingTask?.value
                record("mode_cold_\(mode.rawValue)_to_groups_ready", transitionStart.duration(to: .now))
                record("grouping_cold_\(mode.rawValue)", groupingStart.duration(to: .now))
                #expect(interactionModel.groupingCache.result(for: key) != nil)

                let completedLayoutStart = ContinuousClock.now
                await flushMainQueue()
                surface.layout()
                surface.layout()
                record("mode_cold_\(mode.rawValue)_completed_layout", completedLayoutStart.duration(to: .now))
            }

            let spaceStart = ContinuousClock.now
            interactionModel.explorerMode = .space
            await flushMainQueue()
            surface.layout()
            surface.layout()
            record("mode_cold_space_layout", spaceStart.duration(to: .now))
        }
        sampleMemory("cold-grouping-layouts")

        for mode in [SweepGroupingMode.owner, .category] {
            _ = try await interactionModel.groupingCache.prewarm(
                root: scanResult.root, scanID: scanResult.id,
                revision: interactionModel.resultTreeRevision, mode: mode)
        }
        for _ in 0..<sampleCount {
            for mode in [SweepViewModel.ExplorerMode.owner, .category, .space] {
                let started = ContinuousClock.now
                interactionModel.explorerMode = mode
                surface.layout()
                record("mode_warm_\(mode.rawValue)_sync_action", started.duration(to: .now))
                await flushMainQueue()
                surface.layout()
                record("mode_warm_\(mode.rawValue)_layout", started.duration(to: .now))
            }
        }
        sampleMemory("warm-mode-layouts")

        let mapSize = CGSize(width: 960, height: 240)
        for mode in [SweepGroupingMode.owner, .category] {
            let key = SweepGroupingCache.Key(
                scanID: scanResult.id, revision: interactionModel.resultTreeRevision, mode: mode)
            let grouping = try #require(interactionModel.groupingCache.result(for: key))
            for _ in 0..<sampleCount {
                let layoutCache = SweepGroupingCache()
                let coldStart = ContinuousClock.now
                let coldTask = layoutCache.requestMapLayout(
                    weights: grouping.map.layoutWeights, for: key, size: mapSize)
                await coldTask?.value
                record("map_layout_cold_\(mode == .owner ? "owner" : "category")", coldStart.duration(to: .now))
                #expect(layoutCache.currentMapLayout?.count == grouping.map.layoutWeights.count)

                let warmStart = ContinuousClock.now
                let warmTask = layoutCache.requestMapLayout(
                    weights: grouping.map.layoutWeights, for: key, size: mapSize)
                await warmTask?.value
                record("map_layout_warm_\(mode == .owner ? "owner" : "category")", warmStart.duration(to: .now))
                #expect(warmTask == nil)
            }
        }
        sampleMemory("map-layouts")

        let spaceSize = CGSize(width: 690, height: 330)
        for _ in 0..<sampleCount {
            let start = ContinuousClock.now
            let snapshot = SweepMapSnapshot.make(root: scanResult.root, level: scanResult.root, size: spaceSize)
            record("space_snapshot_geometry", start.duration(to: .now))
            let first = try #require(snapshot.tiles.first)
            let point = SweepMapPointer(node: first.id, source: .pointer)
            let renderStart = ContinuousClock.now
            let renderer = ImageRenderer(content: SweepTreemapView(
                root: scanResult.root, model: interactionModel, pointer: .constant(point), snapshot: snapshot)
                .frame(width: spaceSize.width, height: spaceSize.height))
            let bitmap = try #require(renderer.nsImage)
            record("space_treemap_offscreen_raster", renderStart.duration(to: .now))
            #expect(bitmap.size == spaceSize)
        }

        for _ in 0..<sampleCount {
            let started = ContinuousClock.now
            for node in rowNodes {
                let row = SweepNodeRow(
                    node: node, model: interactionModel,
                    referenceAllocated: scanResult.root.usage?.allocated)
                let body = row.body
                withExtendedLifetime(body) {}
            }
            let elapsed = started.duration(to: .now)
            record("row_body_construction", elapsed)
            measurements.append(
                "row_body_construction_per_row", unit: "ms",
                value: Self.milliseconds(elapsed) / Double(rowNodes.count))
        }
        sampleMemory("row-construction")

        for _ in 0..<sampleCount {
            let drillStart = ContinuousClock.now
            _ = interactionModel.drill(into: drillTarget)
            record("drill_main_mutation", drillStart.duration(to: .now))
            await flushMainQueue()
            surface.layout()
            surface.layout()
            record("drill_host_layout", drillStart.duration(to: .now))
            #expect(interactionModel.currentNode?.id == drillTarget.id)

            let backStart = ContinuousClock.now
            let left = interactionModel.goBack()
            record("go_back_main_mutation", backStart.duration(to: .now))
            await flushMainQueue()
            surface.layout()
            surface.layout()
            record("go_back_host_layout", backStart.duration(to: .now))
            #expect(left == drillTarget.id)
        }

        for _ in 0..<sampleCount {
            let selectStart = ContinuousClock.now
            interactionModel.setSelected(true, node: selectableNode)
            let selectedSummary = interactionModel.selectionSummary
            let selectedItems = interactionModel.selectedItems
            record("selection_check_main_mutation_and_summary", selectStart.duration(to: .now))
            await flushMainQueue()
            surface.layout()
            surface.layout()
            record("selection_check_summary_basket_host_layout", selectStart.duration(to: .now))
            #expect(interactionModel.selectionState(for: selectableNode) == .selected)
            #expect(selectedSummary.count == 1 && selectedItems.count == 1)
            #expect(selectedItems.first?.id == selectableNode.url)

            let deselectStart = ContinuousClock.now
            interactionModel.setSelected(false, node: selectableNode)
            let clearedSummary = interactionModel.selectionSummary
            let clearedItems = interactionModel.selectedItems
            record("selection_uncheck_main_mutation_and_summary", deselectStart.duration(to: .now))
            await flushMainQueue()
            surface.layout()
            surface.layout()
            record("selection_uncheck_summary_basket_host_layout", deselectStart.duration(to: .now))
            #expect(interactionModel.selectionState(for: selectableNode) == .selectable)
            #expect(clearedSummary.count == 0 && clearedItems.isEmpty)
        }
        sampleMemory("navigation-and-selection")

        await flushMainQueue()
        let mainThreadDelays = mainThreadProbe.finish()
        #expect(!mainThreadDelays.isEmpty)
        for delay in mainThreadDelays {
            record("main_thread_dispatch_delay_proxy", delay)
        }
        let ownerGroups = try #require(interactionModel.groupingCache.result(for: SweepGroupingCache.Key(
            scanID: scanResult.id, revision: interactionModel.resultTreeRevision, mode: .owner)))
        let categoryGroups = try #require(interactionModel.groupingCache.result(for: SweepGroupingCache.Key(
            scanID: scanResult.id, revision: interactionModel.resultTreeRevision, mode: .category)))
        let groupCounts = SweepInteractionGroupCounts(
            owner: ownerGroups.groups.count, category: categoryGroups.groups.count)
        #expect(groupCounts.owner > 0 && groupCounts.category > 0)
        let report = SweepInteractionProbeReport(
            fixture: SweepInteractionFixture(
                shape: "three levels below root; up to 20 ordinary children plus an aggregate; mixed kinds, ownership, categories, protection and unreadable entries",
                materializedNodeCount: nodes.count,
                reportedItemCount: fixture.root.itemCount,
                maximumDepth: Self.maximumDepth(of: fixture.root),
                maximumChildCount: nodes.map { $0.children.count }.max() ?? 0,
                rootChildCount: fixture.root.children.count,
                aggregateNodeCount: nodes.filter { $0.kind == .aggregate }.count,
                protectedNodeCount: nodes.filter { $0.safety == .protectedReadOnly }.count,
                incompleteNodeCount: nodes.filter { !$0.isComplete }.count,
                constructedRowCount: rowNodes.count,
                ownerGroupCount: groupCounts.owner,
                categoryGroupCount: groupCounts.category),
            sampleCount: sampleCount,
            progressEventCount: progressEventCount,
            metrics: measurements.metrics,
            residentMemory: memorySamples,
            notMeasured: [
                "真实文件系统扫描与权限路径；扫描只使用受控事件流及 FakeSweepService。",
                "移动到废纸篓、不可撤销删除、撤销与任何授权确认；未调用清理接口。",
                "可见窗口呈现、WindowServer 合成及用户输入延迟；仅以未显示的离屏宿主请求布局。",
                "离屏宿主未验证 SwiftUI 异步地图快照已安装或屏幕呈现；host_layout 是事件投递、让出执行权与布局请求的墙钟代理，不是逐次主线程阻塞或可见帧完成时间。",
                "主线程队列延迟为定时投递代理，仅覆盖有采样的时段，不等同实际用户事件延迟。",
            ])
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        let data = try encoder.encode(report)
        try FileManager.default.createDirectory(
            at: output.deletingLastPathComponent(), withIntermediateDirectories: true, attributes: nil)
        try data.write(to: output, options: .atomic)
        print("SWEEP_INTERACTION_PROBE_JSON=\(output.path)")
    }

    private static func representativeResult() -> SweepScanResult {
        let rootURL = URL(filePath: "/Sweep-Probe", directoryHint: .isDirectory)
        let categories: [SweepCategory] = [
            .cache, .log, .application, .applicationData, .developerArtifact, .download, .largeFile,
        ]

        func aggregate(_ parent: URL, count: Int, bytes: Int64) -> SweepNode {
            SweepNode(
                id: .aggregate(parent: parent), name: "", kind: .aggregate,
                usage: SweepUsage(allocated: bytes, logical: bytes),
                isComplete: false, itemCount: count, category: .other, safety: .protectedReadOnly)
        }

        func folder(_ url: URL, name: String, children: [SweepNode],
                    safety: SweepSafety = .safe, isComplete: Bool = true) -> SweepNode {
            let total = children.reduce(Int64(0)) { $0 + ($1.usage?.allocated ?? 0) }
            let count = children.reduce(1) { $0 + $1.itemCount }
            return SweepNode(
                id: .item(url), name: name, kind: .folder,
                usage: SweepUsage(allocated: total, logical: total),
                isComplete: isComplete, itemCount: count, children: children,
                category: .other, safety: safety)
        }

        let branches = (0..<20).map { branch in
            let branchURL = rootURL.appending(path: "branch-\(branch)", directoryHint: .isDirectory)
            let folders = (0..<20).map { group in
                let folderURL = branchURL.appending(path: "group-\(group)", directoryHint: .isDirectory)
                let items = (0..<10).map { item in
                    let identity = (branch * 200 + group * 10 + item) % 1_410
                    let itemURL = folderURL.appending(path: "item-\(item)")
                    let kind: SweepNode.Kind
                    switch item % 6 {
                    case 0: kind = .folder
                    case 1: kind = .package
                    case 2: kind = .symbolicLink
                    case 3: kind = .unavailable
                    default: kind = .file
                    }
                    let bytes = Int64(1 + identity) * 65_536
                    let usage = kind == .unavailable ? nil : SweepUsage(allocated: bytes, logical: bytes)
                    let safety: SweepSafety = kind == .unavailable || identity.isMultiple(of: 19)
                        ? .protectedReadOnly : (identity.isMultiple(of: 7) ? .resetsApplicationState : .safe)
                    let owner = identity.isMultiple(of: 23) ? nil : SweepOwner(
                        identifier: "test.probe.\(identity)", name: "Probe App \(identity)")
                    return SweepNode(
                        id: .item(itemURL), name: "位置 \(item)", kind: kind, usage: usage,
                        isComplete: kind != .unavailable && !identity.isMultiple(of: 31),
                        owner: owner, category: categories[identity % categories.count],
                        safety: safety, isTrashOnly: safety == .safe && identity.isMultiple(of: 17))
                }
                let ordered = items.sorted { ($0.usage?.allocated ?? -1) > ($1.usage?.allocated ?? -1) }
                return folder(
                    folderURL, name: "下级 \(group)",
                    children: ordered + [aggregate(folderURL, count: 13_000, bytes: 900_000_000)],
                    isComplete: !group.isMultiple(of: 11))
            }
            let ordered = folders.sorted { ($0.usage?.allocated ?? -1) > ($1.usage?.allocated ?? -1) }
            return folder(
                branchURL, name: "目录 \(branch)",
                children: ordered + [aggregate(branchURL, count: 3_000, bytes: 4_000_000_000)],
                safety: branch.isMultiple(of: 11) ? .protectedReadOnly : .safe)
        }
        let ordered = branches.sorted { ($0.usage?.allocated ?? -1) > ($1.usage?.allocated ?? -1) }
        let remainder = 5_270_000 - ordered.reduce(1) { $0 + $1.itemCount }
        let root = folder(
            rootURL, name: "性能夹具",
            children: ordered + [aggregate(rootURL, count: remainder, bytes: 5_000_000_000)],
            safety: .protectedReadOnly, isComplete: false)
        return SweepScanResult(id: UUID(), root: root, coverage: SweepScanCoverage())
    }

    /// Depth counts edges from the root, which is depth zero.
    private static func maximumDepth(of root: SweepNode) -> Int {
        var pending = [(root, 0)]
        var maximum = 0
        while let (node, depth) = pending.popLast() {
            maximum = max(maximum, depth)
            pending.append(contentsOf: node.children.map { ($0, depth + 1) })
        }
        return maximum
    }

    private static func flattened(_ root: SweepNode) -> [SweepNode] {
        var pending = [root]
        var nodes: [SweepNode] = []
        while let node = pending.popLast() {
            nodes.append(node)
            pending.append(contentsOf: node.children)
        }
        return nodes
    }

    private static func levelWithMostChildren(in root: SweepNode) -> [SweepNode] {
        var largest = root.children
        for node in flattened(root) where node.children.count > largest.count {
            largest = node.children
        }
        return largest
    }

    private static func milliseconds(_ duration: Duration) -> Double {
        let parts = duration.components
        return Double(parts.seconds) * 1_000 + Double(parts.attoseconds) / 1e15
    }

    private static func residentBytes() -> UInt64? {
        var info = mach_task_basic_info()
        var count = mach_msg_type_number_t(
            MemoryLayout<mach_task_basic_info>.size / MemoryLayout<integer_t>.size)
        let result = withUnsafeMutablePointer(to: &info) { pointer in
            pointer.withMemoryRebound(to: integer_t.self, capacity: Int(count)) {
                task_info(mach_task_self_, task_flavor_t(MACH_TASK_BASIC_INFO), $0, &count)
            }
        }
        guard result == KERN_SUCCESS else { return nil }
        return info.resident_size
    }
}

/// A controllable scan stream with the existing fake service for all non-scan operations.
private final class SweepInteractionProgressService: SweepService, @unchecked Sendable {
    private let fake = FakeSweepService()
    private let stream: AsyncThrowingStream<SweepScanEvent, Error>
    private let continuation: AsyncThrowingStream<SweepScanEvent, Error>.Continuation

    init() {
        let (stream, continuation) = AsyncThrowingStream<SweepScanEvent, Error>.makeStream()
        self.stream = stream
        self.continuation = continuation
    }

    var availability: ModuleBackendAvailability { fake.availability }

    func scan(_ scope: SweepScope) -> AsyncThrowingStream<SweepScanEvent, Error> { stream }
    func send(_ event: SweepScanEvent) { continuation.yield(event) }
    func finish() { continuation.finish() }

    func prepareSelection(scanID: UUID, paths: Set<URL>) async throws -> SweepSelection {
        try await fake.prepareSelection(scanID: scanID, paths: paths)
    }

    func prepareDirectDeletion(_ selection: SweepSelection) async throws -> SweepConfirmation {
        try await fake.prepareDirectDeletion(selection)
    }

    func clean(_ selection: SweepSelection, using method: SweepCleanupMethod) throws -> SweepBatch {
        try fake.clean(selection, using: method)
    }

    func undo(_ receipt: SweepUndoReceipt) throws -> SweepBatch { try fake.undo(receipt) }
}

/// Queue delay is a sampling proxy, not the duration of any particular main-thread action.
private final class SweepInteractionMainThreadProbe: @unchecked Sendable {
    private let lock = NSLock()
    private let timer: DispatchSourceTimer
    private var pending = false
    private var stopped = false
    private var delays: [Duration] = []

    init() {
        timer = DispatchSource.makeTimerSource(queue: DispatchQueue(label: "sweep.interaction.heartbeat"))
        timer.schedule(deadline: .now(), repeating: .milliseconds(8), leeway: .milliseconds(1))
        timer.setEventHandler { [weak self] in self?.tick() }
        timer.resume()
    }

    private func tick() {
        let started = ContinuousClock.now
        let shouldPost = lock.withLock {
            guard !stopped, !pending else { return false }
            pending = true
            return true
        }
        guard shouldPost else { return }
        DispatchQueue.main.async { [weak self] in
            guard let self else { return }
            let delay = started.duration(to: .now)
            lock.withLock {
                pending = false
                if !stopped { delays.append(delay) }
            }
        }
    }

    func finish() -> [Duration] {
        timer.cancel()
        return lock.withLock {
            stopped = true
            return delays
        }
    }
}

@MainActor
private final class SweepInteractionProbeSurface {
    private let hosting: NSHostingView<AnyView>
    private let window: NSWindow

    init(model: SweepViewModel, service: any SweepService) {
        _ = NSApplication.shared
        let size = NSSize(width: 1_100, height: 760)
        let root = SweepView(model: model).environment(\.sweepService, service)
        hosting = NSHostingView(rootView: AnyView(root.frame(width: size.width, height: size.height)))
        hosting.sizingOptions = []
        window = NSWindow(
            contentRect: NSRect(x: -20_000, y: -20_000, width: size.width, height: size.height),
            styleMask: [.borderless], backing: .buffered, defer: true)
        window.isReleasedWhenClosed = false
        window.contentView = hosting
        hosting.frame = NSRect(origin: .zero, size: size)
        layout()
    }

    func layout() {
        hosting.layoutSubtreeIfNeeded()
        hosting.displayIfNeeded()
    }

    func close() { window.close() }
}

private struct SweepInteractionMeasurements {
    private struct Series {
        let unit: String
        var values: [Double]
    }

    private var series: [String: Series] = [:]

    mutating func append(_ name: String, unit: String, value: Double) {
        if series[name] == nil { series[name] = Series(unit: unit, values: []) }
        series[name]?.values.append(value)
    }

    var metrics: [SweepInteractionMetric] {
        series.keys.sorted().compactMap { name in
            guard let value = series[name] else { return nil }
            return SweepInteractionMetric(name: name, unit: value.unit, samples: value.values)
        }
    }
}

private struct SweepInteractionMetric: Encodable {
    let name: String
    let unit: String
    let samples: [Double]
    let minimum: Double
    let median: Double
    let maximum: Double

    init(name: String, unit: String, samples: [Double]) {
        let ordered = samples.sorted()
        self.name = name
        self.unit = unit
        self.samples = samples
        minimum = ordered.first ?? 0
        maximum = ordered.last ?? 0
        if ordered.count.isMultiple(of: 2), ordered.count >= 2 {
            median = (ordered[ordered.count / 2 - 1] + ordered[ordered.count / 2]) / 2
        } else {
            median = ordered[ordered.count / 2]
        }
    }
}

private struct SweepInteractionMemorySample: Encodable {
    let stage: String
    let bytes: UInt64
}

private struct SweepInteractionGroupCounts: Encodable {
    let owner: Int
    let category: Int
}

private struct SweepInteractionFixture: Encodable {
    let shape: String
    let materializedNodeCount: Int
    let reportedItemCount: Int
    let maximumDepth: Int
    let maximumChildCount: Int
    let rootChildCount: Int
    let aggregateNodeCount: Int
    let protectedNodeCount: Int
    let incompleteNodeCount: Int
    let constructedRowCount: Int
    let ownerGroupCount: Int
    let categoryGroupCount: Int
}

private struct SweepInteractionProbeReport: Encodable {
    let schemaVersion = 1
    let fixture: SweepInteractionFixture
    let sampleCount: Int
    let progressEventCount: Int
    let metrics: [SweepInteractionMetric]
    let residentMemory: [SweepInteractionMemorySample]
    let notMeasured: [String]
}
