import Darwin
import Foundation
import Testing
@testable import HalcyonPlatform

@Suite struct SweepBoundaryTests {
    @Test func protectedPathBoundaryTableMatchesCurrentPolicy() {
        let cases: [(path: String, protected: Bool)] = [
            ("/", true),
            ("/System", true), ("/System/Library/Extensions", true),
            ("/Library", true), ("/Library/Preferences", true),
            ("/bin", true), ("/bin/ls", true),
            ("/sbin", true), ("/sbin/launchd", true),
            ("/etc", true), ("/etc/hosts", true),
            ("/dev", true), ("/dev/null", true),
            ("/cores", true), ("/cores/core.1", true),
            ("/var", true), ("/var/db", true),
            ("/usr", true), ("/usr/bin", true), ("/usr/local", true),
            ("/usr/local/bin", false), ("/usr/local/Cellar", false),
            ("/Volumes", true), ("/Volumes/Fixture", true),
            ("/Volumes/Fixture/Documents", false),
            ("/Users", true), ("/Users/Alice", true),
            ("/Users/Alice/Downloads", false), ("/Users/Alice/Library", true),
            ("/Users/Alice/Library/Caches", false), ("/Users/Alice/Library/Preferences", false),
            ("/Users/Alice/Library/Keychains", true), ("/Users/Alice/Library/Keychains/login.keychain-db", true),
            ("/Volumes/Fixture/Users/Alice", true),
            ("/Volumes/Fixture/Users/Alice/Downloads", false),
        ]

        for testCase in cases {
            #expect(
                SweepClassification.protectedPath(SweepClassification.components(testCase.path))
                    == testCase.protected
            )
        }
    }

    @Test func directDeletionConfirmationRecountsFilesAddedAfterScan() throws {
        let fixture = try SweepBoundaryFixture()
        let payload = try fixture.directory("payload")
        let nested = payload.appendingPathComponent("nested", isDirectory: true)
        try FileManager.default.createDirectory(at: nested, withIntermediateDirectories: false)
        try fixture.file(payload.appendingPathComponent("before-scan.txt"), contents: "before")
        let scannedCandidate = try fixture.candidate(at: payload)

        let addedAfterScan = nested.appendingPathComponent("after-scan.bin")
        try Data(repeating: 0x5A, count: 256 * 1_024).write(to: addedAfterScan)
        let currentCandidate = try fixture.candidate(at: payload)
        let plan = try fixture.actions(parallelDirectRecount: false)
            .prepareDirectDeletion([scannedCandidate], checkCancellation: {})

        #expect(plan.itemCount == 4)
        #expect(plan.usage == currentCandidate.usage)
        #expect(plan.usage.logical > scannedCandidate.usage.logical)
    }

    @Test func directDeletionRejectsNestedDirectoryReplacedByExternalSymlink() throws {
        let fixture = try SweepBoundaryFixture()
        let payload = try fixture.directory("payload")
        let nested = payload.appendingPathComponent("nested", isDirectory: true)
        try FileManager.default.createDirectory(at: nested, withIntermediateDirectories: false)
        try fixture.file(payload.appendingPathComponent("keep.txt"), contents: "keep")
        try fixture.file(nested.appendingPathComponent("scanned.txt"), contents: "scanned")
        let external = try fixture.directory("external")
        let externalFile = external.appendingPathComponent("must-survive.txt")
        try fixture.file(externalFile, contents: "outside selection")

        let candidate = try fixture.candidate(at: payload)
        let actions = fixture.actions(exclusiveRenameOverride: false, parallelDirectRecount: false)
        let plan = try actions.prepareDirectDeletion([candidate], checkCancellation: {})

        let displacedNested = fixture.root.appendingPathComponent("displaced-nested", isDirectory: true)
        try FileManager.default.moveItem(at: nested, to: displacedNested)
        try FileManager.default.createSymbolicLink(at: nested, withDestinationURL: external)

        let outcomes = try actions.deleteImmediately(plan, checkCancellation: {}, report: { _ in })

        #expect(outcomes == [.failed(.invalidConfirmation)])
        #expect(try FileManager.default.destinationOfSymbolicLink(atPath: nested.path) == external.path)
        #expect(try String(contentsOf: externalFile, encoding: .utf8) == "outside selection")
        #expect(try String(contentsOf: payload.appendingPathComponent("keep.txt"), encoding: .utf8) == "keep")
        #expect(try String(contentsOf: displacedNested.appendingPathComponent("scanned.txt"), encoding: .utf8) == "scanned")
    }

    @Test func unscannedCandidateIsRejectedByTrashAndDirectDeletion() throws {
        let fixture = try SweepBoundaryFixture()
        let scannedFile = fixture.root.appendingPathComponent("scanned.txt")
        try fixture.file(scannedFile)
        let scanned = try fixture.candidate(at: scannedFile)

        let unscannedFile = fixture.root.appendingPathComponent("created-after-scan.txt")
        try fixture.file(unscannedFile)
        let forged = SweepCandidate(
            url: unscannedFile, usage: scanned.usage, identity: scanned.identity, digest: scanned.digest)
        let trash = try SweepBoundaryTrash(in: fixture)
        let actions = fixture.actions(trash: trash)

        let directFailure = capturedBoundaryFailure {
            _ = try actions.deleteImmediately(forged, checkCancellation: {})
        }
        let trashFailure = capturedBoundaryFailure {
            _ = try actions.trash(forged, checkCancellation: {})
        }

        #expect(directFailure == .changedSinceScan)
        #expect(trashFailure == .changedSinceScan)
        #expect(trash.calls == 0)
        #expect(try String(contentsOf: unscannedFile, encoding: .utf8) == "fixture")
    }

    @Test @MainActor func runningNestedHelperProtectsItsOuterApplicationAndNilBundleURLsAreIgnored() throws {
        let fixture = try SweepBoundaryFixture()
        let app = try fixture.directory("Foo.app")
        let helper = app.appendingPathComponent("Contents/Library/LoginItems/Helper.app", isDirectory: true)
        try FileManager.default.createDirectory(at: helper, withIntermediateDirectories: true)
        let candidate = try fixture.candidate(at: app)

        let runningPaths = SweepApplications.runningBundlePaths(snapshot: [nil, helper])
        #expect(runningPaths == [helper.path])
        let failure = capturedBoundaryFailure {
            _ = try fixture.actions(runningBundlePaths: runningPaths, parallelDirectRecount: false)
                .prepareDirectDeletion([candidate], checkCancellation: {})
        }

        #expect(failure == .protectedLocation)
        #expect(FileManager.default.fileExists(atPath: app.path))
    }
}

private final class SweepBoundaryFixture {
    let root: URL

    init() throws {
        let project = URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent()
            .deletingLastPathComponent()
            .deletingLastPathComponent()
            .deletingLastPathComponent()
        let build = project.appendingPathComponent(".build", isDirectory: true)
        try FileManager.default.createDirectory(at: build, withIntermediateDirectories: true)
        var info = stat()
        guard lstat(build.path, &info) == 0, SweepIdentity(info).isDirectory else {
            throw CocoaError(.fileNoSuchFile)
        }
        let createdRoot = build.appendingPathComponent("sweep-boundary-\(UUID().uuidString.lowercased())", isDirectory: true)
        try FileManager.default.createDirectory(at: createdRoot, withIntermediateDirectories: false)
        guard let physicalPath = createdRoot.path.withCString({ realpath($0, nil) }) else {
            throw CocoaError(.fileNoSuchFile)
        }
        defer { free(physicalPath) }
        root = URL(fileURLWithPath: String(cString: physicalPath), isDirectory: true)
    }

    deinit {
        try? FileManager.default.removeItem(at: root)
    }

    func directory(_ name: String) throws -> URL {
        let url = root.appendingPathComponent(name, isDirectory: true)
        try FileManager.default.createDirectory(at: url, withIntermediateDirectories: false)
        return url
    }

    func file(_ url: URL, contents: String = "fixture") throws {
        try Data(contents.utf8).write(to: url)
    }

    func candidate(at url: URL) throws -> SweepCandidate {
        let inventory = try SweepScanner(runningBundlePaths: []).scan(.folder(root), progress: { _ in })
        guard let candidate = inventory.candidates.values.first(where: { $0.url.path == url.path }) else {
            throw CocoaError(.fileNoSuchFile)
        }
        return candidate
    }

    func actions(
        runningBundlePaths: [String] = [], trash: SweepBoundaryTrash? = nil,
        exclusiveRenameOverride: Bool? = nil, parallelDirectRecount: Bool = true
    ) -> SweepFileActions {
        SweepFileActions(
            runningBundlePaths: runningBundlePaths,
            supportsTrash: { _ in true },
            trashItem: { url in
                guard let trash else { throw SweepFailure.trashUnavailable }
                return try trash.move(url)
            },
            exclusiveRenameOverride: exclusiveRenameOverride,
            parallelDirectRecount: parallelDirectRecount)
    }
}

private final class SweepBoundaryTrash: @unchecked Sendable {
    private let directory: URL
    private(set) var calls = 0

    init(in fixture: SweepBoundaryFixture) throws {
        directory = try fixture.directory("fixture-trash")
    }

    func move(_ url: URL) throws -> URL {
        calls += 1
        let destination = directory.appendingPathComponent("moved-\(url.lastPathComponent)")
        try FileManager.default.moveItem(at: url, to: destination)
        return destination
    }
}

private func capturedBoundaryFailure(_ operation: () throws -> Void) -> SweepFailure? {
    do {
        try operation()
        return nil
    } catch let failure as SweepFailure {
        return failure
    } catch {
        Issue.record("Unexpected error: \(error)")
        return nil
    }
}
