import Foundation
import Testing

@testable import HalcyonCore
@testable import HalcyonPlatform
@testable import HalcyonApp

final class FakeSweepService: SweepService, @unchecked Sendable {
    var availability: ModuleBackendAvailability = .ready
    var scanEvents: [SweepScanEvent] = []
    var holdsScanOpen = false
    var scanFailure: Error?
    var cleanOutcomes: ((URL) -> SweepItemOutcome)?
    var undoOutcome: SweepItemOutcome = .restored
    private let lock = NSLock()
    private var _prepareCalls: [Set<URL>] = []
    private var _cleanCalls: [(SweepSelection, SweepCleanupMethod)] = []
    private var _undoCalls: [SweepUndoReceipt] = []
    private var _continuations: [AsyncThrowingStream<SweepScanEvent, Error>.Continuation] = []
    private var trashRecords: [UUID: [URL]] = [:]

    var prepareCalls: [Set<URL>] { lock.withLock { _prepareCalls } }
    var cleanCalls: [(SweepSelection, SweepCleanupMethod)] { lock.withLock { _cleanCalls } }
    var undoCalls: [SweepUndoReceipt] { lock.withLock { _undoCalls } }

    func scan(_ scope: SweepScope) -> AsyncThrowingStream<SweepScanEvent, Error> {
        AsyncThrowingStream { continuation in
            let snapshot = lock.withLock { () -> ([SweepScanEvent], Error?, Bool) in
                if holdsScanOpen { _continuations.append(continuation) }
                return (scanEvents, scanFailure, holdsScanOpen)
            }
            for event in snapshot.0 { continuation.yield(event) }
            if let error = snapshot.1 { continuation.finish(throwing: error) }
            else if !snapshot.2 { continuation.finish() }
        }
    }

    func finishScan() {
        let continuations = lock.withLock { () -> [AsyncThrowingStream<SweepScanEvent, Error>.Continuation] in
            defer { _continuations = [] }
            return _continuations
        }
        continuations.forEach { $0.finish() }
    }

    func prepareSelection(scanID: UUID, paths: Set<URL>) async throws -> SweepSelection {
        lock.withLock { _prepareCalls.append(paths) }
        let root = SweepFixtures.result().root
        var usage = SweepUsage.zero
        for path in paths {
            if let node = SweepFixtures.node(path.path, in: root), let amount = node.usage { usage.add(amount) }
        }
        return SweepSelection(scanID: scanID, paths: paths, usage: usage)
    }

    func prepareDirectDeletion(_ selection: SweepSelection) async throws -> SweepConfirmation {
        SweepConfirmation(id: UUID())
    }

    func clean(_ selection: SweepSelection, using method: SweepCleanupMethod) throws -> SweepBatch {
        lock.withLock { _cleanCalls.append((selection, method)) }
        let outcome = cleanOutcomes
        let items = selection.paths.sorted { $0.path < $1.path }.map { url -> SweepBatchItemResult in
            let value: SweepItemOutcome
            if let outcome { value = outcome(url) }
            else {
                switch method {
                case .trash: value = .trashed
                case .direct: value = .deleted
                }
            }
            return SweepBatchItemResult(url: url, outcome: value)
        }
        let receipt: SweepUndoReceipt?
        if case .trash = method {
            let value = SweepUndoReceipt(id: UUID())
            receipt = value
            lock.withLock { trashRecords[value.id] = items.filter { $0.outcome == .trashed }.map(\.url) }
        } else { receipt = nil }
        return SweepBatch(total: items.count) { report in
            for index in items.indices { report(index + 1) }
            return SweepBatchResult(items: items, undoReceipt: receipt)
        }
    }

    func undo(_ receipt: SweepUndoReceipt) throws -> SweepBatch {
        lock.withLock { _undoCalls.append(receipt) }
        let urls = lock.withLock { trashRecords.removeValue(forKey: receipt.id) ?? [] }
        let items = urls.map { SweepBatchItemResult(url: $0, outcome: undoOutcome) }
        return SweepBatch(total: items.count) { report in
            for index in items.indices { report(index + 1) }
            return SweepBatchResult(items: items, undoReceipt: nil)
        }
    }
}

enum SweepFixtures {
    static func url(_ relative: String) -> URL {
        let base = "/System/Volumes/Data"
        let normalized = relative.hasPrefix(base) ? relative : base + (relative.isEmpty ? "" : "/" + relative.trimmingCharacters(in: CharacterSet(charactersIn: "/")))
        return URL(fileURLWithPath: normalized).standardizedFileURL
    }

    static func result(coverage: SweepScanCoverage = SweepScanCoverage()) -> SweepScanResult {
        func owner(_ id: String, _ name: String) -> SweepOwner { SweepOwner(identifier: id, name: name) }
        func node(_ path: String, _ name: String, _ kind: SweepNode.Kind = .file,
                  _ bytes: Int64?, _ category: SweepCategory, _ safety: SweepSafety = .safe,
                  _ complete: Bool = true, _ owner: SweepOwner? = nil,
                  children: [SweepNode] = [], _ count: Int = 1) -> SweepNode {
            SweepNode(id: .item(url(path)), name: name, kind: kind,
                      usage: bytes.map { SweepUsage(allocated: $0, logical: $0) }, isComplete: complete,
                      itemCount: count, children: children, owner: owner, category: category, safety: safety)
        }
        let xcode = owner("com.apple.dt.Xcode", "Xcode")
        let chrome = owner("com.google.Chrome", "Google Chrome")
        let spotify = owner("com.spotify.client", "Spotify")
        let safari = owner("com.apple.Safari", "Safari")
        let slack = owner("com.tinyspeck.slackmacgap", "Slack")
        let docker = owner("com.docker.docker", "Docker")
        let derived = node("Users/serein/Library/Developer/Xcode/DerivedData", "DerivedData", .folder, 18_400_000_000, .developerArtifact, .safe, true, xcode, children:
                           [node("Users/serein/Library/Developer/Xcode/DerivedData/Build", "Build", .folder, 10_000_000_000, .developerArtifact, .safe, true, xcode),
                            node("Users/serein/Library/Developer/Xcode/DerivedData/Index", "Index", .folder, 5_000_000_000, .developerArtifact, .safe, true, xcode),
                            node("Users/serein/Library/Developer/Xcode/DerivedData/ModuleCache", "ModuleCache", .folder, 3_400_000_000, .developerArtifact, .safe, true, xcode)])
        let caches = node("Users/serein/Library/Caches", "Caches", .folder, 6_200_000_000, .cache, .safe, true, nil, children:
                          [node("Users/serein/Library/Caches/Google", "Google Chrome", .folder, 2_900_000_000, .cache, .safe, true, chrome),
                           node("Users/serein/Library/Caches/Spotify", "Spotify", .folder, 1_600_000_000, .cache, .safe, true, spotify),
                           node("Users/serein/Library/Caches/Safari", "Safari", .folder, 400_000_000, .cache, .safe, true, safari),
                           node("Users/serein/Library/Caches/Other", "Other", .folder, 1_300_000_000, .cache)])
        let library = node("Users/serein/Library", "Library", .folder, 100_000_000_000, .other, .safe, true, nil, children:
                           [derived, caches,
                            node("Users/serein/Library/Application Support/Slack", "Slack", .folder, 3_200_000_000, .applicationData, .resetsApplicationState, true, slack),
                            node("Users/serein/Library/Containers/com.docker.docker", "com.docker.docker", .folder, 24_600_000_000, .applicationData, .resetsApplicationState, true, docker),
                            node("Users/serein/Library/Mail", "Mail", .folder, 4_100_000_000, .applicationData, .protectedReadOnly, false),
                            node("Users/serein/Library/Logs", "Logs", .folder, 900_000_000, .log),
                            SweepNode(id: .aggregate(parent: url("Users/serein/Library")), name: "", kind: .aggregate,
                                      usage: SweepUsage(allocated: 2_000_000_000, logical: 2_400_000_000),
                                      isComplete: false, itemCount: 6, category: .other, safety: .protectedReadOnly)])
        let downloads = node("Users/serein/Downloads", "Downloads", .folder, 30_000_000_000, .download,
                             children: [node("Users/serein/Downloads/macOS Tahoe Installer.dmg", "macOS Tahoe Installer.dmg", .file, 13_100_000_000, .largeFile),
                                        node("Users/serein/Downloads/Final Cut 素材.zip", "Final Cut 素材.zip", .file, 8_700_000_000, .largeFile),
                                        node("Users/serein/Downloads/notes.txt", "notes.txt", .file, 12_000, .download)])
        let movies = node("Users/serein/Movies", "Movies", .folder, 41_300_000_000, .other,
                          children: [node("Users/serein/Movies/Final Cut Backups.fcpbundle", "Final Cut Backups.fcpbundle", .package, 20_000_000_000, .largeFile)])
        let users = node("Users/serein", "serein", .folder, 300_000_000_000, .other, children: [
            library, downloads, movies,
            node("Users/serein/unknown.bin", "unknown.bin", .file, nil, .largeFile)])
        let apps = node("Applications", "Applications", .folder, 23_000_000_000, .application, children: [
            node("Applications/Xcode.app", "Xcode.app", .package, 16_900_000_000, .application, .protectedReadOnly),
            node("Applications/Final Cut Pro.app", "Final Cut Pro.app", .package, 6_100_000_000, .application)])
        let aggregate = SweepNode(id: .aggregate(parent: url("System/Volumes/Data")), name: "", kind: .aggregate,
                                  usage: nil, isComplete: false, itemCount: 12, category: .other, safety: .protectedReadOnly)
        let system = node("System", "System", .folder, 12_400_000_000, .other, .protectedReadOnly)
        let unavailable = node("private", "private", .unavailable, nil, .other, .protectedReadOnly, false, nil, children: [], 1)
        let root = SweepNode(id: .item(url("")), name: "Macintosh HD", kind: .folder,
                             usage: SweepUsage(allocated: 460_000_000_000, logical: 500_000_000_000),
                             isComplete: false, itemCount: 500, children: [users, apps, system, unavailable, aggregate],
                             category: .other, safety: .protectedReadOnly)
        return SweepScanResult(id: UUID(), root: root, coverage: coverage)
    }

    static let progress = SweepScanProgress(usage: SweepUsage(allocated: 210_000_000_000, logical: 250_000_000_000), items: 8_421)

    static func node(_ relative: String, in root: SweepNode) -> SweepNode? {
        if root.url?.path == url(relative).path { return root }
        for child in root.children {
            if let match = node(relative, in: child) { return match }
        }
        return nil
    }
}
