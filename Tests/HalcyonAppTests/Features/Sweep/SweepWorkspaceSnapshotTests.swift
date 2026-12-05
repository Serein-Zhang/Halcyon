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
                try language.rendering {
                    for appearance in appearances {
                        let view = Self.workspaceView(for: state, fixture: fixture)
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

        return SweepWorkspaceFixture(
            model: model, result: result, service: service,
            smartCleanNodes: [cache, derivedData, installer])
    }

    @MainActor
    private static func workspaceView(
        for state: WorkspaceSnapshot, fixture: SweepWorkspaceFixture
    ) -> AnyView {
        let model = fixture.model
        let features = model.features
        features.smartCleanPhase = .idle
        features.smartCleanPlan = nil
        features.smartCleanSource = SweepWorkspaceSource(
            resultID: fixture.result.id, revision: model.resultTreeRevision)
        features.smartCleanOutcome = nil
        features.duplicatePhase = .idle
        features.duplicateReport = nil
        features.duplicateSelection = nil
        features.duplicateResultID = fixture.result.id
        features.duplicateOutcome = nil

        switch state {
        case .smartEmpty:
            features.smartCleanPhase = .ready
            features.smartCleanPlan = SweepSmartCleanPlan(suggestions: [])
            return AnyView(SweepSmartCleanWorkspace(model: model, result: fixture.result))
        case .smartAnalyzing:
            features.smartCleanPhase = .analyzing
            return AnyView(SweepSmartCleanWorkspace(model: model, result: fixture.result))
        case .smartResults:
            let categories: [SweepCleanupSuggestion.Category] = [
                .applicationCache, .xcodeDerivedData, .oldInstaller,
            ]
            let risks: [SweepCleanupSuggestion.Risk] = [
                .automaticallyRecreated, .redownloadOrRecompile, .confirmFirst,
            ]
            let byteEstimates: [Int64] = [612_000_000, 1_840_000_000, 3_200_000_000]
            let suggestions = zip(zip(categories, risks), zip(fixture.smartCleanNodes, byteEstimates)).map {
                pair, nodeAndBytes in
                SweepCleanupSuggestion(
                    category: pair.0, nodes: [nodeAndBytes.0], risk: pair.1,
                    reason: pair.0.reason, expectedFreedBytes: nodeAndBytes.1)
            }
            features.smartCleanPhase = .ready
            features.smartCleanPlan = SweepSmartCleanPlan(suggestions: suggestions)
            return AnyView(SweepSmartCleanWorkspace(model: model, result: fixture.result))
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
            let report = duplicateReport(root: fixture.result.root.url!, groups: duplicateGroups())
            features.duplicatePhase = .finished
            features.duplicateReport = report
            features.duplicateSelection = SweepDuplicateSelection(report: report)
            return AnyView(SweepDuplicatesWorkspace(model: model, result: fixture.result))
        }
    }

    private static func duplicateReport(
        root: URL, groups: [SweepDuplicateGroup]
    ) -> SweepDuplicateReport {
        SweepDuplicateReport(
            root: root, options: SweepDuplicateOptions(), groups: groups,
            filesExamined: 184, candidateFiles: groups.isEmpty ? 42 : 16,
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
    private static func render(
        _ view: AnyView, appearance: NSAppearance.Name, colorScheme: ColorScheme,
        service: any SweepService, to url: URL
    ) throws {
        let width: CGFloat = 900
        let height: CGFloat = 1_320
        let rootView = ScrollView {
            view
        }
        .font(DesignTokens.TypeSize.bodyFont)
        .environment(\.colorScheme, colorScheme)
        .environment(\._colorSchemeContrast, .standard)
        .environment(\.sweepService, service)
        .frame(width: width, height: height, alignment: .topLeading)
        .background(DesignTokens.Colors.canvas)
        let hosting = NSHostingView(rootView: rootView)
        hosting.sizingOptions = []
        hosting.wantsLayer = true
        let target = NSSize(width: width, height: height)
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

private enum WorkspaceSnapshot: String, CaseIterable {
    case smartEmpty = "smart-empty"
    case smartAnalyzing = "smart-analyzing"
    case smartResults = "smart-results"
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
    let smartCleanNodes: [SweepNode]
}
