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
        try await SweepSnapshotRenderIsolation.withLock {
        let directory = URL(
            fileURLWithPath: try #require(
                ProcessInfo.processInfo.environment["HALCYON_UI_SNAPSHOT_DIR"]),
            isDirectory: true)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        _ = NSApplication.shared

        if try SnapshotLanguage.requested() == .english {
            let one = 1
            let two = 2
            #expect(String(localized: "\(one) 处位置", locale: SweepFormat.pluralLocale()) == "1 location")
            #expect(String(localized: "\(two) 处位置", locale: SweepFormat.pluralLocale()) == "2 locations")
        }

        let appearances: [(name: String, appearance: NSAppearance.Name)] = [
            ("light", .aqua), ("dark", .darkAqua),
        ]
        let wideStates = [
            "idle-ready", "idle-unavailable", "scanning", "scanning-preview", "scanning-browse", "scanning-cached",
            "junk-results",
            "results-space", "results-drilled", "results-owner", "results-category", "results-drilled-deep",
            "results-trash-only", "results-running",
            "cleaned-partial", "failed", "cancelled", "empty",
            "results-permission", "folder-clutter", "empty-folder",
        ]
        let narrowStates: Set<String> = [
            "scanning-preview", "scanning-browse", "scanning-cached", "junk-results",
            "results-space", "results-drilled", "results-drilled-deep", "results-owner",
            "results-category", "cleaned-partial", "folder-clutter",
        ]

        for appearance in appearances {
            for stateName in wideStates {
                let fixture = try await Self.makeState(named: stateName)
                try Self.render(
                    Self.snapshotView(named: stateName, model: fixture.model),
                    width: 900, height: 1500, appearance: appearance.appearance,
                    service: fixture.service,
                    to: directory.appendingPathComponent("sweep-\(stateName)-\(appearance.name).png"))
                await Self.finishIfNeeded(fixture)

                if narrowStates.contains(stateName) {
                    let narrow = try await Self.makeState(named: stateName)
                    try Self.render(
                        Self.snapshotView(named: stateName, model: narrow.model),
                        width: 660, height: 1500, appearance: appearance.appearance,
                        service: narrow.service,
                        to: directory.appendingPathComponent("sweep-\(stateName)-\(appearance.name)-narrow.png"))
                    await Self.finishIfNeeded(narrow)
                }
            }

            let deletion = try await Self.makeDeletionPrompt()
            try Self.render(
                SweepDeletionSheet(prompt: deletion.prompt, onConfirm: {}, onCancel: {}),
                width: 440, height: 520, appearance: appearance.appearance,
                service: deletion.service,
                to: directory.appendingPathComponent("sweep-deletion-sheet-\(appearance.name).png"))

            // The map and the list sharing one keyboard pointer: focus ring, tooltip and row highlight.
            let drilled = try await Self.makeState(named: "results-drilled")
            let drilledRoot = try #require(drilled.model.scanResult?.root)
            for (suffix, path) in [
                ("folder", "Users/serein/Library/Containers"), ("protected", "Users/serein/Library/Mail"),
                ("resets", "Users/serein/Library/Group Containers"),
            ] {
                let node = try #require(SweepFixtures.node(path, in: drilledRoot))
                try Self.render(
                    Self.pointedExplorer(drilled.model, root: drilledRoot, pointer: SweepMapPointer(node: node.id, source: .keyboard)),
                    width: 900, height: 470, appearance: appearance.appearance, service: drilled.service,
                    to: directory.appendingPathComponent("sweep-pointer-\(suffix)-\(appearance.name).png"))
            }
            let developer = try #require(SweepFixtures.node("Users/serein/Library/Developer", in: drilledRoot))
            let derived = try #require(
                SweepFixtures.node("Users/serein/Library/Developer/Xcode/DerivedData", in: drilledRoot))
            #expect(drilled.model.selectionState(for: derived) == .coveredByAncestor)
            try Self.render(
                Self.pointedExplorer(
                    drilled.model, root: drilledRoot,
                    pointer: SweepMapPointer(node: developer.id, child: derived.id, source: .keyboard)),
                width: 900, height: 470, appearance: appearance.appearance, service: drilled.service,
                to: directory.appendingPathComponent("sweep-pointer-covered-\(appearance.name).png"))
            let clutter = try await Self.makeState(named: "folder-clutter")
            let clutterRoot = try #require(clutter.model.scanResult?.root)
            try Self.render(
                Self.pointedExplorer(
                    clutter.model, root: clutterRoot,
                    pointer: SweepMapPointer(node: .aggregate(parent: SweepFixtures.clutteredDownloadsFolder), source: .keyboard)),
                width: 900, height: 470, appearance: appearance.appearance, service: clutter.service,
                to: directory.appendingPathComponent("sweep-pointer-rest-\(appearance.name).png"))
            let running = try await Self.makeState(named: "results-running")
            let runningRoot = try #require(running.model.scanResult?.root)
            let wechat = try #require(
                SweepFixtures.node("Users/serein/Library/Application Support/WeChat", in: runningRoot))
            try Self.render(
                Self.pointedExplorer(
                    running.model, root: runningRoot,
                    pointer: SweepMapPointer(node: wechat.id, source: .keyboard)),
                width: 900, height: 470, appearance: appearance.appearance, service: running.service,
                to: directory.appendingPathComponent("sweep-pointer-running-\(appearance.name).png"))
        }

        for (name, appearance) in [
            ("hc-light", NSAppearance.Name.accessibilityHighContrastAqua),
            ("hc-dark", .accessibilityHighContrastDarkAqua),
        ] {
            for stateName in [
                "results-drilled", "folder-clutter", "scanning-preview", "scanning-cached",
                "results-trash-only", "results-running",
            ] {
                let fixture = try await Self.makeState(named: stateName)
                try Self.render(
                    Self.snapshotView(named: stateName, model: fixture.model),
                    width: 900, height: 1500, appearance: appearance,
                    service: fixture.service,
                    to: directory.appendingPathComponent("sweep-\(stateName)-\(name).png"))
                if narrowStates.contains(stateName) {
                    let narrow = try await Self.makeState(named: stateName)
                    try Self.render(
                        Self.snapshotView(named: stateName, model: narrow.model),
                        width: 660, height: 1500, appearance: appearance,
                        service: narrow.service,
                        to: directory.appendingPathComponent("sweep-\(stateName)-\(name)-narrow.png"))
                    await Self.finishIfNeeded(narrow)
                }
                await Self.finishIfNeeded(fixture)
            }

            let deletion = try await Self.makeDeletionPrompt()
            try Self.render(
                SweepDeletionSheet(prompt: deletion.prompt, onConfirm: {}, onCancel: {}),
                width: 440, height: 520, appearance: appearance, service: deletion.service,
                to: directory.appendingPathComponent("sweep-deletion-sheet-\(name).png"))

            let running = try await Self.makeState(named: "results-running")
            let runningRoot = try #require(running.model.scanResult?.root)
            let wechat = try #require(
                SweepFixtures.node("Users/serein/Library/Application Support/WeChat", in: runningRoot))
            try Self.render(
                Self.pointedExplorer(
                    running.model, root: runningRoot,
                    pointer: SweepMapPointer(node: wechat.id, source: .keyboard)),
                width: 900, height: 470, appearance: appearance, service: running.service,
                to: directory.appendingPathComponent("sweep-pointer-running-\(name).png"))
        }
        }
    }

    /// The expansion and map-only aggregate states can be rendered without the full snapshot batch.
    @Test(.enabled(if: ProcessInfo.processInfo.environment["HALCYON_SWEEP_SPECIAL_SNAPSHOT_DIR"] != nil))
    @MainActor
    func renderSpecialSweepStates() async throws {
        try await SweepSnapshotRenderIsolation.withLock {
            let environment = ProcessInfo.processInfo.environment
            let directory = URL(
                fileURLWithPath: try #require(environment["HALCYON_SWEEP_SPECIAL_SNAPSHOT_DIR"]),
                isDirectory: true)
            try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)

            let availableStates = [
                "directory-expanding", "directory-expansion-failed", "other-aggregate-explanation",
                "folder-selection-failed", "scan-permission-denied", "direct-deletion-partial",
                "undo-item-gone",
            ]
            let requestedStates = environment["HALCYON_SWEEP_SPECIAL_SNAPSHOT_STATES"].map {
                Set($0.split(separator: ",").map {
                    String($0).trimmingCharacters(in: .whitespacesAndNewlines)
                })
            } ?? Set(availableStates)
            let unknownStates = requestedStates.subtracting(availableStates)
            #expect(unknownStates.isEmpty, "未知快照状态：\(unknownStates.sorted())")
            let stateNames = availableStates.filter(requestedStates.contains)
            #expect(!stateNames.isEmpty, "至少选择一个快照状态")

            let appearances: [(name: String, appearance: NSAppearance.Name)] = [
                ("light", .aqua), ("dark", .darkAqua),
            ]
            for language in SnapshotLanguage.allCases {
                let languageSuffix = language.rawValue == "en" ? "-en" : ""
                try await language.rendering {
                    for appearance in appearances {
                        for stateName in stateNames {
                            if stateName == "other-aggregate-explanation" {
                                let level = SweepFixtures.clutteredDownloadsResult().root
                                let layout = SweepMapCompaction.layout(
                                    for: level, in: CGSize(width: 280, height: 200))
                                let rest = try #require(layout.rest)
                                let selectionState: SweepViewModel.NodeSelectionState =
                                    .unavailable(.aggregate)
                                let scannerSummary = try #require(
                                    level.children.first { $0.kind == .aggregate })
                                let aggregates = [scannerSummary, rest]
                                let tooltip = VStack(
                                    alignment: .leading, spacing: DesignTokens.Spacing.x2
                                ) {
                                    ForEach(aggregates.indices, id: \.self) { index in
                                        let node = aggregates[index]
                                        SweepMapTooltip(
                                            node: node, color: DesignTokens.Colors.textTertiary,
                                            referenceAllocated: level.allocated,
                                            selectionState: selectionState,
                                            explanation: SweepSelectionExplanation.reason(
                                                for: node, state: selectionState))
                                    }
                                }
                                .frame(width: 300)
                                .padding(DesignTokens.Spacing.x3)
                                try Self.render(
                                    tooltip, width: 340, height: 460,
                                    appearance: appearance.appearance,
                                    service: FakeSweepService(),
                                    to: directory.appendingPathComponent(
                                        "sweep-\(stateName)\(languageSuffix)-\(appearance.name).png"))
                                continue
                            }

                            let fixture = try await Self.makeState(named: stateName)
                            try Self.render(
                                Self.snapshotView(named: stateName, model: fixture.model),
                                width: 900, height: 1500, appearance: appearance.appearance,
                                service: fixture.service,
                                to: directory.appendingPathComponent(
                                    "sweep-\(stateName)\(languageSuffix)-\(appearance.name).png"))
                            await Self.finishIfNeeded(fixture)
                        }
                    }
                }
            }
        }
    }

    /// The browse workspace on its own: finished results in every explorer mode, both widths,
    /// light and dark, Chinese and English, plus a keyboard-pointed map. Writes into
    /// `HALCYON_SWEEP_BROWSE_SNAPSHOT_DIR/<language>/`.
    @Test(.enabled(if: ProcessInfo.processInfo.environment["HALCYON_SWEEP_BROWSE_SNAPSHOT_DIR"] != nil))
    @MainActor
    func renderBrowseShowcase() async throws {
        try await SweepSnapshotRenderIsolation.withLock {
        let base = URL(
            fileURLWithPath: try #require(
                ProcessInfo.processInfo.environment["HALCYON_SWEEP_BROWSE_SNAPSHOT_DIR"]),
            isDirectory: true)
        _ = NSApplication.shared
        let states = ["results-space", "results-drilled", "results-owner", "results-category"]
        for language in SnapshotLanguage.allCases {
            let directory = base.appendingPathComponent(language.rawValue, isDirectory: true)
            try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
            try await language.rendering {
                for (name, appearance) in [("light", NSAppearance.Name.aqua), ("dark", .darkAqua)] {
                    for stateName in states {
                        for (suffix, width) in [("", CGFloat(900)), ("-narrow", 660)] {
                            let fixture = try await Self.makeState(named: stateName)
                            try await Self.renderSettled(
                                Self.snapshotView(named: stateName, model: fixture.model),
                                width: width,
                                height: 1_500,
                                appearance: appearance,
                                service: fixture.service,
                                to: directory.appendingPathComponent("browse-\(stateName)-\(name)\(suffix).png"))
                            await Self.finishIfNeeded(fixture)
                        }
                    }
                    let drilled = try await Self.makeState(named: "results-drilled")
                    let root = try #require(drilled.model.scanResult?.root)
                    let node = try #require(SweepFixtures.node("Users/serein/Library/Containers", in: root))
                    try await Self.renderSettled(
                        Self.pointedExplorer(
                            drilled.model, root: root, pointer: SweepMapPointer(node: node.id, source: .keyboard)),
                        width: 900, height: 470, appearance: appearance, service: drilled.service,
                        to: directory.appendingPathComponent("browse-pointer-\(name).png"))
                }
            }
        }
        }
    }


    /// The wide explorer's map and list with a pointer held fixed, laid out as the page lays them.
    @MainActor
    private static func pointedExplorer(
        _ model: SweepViewModel, root: SweepNode, pointer: SweepMapPointer
    ) -> some View {
        let level = model.currentNode ?? root
        let mapSize = CGSize(width: 504, height: 400)
        let snapshot = SweepMapSnapshot.make(
            root: root, level: level, size: mapSize, path: model.path)
        return HStack(alignment: .top, spacing: DesignTokens.Spacing.x3) {
            SweepTreemapView(
                root: root, model: model, pointer: .constant(pointer),
                allowsNavigation: true, allowsSelection: true)
                .frame(width: mapSize.width, height: mapSize.height)
            SweepLevelList(
                level: level, layout: snapshot.levelLayout, model: model, hues: snapshot.hues,
                largestShare: snapshot.largestVisibleShare, snapshotKey: snapshot.key,
                pointer: .constant(pointer), revealRestRequest: 0, isCompact: true,
                allowsNavigation: true, allowsSelection: true)
                .frame(width: 300, height: mapSize.height)
        }
        .padding(DesignTokens.Spacing.cardPadding)
        .background(DesignTokens.Colors.surface, in: RoundedRectangle(cornerRadius: DesignTokens.Corner.card))
        .padding(.horizontal, DesignTokens.Spacing.pagePadding)
        .padding(.vertical, DesignTokens.Spacing.x4)
    }
    @MainActor
    private static func snapshotView(named stateName: String, model: SweepViewModel) -> AnyView {
        if stateName == "folder-selection-failed" {
            return AnyView(
                SweepNoticeBanner(
                    message: CocoaError(.fileReadNoPermission).localizedDescription,
                    onDismiss: {}))
        }
        if stateName == "scanning-cached" {
            return AnyView(SweepView(model: model).environment(\.locale, Locale(identifier: "zh-Hans")))
        }
        return AnyView(SweepView(model: model))
    }


    /// Read-only: scans the folder in `HALCYON_SWEEP_REAL_SCAN` and renders it. Never cleans.
    @Test(.enabled(if: ProcessInfo.processInfo.environment["HALCYON_UI_SNAPSHOT_DIR"] != nil
        && ProcessInfo.processInfo.environment["HALCYON_SWEEP_REAL_SCAN"] != nil))
    @MainActor
    func renderRealScan() async throws {
        try await SweepSnapshotRenderIsolation.withLock {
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
    }

    @MainActor
    private static func makeState(named name: String) async throws -> RenderFixture {
        let model = SweepViewModel()
        if name == "idle-unavailable" {
            return RenderFixture(model: model, service: UnavailableSweepService())
        }

        let service = FakeSweepService()
        switch name {
        case "idle-ready", "folder-selection-failed":
            return RenderFixture(model: model, service: service)
        case "scanning", "scanning-preview", "scanning-browse", "scanning-cached", "cancelled":
            service.holdsScanOpen = true
            let fullRoot = SweepFixtures.realisticResult().root
            service.root = fullRoot
            let progress: SweepScanProgress
            switch name {
            case "scanning-preview", "scanning-browse":
                progress = SweepScanProgress(
                    usage: SweepUsage(allocated: 71_000_000_000, logical: 74_000_000_000),
                    items: 3_240, partialRoot: Self.scanningTree(fullRoot),
                    currentPath: "/Users/serein/Library/Developer/Xcode/DerivedData/Halcyon-41vazwkfbv/Build/Intermediates.noindex")
            case "scanning-cached":
                service.supportsScanIndex = true
                progress = SweepScanProgress(
                    usage: SweepUsage(allocated: 530_000_000_000, logical: 580_000_000_000),
                    items: 24_000, partialRoot: fullRoot,
                    cachedAt: Date(timeIntervalSince1970: 1_795_944_600),
                    currentPath: "/Users/serein/Library/Developer/Xcode/DerivedData/Halcyon-41vazwkfbv/Build/Intermediates.noindex")
            default:
                progress = SweepFixtures.progress
            }
            service.scanEvents = [.progress(progress)]
            let task = model.start(.startupVolume, service: service)
            for _ in 0..<10_000 where model.scanProgress == nil {
                await Task.yield()
            }
            #expect(model.scanProgress != nil)
            if name == "scanning-browse", let root = model.scanRoot {
                drillToLibrary(model, root: root)
            }
            if name == "cancelled" {
                model.cancelScan()
                service.finishScan()
                await task.value
                return RenderFixture(model: model, service: service)
            }
            return RenderFixture(model: model, service: service, scanTask: task, fakeService: service)
        case "junk-results":
            let browseResult = Self.suggestionsResult()
            service.root = browseResult.root
            service.scanEvents = [.finished(browseResult)]
            await model.start(.folder(try #require(browseResult.root.url)), service: service).value

            let junkResult = SweepJunkFixtures.result([
                SweepJunkFixtures.item(
                    "Chrome Code Cache",
                    url: URL(fileURLWithPath: "/Users/serein/Library/Caches/Google Chrome/Code Cache"),
                    allocated: 612_000_000),
                SweepJunkFixtures.item(
                    "Chrome GPU Cache",
                    url: URL(fileURLWithPath: "/Users/serein/Library/Caches/Google Chrome/GPUCache"),
                    allocated: 186_000_000),
            ])
            service.junkScanStream = SweepJunkFixtures.scanStream(for: junkResult)
            model.features.junk.startScan(using: service)
            await waitForJunkPhase(model.features.junk, .ready)
            model.features.junk.expandedCategories = [.userCaches]
            model.workspace = .junk
            return RenderFixture(model: model, service: service)
        case "failed", "scan-permission-denied":
            service.scanEvents = [.progress(SweepFixtures.progress)]
            service.scanFailure = name == "failed"
                ? SweepFailure.invalidScope : SweepFailure.permissionDenied
            let task = model.start(.startupVolume, service: service)
            await task.value
            return RenderFixture(model: model, service: service)
        case "results-space", "results-drilled", "results-owner", "results-category", "results-drilled-deep",
             "results-trash-only", "results-running", "cleaned-partial", "direct-deletion-partial",
             "undo-item-gone", "empty":
            var result = SweepFixtures.realisticResult(
                markSlackTrashOnly: name == "results-trash-only",
                markWeChatRunning: name == "results-running")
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
            case "results-trash-only":
                Self.drillToLibrary(model, root: result.root)
                Self.select(
                    [
                        "Users/serein/Library/Application Support/Slack",
                        "Users/serein/Library/Caches/Homebrew",
                    ], model: model, root: result.root)
            case "results-running":
                Self.drillToLibrary(model, root: result.root)
                if let support = SweepFixtures.node(
                    "Users/serein/Library/Application Support", in: result.root)
                {
                    model.drill(into: support)
                } else {
                    Issue.record("夹具缺少正在使用应用数据路径")
                }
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
            case "direct-deletion-partial":
                Self.drillToLibrary(model, root: result.root)
                let partialURL = SweepFixtures.url("Users/serein/Library/Caches/Google")
                Self.select(
                    [
                        "Users/serein/Library/Caches/Google",
                        "Users/serein/Library/Caches/com.spotify.client",
                        "Users/serein/Library/Caches/Homebrew",
                    ], model: model, root: result.root)
                service.cleanOutcomes = { url in
                    if url == partialURL {
                        return .failed(
                            .partialRemoval(
                                recoveryLocation: SweepFixtures.url(".build/recovery/DerivedData")))
                    }
                    return .deleted
                }
                service.partialDeletedCounts = { url in
                    url == partialURL ? 12 : nil
                }
                await model.requestDirectDeletion(using: service)
                if let task = model.confirmDirectDeletion(using: service) {
                    await task.value
                } else {
                    Issue.record("未能创建直接删除部分完成的结果卡")
                }
            case "undo-item-gone":
                Self.drillToLibrary(model, root: result.root)
                Self.select(
                    ["Users/serein/Library/Caches/Homebrew"], model: model, root: result.root)
                await model.moveSelectionToTrash(using: service)
                service.undoOutcome = .failed(.trashItemGone)
                await model.undo(using: service)
            default:
                break
            }
            if name == "results-owner" || name == "results-category" {
                let mode: SweepGroupingMode = name == "results-owner" ? .owner : .category
                try await model.groupingCache.prewarm(
                    root: result.root, scanID: result.id, revision: model.resultTreeRevision, mode: mode)
            }
            return RenderFixture(model: model, service: service)
        case "results-permission":
            let result = SweepFixtures.permissionLimitedResult()
            service.root = result.root
            service.scanEvents = [.progress(SweepFixtures.progress), .finished(result)]
            await model.start(.startupVolume, service: service).value
            return RenderFixture(model: model, service: service)
        case "folder-clutter":
            let result = SweepFixtures.clutteredDownloadsResult()
            service.root = result.root
            service.scanEvents = [.finished(result)]
            await model.start(.folder(SweepFixtures.clutteredDownloadsFolder), service: service).value
            for name in ["Docker.dmg", "WeChatMac.dmg", "截屏 2026-11-03 10.43.21.png"] {
                if let node = result.root.children.first(where: { $0.name == name }) {
                    model.setSelected(true, node: node)
                }
            }
            return RenderFixture(model: model, service: service)
        case "empty-folder":
            let result = SweepFixtures.emptyFolderResult()
            service.scanEvents = [.finished(result)]
            await model.start(.folder(result.root.url ?? SweepFixtures.clutteredDownloadsFolder), service: service).value
            return RenderFixture(model: model, service: service)
        case "directory-expanding", "directory-expansion-failed":
            return try await Self.makeDirectoryExpansionState(named: name)
        default:
            Issue.record("未知快照状态：\(name)")
            return RenderFixture(model: model, service: service)
        }
    }

    @MainActor
    private static func makeDirectoryExpansionState(named name: String) async throws -> RenderFixture {
        let targetPath = "Users/serein/Library/Developer"
        let targetURL = SweepFixtures.url(targetPath)
        let model = SweepViewModel()
        let service = FakeSweepService()
        let fullResult = SweepFixtures.realisticResult()
        let initialResult = SweepScanResult(
            id: fullResult.id,
            root: Self.replacingChildren(in: fullResult.root, at: targetURL),
            coverage: fullResult.coverage)
        service.root = initialResult.root
        service.scanEvents = [.finished(initialResult)]
        await model.start(.startupVolume, service: service).value

        Self.drillToLibrary(model, root: initialResult.root)
        let directory = try #require(SweepFixtures.node(targetPath, in: initialResult.root))
        #expect(directory.children.isEmpty, "展开夹具的目标目录应尚未加载")
        let expandedBranch = try #require(SweepFixtures.node(targetPath, in: fullResult.root))
        let branchResult = SweepScanResult(
            id: fullResult.id, root: expandedBranch, coverage: fullResult.coverage)

        switch name {
        case "directory-expanding":
            let (started, startedContinuation) = AsyncStream<Void>.makeStream()
            let (gate, gateContinuation) = AsyncStream<Void>.makeStream()
            service.expand = { _, _ in
                startedContinuation.yield(())
                for await _ in gate { break }
                return branchResult
            }
            let task = try #require(model.drill(into: directory, using: service))
            var iterator = started.makeAsyncIterator()
            #expect(await iterator.next() != nil, "展开服务应进入关闭的 gate")
            startedContinuation.finish()
            #expect(model.isExpandingDirectory)
            #expect(model.currentNode?.id == directory.id)
            return RenderFixture(
                model: model, service: service, expansionTask: task, expansionGate: gateContinuation)

        case "directory-expansion-failed":
            service.expand = { _, _ in throw SweepFailure.invalidScope }
            let task = try #require(model.drill(into: directory, using: service))
            await task.value
            #expect(model.currentNode?.id == directory.id, "展开失败后应留在已进入目录")
            #expect(model.expansionError != nil)
            #expect(!model.isExpandingDirectory)
            return RenderFixture(model: model, service: service, expansionTask: task)

        default:
            Issue.record("未知目录展开快照状态：\(name)")
            return RenderFixture(model: model, service: service)
        }
    }

    /// The fixture as a scan in progress publishes it: folders still being measured report a lower bound.
    private static func scanningTree(_ node: SweepNode) -> SweepNode {
        guard node.kind == .folder else { return node }
        let children = node.children.map(scanningTree)
        let measuring = node.name.count.isMultiple(of: 2) || children.contains { !$0.isComplete }
        return SweepNode(
            id: node.id, name: node.name, kind: node.kind, usage: node.usage,
            isComplete: node.isComplete && !measuring, itemCount: node.itemCount, children: children,
            owner: node.owner, category: node.category, safety: node.safety,
            isTrashOnly: node.isTrashOnly, protectionReason: node.protectionReason)
    }

    /// Cleanup suggestions match paths below the signed-in user's home, so this tree lives there.
    private static func suggestionsResult() -> SweepScanResult {
        let home = FileManager.default.homeDirectoryForCurrentUser
        func leaf(_ path: String, _ gigabytes: Double, kind: SweepNode.Kind = .folder) -> SweepNode {
            let bytes = Int64(gigabytes * 1_000_000_000)
            return SweepNode(
                id: .item(home.appendingPathComponent(path, isDirectory: kind == .folder)),
                name: (path as NSString).lastPathComponent, kind: kind,
                usage: SweepUsage(allocated: bytes, logical: bytes), itemCount: 1_000, safety: .safe)
        }
        func folder(_ path: String, _ children: [SweepNode]) -> SweepNode {
            let allocated = children.reduce(Int64(0)) { $0 + ($1.usage?.allocated ?? 0) }
            let url = path.isEmpty ? home : home.appendingPathComponent(path, isDirectory: true)
            return SweepNode(
                id: .item(url), name: path.isEmpty ? home.lastPathComponent : (path as NSString).lastPathComponent,
                kind: .folder, usage: SweepUsage(allocated: allocated, logical: allocated),
                itemCount: children.reduce(1) { $0 + $1.itemCount },
                children: children.sorted { ($0.usage?.allocated ?? 0) > ($1.usage?.allocated ?? 0) },
                safety: path.isEmpty ? .protectedReadOnly : .safe)
        }
        let root = folder("", [
            folder("Library", [
                folder("Library/Caches", [
                    leaf("Library/Caches/com.spotify.client", 2.1),
                    leaf("Library/Caches/com.apple.Safari", 1.4),
                    leaf("Library/Caches/Homebrew", 3.2),
                ]),
                folder("Library/Logs", [leaf("Library/Logs/DiagnosticReports", 0.4)]),
                folder("Library/Developer", [
                    folder("Library/Developer/Xcode", [
                        leaf("Library/Developer/Xcode/DerivedData", 18.5),
                        leaf("Library/Developer/Xcode/iOS DeviceSupport", 7.9),
                    ]),
                    folder("Library/Developer/CoreSimulator", [
                        leaf("Library/Developer/CoreSimulator/Caches", 4.3),
                    ]),
                ]),
            ]),
            folder("Downloads", [
                leaf("Downloads/Halcyon-assets.zip", 1.1, kind: .file),
                leaf("Downloads/Halcyon-assets", 1.2),
            ]),
            leaf(".npm", 2.4),
        ])
        return SweepScanResult(id: UUID(), root: root, coverage: SweepScanCoverage())
    }

    private static func replacingChildren(in node: SweepNode, at targetURL: URL) -> SweepNode {
        let children = node.url == targetURL
            ? []
            : node.children.map { replacingChildren(in: $0, at: targetURL) }
        return SweepNode(
            id: node.id, name: node.name, kind: node.kind, usage: node.usage,
            isComplete: node.isComplete, itemCount: node.itemCount, children: children,
            owner: node.owner, category: node.category, safety: node.safety,
            isTrashOnly: node.isTrashOnly, protectionReason: node.protectionReason)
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
        let selectedPaths = [
            "Users/serein/Library/Caches/Google",
            "Users/serein/Library/Caches/com.spotify.client",
            "Users/serein/Library/Caches/Homebrew",
            "Users/serein/Library/Caches/pip",
            "Users/serein/Library/Caches/Yarn",
            "Users/serein/Library/Developer/Xcode/DerivedData",
            "Users/serein/Downloads/macOS Tahoe Installer.dmg",
        ]
        select(selectedPaths, model: model, root: result.root)
        #expect(model.canDeleteDirectly, "所选七项应全部允许直接删除")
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
        if let task = fixture.scanTask {
            fixture.model.cancelScan()
            fixture.fakeService?.finishScan()
            await task.value
        }
        fixture.expansionGate?.yield(())
        fixture.expansionGate?.finish()
        if let task = fixture.expansionTask { await task.value }
    }

    @MainActor
    private static func render<Content: View>(
        _ view: Content, width: CGFloat, height: CGFloat?, appearance: NSAppearance.Name,
        service: any SweepService, to url: URL
    ) throws {
        let host = try OffscreenHost(view, width: width, height: height, appearance: appearance, service: service)
        defer { host.close() }
        RunLoop.main.run(until: Date().addingTimeInterval(0.4))
        try host.capture(to: url)
    }

    /// Like `render`, but suspends instead of spinning the run loop, so main-actor work the view
    /// starts (the map layout is prepared off the main thread and lands back on it) can finish.
    @MainActor
    private static func renderSettled<Content: View>(
        _ view: Content, width: CGFloat, height: CGFloat?, appearance: NSAppearance.Name,
        service: any SweepService, to url: URL
    ) async throws {
        let host = try OffscreenHost(view, width: width, height: height, appearance: appearance, service: service)
        defer { host.close() }
        // Animations advance only on a screen's display link, so the window is ordered in on a
        // screen, fully transparent and click-through: nothing shows and nothing can be hit.
        host.window.alphaValue = 0
        host.window.ignoresMouseEvents = true
        host.window.orderBack(nil)
        // While suspended the main thread runs queued main-actor work but not run-loop observers,
        // so alternate pauses with brief run-loop turns until follow-up state settles.
        for _ in 0..<10 {
            try await Task.sleep(for: .milliseconds(100))
            host.spin()
        }
        try host.capture(to: url)
    }
}

@MainActor
private struct OffscreenHost {
    let window: NSWindow
    let hosting: NSView
    let target: NSSize

    init<Content: View>(
        _ view: Content, width: CGFloat, height: CGFloat?, appearance: NSAppearance.Name,
        service: any SweepService
    ) throws {
        let colorScheme: ColorScheme =
            [.darkAqua, .accessibilityHighContrastDarkAqua].contains(appearance) ? .dark : .light
        // An offscreen window does not see the system Increase Contrast setting; the high-contrast
        // appearances stand in for it, so the environment says so explicitly.
        let increased = [.accessibilityHighContrastAqua, .accessibilityHighContrastDarkAqua].contains(appearance)
        let rootView = view
            .font(DesignTokens.TypeSize.bodyFont)
            .environment(\.colorScheme, colorScheme)
            .environment(\._colorSchemeContrast, increased ? .increased : .standard)
            .environment(\.sweepService, service)
            .frame(width: width, height: height, alignment: .topLeading)
            .background(DesignTokens.Colors.canvas)
            // An offscreen window gets no display-link ticks, so an animated change would be
            // captured at its starting value; land every change at its final state instead.
            .transaction { $0.animation = nil }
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
        hosting.layoutSubtreeIfNeeded()
        self.window = window
        self.hosting = hosting
        self.target = target
    }

    func capture(to url: URL) throws {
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

    /// Turns the run loop briefly so SwiftUI's observers commit pending state and layout.
    func spin() {
        RunLoop.main.run(until: Date().addingTimeInterval(0.05))
        hosting.layoutSubtreeIfNeeded()
    }

    func close() {
        window.orderOut(nil)
        window.close()
    }
}


@MainActor
private struct RenderFixture {
    let model: SweepViewModel
    let service: any SweepService
    let scanTask: Task<Void, Never>?
    let fakeService: FakeSweepService?
    let expansionTask: Task<Void, Never>?
    let expansionGate: AsyncStream<Void>.Continuation?

    init(
        model: SweepViewModel, service: any SweepService,
        scanTask: Task<Void, Never>? = nil, fakeService: FakeSweepService? = nil,
        expansionTask: Task<Void, Never>? = nil,
        expansionGate: AsyncStream<Void>.Continuation? = nil
    ) {
        self.model = model
        self.service = service
        self.scanTask = scanTask
        self.fakeService = fakeService
        self.expansionTask = expansionTask
        self.expansionGate = expansionGate
    }
}
