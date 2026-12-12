import AppKit
import Foundation
import SwiftUI
import Testing

@testable import HalcyonCore
@testable import HalcyonPlatform
@testable import HalcyonUI
@testable import HalcyonApp

@Suite(.serialized)
struct SweepWorkspaceSnapshotTests {
    @Test(.enabled(if: ProcessInfo.processInfo.environment["HALCYON_SWEEP_WORKSPACE_SNAPSHOT_DIR"] != nil))
    @MainActor
    func renderWorkspaceSnapshots() async throws {
        try await SweepSnapshotRenderIsolation.withLock {
        let directory = URL(
            fileURLWithPath: try #require(
                ProcessInfo.processInfo.environment["HALCYON_SWEEP_WORKSPACE_SNAPSHOT_DIR"]),
            isDirectory: true)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        _ = NSApplication.shared

        let fixture = try await Self.makeFixture()
        let appearances: [(name: String, appearance: NSAppearance.Name, colorScheme: ColorScheme)] = [
            ("light", .aqua, .light), ("dark", .darkAqua, .dark),
        ]

        for state in WorkspaceSnapshot.allCases {
            for language in [SnapshotLanguage.chinese, .english] {
                let dateLocalizationBundle: Bundle
                if state == .junkResults {
                    // The test runner has no app localizations; Chinese text falls back to its keys.
                    dateLocalizationBundle = try Self.dateLocalizationBundle(for: language)
                } else {
                    dateLocalizationBundle = .main
                }
                try language.rendering {
                    for appearance in appearances {
                        let view = Self.workspaceView(
                            for: state, fixture: fixture, dateLocalizationBundle: dateLocalizationBundle)
                        let languageName = language.rawValue == "en" ? "en" : "zh"
                        let filename = "\(state.rawValue)-\(languageName)-\(appearance.name).png"
                        try Self.render(
                            view, appearance: appearance.appearance,
                            colorScheme: appearance.colorScheme, service: fixture.service,
                            to: directory.appendingPathComponent(filename))
                    }
                }
            }
        }
        }
    }

    @Test
    @MainActor
    func cachedDateFollowsDisplayLanguageAcrossRegionalFormats() throws {
        let chinese = try Self.dateLocalizationBundle(for: .chinese)
        let english = try Self.dateLocalizationBundle(for: .english)
        let previousDate = try #require(Calendar.current.date(byAdding: .day, value: -45, to: Date()))
        let today = Date()
        let passes: [(bundle: Bundle, formatting: Locale, expected: Locale, sentence: String, other: String)] = [
            (chinese, Locale(identifier: "en_US"), Locale(identifier: "zh-Hans_US"),
             "上次扫描结果", "Showing the previous scan"),
            (english, Locale(identifier: "zh_Hans_CN"), Locale(identifier: "en_CN"),
             "Showing the previous scan", "上次扫描结果"),
            (chinese, Locale(identifier: "en_US"), Locale(identifier: "zh-Hans_US"),
             "上次扫描结果", "Showing the previous scan"),
            (english, Locale(identifier: "zh_Hans_CN"), Locale(identifier: "en_CN"),
             "Showing the previous scan", "上次扫描结果"),
        ]
        for pass in passes {
            let panel = SweepScanProgressPanel(
                items: nil, allocated: nil, logical: nil, startedAt: nil, currentPath: nil,
                stage: .deep, focusedDirectory: nil, cachedAt: previousDate,
                dateLocalizationBundle: pass.bundle)
            let oldFormat = Date.FormatStyle(date: .abbreviated, time: .shortened, locale: pass.expected)
            let timeFormat = Date.FormatStyle(date: .omitted, time: .shortened, locale: pass.expected)
            let oldNote = panel.cachedNote(previousDate, formattingLocale: pass.formatting)
            let todayNote = panel.cachedNote(today, formattingLocale: pass.formatting)

            #expect(oldNote.contains(previousDate.formatted(oldFormat)))
            #expect(oldNote.contains(pass.sentence))
            #expect(!oldNote.contains(pass.other))
            #expect(todayNote.contains(today.formatted(timeFormat)))
            #expect(!todayNote.contains(today.formatted(oldFormat)))
        }
    }

    @Test(.enabled(if: ProcessInfo.processInfo.environment["HALCYON_SWEEP_SCAN_SNAPSHOT_DIR"] != nil))
    @MainActor
    func renderScanVisualSnapshots() async throws {
        try await SweepSnapshotRenderIsolation.withLock {
            let directory = URL(
                fileURLWithPath: try #require(
                    ProcessInfo.processInfo.environment["HALCYON_SWEEP_SCAN_SNAPSHOT_DIR"]),
                isDirectory: true)
            try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
            _ = NSApplication.shared

            let language = try SnapshotLanguage.requested()
            let dateLocalizationBundle = try Self.dateLocalizationBundle(for: language)
            let formattingLocale = Locale(identifier: language.rawValue)
            let startedAt = Date().addingTimeInterval(-83)
            let cachedAt = Date(timeIntervalSince1970: 1_796_000_000)
            let shallow = SweepScanProgressPanel(
                items: 12_480,
                allocated: 18_400_000_000,
                logical: 19_100_000_000,
                startedAt: startedAt,
                currentPath: "/Users/test/Library/Caches/com.apple.Safari/WebKit",
                stage: .shallow,
                focusedDirectory: nil,
                cachedAt: nil,
                dateLocalizationBundle: dateLocalizationBundle)
            let samples: [(name: String, panel: SweepScanProgressPanel)] = [
                ("disk-shallow-active", shallow),
                ("disk-deep-focus", SweepScanProgressPanel(
                    items: 12_480,
                    allocated: 18_400_000_000,
                    logical: 19_100_000_000,
                    startedAt: startedAt,
                    currentPath: "/Users/test/Developer/Halcyon/Sources",
                    stage: .deep,
                    focusedDirectory: URL(fileURLWithPath: "/Users/test/Developer", isDirectory: true),
                    cachedAt: cachedAt,
                    dateLocalizationBundle: dateLocalizationBundle)),
                ("disk-still", SweepScanProgressPanel(
                    items: 12_480,
                    allocated: 18_400_000_000,
                    logical: 19_100_000_000,
                    startedAt: startedAt,
                    currentPath: "/Users/test/Library/Caches/com.apple.Safari/WebKit",
                    stage: .shallow,
                    focusedDirectory: nil,
                    cachedAt: nil,
                    dateLocalizationBundle: dateLocalizationBundle,
                    motion: .still)),
                ("disk-empty", SweepScanProgressPanel(
                    items: nil,
                    allocated: nil,
                    logical: nil,
                    startedAt: nil,
                    currentPath: nil,
                    stage: .shallow,
                    focusedDirectory: nil,
                    cachedAt: nil,
                    dateLocalizationBundle: dateLocalizationBundle)),
            ]
            let widths: [(name: String, width: CGFloat)] = [
                ("wide", 900), ("narrow", 480),
            ]
            let appearances: [(name: String, appearance: NSAppearance.Name, colorScheme: ColorScheme)] = [
                ("light", .aqua, .light), ("dark", .darkAqua, .dark),
            ]

            try language.rendering {
                for sample in samples {
                    for width in widths {
                        for appearance in appearances {
                            let filename =
                                "scan-\(sample.name)-\(width.name)-\(appearance.name).png"
                            try Self.renderScanPanel(
                                sample.panel,
                                width: width.width,
                                appearance: appearance.appearance,
                                colorScheme: appearance.colorScheme,
                                formattingLocale: formattingLocale,
                                to: directory.appendingPathComponent(filename))
                        }
                    }
                }
            }

            let junkService = FakeSweepService()
            let junk = SweepJunkModel(fullDiskAccessProbe: { true })
            defer { junk.cancelScan() }
            let progress = SweepJunkProgress(
                completedLocations: 2, totalLocations: 7, foundBytes: 186_000_000)
            junkService.junkScanStream = AsyncThrowingStream { continuation in
                continuation.yield(.progress(progress))
            }
            junk.startScan(using: junkService)
            await waitForJunkPhase(junk, .scanning(progress))

            try language.rendering {
                let view = AnyView(SweepJunkWorkspace(
                    junk: junk,
                    service: junkService,
                    dateLocalizationBundle: dateLocalizationBundle)
                    .environment(\.locale, formattingLocale))
                for appearance in appearances {
                    let url = directory.appendingPathComponent("scan-junk-\(appearance.name).png")
                    try Self.render(
                        view,
                        appearance: appearance.appearance,
                        colorScheme: appearance.colorScheme,
                        service: junkService,
                        to: url)
                    #expect(FileManager.default.fileExists(atPath: url.path))
                }
            }
        }
    }

    @Test(.enabled(if: ProcessInfo.processInfo.environment["HALCYON_SWEEP_DUPLICATES_BATCH_SNAPSHOT_DIR"] != nil))
    @MainActor
    func renderBatchedDuplicateSnapshots() async throws {
        try await SweepSnapshotRenderIsolation.withLock {
        let directory = URL(
            fileURLWithPath: try #require(
                ProcessInfo.processInfo.environment["HALCYON_SWEEP_DUPLICATES_BATCH_SNAPSHOT_DIR"]),
            isDirectory: true)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        _ = NSApplication.shared

        let fixture = try await Self.makeFixture()
        let groups = Self.batchedDuplicateGroups()
        let appearances: [(name: String, appearance: NSAppearance.Name, colorScheme: ColorScheme)] = [
            ("light", .aqua, .light), ("dark", .darkAqua, .dark),
        ]

        for language in [SnapshotLanguage.chinese, .english] {
            try language.rendering {
                for appearance in appearances {
                    let view = Self.workspaceView(
                        for: .duplicateResults, fixture: fixture, duplicateGroups: groups)
                    let languageName = language.rawValue == "en" ? "en" : "zh"
                    let filename = "duplicates-batched-\(languageName)-\(appearance.name).png"
                    try Self.render(
                        view, appearance: appearance.appearance,
                        colorScheme: appearance.colorScheme, service: fixture.service,
                        to: directory.appendingPathComponent(filename))
                }
            }
        }
        }
    }

    @Test(.enabled(if: ProcessInfo.processInfo.environment["HALCYON_DUPLICATE_SCROLL_BENCHMARK"] == "1"))
    @MainActor
    func measureDuplicateWorkspaceScrolling() async throws {
        try await SweepSnapshotRenderIsolation.withLock {
        _ = NSApplication.shared
        let fixture = try await Self.makeFixture()
        let groups = Self.batchedDuplicateGroups(count: 1_641)
        try #require(groups.count == 1_641)
        let view = Self.workspaceView(
            for: .duplicateResults, fixture: fixture, duplicateGroups: groups)
        let target = NSSize(width: 900, height: 1_320)
        let rootView = Self.workspaceRootView(
            view, colorScheme: .light, service: fixture.service, target: target)
        let (hosting, window) = Self.makeHostingWindow(
            rootView: rootView, appearance: .aqua, target: target)
        defer {
            window.orderOut(nil)
            window.close()
        }

        Self.prepareHostingLayout(hosting)
        let scrollView = try #require(Self.scrollView(in: hosting))
        scrollView.layoutSubtreeIfNeeded()
        let clipView = scrollView.contentView
        let documentView = try #require(scrollView.documentView)
        clipView.layoutSubtreeIfNeeded()

        let pageHeight = clipView.bounds.height
        let minimumOriginY = documentView.frame.minY
        let maxOriginY = max(minimumOriginY, documentView.frame.maxY - pageHeight)
        let scrollRange = maxOriginY - minimumOriginY
        let scrollStep = min(pageHeight * 0.2, scrollRange / 24)
        try #require(pageHeight > 0)
        try #require(scrollRange > 0)
        try #require(scrollStep > 0.5)

        clipView.scroll(
            to: NSPoint(x: clipView.bounds.origin.x, y: minimumOriginY + scrollRange / 2))
        scrollView.reflectScrolledClipView(clipView)
        hosting.layoutSubtreeIfNeeded()

        let sampleCount = 20
        var layoutTimesMilliseconds: [Double] = []
        layoutTimesMilliseconds.reserveCapacity(sampleCount)
        var previousOriginY = clipView.bounds.origin.y
        for index in 0..<sampleCount {
            let direction: CGFloat = index < sampleCount / 2 ? 1 : -1
            let targetOrigin = NSPoint(
                x: clipView.bounds.origin.x,
                y: previousOriginY + direction * scrollStep)
            let start = DispatchTime.now().uptimeNanoseconds
            clipView.scroll(to: targetOrigin)
            scrollView.reflectScrolledClipView(clipView)
            scrollView.layoutSubtreeIfNeeded()
            hosting.layoutSubtreeIfNeeded()
            let actualOriginY = clipView.bounds.origin.y
            let elapsed = DispatchTime.now().uptimeNanoseconds - start

            try #require(abs(actualOriginY - previousOriginY) > 0.5)
            layoutTimesMilliseconds.append(Double(elapsed) / 1_000_000)
            previousOriginY = actualOriginY
        }

        let sortedTimes = layoutTimesMilliseconds.sorted()
        let p50 = (
            sortedTimes[sortedTimes.count / 2 - 1] + sortedTimes[sortedTimes.count / 2]
        ) / 2
        let p95 = sortedTimes[Int(ceil(Double(sortedTimes.count) * 0.95)) - 1]
        print(
            "重复项滚动探针：报告 \(groups.count) 组（分页上限 100），\(sortedTimes.count) 个样本，"
                + "滚动布局耗时 p50=\(String(format: "%.3f", p50)) ms、"
                + "p95=\(String(format: "%.3f", p95)) ms；不是实机 FPS，不捕获或发布截图。")
        }
    }

    @MainActor
    private static func workspaceRootView(
        _ view: AnyView, colorScheme: ColorScheme,
        service: any SweepService, target: NSSize
    ) -> some View {
        ScrollView {
            view
        }
        .font(DesignTokens.TypeSize.bodyFont)
        .environment(\.colorScheme, colorScheme)
        .environment(\._colorSchemeContrast, .standard)
        .environment(\.sweepService, service)
        .frame(width: target.width, height: target.height, alignment: .topLeading)
        .background(DesignTokens.Colors.canvas)
    }

    @MainActor
    private static func makeHostingWindow<Root: View>(
        rootView: Root, appearance: NSAppearance.Name, target: NSSize
    ) -> (hosting: NSHostingView<Root>, window: NSWindow) {
        let hosting = NSHostingView(rootView: rootView)
        hosting.sizingOptions = []
        hosting.wantsLayer = true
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
        return (hosting, window)
    }

    @MainActor
    private static func prepareHostingLayout(_ hosting: NSView) {
        RunLoop.main.run(until: Date().addingTimeInterval(0.4))
        hosting.layoutSubtreeIfNeeded()
    }

    @MainActor
    private static func scrollView(in view: NSView) -> NSScrollView? {
        if let scrollView = view as? NSScrollView { return scrollView }
        for subview in view.subviews {
            if let scrollView = Self.scrollView(in: subview) { return scrollView }
        }
        return nil
    }

    @MainActor
    private static func makeFixture() async throws -> SweepWorkspaceFixture {
        let chrome = SweepOwner(identifier: "com.google.Chrome", name: "Google Chrome")
        let xcode = SweepOwner(identifier: "com.apple.dt.Xcode", name: "Xcode")
        let cache = file(
            "/Users/test/Library/Caches/Google Chrome/Code Cache", name: "Code Cache",
            bytes: 612_000_000, category: .cache, owner: chrome)
        let derivedData = file(
            "/Users/test/Library/Developer/Xcode/DerivedData/Build", name: "Build",
            bytes: 1_840_000_000, category: .developerArtifact, owner: xcode)
        let installer = file(
            "/Users/test/Downloads/Xcode_15.xip", name: "Xcode_15.xip",
            bytes: 3_200_000_000, category: .largeFile)

        let chromeFolder = folder(
            "/Users/test/Library/Caches/Google Chrome", name: "Google Chrome", children: [cache])
        let caches = folder(
            "/Users/test/Library/Caches", name: "Caches", children: [chromeFolder])
        let developer = folder(
            "/Users/test/Library/Developer/Xcode/DerivedData", name: "DerivedData",
            children: [derivedData])
        let xcodeFolder = folder(
            "/Users/test/Library/Developer/Xcode", name: "Xcode", children: [developer])
        let developers = folder(
            "/Users/test/Library/Developer", name: "Developer", children: [xcodeFolder])
        let library = folder(
            "/Users/test/Library", name: "Library", children: [caches, developers])
        let downloads = folder(
            "/Users/test/Downloads", name: "Downloads", children: [installer])
        let rootURL = URL(fileURLWithPath: "/Users/test", isDirectory: true)
        let root = folder(
            rootURL.path, name: "test", children: [library, downloads], safety: .protectedReadOnly)
        let result = SweepScanResult(id: UUID(), root: root, coverage: SweepScanCoverage())
        let service = FakeSweepService()
        service.root = root
        service.scanEvents = [.finished(result)]
        let model = SweepViewModel()
        await model.start(.folder(rootURL), service: service).value
        #expect(model.scanResult?.id == result.id)
        let junkResult = SweepJunkFixtures.result([
            SweepJunkFixtures.item("Code Cache", url: cache.url, allocated: 612_000_000),
            SweepJunkFixtures.item(
                "GPU Cache",
                url: URL(fileURLWithPath: "/Users/test/Library/Caches/Google Chrome/GPUCache"),
                allocated: 186_000_000),
        ])
        service.junkScanStream = SweepJunkFixtures.scanStream(for: junkResult)
        model.features.junk.startScan(using: service)
        await waitForJunkPhase(model.features.junk, .ready)


        return SweepWorkspaceFixture(model: model, result: result, service: service)

    }

    private static func dateLocalizationBundle(for language: SnapshotLanguage) throws -> Bundle {
        let root = URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent().deletingLastPathComponent()
            .deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
        let url = root.appendingPathComponent(
            "Resources/App/Localization/\(language.rawValue).lproj", isDirectory: true)
        return try #require(Bundle(url: url))
    }

    /// 与 `SweepView` 一样把工作区自己的底部操作条挂在下边缘，截图能看到完整的操作区。
    @MainActor
    private static func workspaceView(
        for state: WorkspaceSnapshot, fixture: SweepWorkspaceFixture,
        duplicateGroups: [SweepDuplicateGroup]? = nil,
        dateLocalizationBundle: Bundle = .main
    ) -> AnyView {
        let content = workspaceContent(
            for: state, fixture: fixture, duplicateGroups: duplicateGroups,
            dateLocalizationBundle: dateLocalizationBundle)
        let model = fixture.model
        switch state {
        case .junkResults:
            return AnyView(
                content.safeAreaInset(edge: .bottom) {
                    SweepJunkActionBar(junk: model.features.junk, service: fixture.service)
                })

        case .duplicateIdle, .duplicateScanning, .duplicateEmpty, .duplicateResults:
            return AnyView(
                content.safeAreaInset(edge: .bottom) {
                    SweepDuplicatesActionBar(model: model)
                })
        }
    }

    @MainActor
    private static func workspaceContent(
        for state: WorkspaceSnapshot, fixture: SweepWorkspaceFixture,
        duplicateGroups: [SweepDuplicateGroup]? = nil,
        dateLocalizationBundle: Bundle = .main
    ) -> AnyView {
        let model = fixture.model
        let features = model.features
        features.duplicatePhase = .idle
        features.duplicateReport = nil
        features.duplicateSelection = nil
        features.duplicateResultID = fixture.result.id
        features.duplicateOutcome = nil

        switch state {
        case .junkResults:
            features.junk.expandedCategories = [.userCaches]
            return AnyView(SweepJunkWorkspace(
                junk: features.junk, service: fixture.service, dateLocalizationBundle: dateLocalizationBundle))

        case .duplicateIdle:
            return AnyView(SweepDuplicatesWorkspace(model: model, result: fixture.result))
        case .duplicateScanning:
            features.duplicatePhase = .scanning(SweepDuplicateProgress(
                stage: .hashing, filesExamined: 27, candidateFiles: 16,
                bytesHashed: 4_000_000, bytesToHash: 10_000_000,
                currentPath: "/Users/test/Documents/Projects/Design/source.psd"))
            return AnyView(SweepDuplicatesWorkspace(model: model, result: fixture.result))
        case .duplicateEmpty:
            let report = duplicateReport(root: fixture.result.root.url!, groups: [])
            features.duplicatePhase = .finished
            features.duplicateReport = report
            features.duplicateSelection = SweepDuplicateSelection(report: report)
            return AnyView(SweepDuplicatesWorkspace(model: model, result: fixture.result))
        case .duplicateResults:
            let suppliedGroups = duplicateGroups
            let groups = suppliedGroups ?? Self.duplicateGroups()
            let candidateFileCount = suppliedGroups == nil
                ? nil : groups.reduce(0) { $0 + $1.files.count }
            let report = duplicateReport(
                root: fixture.result.root.url!, groups: groups,
                filesExamined: candidateFileCount ?? 184,
                candidateFiles: candidateFileCount)
            features.duplicatePhase = .finished
            features.duplicateReport = report
            features.duplicateSelection = SweepDuplicateSelection(report: report)
            return AnyView(SweepDuplicatesWorkspace(model: model, result: fixture.result))
        }
    }

    private static func duplicateReport(
        root: URL, groups: [SweepDuplicateGroup],
        filesExamined: Int = 184, candidateFiles: Int? = nil
    ) -> SweepDuplicateReport {
        SweepDuplicateReport(
            root: root, options: SweepDuplicateOptions(), groups: groups,
            filesExamined: filesExamined,
            candidateFiles: candidateFiles ?? (groups.isEmpty ? 42 : 16),
            unreadableCount: 0, isTruncated: false, duration: .seconds(2))
    }

    private static func duplicateGroups() -> [SweepDuplicateGroup] {
        func duplicateFile(
            _ path: String, size: Int64, allocated: Int64, inode: Int64,
            mayShareBlocks: Bool = false
        ) -> SweepDuplicateFile {
            SweepDuplicateFile(
                url: URL(fileURLWithPath: path), size: size, allocated: allocated,
                device: 1, inode: inode, modified: Date(timeIntervalSince1970: 1_796_000_000),
                mayShareBlocks: mayShareBlocks)
        }

        return [
            SweepDuplicateGroup(
                id: "a1b2c3", size: 96_000_000,
                files: [
                    duplicateFile(
                        "/Users/test/Documents/Design/brand-guide.pdf", size: 96_000_000,
                        allocated: 96_000_000, inode: 101),
                    duplicateFile(
                        "/Users/test/Downloads/brand-guide-copy.pdf", size: 96_000_000,
                        allocated: 96_000_000, inode: 102),
                ]),
            SweepDuplicateGroup(
                id: "d4e5f6", size: 248_000_000,
                files: [
                    duplicateFile(
                        "/Users/test/Movies/launch-film.mov", size: 248_000_000,
                        allocated: 248_000_000, inode: 201, mayShareBlocks: true),
                    duplicateFile(
                        "/Users/test/Downloads/launch-film-final.mov", size: 248_000_000,
                        allocated: 248_000_000, inode: 202),
                ]),
            SweepDuplicateGroup(
                id: "789abc", size: 12_000_000,
                files: [
                    duplicateFile(
                        "/Users/test/Projects/Quarterly/report.xlsx", size: 12_000_000,
                        allocated: 12_000_000, inode: 301),
                    duplicateFile(
                        "/Users/test/Archive/report.xlsx", size: 12_000_000,
                        allocated: 12_000_000, inode: 302),
                ]),
        ]
    }

    private static func batchedDuplicateGroups(count: Int = 1_025) -> [SweepDuplicateGroup] {
        func duplicateFile(
            _ path: String, size: Int64, allocated: Int64, inode: Int64,
            isInGitWorkTree: Bool = false
        ) -> SweepDuplicateFile {
            SweepDuplicateFile(
                url: URL(fileURLWithPath: path), size: size, allocated: allocated,
                device: 1, inode: inode, modified: Date(timeIntervalSince1970: 1_796_000_000),
                isInGitWorkTree: isInGitWorkTree)
        }

        return (0..<count).map { index in
            let allocated: Int64 =
                index == 1_024 ? 256_000_000 : 800_000 + Int64(index) * 1_024
            let files: [SweepDuplicateFile]
            if index == 0 {
                files = [
                    duplicateFile(
                        "/Users/test/Library/Developer/Xcode/DerivedData/Halcyon-abc/Build/Products/Debug/Halcyon.swiftmodule/arm64-apple-macos.swiftmodule",
                        size: allocated, allocated: allocated, inode: 10_001),
                    duplicateFile(
                        "/Users/test/Downloads/Halcyon-release/Halcyon.swiftmodule/arm64-apple-macos.swiftmodule",
                        size: allocated, allocated: allocated, inode: 10_002),
                    duplicateFile(
                        "/Users/test/Developer/Halcyon/.build/arm64-apple-macosx/debug/Modules/Halcyon.swiftmodule/arm64-apple-macos.swiftmodule",
                        size: allocated, allocated: allocated, inode: 10_003,
                        isInGitWorkTree: true),
                ]
            } else {
                let name = "texture-\(index).bin"
                files = [
                    duplicateFile(
                        "/Users/test/Projects/Assets/\(name)",
                        size: allocated, allocated: allocated, inode: Int64(index) * 2 + 20_000),
                    duplicateFile(
                        "/Users/test/Archive/Assets/\(name)",
                        size: allocated, allocated: allocated, inode: Int64(index) * 2 + 20_001),
                ]
            }
            return SweepDuplicateGroup(
                id: "batch-\(index)", size: allocated, files: files)
        }
    }


    private static func file(
        _ path: String, name: String, bytes: Int64, category: SweepCategory,
        owner: SweepOwner? = nil
    ) -> SweepNode {
        SweepNode(
            id: .item(URL(fileURLWithPath: path)), name: name, kind: .file,
            usage: SweepUsage(allocated: bytes, logical: bytes), isComplete: true,
            itemCount: 1, children: [], owner: owner, category: category, safety: .safe)
    }

    private static func folder(
        _ path: String, name: String, children: [SweepNode], safety: SweepSafety = .safe
    ) -> SweepNode {
        let allocated = children.reduce(Int64(0)) { $0 + ($1.usage?.allocated ?? 0) }
        let itemCount = children.reduce(0) { $0 + $1.itemCount }
        return SweepNode(
            id: .item(URL(fileURLWithPath: path, isDirectory: true)), name: name, kind: .folder,
            usage: SweepUsage(allocated: allocated, logical: allocated), isComplete: true,
            itemCount: itemCount, children: children, owner: nil, category: .other, safety: safety)
    }

    @MainActor
    private static func renderScanPanel(
        _ panel: SweepScanProgressPanel, width: CGFloat,
        appearance: NSAppearance.Name, colorScheme: ColorScheme, formattingLocale: Locale, to url: URL
    ) throws {
        let target = NSSize(width: width, height: 600)
        let rootView = AnyView(
            panel
                .padding(24)
                .frame(width: width)
                .frame(width: target.width, height: target.height, alignment: .topLeading)
                .background(DesignTokens.Colors.canvas)
                .environment(\.colorScheme, colorScheme)
                .environment(\.locale, formattingLocale)
                .environment(\._colorSchemeContrast, .standard))
        let (hosting, window) = Self.makeHostingWindow(
            rootView: rootView, appearance: appearance, target: target)
        defer {
            window.orderOut(nil)
            window.close()
        }
        Self.prepareHostingLayout(hosting)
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
        #expect(FileManager.default.fileExists(atPath: url.path))
    }

    @MainActor
    private static func render(
        _ view: AnyView, appearance: NSAppearance.Name, colorScheme: ColorScheme,
        service: any SweepService, to url: URL
    ) throws {
        let target = NSSize(width: 900, height: 1_320)
        let rootView = Self.workspaceRootView(
            view, colorScheme: colorScheme, service: service, target: target)
        let (hosting, window) = Self.makeHostingWindow(
            rootView: rootView, appearance: appearance, target: target)
        defer {
            window.orderOut(nil)
            window.close()
        }
        Self.prepareHostingLayout(hosting)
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

private enum WorkspaceSnapshot: String, CaseIterable {
    case junkResults = "junk-results"

    case duplicateIdle = "duplicates-idle"
    case duplicateScanning = "duplicates-scanning"
    case duplicateEmpty = "duplicates-empty"
    case duplicateResults = "duplicates-results"
}

@MainActor
private struct SweepWorkspaceFixture {
    let model: SweepViewModel
    let result: SweepScanResult
    let service: FakeSweepService
}
