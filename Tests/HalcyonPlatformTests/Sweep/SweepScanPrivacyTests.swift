import Foundation
import Testing
@testable import HalcyonPlatform

@Suite struct SweepScanPrivacyTests {
    @Test func protectedRootsMatchDataVolumeAliasesAndDescendants() {
        let homes = ["/Users/Alice", "/System/Volumes/Data/Users/Alice"]
        for home in homes {
            let restricted = SweepScanPrivacy(home: URL(fileURLWithPath: home), hasFullDiskAccess: false)
            let allowed = SweepScanPrivacy(home: URL(fileURLWithPath: home), hasFullDiskAccess: true)

            for prefix in homes {
                for components in protectedLibraryRelativePaths {
                    let root = ([prefix, "Library"] + components).joined(separator: "/")
                    let descendant = "\(root)/com.example.app/Data/payload.bin"
                    #expect(restricted.blocks(root))
                    #expect(restricted.blocks(descendant))
                    #expect(!allowed.blocks(root))
                    #expect(!allowed.blocks(descendant))
                }
            }

            #expect(!restricted.blocks("\(home)/Library/Application Support"))
            #expect(!restricted.blocks("\(home)/Library/Application Support/Google"))
            #expect(!restricted.blocks("\(home)/Library/Application Support/BraveSoftware"))
            #expect(!restricted.blocks("\(home)/Library/Application Support/Microsoft Edge Canary/payload.bin"))
            #expect(!restricted.blocks("\(home)/Library/Application Support/Google/Chrome Canary/payload.bin"))
            #expect(!restricted.blocks("\(home)/Library/Application Support/BraveSoftware/Brave-Browser-Dev/payload.bin"))
            #expect(!restricted.blocks("\(home)/Documents/MobileSync/payload.bin"))
            #expect(!restricted.blocks("\(home)/Documents/com.apple.Safari/payload.bin"))

            #expect(restricted.blocks("/users/ALICE/library/containers/com.example.app"))
            #expect(restricted.blocks("/Users/Alice/Library/Caches/../Containers/com.example.app"))
            #expect(!restricted.blocks("/Users/Alice/Library/Containers/../Caches"))
            #expect(!restricted.blocks("/Users/Alice/Library/ContainersBackup/payload.bin"))
            #expect(!restricted.blocks("/Users/Alice/Library/Group Containers-extra/payload.bin"))
            #expect(!restricted.blocks("/Users/Alice/Library/Daemon Containers2/payload.bin"))
            #expect(!restricted.blocks("/Users/Alice/Other/Containers/payload.bin"))
            #expect(!restricted.blocks("/Users/Alice2/Library/Containers/payload.bin"))
            #expect(!restricted.blocks("/Volumes/External/Users/Alice/Library/Containers"))
            #expect(!restricted.blocks("Users/Alice/Library/Containers"))
        }
    }

    @Test(arguments: [1, 2])
    func scannerReportsPrivacyLimitedCoverageAndReadsOrdinarySiblings(workerCount: Int) throws {
        let fixture = try SweepScanPrivacyFixture()
        defer { fixture.remove() }

        let scanner = SweepScanner(
            applications: SweepRunningApplications(paths: []), workerCount: workerCount,
            scanPrivacy: SweepScanPrivacy(home: fixture.home, hasFullDiskAccess: false))
        let inventory = try scanner.scan(.folder(fixture.home), progress: { _ in })
        let library = try #require(inventory.root.children.first { $0.name == "Library" })
        let documents = try #require(inventory.root.children.first { $0.name == "Documents" })

        #expect(!inventory.root.isComplete)
        #expect(!library.isComplete)
        #expect(inventory.coverage.isPermissionLimited)
        #expect(inventory.coverage.permissionDenied == fixture.protectedDirectories.count)
        #expect(inventory.coverage.otherUnreadable == 0)
        #expect(inventory.coverage.skippedMounts == 0)
        #expect(Set(inventory.coverage.unreadableExamples.map(\.path))
                == Set(fixture.protectedDirectories.map(\.path)))

        for directory in fixture.protectedDirectories {
            #expect(!inventory.candidates.keys.contains { $0.path.hasPrefix(directory.path + "/") })
            #expect(throws: SweepFailure.permissionDenied) {
                _ = try scanner.scan(.folder(directory), progress: { _ in })
            }
        }

        for directory in fixture.similarDirectories {
            let node = try #require(library.children.first { $0.name == directory.lastPathComponent })
            try expectReadablePayload(in: node, directory: directory)
        }
        for directory in fixture.sameNameDirectories {
            let node = try #require(documents.children.first { $0.name == directory.lastPathComponent })
            try expectReadablePayload(in: node, directory: directory)
        }
    }

    @Test func scannerReadsProtectedFixtureWithFullDiskAccess() throws {
        let fixture = try SweepScanPrivacyFixture()
        defer { fixture.remove() }

        let scanner = SweepScanner(
            applications: SweepRunningApplications(paths: []), workerCount: 1,
            scanPrivacy: SweepScanPrivacy(home: fixture.home, hasFullDiskAccess: true))
        let inventory = try scanner.scan(.folder(fixture.home), progress: { _ in })
        let library = try #require(inventory.root.children.first { $0.name == "Library" })

        #expect(inventory.root.isComplete)
        #expect(library.isComplete)
        #expect(!inventory.coverage.isPermissionLimited)
        #expect(inventory.coverage.otherUnreadable == 0)
        #expect(inventory.coverage.skippedMounts == 0)
        #expect(inventory.coverage.unreadableExamples.isEmpty)
        for directory in fixture.protectedDirectories {
            let direct = try scanner.scan(.folder(directory), progress: { _ in })
            try expectReadablePayload(in: direct.root, directory: directory)
            #expect(!direct.coverage.isPermissionLimited)
        }
    }
}

private let protectedLibraryRelativePaths = [
    ["Containers"],
    ["Group Containers"],
    ["Daemon Containers"],
    ["Application Support", "Microsoft Edge"],
    ["Application Support", "Google", "Chrome"],
    ["Application Support", "BraveSoftware", "Brave-Browser"],
    ["Caches", "com.apple.Safari"],
    ["Caches", "com.apple.SafariTechnologyPreview"],
    ["Application Support", "MobileSync"],
    ["WebKit", "com.apple.Safari"],
    ["HTTPStorages", "com.apple.Safari"],
]
private let privacyFixturePayload = Data("readable fixture".utf8)

private struct SweepScanPrivacyFixture {
    let home: URL
    let protectedDirectories: [URL]
    let similarDirectories: [URL]
    let sameNameDirectories: [URL]

    init() throws {
        let manager = FileManager.default
        let proposed = manager.temporaryDirectory
            .appendingPathComponent("halcyon-sweep-privacy-\(UUID().uuidString)", isDirectory: true)
        try manager.createDirectory(at: proposed, withIntermediateDirectories: false)
        guard let physicalPath = realpath(proposed.path, nil) else {
            try? manager.removeItem(at: proposed)
            throw POSIXError(POSIXErrorCode(rawValue: errno) ?? .EIO)
        }
        defer { free(physicalPath) }
        let root = URL(fileURLWithPath: String(cString: physicalPath), isDirectory: true)
        let library = root.appendingPathComponent("Library", isDirectory: true)
        let protected = protectedLibraryRelativePaths.map { components in
            components.reduce(library) { directory, component in
                directory.appendingPathComponent(component, isDirectory: true)
            }
        }
        let similar = ["ContainersBackup", "Group Containers-extra", "Daemon Containers2"].map {
            library.appendingPathComponent($0, isDirectory: true)
        }
        let documents = root.appendingPathComponent("Documents", isDirectory: true)
        let sameNames = protected.map {
            documents.appendingPathComponent($0.lastPathComponent, isDirectory: true)
        }

        do {
            for directory in protected + similar + sameNames {
                try manager.createDirectory(at: directory, withIntermediateDirectories: true)
                try privacyFixturePayload.write(to: directory.appendingPathComponent("payload.bin"))
            }
        } catch {
            try? manager.removeItem(at: root)
            throw error
        }

        home = root
        protectedDirectories = protected
        similarDirectories = similar
        sameNameDirectories = sameNames
    }

    func remove() {
        try? FileManager.default.removeItem(at: home)
    }
}

private func expectReadablePayload(in node: SweepNode, directory: URL) throws {
    #expect(node.kind == .folder)
    #expect(node.isComplete)
    let payload = try #require(node.children.first { $0.name == "payload.bin" })
    #expect(payload.kind == .file)
    #expect(payload.isComplete)
    #expect(payload.url?.path == directory.appendingPathComponent("payload.bin").path)
    #expect(payload.usage?.logical == Int64(privacyFixturePayload.count))
}
