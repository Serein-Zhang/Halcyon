import Foundation
import Testing

@testable import HalcyonCore
@testable import HalcyonPlatform
@testable import HalcyonApp

final class FakeSweepService: SweepService, @unchecked Sendable {
    var root: SweepNode?

    var availability: ModuleBackendAvailability = .ready
    var supportsScanIndex = false
    var scanEvents: [SweepScanEvent] = []
    var holdsScanOpen = false
    var scanFailure: Error?
    var expand: (@Sendable (UUID, SweepNode) async throws -> SweepScanResult)?
    var clearScanIndexFailure: Error?
    var cleanOutcomes: ((URL) -> SweepItemOutcome)?
    var partialDeletedCounts: ((URL) -> Int?)?
    var duplicateRegistration: ((Int, UUID, [SweepDuplicateFile]) throws -> Set<URL>)?
    var finderOnlyRestore: ((URL) -> Bool)?
    var undoOutcome: SweepItemOutcome = .restored
    var cleanBatchGate: FakeSweepBatchGate?
    var junkScanStream: AsyncThrowingStream<SweepJunkScanEvent, Error>?
    var prepareSelectionResult: ((UUID, Set<URL>) -> SweepSelection)?
    var prepareSelectionFailure: Error?
    var cleanBatchResult: SweepBatchResult?
    var cleanFailure: Error?
    var undoBatchResult: SweepBatchResult?
    var undoFailure: Error?
    private let lock = NSLock()
    private var _prepareCalls: [Set<URL>] = []
    private var _duplicateRegistrationCalls: [(UUID, [SweepDuplicateFile])] = []
    private var _cleanCalls: [(SweepSelection, SweepCleanupMethod)] = []
    private var _undoCalls: [SweepUndoReceipt] = []
    private var _expandCalls: [(UUID, SweepNode)] = []
    private var _focusCalls: [URL?] = []
    private var _clearScanIndexCalls = 0
    private var _junkScanCalls = 0
    private var _junkScanCallWaiters: [(after: Int, continuation: CheckedContinuation<Void, Never>)] = []
    private var _continuations: [AsyncThrowingStream<SweepScanEvent, Error>.Continuation] = []
    private var trashRecords: [UUID: [URL]] = [:]

    var prepareCalls: [Set<URL>] { lock.withLock { _prepareCalls } }
    var cleanCalls: [(SweepSelection, SweepCleanupMethod)] { lock.withLock { _cleanCalls } }
    var undoCalls: [SweepUndoReceipt] { lock.withLock { _undoCalls } }
    var expandCalls: [(UUID, SweepNode)] { lock.withLock { _expandCalls } }
    var duplicateRegistrationCalls: [(UUID, [SweepDuplicateFile])] { lock.withLock { _duplicateRegistrationCalls } }
    var focusCalls: [URL?] { lock.withLock { _focusCalls } }
    var clearScanIndexCalls: Int { lock.withLock { _clearScanIndexCalls } }
    var junkScanCalls: Int { lock.withLock { _junkScanCalls } }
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
    func scanJunk() -> AsyncThrowingStream<SweepJunkScanEvent, Error> {
        let snapshot = lock.withLock { () -> (
            AsyncThrowingStream<SweepJunkScanEvent, Error>?,
            [CheckedContinuation<Void, Never>]
        ) in
            _junkScanCalls += 1
            let readyWaiters = _junkScanCallWaiters.filter { $0.after < _junkScanCalls }
            _junkScanCallWaiters.removeAll { $0.after < _junkScanCalls }
            return (junkScanStream, readyWaiters.map(\.continuation))
        }
        snapshot.1.forEach { $0.resume() }
        if let stream = snapshot.0 { return stream }
        return AsyncThrowingStream { $0.finish(throwing: CocoaError(.featureUnsupported)) }
    }

    func waitForJunkScanCall(after calls: Int = 0) async {
        await withCheckedContinuation { (continuation: CheckedContinuation<Void, Never>) in
            let alreadyStarted = lock.withLock {
                if _junkScanCalls > calls { return true }
                _junkScanCallWaiters.append((calls, continuation))
                return false
            }
            if alreadyStarted { continuation.resume() }
        }
    }
    func focusScan(on directory: URL?) {
        lock.withLock { _focusCalls.append(directory) }
    }


    func finishScan() {
        let continuations = lock.withLock { () -> [AsyncThrowingStream<SweepScanEvent, Error>.Continuation] in
            defer { _continuations = [] }
            return _continuations
        }
        continuations.forEach { $0.finish() }
    }
    func expandDirectory(scanID: UUID, node: SweepNode) async throws -> SweepScanResult {
        let operation = lock.withLock { () -> (@Sendable (UUID, SweepNode) async throws -> SweepScanResult)? in
            _expandCalls.append((scanID, node))
            return expand
        }
        guard let operation else { throw CocoaError(.featureUnsupported) }
        return try await operation(scanID, node)
    }
    func registerDuplicateCandidates(scanID: UUID, files: [SweepDuplicateFile]) async throws -> Set<URL> {
        let (index, operation) = lock.withLock { () -> (
            Int, ((Int, UUID, [SweepDuplicateFile]) throws -> Set<URL>)?
        ) in
            _duplicateRegistrationCalls.append((scanID, files))
            return (_duplicateRegistrationCalls.count - 1, duplicateRegistration)
        }
        guard let operation else { throw CocoaError(.featureUnsupported) }
        return try operation(index, scanID, files)
    }

    func prepareSelection(scanID: UUID, paths: Set<URL>) async throws -> SweepSelection {
        let (failure, result) = lock.withLock {
            _prepareCalls.append(paths)
            return (prepareSelectionFailure, prepareSelectionResult)
        }
        if let failure { throw failure }
        if let result { return result(scanID, paths) }
        let roots = [root, SweepFixtures.result().root, SweepFixtures.realisticResult().root]
        var usage = SweepUsage.zero
        for path in paths {
            let node = roots.compactMap { $0 }.lazy.compactMap {
                SweepFixtures.node(path.path, in: $0)
            }.first
            if let amount = node?.usage { usage.add(amount) }
        }
        return SweepSelection(scanID: scanID, paths: paths, usage: usage)
    }
    func clean(_ selection: SweepSelection, using method: SweepCleanupMethod) throws -> SweepBatch {
        let (resultOverride, failure, outcome, partialDeletedCounts, isFinderOnlyRestore, batchGate) =
            lock.withLock {
                _cleanCalls.append((selection, method))
                return (
                    cleanBatchResult, cleanFailure, cleanOutcomes, self.partialDeletedCounts,
                    finderOnlyRestore, cleanBatchGate)
            }
        if let failure { throw failure }
        if let resultOverride {
            if let receipt = resultOverride.undoReceipt {
                let trashedURLs = resultOverride.items.filter { $0.outcome == .trashed }.map(\.url)
                lock.withLock { trashRecords[receipt.id] = trashedURLs }
            }
            return SweepBatch(total: resultOverride.items.count) { report in
                await batchGate?.waitUntilReleased()
                for index in resultOverride.items.indices { report(index + 1) }
                return resultOverride
            }
        }
        let items = selection.paths.sorted { $0.path < $1.path }.map { url -> SweepBatchItemResult in
            let value: SweepItemOutcome
            if let outcome { value = outcome(url) }
            else {
                switch method {
                case .trash: value = .trashed
                case .direct: value = .deleted
                }
            }
            return SweepBatchItemResult(
                url: url,
                outcome: value,
                canRestoreInFinderOnly: isFinderOnlyRestore?(url) ?? false,
                partialDeletedCount: partialDeletedCounts?(url))
        }
        let receipt: SweepUndoReceipt?
        if case .trash = method {
            let value = SweepUndoReceipt(id: UUID())
            receipt = value
            lock.withLock { trashRecords[value.id] = items.filter { $0.outcome == .trashed }.map(\.url) }
        } else { receipt = nil }
        return SweepBatch(total: items.count) { report in
            await batchGate?.waitUntilReleased()
            for index in items.indices { report(index + 1) }
            return SweepBatchResult(items: items, undoReceipt: receipt)
        }
    }

    func undo(_ receipt: SweepUndoReceipt) throws -> SweepBatch {
        let (resultOverride, failure, outcome) = lock.withLock {
            _undoCalls.append(receipt)
            return (undoBatchResult, undoFailure, undoOutcome)
        }
        if let failure { throw failure }
        if let resultOverride {
            return SweepBatch(total: resultOverride.items.count) { report in
                for index in resultOverride.items.indices { report(index + 1) }
                return resultOverride
            }
        }
        let urls = lock.withLock { trashRecords.removeValue(forKey: receipt.id) ?? [] }
        let items = urls.map { SweepBatchItemResult(url: $0, outcome: outcome) }
        return SweepBatch(total: items.count) { report in
            for index in items.indices { report(index + 1) }
            return SweepBatchResult(items: items, undoReceipt: nil)
        }
    }

    func prepareDirectDeletion(_ selection: SweepSelection) async throws -> SweepConfirmation {
        SweepConfirmation(id: UUID())
    }

    func clearScanIndex() async throws {
        let failure = lock.withLock { () -> Error? in
            _clearScanIndexCalls += 1
            return clearScanIndexFailure
        }
        if let failure { throw failure }
    }

}

final class FakeSweepBatchGate: @unchecked Sendable {
    private let lock = NSLock()
    private var started = false
    private var released = false
    private var startWaiter: CheckedContinuation<Void, Never>?
    private var releaseWaiter: CheckedContinuation<Void, Never>?

    func waitUntilStarted() async {
        await withCheckedContinuation { continuation in
            let alreadyStarted = lock.withLock {
                if started { return true }
                startWaiter = continuation
                return false
            }
            if alreadyStarted { continuation.resume() }
        }
    }

    func waitUntilReleased() async {
        await withCheckedContinuation { continuation in
            let (startedWaiter, resumeImmediately) = lock.withLock {
                started = true
                let startedWaiter = self.startWaiter
                self.startWaiter = nil
                guard !released else { return (startedWaiter, true) }
                releaseWaiter = continuation
                return (startedWaiter, false)
            }
            startedWaiter?.resume()
            if resumeImmediately { continuation.resume() }
        }
    }

    func release() {
        let waiters = lock.withLock {
            released = true
            defer {
                startWaiter = nil
                releaseWaiter = nil
            }
            return (startWaiter, releaseWaiter)
        }
        waiters.0?.resume()
        waiters.1?.resume()
    }
}

enum SweepJunkFixtures {
    static func item(
        _ name: String, url: URL? = nil, category: SweepJunkCategory = .userCaches,
        group: SweepJunkGroup = .applicationCaches, risk: SweepJunkRisk = .safe,
        disposition: SweepJunkDisposition = .trash, allocated: Int64? = 100,
        availability: SweepJunkItem.Availability = .ready, owner: SweepOwner? = nil,
        detail: String? = nil
    ) -> SweepJunkItem {
        let itemURL = url ?? URL(
            fileURLWithPath: "/Users/test/Library/Caches/Agent Fixture/\(name)",
            isDirectory: true)
        return SweepJunkItem(
            url: itemURL, name: name, ruleID: "test.\(category.rawValue).\(group.rawValue)",
            category: category, group: group, risk: risk, disposition: disposition,
            usage: allocated.map { SweepUsage(allocated: $0, logical: $0) },
            itemCount: 1, modified: Date(timeIntervalSince1970: 1_795_944_600),
            owner: owner, detail: detail, availability: availability)
    }

    static func result(_ items: [SweepJunkItem], id: UUID = UUID()) -> SweepJunkScanResult {
        let categories = Set(items.map(\.category))
        let report = SweepJunkReport(
            items: items,
            locations: [SweepJunkLocationReport(
                root: URL(fileURLWithPath: "/Users/test/Library/Caches", isDirectory: true),
                categories: SweepJunkCategory.allCases.filter { categories.contains($0) },
                state: .scanned(unreadable: 0))],
            hasFullDiskAccess: true, finishedAt: Date(timeIntervalSince1970: 1_795_944_600),
            duration: .seconds(1))
        return SweepJunkScanResult(id: id, report: report)
    }

    static func scanStream(for result: SweepJunkScanResult) -> AsyncThrowingStream<SweepJunkScanEvent, Error> {
        AsyncThrowingStream { continuation in
            continuation.yield(.finished(result))
            continuation.finish()
        }
    }
}

@MainActor
func waitForJunkPhase(_ model: SweepJunkModel, _ expected: SweepJunkModel.Phase) async {
    for _ in 0..<10_000 {
        if model.phase == expected { return }
        await Task.yield()
    }
    #expect(model.phase == expected, "缓存与残留未进入预期状态：\(expected)")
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

    static func realisticURL(_ relative: String) -> URL { url(relative) }

    static func realisticResult(markSlackTrashOnly: Bool = false, markWeChatRunning: Bool = false) -> SweepScanResult {
        func owner(_ identifier: String, _ name: String) -> SweepOwner {
            SweepOwner(identifier: identifier, name: name)
        }
        let xcode = owner("com.apple.dt.Xcode", "Xcode")
        let docker = owner("com.docker.docker", "Docker")
        let chrome = owner("com.google.Chrome", "Google Chrome")
        let spotify = owner("com.spotify.client", "Spotify")
        let homebrew = owner("org.homebrew", "Homebrew")
        let slack = owner("com.tinyspeck.slackmacgap", "Slack")
        let code = owner("com.microsoft.VSCode", "Visual Studio Code")
        let google = owner("com.google", "Google")
        let adobe = owner("com.adobe", "Adobe")
        let wechat = owner("com.tencent.xinWeChat", "微信")

        func aggregate(_ parent: String, _ bytes: Int64, _ count: Int) -> SweepNode {
            SweepNode(
                id: .aggregate(parent: url(parent)), name: "", kind: .aggregate,
                usage: SweepUsage(allocated: bytes, logical: bytes),
                isComplete: false, itemCount: count, category: .other, safety: .protectedReadOnly)
        }
        func node(
            _ path: String, _ name: String, _ kind: SweepNode.Kind = .folder,
            _ bytes: Int64?, _ category: SweepCategory, _ safety: SweepSafety = .safe,
            _ complete: Bool = true, _ owner: SweepOwner? = nil,
            children: [SweepNode] = [], _ count: Int = 1,
            isTrashOnly: Bool = false, protectionReason: SweepProtectionReason? = nil
        ) -> SweepNode {
            let ordered = children.sorted {
                if ($0.kind == .aggregate) != ($1.kind == .aggregate) { return $1.kind == .aggregate }
                return ($0.usage?.allocated ?? -1) > ($1.usage?.allocated ?? -1)
            }
            return SweepNode(
                id: .item(url(path)), name: name, kind: kind,
                usage: bytes.map { SweepUsage(allocated: $0, logical: $0) },
                isComplete: complete, itemCount: count, children: ordered,
                owner: owner, category: category, safety: safety,
                isTrashOnly: isTrashOnly, protectionReason: protectionReason)
        }

        let derived = node("Users/serein/Library/Developer/Xcode/DerivedData", "DerivedData", .folder, 34_000_000_000, .developerArtifact, .safe, true, xcode)
        let simulators = node("Users/serein/Library/Developer/CoreSimulator", "CoreSimulator", .folder, 19_000_000_000, .developerArtifact, .safe, true, xcode)
        let archives = node("Users/serein/Library/Developer/Xcode/Archives", "Archives", .folder, 8_000_000_000, .developerArtifact, .safe, true, xcode)
        let libraryDeveloper = node(
            "Users/serein/Library/Developer", "Developer", .folder, 62_000_000_000,
            .developerArtifact, .safe, true, xcode, children: [derived, simulators, archives, aggregate("Users/serein/Library/Developer", 1_000_000_000, 14)])
        let dockerContainer = node("Users/serein/Library/Containers/com.docker.docker", "com.docker.docker", .folder, 40_000_000_000, .applicationData, .resetsApplicationState, true, docker)
        let wechatContainer = node("Users/serein/Library/Containers/com.tencent.xinWeChat", "com.tencent.xinWeChat", .folder, 11_000_000_000, .applicationData, .resetsApplicationState, true, wechat)
        let containers = node(
            "Users/serein/Library/Containers", "Containers", .folder, 60_000_000_000,
            .applicationData, .safe, true, nil, children: [
                dockerContainer, wechatContainer,
                node("Users/serein/Library/Containers/com.apple.mail", "com.apple.mail", .folder, 4_000_000_000, .applicationData, .protectedReadOnly),
                node("Users/serein/Library/Containers/com.apple.Safari", "com.apple.Safari", .folder, 2_000_000_000, .applicationData, .resetsApplicationState),
                node("Users/serein/Library/Containers/com.apple.Maps", "com.apple.Maps", .folder, 1_000_000_000, .applicationData),
                node("Users/serein/Library/Containers/com.apple.Notes", "com.apple.Notes", .folder, 700_000_000, .applicationData),
                node("Users/serein/Library/Containers/com.apple.findmy", "com.apple.findmy", .folder, 400_000_000, .applicationData),
            ])
        let caches = node(
            "Users/serein/Library/Caches", "Caches", .folder, 18_000_000_000, .cache,
            children: [
                node("Users/serein/Library/Caches/Google", "Google / Chrome", .folder, 5_200_000_000, .cache, .safe, true, chrome),
                node("Users/serein/Library/Caches/com.spotify.client", "com.spotify.client", .folder, 3_100_000_000, .cache, .safe, true, spotify),
                node("Users/serein/Library/Caches/Homebrew", "Homebrew", .folder, 2_400_000_000, .developerArtifact, .safe, true, homebrew),
                node("Users/serein/Library/Caches/pip", "pip", .folder, 1_600_000_000, .cache),
                node("Users/serein/Library/Caches/Yarn", "Yarn", .folder, 1_200_000_000, .developerArtifact),
                node("Users/serein/Library/Caches/com.apple.Safari", "Safari", .folder, 900_000_000, .cache),
                node("Users/serein/Library/Caches/com.microsoft.VSCode", "Visual Studio Code", .folder, 700_000_000, .cache, .safe, true, code),
                node("Users/serein/Library/Caches/Adobe", "Adobe", .folder, 500_000_000, .cache, .safe, true, adobe),
                node("Users/serein/Library/Caches/Maps", "Maps", .folder, 100_000_000, .cache),
                aggregate("Users/serein/Library/Caches", 2_300_000_000, 214),
            ])
        let slackSafety: SweepSafety = markSlackTrashOnly ? .safe : .resetsApplicationState
        let wechatSafety: SweepSafety = markWeChatRunning ? .protectedReadOnly : .resetsApplicationState
        let support = node(
            "Users/serein/Library/Application Support", "Application Support", .folder, 21_000_000_000,
            .applicationData, children: [
                node("Users/serein/Library/Application Support/Adobe", "Adobe", .folder, 7_000_000_000, .applicationData, .resetsApplicationState, true, adobe),
                node("Users/serein/Library/Application Support/Google", "Google", .folder, 4_000_000_000, .applicationData, .resetsApplicationState, true, google),
                node("Users/serein/Library/Application Support/Slack", "Slack", .folder, 3_200_000_000, .applicationData, slackSafety, true, slack, isTrashOnly: markSlackTrashOnly),
                node("Users/serein/Library/Application Support/Code", "Code", .folder, 2_800_000_000, .applicationData, .resetsApplicationState, true, code),
                node("Users/serein/Library/Application Support/WeChat", "WeChat", .folder, 2_000_000_000, .applicationData, wechatSafety, true, wechat, protectionReason: markWeChatRunning ? .runningApplication : nil),
                node("Users/serein/Library/Application Support/Utilities", "Utilities", .folder, 800_000_000, .applicationData),
                node("Users/serein/Library/Application Support/Sync", "Sync", .folder, 400_000_000, .applicationData),
            ])
        let userLibrary = node(
            "Users/serein/Library", "Library", .folder, 182_000_000_000, .other,
            children: [
                libraryDeveloper, containers, caches, support,
                node("Users/serein/Library/Group Containers", "Group Containers", .folder, 9_000_000_000, .applicationData, .resetsApplicationState),
                node("Users/serein/Library/Mail", "Mail", .folder, 6_000_000_000, .other, .protectedReadOnly, false),
                node("Users/serein/Library/Messages", "Messages", .folder, 3_000_000_000, .other, .protectedReadOnly),
                node("Users/serein/Library/Logs", "Logs", .folder, 2_000_000_000, .log),
                aggregate("Users/serein/Library", 1_000_000_000, 36),
            ])

        let finalCut = node("Users/serein/Movies/Final Cut Backups.fcpbundle", "Final Cut Backups.fcpbundle", .package, 42_000_000_000, .largeFile)
        let movies = node(
            "Users/serein/Movies", "Movies", .folder, 60_000_000_000, .other,
            children: [finalCut,
                       node("Users/serein/Movies/毕业设计素材", "毕业设计素材", .folder, 12_000_000_000, .other),
                       node("Users/serein/Movies/Exports", "Exports", .folder, 4_000_000_000, .largeFile),
                       node("Users/serein/Movies/Clips", "Clips", .folder, 1_000_000_000, .other),
                       node("Users/serein/Movies/Projects", "Projects", .folder, 600_000_000, .other),
                       node("Users/serein/Movies/Archive", "Archive", .folder, 300_000_000, .other)])
        let pictures = node(
            "Users/serein/Pictures", "Pictures", .folder, 38_000_000_000, .other,
            children: [node("Users/serein/Pictures/Photos Library.photoslibrary", "Photos Library.photoslibrary", .package, 35_000_000_000, .largeFile, .resetsApplicationState),
                       node("Users/serein/Pictures/Exports", "Exports", .folder, 1_000_000_000, .other),
                       node("Users/serein/Pictures/Screenshots", "Screenshots", .folder, 800_000_000, .other),
                       node("Users/serein/Pictures/Albums", "Albums", .folder, 500_000_000, .other),
                       node("Users/serein/Pictures/Shared", "Shared", .folder, 300_000_000, .other),
                       node("Users/serein/Pictures/Archive", "Archive", .folder, 200_000_000, .other)])
        let developer = node(
            "Users/serein/Developer", "Developer", .folder, 45_000_000_000, .other,
            children: [
                node("Users/serein/Developer/Halcyon", "Halcyon", .folder, 18_000_000_000, .other, children: [
                    node("Users/serein/Developer/Halcyon/.build", ".build", .folder, 12_000_000_000, .developerArtifact),
                    node("Users/serein/Developer/Halcyon/Sources", "Sources", .folder, 3_000_000_000, .other),
                    node("Users/serein/Developer/Halcyon/Tests", "Tests", .folder, 1_000_000_000, .other),
                ]),
                node("Users/serein/Developer/WebApp", "WebApp", .folder, 12_000_000_000, .other, children: [
                    node("Users/serein/Developer/WebApp/node_modules", "node_modules", .folder, 9_000_000_000, .developerArtifact),
                    node("Users/serein/Developer/WebApp/src", "src", .folder, 2_000_000_000, .other),
                    node("Users/serein/Developer/WebApp/package-lock.json", "package-lock.json", .file, 300_000_000, .other),
                ]),
                node("Users/serein/Developer/RustEngine", "RustEngine", .folder, 9_000_000_000, .other, children: [
                    node("Users/serein/Developer/RustEngine/target", "target", .folder, 7_000_000_000, .developerArtifact),
                    node("Users/serein/Developer/RustEngine/src", "src", .folder, 1_000_000_000, .other),
                    node("Users/serein/Developer/RustEngine/Cargo.toml", "Cargo.toml", .file, 100_000_000, .other),
                ]),
                node("Users/serein/Developer/毕业设计", "毕业设计", .folder, 3_000_000_000, .other),
                node("Users/serein/Developer/Archives", "Archives", .folder, 1_000_000_000, .other),
                node("Users/serein/Developer/Tools", "Tools", .folder, 700_000_000, .other),
            ])
        let downloads = node(
            "Users/serein/Downloads", "Downloads", .folder, 32_000_000_000, .download,
            children: [
                node("Users/serein/Downloads/macOS Tahoe Installer.dmg", "macOS Tahoe Installer.dmg", .file, 13_000_000_000, .largeFile),
                node("Users/serein/Downloads/Final Cut 素材.zip", "Final Cut 素材.zip", .file, 8_000_000_000, .largeFile),
                node("Users/serein/Downloads/毕业设计素材.zip", "毕业设计素材.zip", .file, 4_000_000_000, .largeFile),
                node("Users/serein/Downloads/Project.tar.gz", "Project.tar.gz", .file, 3_000_000_000, .largeFile),
                node("Users/serein/Downloads/Installer.pkg", "Installer.pkg", .package, 2_000_000_000, .largeFile),
                node("Users/serein/Downloads/Notes", "Notes", .folder, 700_000_000, .download),
            ])
        let user = node(
            "Users/serein", "serein", .folder, 400_000_000_000, .other,
            children: [
                userLibrary, movies, developer, pictures, downloads,
                node("Users/serein/Documents", "Documents", .folder, 18_000_000_000, .other),
                node("Users/serein/Music", "Music", .folder, 12_000_000_000, .other),
                node("Users/serein/Desktop", "Desktop", .folder, 8_000_000_000, .other),
                node("Users/serein/.Trash", ".Trash", .folder, 3_000_000_000, .other),
                aggregate("Users/serein", 2_000_000_000, 120),
            ])
        let users = node("Users", "Users", .folder, 410_000_000_000, .other, children: [
            user,
            node("Users/Shared", "Shared", .folder, 8_000_000_000, .other),
            node("Users/Guest", "Guest", .folder, 1_000_000_000, .other),
            node("Users/Deleted Users", "Deleted Users", .folder, 500_000_000, .other),
            node("Users/Relocated Items", "Relocated Items", .folder, 200_000_000, .other),
            node("Users/Library", "Library", .folder, 100_000_000, .other),
        ])
        let applications = node(
            "Applications", "Applications", .folder, 45_000_000_000, .application,
            children: [
                node("Applications/Xcode.app", "Xcode.app", .package, 18_000_000_000, .application, .protectedReadOnly, true, xcode),
                node("Applications/Final Cut Pro.app", "Final Cut Pro.app", .package, 12_000_000_000, .application, .protectedReadOnly, true, owner("com.apple.FinalCut", "Final Cut Pro")),
                node("Applications/Adobe Premiere Pro.app", "Adobe Premiere Pro.app", .package, 7_000_000_000, .application, .protectedReadOnly, true, adobe),
                node("Applications/Visual Studio Code.app", "Visual Studio Code.app", .package, 3_000_000_000, .application, .protectedReadOnly, true, code),
                node("Applications/Google Chrome.app", "Google Chrome.app", .package, 2_000_000_000, .application, .protectedReadOnly, true, chrome),
                node("Applications/Slack.app", "Slack.app", .package, 1_000_000_000, .application, .protectedReadOnly, true, slack),
                node("Applications/Spotify.app", "Spotify.app", .package, 800_000_000, .application, .protectedReadOnly, true, spotify),
                node("Applications/Docker.app", "Docker.app", .package, 700_000_000, .application, .protectedReadOnly, true, docker),
                node("Applications/Utilities", "Utilities", .folder, 500_000_000, .application, .protectedReadOnly),
            ])
        let root = SweepNode(
            id: .item(url("")), name: "Macintosh HD", kind: .folder,
            usage: SweepUsage(allocated: 530_000_000_000, logical: 580_000_000_000),
            isComplete: false, itemCount: 24_000, children: [
                users, applications,
                node("Library", "Library", .folder, 18_000_000_000, .other, .protectedReadOnly,
                     children: [
                         node(
                             "Library/Application Support", "Application Support", .folder,
                             3_200_000_000, .applicationData, .protectedReadOnly,
                             children: [
                                 node(
                                     "Library/Application Support/Shared", "Shared", .folder,
                                     1_500_000_000, .applicationData, .protectedReadOnly)
                             ])
                     ]),
                node("System", "System", .folder, 16_000_000_000, .other, .protectedReadOnly),
                node("opt", "opt", .folder, 8_000_000_000, .developerArtifact, .safe, true, homebrew),
                node("usr", "usr", .folder, 7_000_000_000, .other, .protectedReadOnly),
                node("private", "private", .unavailable, nil, .other, .protectedReadOnly, false),
                aggregate("", 26_000_000_000, 18_000),
            ], category: .other, safety: .protectedReadOnly)
        return SweepScanResult(id: UUID(), root: root, coverage: SweepScanCoverage())
    }

    static func realisticNode(_ relative: String) -> SweepNode? {
        node(relative, in: realisticResult().root)
    }

    static let progress = SweepScanProgress(usage: SweepUsage(allocated: 210_000_000_000, logical: 250_000_000_000), items: 8_421)

    /// What a scan without Full Disk Access reports: private Library folders and TCC data refused.
    static let permissionLimitedCoverage = SweepScanCoverage(
        permissionDenied: 23, otherUnreadable: 4, skippedMounts: 1,
        unreadableExamples: [
            "/Users/serein/Library/Mail", "/Users/serein/Library/Messages", "/Users/serein/Library/Safari",
            "/Users/serein/Library/Application Support/com.apple.TCC",
            "/Library/Application Support/com.apple.TCC",
        ].map { URL(fileURLWithPath: $0) })

    static func permissionLimitedResult() -> SweepScanResult {
        SweepScanResult(id: UUID(), root: realisticResult().root, coverage: permissionLimitedCoverage)
    }

    /// The folder scan of an everyday Downloads folder: a few installers and recordings, app
    /// leftovers, dozens of screenshots, photos and invoices, one download still in progress and
    /// the scanner's own aggregate of hundreds of tiny files.
    static let clutteredDownloadsFolder = URL(fileURLWithPath: "/Users/serein/Downloads", isDirectory: true)

    static func clutteredDownloadsResult(coverage: SweepScanCoverage = SweepScanCoverage()) -> SweepScanResult {
        let base = clutteredDownloadsFolder
        func file(_ name: String, _ bytes: Int64, _ category: SweepCategory = .download,
                  _ kind: SweepNode.Kind = .file) -> SweepNode {
            SweepNode(id: .item(base.appendingPathComponent(name)), name: name, kind: kind,
                      usage: SweepUsage(allocated: bytes, logical: bytes), category: category, safety: .safe)
        }
        func folder(_ name: String, _ bytes: Int64, items: Int, owner: SweepOwner? = nil,
                    safety: SweepSafety = .safe) -> SweepNode {
            SweepNode(id: .item(base.appendingPathComponent(name, isDirectory: true)), name: name, kind: .folder,
                      usage: SweepUsage(allocated: bytes, logical: bytes), itemCount: items, owner: owner,
                      category: .download, safety: safety)
        }
        var children: [SweepNode] = [
            file("Xcode_26.1.xip", 11_200_000_000, .largeFile),
            file("DaVinci_Resolve_20.2_Mac.zip", 6_400_000_000, .largeFile),
            file("毕业设计素材.zip", 4_100_000_000, .largeFile),
            folder("Telegram Desktop", 2_300_000_000, items: 486,
                   owner: SweepOwner(identifier: "ru.keepcoder.Telegram", name: "Telegram")),
            file("屏幕录制 2026-11-28 21.14.03.mov", 1_350_000_000, .largeFile),
            file("Blender-4.5-arm64.dmg", 980_000_000, .largeFile),
            file("Docker.dmg", 720_000_000, .largeFile),
            folder("Zoom", 640_000_000, items: 37, owner: SweepOwner(identifier: "us.zoom.xos", name: "zoom.us")),
            file("WeChatMac.dmg", 512_000_000),
            file("Figma.dmg", 310_000_000),
            file("2026 年度汇报.key", 286_000_000, .other, .package),
            file("Final Cut 字幕模板.zip", 164_000_000),
            file("合同-终版-v3.pdf", 2_100_000),
            file("课程表.xlsx", 96_000),
            file("README.md", 8_000),
        ]
        for day in 1...14 {
            let stamp = String(format: "2026-11-%02ld 10.%02ld.%02ld", day, 40 + day % 20, (day * 7) % 60)
            children.append(file("截屏 \(stamp).png", Int64(1_200_000 + day * 260_000)))
        }
        for index in 0..<12 {
            children.append(file("IMG_\(4820 + index).HEIC", Int64(2_100_000 + index * 110_000)))
        }
        for month in 1...10 {
            children.append(file(String(format: "发票-2026%02ld.pdf", month), Int64(180_000 + month * 61_000)))
        }
        children.append(SweepNode(
            id: .item(base.appendingPathComponent("macOS 27 beta.crdownload")), name: "macOS 27 beta.crdownload",
            kind: .file, usage: nil, isComplete: false, category: .download, safety: .safe))
        children.append(SweepNode(
            id: .aggregate(parent: base), name: "", kind: .aggregate,
            usage: SweepUsage(allocated: 96_000_000, logical: 88_000_000), isComplete: true, itemCount: 312,
            category: .other, safety: .protectedReadOnly))
        let allocated = children.reduce(Int64(0)) { $0 + ($1.usage?.allocated ?? 0) }
        let logical = children.reduce(Int64(0)) { $0 + ($1.usage?.logical ?? 0) }
        let root = SweepNode(
            id: .item(base), name: "Downloads", kind: .folder,
            usage: SweepUsage(allocated: allocated, logical: logical), isComplete: false,
            itemCount: children.reduce(0) { $0 + $1.itemCount }, children: children,
            category: .download, safety: .protectedReadOnly)
        return SweepScanResult(id: UUID(), root: root, coverage: coverage)
    }

    /// A folder that really is empty, read in full.
    static func emptyFolderResult() -> SweepScanResult {
        let folder = URL(fileURLWithPath: "/Users/serein/Desktop/归档", isDirectory: true)
        let root = SweepNode(
            id: .item(folder), name: "归档", kind: .folder, usage: SweepUsage(allocated: 0, logical: 0),
            isComplete: true, itemCount: 1, children: [], category: .other, safety: .protectedReadOnly)
        return SweepScanResult(id: UUID(), root: root, coverage: SweepScanCoverage())
    }

    static func node(_ relative: String, in root: SweepNode) -> SweepNode? {
        if root.url?.path == url(relative).path { return root }
        for child in root.children {
            if let match = node(relative, in: child) { return match }
        }
        return nil
    }
}
private actor SweepSnapshotRenderGate {
    private var isLocked = false
    private var waiters: [CheckedContinuation<Void, Never>] = []

    func acquire() async {
        guard isLocked else {
            isLocked = true
            return
        }
        await withCheckedContinuation { continuation in
            waiters.append(continuation)
        }
    }

    func release() {
        guard !waiters.isEmpty else {
            isLocked = false
            return
        }
        waiters.removeFirst().resume()
    }
}

enum SweepSnapshotRenderIsolation {
    private static let gate = SweepSnapshotRenderGate()

    @MainActor
    static func withLock(_ operation: @MainActor () async throws -> Void) async throws {
        await gate.acquire()
        do {
            try await operation()
            await gate.release()
        } catch {
            await gate.release()
            throw error
        }
    }
}
