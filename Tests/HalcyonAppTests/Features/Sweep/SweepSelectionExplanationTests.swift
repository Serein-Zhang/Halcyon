import Foundation
import Testing

@testable import HalcyonApp
@testable import HalcyonCore
@testable import HalcyonPlatform

@Suite struct SweepSelectionExplanationTests {
    @Test func protectionKindDistinguishesReadOnlyLocations() {
        typealias Kind = SweepSelectionExplanation.Kind
        let cases: [(path: String, nodeKind: SweepNode.Kind, explanation: Kind)] = [
            ("/System/Library", .folder, .systemLocation),
            ("/System/Volumes/Data/Library", .folder, .systemLocation),
            ("/Users", .folder, .containerFolder),
            ("/Users/x", .folder, .containerFolder),
            ("/Users/x/Library", .folder, .containerFolder),
            ("/Volumes/Backup", .folder, .containerFolder),
            ("/Users/x/Library/Mail", .folder, .personalData),
            ("/Applications/Xcode.app", .package, .application),
            ("/Users/x/.Trash", .folder, .specialFolder),
            ("/Users/x/Documents/locked.txt", .file, .protectedLocation),
        ]
        for (path, nodeKind, explanation) in cases {
            let url = URL(fileURLWithPath: path)
            let node = SweepNode(
                id: .item(url), name: url.lastPathComponent, kind: nodeKind,
                usage: nil, safety: .protectedReadOnly)
            #expect(SweepSelectionExplanation.protectionKind(for: node) == explanation, "\(path)")
        }
    }

    @Test func selectionReasonExplainsEveryUnavailableState() {
        let systemURL = URL(fileURLWithPath: "/System/Library", isDirectory: true)
        let system = SweepNode(
            id: .item(systemURL), name: "Library", kind: .folder,
            usage: nil, safety: .protectedReadOnly)
        let downloadURL = URL(fileURLWithPath: "/Users/x/Downloads", isDirectory: true)
        let download = SweepNode(
            id: .item(downloadURL.appendingPathComponent("file")), name: "file",
            usage: SweepUsage(allocated: 10, logical: 20), safety: .safe)
        let partial = SweepNode(
            id: .item(downloadURL.appendingPathComponent("partial")), name: "partial",
            kind: .folder, usage: nil, isComplete: false, safety: .safe)
        let aggregateID = SweepNode.ID.aggregate(parent: downloadURL)
        let scanner = SweepNode(id: aggregateID, name: "", kind: .aggregate, usage: nil)
        let rest = SweepNode(
            id: aggregateID, name: "", kind: .aggregate, usage: download.usage, children: [download]
        )
        let cases:
            [(SweepNode, SweepViewModel.NodeSelectionState, SweepSelectionExplanation.Kind?)] = [
                (download, .selectable, nil),
                (download, .selected, nil),
                (download, .coveredByAncestor, .coveredByAncestor),
                (download, .removed, .removed),
                (download, .limitReached, .limitReached),
                (partial, .unavailable(.incomplete), .incomplete),
                (system, .unavailable(.protected), .systemLocation),
                (scanner, .unavailable(.aggregate), .scannerAggregate),
                (rest, .unavailable(.aggregate), .foldedRest),
                (download, .unavailable(.preview), .scanPreview),
            ]
        for (node, state, explanation) in cases {
            #expect(SweepSelectionExplanation.reason(for: node, state: state)?.kind == explanation)
        }
        let previewReason = SweepSelectionExplanation.reason(
            for: download, state: .unavailable(.preview))
        #expect(previewReason?.isProtection == false)
        #expect(previewReason?.title == "扫描完成后才能选择和清理")
    }

    @Test @MainActor func runningApplicationProtectionIsExplained() async throws {
        let rootURL = URL(fileURLWithPath: "/running-application-fixture", isDirectory: true)
        let runningApplication = SweepNode(
            id: .item(rootURL.appendingPathComponent("App Support", isDirectory: true)),
            name: "App Support", kind: .folder, usage: nil, safety: .protectedReadOnly,
            protectionReason: .runningApplication)
        let root = SweepNode(
            id: .item(rootURL), name: "Fixture", kind: .folder, usage: nil,
            children: [runningApplication], safety: .protectedReadOnly)
        let result = SweepScanResult(id: UUID(), root: root, coverage: SweepScanCoverage())
        let service = FakeSweepService()
        service.root = root
        service.scanEvents = [.finished(result)]
        let model = SweepViewModel()
        await model.start(.startupVolume, service: service).value

        let state = model.selectionState(for: runningApplication)
        let explanation = try #require(
            SweepSelectionExplanation.reason(for: runningApplication, state: state))
        #expect(explanation.kind == .runningApplication)
        #expect(explanation.isProtection)
    }

    @Test func runningAncestorsKeepTheirLocationKind() {
        let cases: [(path: String, kind: SweepSelectionExplanation.Kind)] = [
            ("/Users", .containerFolder),
            ("/Applications", .containerFolder),
            ("/Library", .systemLocation),
            ("/private", .systemLocation),
            ("/Users/x/Developer", .runningApplication),
        ]
        for (path, kind) in cases {
            let node = SweepNode(
                id: .item(URL(fileURLWithPath: path, isDirectory: true)), name: path, kind: .folder,
                usage: nil, safety: .protectedReadOnly, protectionReason: .runningApplication)
            #expect(SweepSelectionExplanation.protectionKind(for: node) == kind, "\(path)")
        }
    }
}
