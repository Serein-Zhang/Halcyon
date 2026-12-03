import AppKit
import Combine
import Darwin
import Foundation
import SwiftUI
import Testing

@testable import HalcyonApp
@testable import HalcyonCore
@testable import HalcyonPlatform

/// Opt-in measurement in a separate test process. No window is shown, no cleanup is invoked,
/// and the default run never touches the user's scan index. Use the same options across revisions.
@Suite(.serialized)
struct SweepPerformanceProbeTests {
    @Test(.enabled(if: ProcessInfo.processInfo.environment["HALCYON_SWEEP_PROBE"] != nil))
    @MainActor
    func measureSweepPresentation() async throws {
        let env = ProcessInfo.processInfo.environment
        let mode = try #require(env["HALCYON_SWEEP_PROBE"])
        let output = URL(filePath: try #require(env["HALCYON_SWEEP_PROBE_OUTPUT"]))
        let timeline = SweepProbeTimeline()
        defer { try? timeline.write(to: output) }
        let serviceOnly = mode == "service"
        let folder = env["HALCYON_SWEEP_PROBE_FOLDER"].map { URL(filePath: $0, directoryHint: .isDirectory) }
        let scope: SweepScope? = env["HALCYON_SWEEP_PROBE_STARTUP"] == "1" ? .startupVolume : folder.map(SweepScope.folder)
        let store = env["HALCYON_SWEEP_PROBE_INDEX"].map {
            SweepScanIndexStore(directory: URL(filePath: $0, directoryHint: .isDirectory))
        }
        let service = LiveSweepService(indexStore: store)
        let model = SweepViewModel()
        guard mode == "switch" || scope != nil else { throw SweepFailure.invalidScope }

        let surface = serviceOnly ? nil : SweepProbeSurface(model: model, service: service)
        defer { surface?.close() }
        let sampling = DispatchSource.makeTimerSource(queue: DispatchQueue(label: "sweep.probe.rss"))
        sampling.schedule(deadline: .now(), repeating: .milliseconds(40), leeway: .milliseconds(4))
        sampling.setEventHandler { @Sendable in timeline.sample() }
        sampling.resume()
        defer { sampling.cancel() }
        let heartbeat = Task { @MainActor in
            let clock = ContinuousClock()
            while !Task.isCancelled {
                let before = clock.now
                do { try await Task.sleep(for: .milliseconds(8)) } catch { return }
                timeline.recordMainGap(before.duration(to: clock.now))
                surface?.layout()
            }
        }
        defer { heartbeat.cancel() }
        try await Task.sleep(for: .milliseconds(200))
        timeline.note("begin")
        let result: SweepScanResult
        if mode == "switch" {
            let fixture = FakeSweepService()
            let seeded = Self.groupingFixture()
            fixture.scanEvents = [.finished(seeded)]
            await model.start(.startupVolume, service: fixture).value
            result = try #require(model.scanResult)
        } else if let scope, serviceOnly {
            var finished: SweepScanResult?
            for try await event in service.scan(scope) {
                switch event {
                case .progress(let progress): timeline.advance(items: progress.items)
                case .finished(let result): finished = result
                }
            }
            result = try #require(finished)
        } else if let scope {
            let progress = model.$scanProgress.sink { sample in
                if let sample { timeline.advance(items: sample.items) }
            }
            let preview = model.$scanProgress.sink { value in
                if let value, value.partialRoot != nil { timeline.preview(isCached: value.cachedAt != nil) }
            }
            await model.start(scope, service: service).value
            if env["HALCYON_SWEEP_PROBE_RESCAN"] == "1", let store {
                timeline.note("first-result")
                store.waitForPendingWrites()
                try await Task.sleep(for: .milliseconds(300))
                timeline.note("rescan")
                await model.start(scope, service: service).value
            }
            withExtendedLifetime((progress, preview)) {}
            result = try #require(model.scanResult)
        } else {
            throw SweepFailure.invalidScope
        }
        timeline.advance(items: result.root.itemCount)
        timeline.note("result")
        try await Task.sleep(for: .milliseconds(350))

        if !serviceOnly {
            timeline.measure("owner") {
                model.explorerMode = .owner
                surface?.layout()
            }
            try await Task.sleep(for: .milliseconds(900))
            timeline.measure("category") {
                model.explorerMode = .category
                surface?.layout()
            }
            try await Task.sleep(for: .milliseconds(700))
            timeline.measure("owner-cached") {
                model.explorerMode = .owner
                surface?.layout()
            }
            try await Task.sleep(for: .milliseconds(550))
            timeline.measure("space") {
                model.explorerMode = .space
                surface?.layout()
            }
            try await Task.sleep(for: .milliseconds(160))
            if let child = result.root.children.first(where: { !$0.children.isEmpty && $0.kind == .folder }) {
                timeline.measure("drill") {
                    model.drill(into: child)
                    surface?.layout()
                }
                try await Task.sleep(for: .milliseconds(160))
                if let selectable = child.children.first(where: \.canClean) {
                    timeline.measure("selection") {
                        model.setSelected(true, node: selectable)
                        surface?.layout()
                    }
                }
                try await Task.sleep(for: .milliseconds(160))
            }
        }
        timeline.note("end")
        store?.waitForPendingWrites()
        var usage = rusage()
        if getrusage(RUSAGE_SELF, &usage) == 0 { timeline.note("max-rss", value: Double(usage.ru_maxrss)) }
        try timeline.write(to: output)
    }

    private static func groupingFixture() -> SweepScanResult {
        let root = URL(filePath: "/Sweep-Probe", directoryHint: .isDirectory)
        let branches = (0..<16).map { branch in
            let url = root.appending(path: "branch-\(branch)", directoryHint: .isDirectory)
            let children = (0..<18).map { sub in
                let folder = url.appending(path: "group-\(sub)", directoryHint: .isDirectory)
                let items = (0..<15).map { item in
                    let identity = (branch * 270 + sub * 15 + item) % 1_410
                    let bytes = Int64(1 + identity) * 65_536
                    return SweepNode(
                        id: .item(folder.appending(path: "item-\(item)")), name: "位置 \(item)",
                        usage: SweepUsage(allocated: bytes, logical: bytes),
                        owner: SweepOwner(identifier: "test.probe.\(identity)", name: "Probe App \(identity)"),
                        category: identity % 2 == 0 ? .applicationData : .download, safety: .safe)
                }
                let total = items.reduce(Int64(0)) { $0 + ($1.usage?.allocated ?? 0) }
                return SweepNode(id: .item(folder), name: "下级 \(sub)", kind: .folder,
                                 usage: SweepUsage(allocated: total, logical: total),
                                 itemCount: items.count + 1, children: items, safety: .safe)
            }
            let total = children.reduce(Int64(0)) { $0 + ($1.usage?.allocated ?? 0) }
            return SweepNode(id: .item(url), name: "目录 \(branch)", kind: .folder,
                             usage: SweepUsage(allocated: total, logical: total),
                             itemCount: children.reduce(1) { $0 + $1.itemCount }, children: children, safety: .safe)
        }
        let total = branches.reduce(Int64(0)) { $0 + ($1.usage?.allocated ?? 0) }
        return SweepScanResult(id: UUID(), root: SweepNode(id: .item(root), name: "性能夹具", kind: .folder,
                               usage: SweepUsage(allocated: total, logical: total),
                               itemCount: branches.reduce(1) { $0 + $1.itemCount }, children: branches),
                               coverage: SweepScanCoverage())
    }
}

@MainActor
private final class SweepProbeSurface {
    private let hosting: NSHostingView<AnyView>
    private let window: NSWindow

    init(model: SweepViewModel, service: any SweepService) {
        _ = NSApplication.shared
        let size = NSSize(width: 1_100, height: 760)
        let root = SweepView(model: model).environment(\.sweepService, service)
        hosting = NSHostingView(rootView: AnyView(root.frame(width: size.width, height: size.height)))
        hosting.sizingOptions = []
        window = NSWindow(contentRect: NSRect(origin: .zero, size: size), styleMask: [.borderless], backing: .buffered, defer: true)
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

private final class SweepProbeTimeline: @unchecked Sendable {
    private let lock = NSLock()
    private let start = ContinuousClock.now
    private var entries: [String] = []
    private var lastPreview: Bool?
    private var items = 0

    func advance(items: Int) { lock.withLock { self.items = items } }

    func preview(isCached: Bool) {
        lock.withLock {
            guard lastPreview != isCached else { return }
            lastPreview = isCached
            append(isCached ? "preview-cached" : "preview-live")
        }
    }

    func sample() {
        var info = mach_task_basic_info()
        var count = mach_msg_type_number_t(MemoryLayout<mach_task_basic_info>.size / MemoryLayout<integer_t>.size)
        let code = withUnsafeMutablePointer(to: &info) { pointer in
            pointer.withMemoryRebound(to: integer_t.self, capacity: Int(count)) {
                task_info(mach_task_self_, task_flavor_t(MACH_TASK_BASIC_INFO), $0, &count)
            }
        }
        guard code == KERN_SUCCESS else { return }
        lock.withLock { append("rss", value: Double(info.resident_size)) }
    }

    func recordMainGap(_ duration: Duration) {
        let value = Self.milliseconds(duration)
        if value >= 12 { lock.withLock { append("main-gap", value: value) } }
    }

    func note(_ stage: String, value: Double = 0) { lock.withLock { append(stage, value: value) } }

    func measure(_ stage: String, action: () -> Void) {
        note(stage)
        let before = ContinuousClock.now
        action()
        note("action-\(stage)", value: Self.milliseconds(before.duration(to: .now)))
    }

    func write(to url: URL) throws {
        let csv = lock.withLock { "elapsed_ms,event,value,items\n" + entries.joined(separator: "\n") + "\n" }
        try csv.write(to: url, atomically: true, encoding: .utf8)
    }

    private func append(_ event: String, value: Double = 0) {
        entries.append("\(Self.milliseconds(start.duration(to: .now))),\(event),\(value),\(items)")
    }

    private static func milliseconds(_ duration: Duration) -> Double {
        let parts = duration.components
        return Double(parts.seconds) * 1_000 + Double(parts.attoseconds) / 1e15
    }
}
