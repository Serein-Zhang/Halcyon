import Darwin
import Foundation
import Testing
import os
@testable import HalcyonPlatform

@Suite struct SweepDataPolicyTests {
    private let idle = SweepRunningApplications(paths: [])
    private let home = "/Users/Alice/Library"

    @Test(arguments: ["Application Support", "Caches", "Containers", "Group Containers", "Developer", "Logs", "Saved Application State"])
    func areaIsProtectedButAnInactiveOwnersDirectoryIsTrashOnly(_ area: String) {
        let root = SweepPathPolicy.evaluate(path: "\(home)/\(area)", isDirectory: true, running: idle)
        #expect(root.blocked && !root.blocksDescendants)
        let owner = root.child("Autodesk", parent: "\(home)/\(area)", isDirectory: true, running: idle)
        #expect(!owner.blocked && owner.trashOnly)
        let path = "\(home)/\(area)/Autodesk/documents/a"
        #expect(SweepPathPolicy.evaluate(path: path, isDirectory: false, running: idle).trashOnly)
        #expect(root.child("unattributed.db", parent: "\(home)/\(area)", isDirectory: false, running: idle).blocked)
    }

    @Test func runningOwnerIsReadOnlyWhenScannedDirectlyOrThroughItsParent() throws {
        let active = SweepRunningApplications(paths: ["/Fixture/Autodesk.app"])
        let path = "\(home)/Application Support/Autodesk"
        for candidate in [path, path + "/webdeploy", "/System/Volumes/Data" + path + "/webdeploy/model"] {
            let policy = SweepPathPolicy.evaluate(path: candidate, isDirectory: true, running: active)
            #expect(policy.blocked && policy.reason == .runningApplication)
        }
        let indirect = SweepPathPolicy.evaluate(path: "\(home)/Application Support", isDirectory: true, running: active)
            .child("Autodesk", parent: "\(home)/Application Support", isDirectory: true, running: active)
        #expect(indirect.blocked && indirect.reason == .runningApplication)
    }

    @Test func unverifiableGroupOwnershipIsNotPresentedAsARunningOwner() {
        let unknown = SweepRunningApplications(paths: ["/Fixture/Unidentifiable.app"])
        let group = SweepPathPolicy.evaluate(path: "\(home)/Group Containers/TEAM.example.shared",
                                             isDirectory: true, running: unknown)
        #expect(group.blocked && group.blocksDescendants)
        #expect(group.reason == nil)
    }

    @Test func parallelSigningSnapshotPreservesProtectionFromEveryBatch() throws {
        let root = FileManager.default.temporaryDirectory
            .appendingPathComponent("sweep-signing-\(UUID())", isDirectory: true)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: false)
        defer { try? FileManager.default.removeItem(at: root) }
        var paths: [String] = []
        for index in 0..<12 {
            let url = root.appendingPathComponent("Vendor\(index).app")
            try Data().write(to: url)
            paths.append(url.path)
        }
        let missing = root.appendingPathComponent("DefinitelyMissing.app").path
        let snapshot = try SweepRunningApplications.signingSnapshot(
            paths: paths + paths + [missing], cancelled: OSAllocatedUnfairLock(initialState: false))
        for (index, path) in paths.enumerated() {
            var info = stat()
            try #require(stat(path, &info) == 0)
            let identity = SweepIdentity(info)
            #expect(snapshot.nonDirectoryBundleKeys.contains(identity.key))
            #expect(snapshot.protectsTree(at: path, identity: identity))
            let policy = SweepPathPolicy.evaluate(path: "\(home)/Application Support/Vendor\(index)",
                                                 isDirectory: true, running: snapshot)
            #expect(policy.blocked && policy.reason == .runningApplication)
        }
        let group = SweepPathPolicy.evaluate(path: "\(home)/Group Containers/TEAM.example.shared",
                                             isDirectory: true, running: snapshot)
        #expect(group.blocked && group.reason == nil)
    }

    @Test(arguments: ["/System/Library/Caches/Test", "/Library/Application Support/Test", "/Users/Alice/Library/Keychains/db",
                      "/Users/Alice/Library/Application Support/com.apple.TCC/db",
                      "/Users/Alice/Library/Application Support/com.serein.halcyon/SweepIndex/recent",
                      "/Users/Alice/Library/Containers/F60174AC-EA31-4C15-9BD1-4E739D885158/Data",
                      "/Users/Alice/Library/Caches/Test/.Trashes/saved", "/Volumes/Archive/Library/Application Support/Test"])
    func privateAndUnattributableLocationsStayProtected(_ path: String) {
        let policy = SweepPathPolicy.evaluate(path: path, isDirectory: true, running: idle)
        #expect(policy.blocked && policy.blocksDescendants)
    }

    @Test func dataRowsRemainIndividuallyAddressableAndNeverGrantDirectRemoval() throws {
        let project = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent()
            .deletingLastPathComponent().deletingLastPathComponent()
        let fixture = project.appendingPathComponent(".build/sweep-policy-\(UUID())", isDirectory: true)
        try FileManager.default.createDirectory(at: fixture, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: fixture) }
        for name in ["Autodesk", "Active"] + (1...25).map({ "App-\($0)" }) {
            let directory = fixture.appendingPathComponent(name, isDirectory: true)
            try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: false)
            try Data(name.utf8).write(to: directory.appendingPathComponent("file"))
        }
        let fd = open(fixture.path, sweepDirectoryFlags)
        guard fd >= 0 else { throw sweepErrno(errno) }
        defer { close(fd) }
        let identity = try SweepIdentity.read(fd)
        let scanner = SweepScanner(runningBundlePaths: ["/Fixture/Active.app"])
        let path = "\(home)/Application Support"
        let entry = try SweepWalker(scanner: scanner, device: identity.device, accountSizes: true).directory(
            fd, identity: identity, path: path, depth: 0, visible: true, name: "Application Support")
        var candidates: [URL: SweepCandidate] = [:]
        let root = entry.makeNode(path: path, isScopeRoot: true, index: &candidates)
        #expect(root.children.count == 27)
        #expect(!root.canClean)
        let autodesk = try #require(root.children.first { $0.name == "Autodesk" })
        let active = try #require(root.children.first { $0.name == "Active" })
        #expect(autodesk.canClean && autodesk.isTrashOnly)
        #expect(!active.canClean && active.protectionReason == .runningApplication)
        #expect(active.children.allSatisfy { !$0.canClean && $0.protectionReason == .runningApplication })
        let url = try #require(autodesk.url)
        let candidate = try #require(candidates[url])
        #expect(candidate.isTrashOnly)
        let actions = SweepFileActions(runningBundlePaths: [], supportsTrash: { _ in false },
            trashItem: { _ in throw SweepFailure.trashUnavailable })
        // Deliberately a nonexistent synthetic path: rejection must precede any filesystem mutation.
        #expect(throws: SweepFailure.protectedLocation) { try actions.deleteImmediately(candidate, checkCancellation: {}) }
        #expect(FileManager.default.fileExists(atPath: fixture.appendingPathComponent("Autodesk/file").path))
    }
}
