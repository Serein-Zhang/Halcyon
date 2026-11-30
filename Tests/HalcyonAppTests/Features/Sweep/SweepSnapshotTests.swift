import AppKit
import Foundation
import SwiftUI
import Testing

@testable import HalcyonCore
@testable import HalcyonPlatform
@testable import HalcyonUI
@testable import HalcyonApp

@Suite(.serialized)
struct SweepSnapshotTests {
    @Test(.enabled(if: ProcessInfo.processInfo.environment["HALCYON_UI_SNAPSHOT_DIR"] != nil))
    @MainActor
    func renderSweepStates() async throws {
        let directory = URL(
            fileURLWithPath: try #require(
                ProcessInfo.processInfo.environment["HALCYON_UI_SNAPSHOT_DIR"]),
            isDirectory: true)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        _ = NSApplication.shared

        let appearances: [(name: String, appearance: NSAppearance.Name)] = [
            ("light", .aqua), ("dark", .darkAqua),
        ]
        let wideStates = [
            "idle-ready", "idle-unavailable", "scanning", "results-space", "results-drilled",
            "results-owner", "results-category", "results-drilled-deep", "cleaned-partial", "failed", "cancelled", "empty",
        ]
        let narrowStates: Set<String> = [
            "results-space", "results-drilled", "results-drilled-deep", "results-owner",
            "results-category", "cleaned-partial",
        ]

        for appearance in appearances {
            for stateName in wideStates {
                let fixture = try await Self.makeState(named: stateName)
                try Self.render(
                    SweepView(model: fixture.model), width: 900, height: 1500,
                    appearance: appearance.appearance, service: fixture.service,
                    to: directory.appendingPathComponent(
                        "sweep-\(stateName)-\(appearance.name).png"))
                await Self.finishIfNeeded(fixture)

                if narrowStates.contains(stateName) {
                    let narrow = try await Self.makeState(named: stateName)
                    try Self.render(
                        SweepView(model: narrow.model), width: 660, height: 1500,
                        appearance: appearance.appearance, service: narrow.service,
                        to: directory.appendingPathComponent(
                            "sweep-\(stateName)-\(appearance.name)-narrow.png"))
                    await Self.finishIfNeeded(narrow)
                }
            }

            let deletion = try await Self.makeDeletionPrompt()
            try Self.render(
                SweepDeletionSheet(prompt: deletion.prompt, onConfirm: {}, onCancel: {}),
                width: 440, height: 340, appearance: appearance.appearance,
                service: deletion.service,
                to: directory.appendingPathComponent("sweep-deletion-sheet-\(appearance.name).png"))
        }
    }

    /// Read-only: scans the folder in `HALCYON_SWEEP_REAL_SCAN` and renders it. Never cleans.
    @Test(.enabled(if: ProcessInfo.processInfo.environment["HALCYON_UI_SNAPSHOT_DIR"] != nil
        && ProcessInfo.processInfo.environment["HALCYON_SWEEP_REAL_SCAN"] != nil))
    @MainActor
    func renderRealScan() async throws {
        let environment = ProcessInfo.processInfo.environment
        let directory = URL(fileURLWithPath: try #require(environment["HALCYON_UI_SNAPSHOT_DIR"]), isDirectory: true)
        let folder = URL(fileURLWithPath: try #require(environment["HALCYON_SWEEP_REAL_SCAN"]), isDirectory: true)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        _ = NSApplication.shared

        let model = SweepViewModel()
        let service = LiveSweepService()
        await model.start(.folder(folder), service: service).value
        guard case .finished(let result) = model.phase else {
            Issue.record("真实拂尘扫描未完成：\(model.phase)")
            return
        }
        let largestFolder = result.root.children
            .filter(\.isDrillable)
            .max { ($0.allocated ?? 0) < ($1.allocated ?? 0) }

        for (name, appearance) in [("light", NSAppearance.Name.aqua), ("dark", .darkAqua)] {
            for (mode, explorerMode) in [
                ("space", SweepViewModel.ExplorerMode.space), ("owner", .owner), ("category", .category),
            ] {
                model.explorerMode = explorerMode
                try Self.render(
                    SweepView(model: model), width: 900, height: 1500, appearance: appearance,
                    service: service, to: directory.appendingPathComponent("sweep-real-\(mode)-\(name).png"))
            }
            model.explorerMode = .space
            try Self.render(
                SweepView(model: model), width: 660, height: 1500, appearance: appearance,
                service: service, to: directory.appendingPathComponent("sweep-real-space-\(name)-narrow.png"))
            if let largestFolder {
                model.drill(into: largestFolder)
                try Self.render(
                    SweepView(model: model), width: 900, height: 1500, appearance: appearance,
                    service: service, to: directory.appendingPathComponent("sweep-real-drilled-\(name).png"))
                model.go(toDepth: -1)
            }
        }
    }

    @MainActor
    private static func makeState(named name: String) async throws -> RenderFixture {
        let model = SweepViewModel()
        if name == "idle-unavailable" {
            return RenderFixture(model: model, service: UnavailableSweepService())
        }

        let service = FakeSweepService()
        switch name {
        case "idle-ready":
            return RenderFixture(model: model, service: service)
        case "scanning", "cancelled":
            service.holdsScanOpen = true
            service.scanEvents = [.progress(SweepFixtures.progress)]
            let task = model.start(.startupVolume, service: service)
            for _ in 0..<10_000 where model.scanProgress == nil {
                await Task.yield()
            }
            #expect(model.scanProgress != nil)
            if name == "cancelled" {
                model.cancelScan()
                service.finishScan()
                await task.value
                return RenderFixture(model: model, service: service)
            }
            return RenderFixture(model: model, service: service, scanTask: task, fakeService: service)
        case "failed":
            service.scanEvents = [.progress(SweepFixtures.progress)]
            service.scanFailure = SweepFailure.invalidScope
            let task = model.start(.startupVolume, service: service)
            await task.value
            return RenderFixture(model: model, service: service)
        case "results-space", "results-drilled", "results-owner", "results-category", "results-drilled-deep", "cleaned-partial", "empty":
            var result = SweepFixtures.realisticResult()
            service.root = result.root
            if name == "empty" {
                let root = result.root
                let emptyRoot = SweepNode(
                    id: root.id, name: root.name, kind: root.kind, usage: root.usage,
                    isComplete: root.isComplete, itemCount: root.itemCount, children: [],
                    owner: root.owner, category: root.category, safety: root.safety)
                result = SweepScanResult(
                    id: result.id, root: emptyRoot,
                    coverage: SweepScanCoverage(permissionDenied: 3))
            }
            service.scanEvents = [.progress(SweepFixtures.progress), .finished(result)]
            let task = model.start(.startupVolume, service: service)
            await task.value

            switch name {
            case "results-owner": model.explorerMode = .owner
            case "results-category": model.explorerMode = .category
            case "results-drilled":
                Self.drillToLibrary(model, root: result.root)
                Self.select(
                    [
                        "Users/serein/Library/Developer",
                        "Users/serein/Library/Containers/com.docker.docker",
                        "Users/serein/Library/Application Support/Slack",
                    ], model: model, root: result.root)
            case "results-drilled-deep":
                Self.drillToLibrary(model, root: result.root)
                if let caches = SweepFixtures.node("Users/serein/Library/Caches", in: result.root) {
                    model.drill(into: caches)
                }
                Self.select(
                    [
                        "Users/serein/Library/Caches/Homebrew",
                        "Users/serein/Library/Caches/pip",
                        "Users/serein/Library/Caches/Yarn",
                    ], model: model, root: result.root)
            case "cleaned-partial":
                Self.drillToLibrary(model, root: result.root)
                let partialURL = SweepFixtures.url("Users/serein/Library/Developer")
                let changedURL = SweepFixtures.url("Users/serein/Library/Caches")
                Self.select(
                    [
                        "Users/serein/Library/Developer",
                        "Users/serein/Library/Caches",
                        "Users/serein/Library/Application Support/Slack",
                        "Users/serein/Library/Containers/com.docker.docker",
                    ], model: model, root: result.root)
                service.cleanOutcomes = { url in
                    if url == partialURL {
                        return .failed(.partialRemoval(recoveryLocation: SweepFixtures.url(".build/recovery/DerivedData")))
                    }
                    if url == changedURL { return .failed(.changedSinceScan) }
                    return .trashed
                }
                await model.moveSelectionToTrash(using: service)
            default:
                break
            }
            return RenderFixture(model: model, service: service)
        default:
            Issue.record("未知快照状态：\(name)")
            return RenderFixture(model: model, service: service)
        }
    }

    @MainActor
    private static func makeDeletionPrompt() async throws -> (prompt: SweepViewModel.DirectDeletionPrompt, service: FakeSweepService) {
        let model = SweepViewModel()
        let service = FakeSweepService()
        let result = SweepFixtures.realisticResult()
        service.root = result.root
        service.scanEvents = [.progress(SweepFixtures.progress), .finished(result)]
        let task = model.start(.startupVolume, service: service)
        await task.value
        drillToLibrary(model, root: result.root)
        select(
            [
                "Users/serein/Library/Developer",
                "Users/serein/Library/Caches",
                "Users/serein/Library/Application Support/Slack",
                "Users/serein/Library/Containers/com.docker.docker",
                "Users/serein/Library/Group Containers",
            ], model: model, root: result.root)
        await model.requestDirectDeletion(using: service)
        return (try #require(model.pendingDirectDeletion), service)
    }

    @MainActor
    private static func drillToLibrary(_ model: SweepViewModel, root: SweepNode) {
        for path in ["Users", "Users/serein", "Users/serein/Library"] {
            guard let node = SweepFixtures.node(path, in: root) else {
                Issue.record("夹具缺少下钻路径：\(path)")
                return
            }
            model.drill(into: node)
            #expect(model.currentNode?.id == node.id, "下钻失败：\(path)")
        }
    }

    @MainActor
    private static func select(_ paths: [String], model: SweepViewModel, root: SweepNode) {
        for path in paths {
            guard let node = SweepFixtures.node(path, in: root) else {
                Issue.record("夹具缺少选择项：\(path)")
                continue
            }
            model.setSelected(true, node: node)
        }
    }

    @MainActor
    private static func finishIfNeeded(_ fixture: RenderFixture) async {
        guard let task = fixture.scanTask else { return }
        fixture.model.cancelScan()
        fixture.fakeService?.finishScan()
        await task.value
    }

    @MainActor
    private static func render<Content: View>(
        _ view: Content, width: CGFloat, height: CGFloat?, appearance: NSAppearance.Name,
        service: any SweepService, to url: URL
    ) throws {
        let colorScheme: ColorScheme = appearance == .darkAqua ? .dark : .light
        let rootView = view
            .font(DesignTokens.TypeSize.bodyFont)
            .environment(\.colorScheme, colorScheme)
            .environment(\.sweepService, service)
            .frame(width: width, height: height, alignment: .topLeading)
            .background(DesignTokens.Colors.canvas)
        let hosting = NSHostingView(rootView: rootView)
        hosting.sizingOptions = []
        hosting.wantsLayer = true
        let targetHeight = height ?? hosting.fittingSize.height
        let target = NSSize(width: width, height: max(targetHeight, 1))
        hosting.frame = NSRect(origin: .zero, size: target)
        let window = NSWindow(
            contentRect: NSRect(origin: .zero, size: target), styleMask: [.borderless],
            backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        window.appearance = NSAppearance(named: appearance)
        window.contentView = hosting
        window.setContentSize(target)
        hosting.frame = NSRect(origin: .zero, size: target)
        defer {
            window.orderOut(nil)
            window.close()
        }
        hosting.layoutSubtreeIfNeeded()
        RunLoop.main.run(until: Date().addingTimeInterval(0.4))
        hosting.layoutSubtreeIfNeeded()
        let bitmap = try #require(
            NSBitmapImageRep(
                bitmapDataPlanes: nil, pixelsWide: Int(target.width * 2),
                pixelsHigh: Int(target.height * 2), bitsPerSample: 8, samplesPerPixel: 4,
                hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB, bytesPerRow: 0,
                bitsPerPixel: 0))
        bitmap.size = target
        hosting.cacheDisplay(in: hosting.bounds, to: bitmap)
        let data = try #require(bitmap.representation(using: .png, properties: [:]))
        try data.write(to: url)
    }
}

@MainActor
private struct RenderFixture {
    let model: SweepViewModel
    let service: any SweepService
    let scanTask: Task<Void, Never>?
    let fakeService: FakeSweepService?

    init(
        model: SweepViewModel, service: any SweepService,
        scanTask: Task<Void, Never>? = nil, fakeService: FakeSweepService? = nil
    ) {
        self.model = model
        self.service = service
        self.scanTask = scanTask
        self.fakeService = fakeService
    }
}
