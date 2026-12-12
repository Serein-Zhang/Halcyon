import Foundation
import Testing
@testable import HalcyonPlatform

@Suite struct SweepJunkScannerTests {
    @Test func skipsFullDiskAccessRootsWithoutCallingFilesystemClosures() async throws {
        let root = URL(fileURLWithPath: "/junk-scanner/protected", isDirectory: true)
        let calls = CallCounter()
        let environment = makeEnvironment(
            hasFullDiskAccess: false,
            entryKind: { _ in calls.record("entryKind"); return .directory },
            scanFolder: { url in calls.record("scanFolder"); return emptyInventory(at: url) },
            measure: { _ in calls.record("measure"); return SweepUsage(allocated: 10, logical: 10) })
        let rule = makeRule(
            id: "protected", category: .mailDownloads, root: .absolute(root.path),
            match: .children, requiresFullDiskAccess: true)

        let output = try await SweepJunkScanner(rules: [rule], environment: environment).scan { _ in }

        #expect(calls.count("entryKind") == 0)
        #expect(calls.count("scanFolder") == 0)
        #expect(calls.count("measure") == 0)
        #expect(output.report.locations.count == 1)
        #expect(output.report.locations.first?.categories == [.mailDownloads])
        #expect(output.report.locations.first?.state == .needsFullDiskAccess)
    }

    @Test func reportsExactPermissionLimitedSafariCacheAndScansItsSiblings() async throws {
        let cacheRoot = URL(fileURLWithPath: "/junk-scanner-home/Library/Caches", isDirectory: true)
        let safari = cacheRoot.appendingPathComponent("com.apple.Safari", isDirectory: true)
        let sibling = cacheRoot.appendingPathComponent("com.example.Editor", isDirectory: true)
        let inventory = makeInventory(
            at: cacheRoot,
            children: [
                makeNode(at: safari, kind: .folder, allocated: 100, isComplete: false),
                makeNode(at: sibling, kind: .folder, allocated: 250),
            ],
            candidates: [(sibling, makeCandidate(at: sibling, allocated: 250))],
            coverage: SweepScanCoverage(permissionDenied: 1, unreadableExamples: [safari]))
        let calls = CallCounter()
        let environment = makeEnvironment(
            hasFullDiskAccess: false,
            scanFolder: { url in
                calls.record("scanFolder")
                calls.record("scanFolder:\(url.path)")
                return inventory
            })
        let rules = [
            makeRule(
                id: "browser.safari", category: .browserCaches, root: .absolute(cacheRoot.path + "/"),
                match: .named(["com.apple.Safari", "com.apple.SafariTechnologyPreview"]),
                requiresFullDiskAccess: true),
            makeRule(
                id: "caches.applications", category: .userCaches, root: .absolute(cacheRoot.path),
                match: .children, excluding: ["com.apple.Safari*"]),
        ]

        let output = try await SweepJunkScanner(rules: rules, environment: environment).scan { _ in }

        #expect(output.report.locations.contains {
            $0.root == safari && $0.state == .needsFullDiskAccess
        })
        #expect(!output.report.locations.contains {
            $0.root == cacheRoot && $0.state == .needsFullDiskAccess
        })
        #expect(!output.report.locations.contains {
            $0.root == cacheRoot.appendingPathComponent("com.apple.SafariTechnologyPreview")
                && $0.state == .needsFullDiskAccess
        })
        #expect(output.report.locations.contains {
            $0.root == cacheRoot && $0.state == .scanned(unreadable: 0)
        })
        #expect(output.report.items.map(\.url) == [sibling])
        #expect(calls.count("scanFolder") == 1)
        #expect(calls.count("scanFolder:\(cacheRoot.path)") == 1)
    }

    @Test func skipsSymbolicLinkRoots() async throws {
        let root = URL(fileURLWithPath: "/junk-scanner/link", isDirectory: true)
        let calls = CallCounter()
        let environment = makeEnvironment(
            entryKind: { url in
                url.standardizedFileURL.path == root.path ? .symbolicLink : .directory
            },
            scanFolder: { url in calls.record("scanFolder"); return emptyInventory(at: url) },
            measure: { _ in calls.record("measure"); return SweepUsage(allocated: 1, logical: 1) })
        let rule = makeRule(
            id: "whole", category: .trash, root: .absolute(root.path),
            match: .wholeRoot, disposition: .revealOnly)

        let output = try await SweepJunkScanner(rules: [rule], environment: environment).scan { _ in }

        #expect(output.report.locations.first?.state == .symbolicLink)
        #expect(output.report.items.isEmpty)
        #expect(calls.count("scanFolder") == 0)
        #expect(calls.count("measure") == 0)
    }

    @Test func skipsRootsWithSymbolicLinkAncestors() async throws {
        let root = testHome.appendingPathComponent("Library/Caches/link", isDirectory: true)
        let symbolicLink = testHome.appendingPathComponent("Library", isDirectory: true)
        let calls = CallCounter()
        let environment = makeEnvironment(
            entryKind: { url in
                calls.record("entryKind:\(url.path)")
                return url.standardizedFileURL.path == symbolicLink.path ? .symbolicLink : .directory
            },
            scanFolder: { url in calls.record("scanFolder"); return emptyInventory(at: url) })
        let rule = makeRule(
            id: "link-ancestor", category: .trash, root: .home(["Library", "Caches", "link"]),
            match: .children, disposition: .revealOnly)

        let output = try await SweepJunkScanner(rules: [rule], environment: environment).scan { _ in }

        #expect(output.report.locations.first?.state == .symbolicLink)
        #expect(calls.count("entryKind:\(symbolicLink.path)") == 1)
        #expect(calls.count("entryKind:\(root.path)") == 0)
        #expect(calls.count("scanFolder") == 0)
    }

    @Test func firstMatchingRuleWinsAndExclusionsAreApplied() async throws {
        let root = URL(fileURLWithPath: "/junk-scanner/caches", isDirectory: true)
        let homebrew = root.appendingPathComponent("Homebrew", isDirectory: true)
        let halcyon = root.appendingPathComponent("com.serein.halcyon", isDirectory: true)
        let ordinary = root.appendingPathComponent("OtherApp", isDirectory: true)
        let children = [homebrew, halcyon, ordinary].map { makeNode(at: $0, kind: .folder) }
        let inventory = makeInventory(
            at: root,
            children: children,
            candidates: [homebrew, halcyon, ordinary].map { ($0, makeCandidate(at: $0)) })
        let environment = makeEnvironment(scanFolder: { _ in inventory })
        let rules = [
            makeRule(
                id: "developer.packageCaches", category: .developer, root: .absolute(root.path),
                match: .named(["Homebrew"])),
            makeRule(
                id: "caches.applications", category: .userCaches, root: .absolute(root.path),
                match: .children, excluding: ["com.serein.halcyon*"]),
        ]

        let output = try await SweepJunkScanner(rules: rules, environment: environment).scan { _ in }

        #expect(output.report.items.map(\.name) == ["OtherApp", "Homebrew"])
        #expect(output.report.items.first?.category == .userCaches)
        #expect(output.report.items.last?.category == .developer)
        #expect(Set(output.candidates.keys) == Set([homebrew, ordinary]))
    }

    @Test func marksItemsOwnedByRunningApplications() async throws {
        let root = URL(fileURLWithPath: "/junk-scanner/running", isDirectory: true)
        let appCache = root.appendingPathComponent("app-cache", isDirectory: true)
        let inventory = makeInventory(
            at: root,
            children: [makeNode(at: appCache, kind: .folder)],
            candidates: [(appCache, makeCandidate(at: appCache))])
        let environment = makeEnvironment(
            scanFolder: { _ in inventory },
            runningApplications: ["com.example.editor": "Example Editor"])
        let rule = makeRule(
            id: "editor.cache", category: .userCaches, root: .absolute(root.path),
            match: .children, ownerBundleIdentifiers: ["com.example.editor"])

        let output = try await SweepJunkScanner(rules: [rule], environment: environment).scan { _ in }

        #expect(output.report.items.first?.availability == .applicationRunning(name: "Example Editor"))
        #expect(output.candidates.isEmpty)
    }

    @Test func missingTrashCredentialMakesItemProtected() async throws {
        let root = URL(fileURLWithPath: "/junk-scanner/no-candidate", isDirectory: true)
        let file = root.appendingPathComponent("cache.db")
        let inventory = makeInventory(at: root, children: [makeNode(at: file)])
        let environment = makeEnvironment(scanFolder: { _ in inventory })
        let rule = makeRule(
            id: "cache", category: .userCaches, root: .absolute(root.path), match: .children)

        let output = try await SweepJunkScanner(rules: [rule], environment: environment).scan { _ in }

        #expect(output.report.items.first?.availability == .protected)
        #expect(output.candidates.isEmpty)
    }

    @Test func minimumAgeRequiresReadableDateStrictlyBeforeCutoff() async throws {
        let root = URL(fileURLWithPath: "/junk-scanner/age", isDirectory: true)
        let oldFile = root.appendingPathComponent("old.log")
        let boundaryFile = root.appendingPathComponent("boundary.log")
        let unknownFile = root.appendingPathComponent("unknown.log")
        let inventory = makeInventory(
            at: root,
            children: [oldFile, boundaryFile, unknownFile].map { makeNode(at: $0) },
            candidates: [oldFile, boundaryFile, unknownFile].map { ($0, makeCandidate(at: $0)) })
        let now = Date(timeIntervalSince1970: 10_000)
        let dates = [oldFile: now.addingTimeInterval(-101), boundaryFile: now.addingTimeInterval(-100)]
        let environment = makeEnvironment(
            now: now,
            scanFolder: { _ in inventory },
            modificationDate: { dates[$0] })
        let rule = makeRule(
            id: "old-files", category: .oldInstallers, root: .absolute(root.path),
            match: .children, minimumAge: 100)

        let output = try await SweepJunkScanner(rules: [rule], environment: environment).scan { _ in }

        #expect(output.report.items.map(\.url) == [oldFile])
        #expect(output.report.items.first?.modified == dates[oldFile])
    }

    @Test func largeOldFilesCheckSizeBeforeReadingModificationDate() async throws {
        let root = URL(fileURLWithPath: "/junk-scanner/large-age", isDirectory: true)
        let tooSmall = root.appendingPathComponent("too-small.bin")
        let oldLarge = root.appendingPathComponent("old-large.bin")
        let newLarge = root.appendingPathComponent("new-large.bin")
        let calls = CallCounter()
        let now = Date(timeIntervalSince1970: 10_000)
        let dates = [
            oldLarge: now.addingTimeInterval(-101),
            newLarge: now.addingTimeInterval(-99),
        ]
        let inventory = makeInventory(
            at: root,
            children: [
                makeNode(at: tooSmall, allocated: 999),
                makeNode(at: oldLarge, allocated: 1_000),
                makeNode(at: newLarge, allocated: 1_000),
            ],
            candidates: [
                (tooSmall, makeCandidate(at: tooSmall, allocated: 999)),
                (oldLarge, makeCandidate(at: oldLarge, allocated: 1_000)),
                (newLarge, makeCandidate(at: newLarge, allocated: 1_000)),
            ])
        let environment = makeEnvironment(
            now: now,
            scanFolder: { _ in inventory },
            modificationDate: { url in
                calls.record(url.lastPathComponent)
                return dates[url]
            })
        let rule = makeRule(
            id: "large-old-size-first", category: .largeOldFiles, root: .absolute(root.path),
            match: .largeOldFiles, minimumAge: 100, minimumAllocatedBytes: 1_000)

        let output = try await SweepJunkScanner(rules: [rule], environment: environment).scan { _ in }

        #expect(calls.count(tooSmall.lastPathComponent) == 0)
        #expect(calls.count(oldLarge.lastPathComponent) == 1)
        #expect(calls.count(newLarge.lastPathComponent) == 1)
        #expect(output.report.items.map(\.url) == [oldLarge])
        #expect(output.report.items.first?.modified == dates[oldLarge])
    }

    @Test func largeOldFilesSkipPackagesAndRemainRevealOnlyWithoutCredentials() async throws {
        let root = URL(fileURLWithPath: "/junk-scanner/large", isDirectory: true)
        let packageURL = root.appendingPathComponent("App.app", isDirectory: true)
        let bundledFile = packageURL.appendingPathComponent("Contents/data.bin")
        let folderURL = root.appendingPathComponent("Documents", isDirectory: true)
        let largeFile = folderURL.appendingPathComponent("large.bin")
        let packageNode = makeNode(
            at: packageURL, kind: .package, children: [makeNode(at: bundledFile, allocated: 2_000)])
        let folderNode = makeNode(
            at: folderURL, kind: .folder, children: [makeNode(at: largeFile, allocated: 2_000)])
        let inventory = makeInventory(at: root, children: [packageNode, folderNode])
        let now = Date(timeIntervalSince1970: 10_000)
        let environment = makeEnvironment(
            now: now,
            scanFolder: { _ in inventory },
            modificationDate: { _ in now.addingTimeInterval(-200) })
        let rule = makeRule(
            id: "large-old", category: .largeOldFiles, root: .absolute(root.path),
            match: .largeOldFiles, minimumAge: 100, minimumAllocatedBytes: 1_000)

        let output = try await SweepJunkScanner(rules: [rule], environment: environment).scan { _ in }

        #expect(output.report.items.map(\.url) == [largeFile])
        #expect(output.report.items.first?.disposition == .revealOnly)
        #expect(output.report.items.first?.availability == .ready)
        #expect(output.candidates.isEmpty)
    }

    @Test func progressBytesMatchFinalNonOverlappingReadyItems() async throws {
        let firstRoot = URL(fileURLWithPath: "/a", isDirectory: true)
        let nestedRoot = URL(fileURLWithPath: "/a/b", isDirectory: true)
        let duplicateRoot = URL(fileURLWithPath: "/a/shared/", isDirectory: true)
        let ancestor = URL(fileURLWithPath: "/a/b", isDirectory: true)
        let sibling = URL(fileURLWithPath: "/a/bc", isDirectory: false)
        let shared = URL(fileURLWithPath: "/a/shared", isDirectory: true)
        let nestedItem = URL(fileURLWithPath: "/a/b/child", isDirectory: false)
        let firstInventory = makeInventory(
            at: firstRoot,
            children: [
                makeNode(at: ancestor, kind: .folder, allocated: 100),
                makeNode(at: sibling, allocated: 200),
                makeNode(at: shared, kind: .folder, allocated: 10),
            ],
            candidates: [
                (ancestor, makeCandidate(at: ancestor, allocated: 100)),
                (sibling, makeCandidate(at: sibling, allocated: 200)),
                (shared, makeCandidate(at: shared, allocated: 10)),
            ])
        let nestedInventory = makeInventory(
            at: nestedRoot,
            children: [makeNode(at: nestedItem, allocated: 300)],
            candidates: [(nestedItem, makeCandidate(at: nestedItem, allocated: 300))])
        let calls = CallCounter()
        let firstRootGate = AsyncGate()
        let nestedRootGate = AsyncGate()
        let (firstProgress, firstProgressContinuation) = AsyncStream<Void>.makeStream()
        let environment = makeEnvironment(
            scanFolder: { url in
                if url == firstRoot {
                    await firstRootGate.wait()
                    return firstInventory
                }
                if url == nestedRoot {
                    await nestedRootGate.wait()
                    return nestedInventory
                }
                return emptyInventory(at: url)
            },
            measure: { _ in SweepUsage(allocated: 999, logical: 999) })
        let rules = [
            makeRule(
                id: "primary-cache", category: .userCaches, root: .absolute(firstRoot.path),
                match: .children),
            makeRule(
                id: "nested-cache", category: .userCaches, root: .absolute(nestedRoot.path),
                match: .children),
            makeRule(
                id: "duplicate-root", category: .trash, root: .absolute(duplicateRoot.path + "/"),
                match: .wholeRoot, disposition: .revealOnly),
        ]

        let scan = Task {
            defer { firstProgressContinuation.finish() }
            return try await SweepJunkScanner(rules: rules, environment: environment).scan { progress in
                if progress.completedLocations == 1 {
                    calls.record("firstFoundBytes:\(progress.foundBytes)")
                    firstProgressContinuation.yield(())
                }
                if progress.completedLocations == progress.totalLocations {
                    calls.record("finalFoundBytes:\(progress.foundBytes)")
                }
            }
        }
        var iterator = firstProgress.makeAsyncIterator()
        _ = await iterator.next()
        await firstRootGate.open()
        await nestedRootGate.open()
        let output = try await scan.value
        let readyBytes = output.report.items
            .filter { $0.availability == .ready }
            .compactMap { $0.usage?.allocated }
            .reduce(Int64(0), +)

        #expect(readyBytes == 310)
        #expect(calls.count("firstFoundBytes:999") == 1)
        #expect(calls.count("finalFoundBytes:310") == 1)
        #expect(Set(output.report.items.map(\.url)) == Set([ancestor, sibling, shared]))
        #expect(output.report.items.first { $0.url == shared }?.ruleID == "primary-cache")
        #expect(Set(output.candidates.keys) == Set([ancestor, sibling, shared]))
    }

    @Test func wholeRootUsesMeasureWithoutScanningFolder() async throws {
        let root = URL(fileURLWithPath: "/junk-scanner/trash", isDirectory: true)
        let calls = CallCounter()
        let environment = makeEnvironment(
            scanFolder: { url in calls.record("scanFolder"); return emptyInventory(at: url) },
            measure: { _ in calls.record("measure"); return SweepUsage(allocated: 512, logical: 768) })
        let rule = makeRule(
            id: "trash", category: .trash, root: .absolute(root.path),
            match: .wholeRoot, risk: .confirm, disposition: .revealOnly)

        let output = try await SweepJunkScanner(rules: [rule], environment: environment).scan { _ in }

        #expect(calls.count("measure") == 1)
        #expect(calls.count("scanFolder") == 0)
        #expect(output.report.items.count == 1)
        #expect(output.report.items.first?.url == root)
        #expect(output.report.items.first?.usage?.allocated == 512)
        #expect(output.report.locations.first?.state == .scanned(unreadable: 0))
    }

    @Test func scanFolderFailureIsReportedForItsRoot() async throws {
        let root = URL(fileURLWithPath: "/junk-scanner/failure", isDirectory: true)
        let environment = makeEnvironment(scanFolder: { _ in throw ScannerTestError.failed })
        let rule = makeRule(
            id: "cache", category: .userCaches, root: .absolute(root.path), match: .children)

        let output = try await SweepJunkScanner(rules: [rule], environment: environment).scan { _ in }

        guard let location = output.report.locations.first else {
            Issue.record("扫描失败应生成 failed 位置报告")
            return
        }
        guard case .failed(let reason) = location.state else {
            Issue.record("扫描失败应生成 failed 位置报告")
            return
        }
        #expect(reason == "测试扫描失败")
    }

    @Test func cancellationIsPropagated() async throws {
        let root = URL(fileURLWithPath: "/junk-scanner/cancel", isDirectory: true)
        let gate = AsyncGate()
        let (started, startedContinuation) = AsyncStream<Void>.makeStream()
        let environment = makeEnvironment(scanFolder: { url in
            startedContinuation.yield(())
            await gate.wait()
            try Task.checkCancellation()
            return emptyInventory(at: url)
        })
        let rule = makeRule(
            id: "cache", category: .userCaches, root: .absolute(root.path), match: .children)
        let scanner = SweepJunkScanner(rules: [rule], environment: environment)
        let task = Task { try await scanner.scan { _ in } }
        var iterator = started.makeAsyncIterator()
        _ = await iterator.next()
        task.cancel()
        await gate.open()

        do {
            _ = try await task.value
            Issue.record("取消扫描应抛出 CancellationError")
        } catch is CancellationError {
            // 预期取消。
        } catch {
            Issue.record("取消扫描应原样抛出 CancellationError，实际为：\(error)")
        }
    }
}

private let testHome = URL(fileURLWithPath: "/junk-scanner-home", isDirectory: true)
private let testNow = Date(timeIntervalSince1970: 10_000)

private func makeRule(
    id: String,
    category: SweepJunkCategory,
    root: SweepJunkRoot,
    match: SweepJunkMatch,
    excluding: [String] = [],
    risk: SweepJunkRisk = .safe,
    disposition: SweepJunkDisposition = .trash,
    requiresFullDiskAccess: Bool = false,
    ownerBundleIdentifiers: [String] = [],
    minimumAge: TimeInterval? = nil,
    minimumAllocatedBytes: Int64? = nil
) -> SweepJunkRule {
    SweepJunkRule(
        id: id, category: category, group: .applicationCaches, root: root, match: match,
        excluding: excluding, risk: risk, disposition: disposition,
        requiresFullDiskAccess: requiresFullDiskAccess, ownerBundleIdentifiers: ownerBundleIdentifiers,
        minimumAge: minimumAge, minimumAllocatedBytes: minimumAllocatedBytes)
}

private func makeEnvironment(
    home: URL = testHome,
    hasFullDiskAccess: Bool = true,
    now: Date = testNow,
    entryKind: @escaping @Sendable (URL) -> SweepJunkEntryKind? = { _ in .directory },
    scanFolder: @escaping @Sendable (URL) async throws -> SweepInventory = { url in emptyInventory(at: url) },
    measure: @escaping @Sendable (URL) -> SweepUsage? = { _ in nil },
    modificationDate: @escaping @Sendable (URL) -> Date? = { _ in nil },
    runningApplications: [String: String] = [:],
    leftoverBundleIdentifier: @escaping @Sendable (String) -> String? = { _ in nil },
    unavailableSimulatorDevice: @escaping @Sendable (URL) -> String? = { _ in nil }
) -> SweepJunkEnvironment {
    SweepJunkEnvironment(
        home: home, hasFullDiskAccess: hasFullDiskAccess, now: now,
        entryKind: entryKind, scanFolder: scanFolder, measure: measure,
        modificationDate: modificationDate, runningApplications: runningApplications,
        leftoverBundleIdentifier: leftoverBundleIdentifier,
        unavailableSimulatorDevice: unavailableSimulatorDevice)
}

private func emptyInventory(at rootURL: URL) -> SweepInventory {
    let root = SweepNode(
        id: .item(rootURL), name: rootURL.lastPathComponent, kind: .folder,
        usage: .zero, category: .other, safety: .safe)
    return SweepInventory(root: root, coverage: SweepScanCoverage(), candidates: [:])
}

private func makeInventory(
    at rootURL: URL,
    children: [SweepNode],
    candidates: [(URL, SweepCandidate)] = [],
    coverage: SweepScanCoverage = SweepScanCoverage()
) -> SweepInventory {
    let root = SweepNode(
        id: .item(rootURL), name: rootURL.lastPathComponent, kind: .folder,
        usage: .zero, children: children, category: .other, safety: .safe)
    return SweepInventory(
        root: root, coverage: coverage, candidates: Dictionary(uniqueKeysWithValues: candidates))
}

private func makeNode(
    at url: URL,
    kind: SweepNode.Kind = .file,
    allocated: Int64? = 100,
    isComplete: Bool = true,
    children: [SweepNode] = [],
    owner: SweepOwner? = nil,
    safety: SweepSafety = .safe,
    protectionReason: SweepProtectionReason? = nil
) -> SweepNode {
    let usage = allocated.map { SweepUsage(allocated: $0, logical: $0) }
    return SweepNode(
        id: .item(url), name: url.lastPathComponent, kind: kind, usage: usage,
        isComplete: isComplete, children: children, owner: owner, category: .other,
        safety: safety, protectionReason: protectionReason)
}

private func makeCandidate(at url: URL, allocated: Int64 = 100) -> SweepCandidate {
    let usage = SweepUsage(allocated: allocated, logical: allocated)
    let identity = SweepIdentity(
        device: 1, inode: Int64(url.path.utf8.count + 1), generation: 0, mode: 0, flags: 0,
        size: allocated, blocks: 1, links: 1,
        modificationSeconds: 0, modificationNanos: 0, changeSeconds: 0, changeNanos: 0,
        birthSeconds: 0, birthNanos: 0)
    return SweepCandidate(url: url, usage: usage, identity: identity, digest: nil)
}

private final class CallCounter: @unchecked Sendable {
    private let lock = NSLock()
    private var values: [String: Int] = [:]

    func record(_ name: String) {
        lock.lock()
        defer { lock.unlock() }
        values[name, default: 0] += 1
    }

    func count(_ name: String) -> Int {
        lock.lock()
        defer { lock.unlock() }
        return values[name, default: 0]
    }
}

private actor AsyncGate {
    private var continuation: CheckedContinuation<Void, Never>?
    private var isOpen = false

    func wait() async {
        guard !isOpen else { return }
        await withCheckedContinuation { continuation = $0 }
    }

    func open() {
        isOpen = true
        continuation?.resume()
        continuation = nil
    }
}

private enum ScannerTestError: Error, CustomStringConvertible, Sendable {
    case failed

    var description: String { "测试扫描失败" }
}
